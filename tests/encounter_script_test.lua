--Run from the codex root with ../dependencies/lua/bin/lua.exe tests/encounter_script_test.lua
--Exercises the pure Encounter of the Week script parser against the sample
--script from EncounterOfTheWeek.md and a few edge cases.
--The parser's words come from UIText and its text files, which call
--dmhub.GetModLoading() and report problems with dmhub.Error: stub those
--when running outside the app, so a missing id prints.
if dmhub == nil then
    dmhub = {
        GetModLoading = function() return {} end,
        Error = function(message) print(message) end,
    }
end
dofile("DMHub Utils/UIText.lua")
dofile("EncounterOfTheWeek/EncounterText.lua")
dofile("EncounterOfTheWeek/EncounterAuthoringText.lua")
dofile("DMHub Game Rules/TestRiders.lua")
dofile("EncounterOfTheWeek/EncounterScript.lua")

local passed = 0
local function check(condition, message)
    if not condition then
        error("FAILED: " .. tostring(message), 2)
    end
    passed = passed + 1
end

local SAMPLE = [==[
# Montage

[[scene]]

## Round 1

## Opportunity: Mysterious Cottage

A mysterious cottage lays off the path. Dare you approach?

Options: Approaching the cottage, you see a witch within, brewing some potions in her cauldron.

### Negotiate with her for some aid

|Negotiation Test: Presence (Empathize, Lie, Flirt)
|You fail at the test
|You gain one Healing Potion
|Each party member gains one Healing Potion

### Steal some potions

|Thievery Test: Agility (Climb, Disguise, Sneak)
|You lose 6 Stamina.
|You lose 6 Stamina. Each party members gains one Healing Potion.
|Each party members gains one Healing Potion

## Opportunity: Elvish Village

An Elvish Village is nestled in the forest. Approach and ask for aid?

Options: Approaching the village you ask them for aid against dangers ahead.

### Ask for Aid

|Negotiation Test: Presence (Empathize, Nature)
|You fail at the test
|A Wode Elf Sentry joins you. +2 Malice
|A Wode Elf Sentry joins you

## Threat: Dangerous Beasts

Dangerous beasts lurk in the forest, a constant threat.

Consequence: Each party member loses 5 stamina.

Options: You try to deal with the threat.

### Hunt the Beasts

|Hunting Test: Might or Agility (Endurance, Track)
|You lose 5 stamina.
|You lose 5 stamina, the threat is vanquished.
|The threat is vanquished.

### Outsmart the Beasts


|Strategy Test: Reason (Strategy, Animal Handling)
|You fail at the test.
|+2 malice, the threat is vanquished.
|The threat is vanquished.


# Encounter

[[encounter]]
]==]

--- the sample script --------------------------------------------------------
local parse = EncounterScript.Parse(SAMPLE)
check(#parse.warnings == 0, "sample parses with no warnings: " .. table.concat(parse.warnings, " | "))
check(#parse.beats == 2, "two beats")
check(parse.beats[1].kind == "montage", "first beat is the montage")
check(parse.beats[2].kind == "encounter", "second beat is the encounter")
check(parse.beats[2].encounterTag == "encounter", "encounter beat carries its island tag")
check(parse.hasEncounterTag, "encounter tag seen")

local montage = parse.beats[1]
check(montage.sceneTag == "scene", "scene tag captured")
check(#montage.rounds == 1 and montage.rounds[1].number == 1, "one explicit round")
check(EncounterScript.RoundCount(montage) == 1, "round count 1")
local entries = montage.rounds[1].entries
check(#entries == 3, "three entries in round 1")

local cottage = entries[1]
check(cottage.kind == "opportunity" and cottage.name == "Mysterious Cottage", "cottage entry")
check(cottage.id == "r1-opportunity-mysterious-cottage", "stable entry id: " .. cottage.id)
check(cottage.description == "A mysterious cottage lays off the path. Dare you approach?", "cottage description")
check(cottage.approach == "Approaching the cottage, you see a witch within, brewing some potions in her cauldron.", "cottage approach text")
check(cottage.consequence == nil, "opportunities have no consequence")
check(#cottage.options == 2, "two cottage options")

local negotiate = cottage.options[1]
check(negotiate.name == "Negotiate with her for some aid", "option name")
check(negotiate.roll ~= nil, "option has a roll")
check(negotiate.roll.name == "Negotiation Test", "roll name")
check(negotiate.roll.attr == "Presence (Empathize, Lie, Flirt)", "roll attr")
check(#negotiate.roll.tiers == 4 and negotiate.roll.critAuto == true, "three tiers written, a fourth (critical) built")
check(negotiate.roll.effects[1][1].kind == "narrative" and not negotiate.roll.effects[1][1].unrecognized, "fail clause is recognized narrative")
local t2 = negotiate.roll.effects[2]
check(#t2 == 1 and t2[1].kind == "item" and t2[1].target == "self" and t2[1].qty == 1 and t2[1].name == "Healing Potion", "tier 2: you gain one Healing Potion")
local t3 = negotiate.roll.effects[3]
check(#t3 == 1 and t3[1].kind == "item" and t3[1].target == "party" and t3[1].qty == 1 and t3[1].name == "Healing Potion", "tier 3: each party member gains one Healing Potion")
local t4 = negotiate.roll.effects[4]
check(negotiate.roll.tiers[4] == "Each party member gains one Healing Potion. The party gains an additional hero token.", "automatic critical text: " .. tostring(negotiate.roll.tiers[4]))
check(#t4 == 2 and t4[1].kind == "item" and t4[1].target == "party" and t4[2].kind == "herotoken" and t4[2].qty == 1, "automatic critical = tier 3 + one hero token")
check(negotiate.roll.teasers[4] == nil, "automatic critical has no teaser")

local steal = cottage.options[2]
local s2 = steal.roll.effects[2]
check(#s2 == 2, "tier 2 of steal has two clauses")
check(s2[1].kind == "stamina" and s2[1].target == "self" and s2[1].qty == 6, "you lose 6 stamina")
check(s2[2].kind == "item" and s2[2].target == "party" and s2[2].name == "Healing Potion", "party members gains (plural) handled")

local village = entries[2]
local aid = village.options[1]
local a2 = aid.roll.effects[2]
check(#a2 == 2 and a2[1].kind == "ally" and a2[1].name == "Wode Elf Sentry", "ally clause keeps its spelling: " .. tostring(a2[1].name))
check(a2[2].kind == "malice" and a2[2].qty == 2, "+2 Malice")
check(#aid.roll.effects[3] == 1 and aid.roll.effects[3][1].kind == "ally", "tier 3 ally only")

local beasts = entries[3]
check(beasts.kind == "threat", "threat entry")
check(beasts.consequence ~= nil and beasts.consequence.text == "Each party member loses 5 stamina.", "consequence text")
check(#beasts.consequence.effects == 1 and beasts.consequence.effects[1].kind == "stamina" and beasts.consequence.effects[1].target == "party" and beasts.consequence.effects[1].qty == 5, "consequence effect")
check(beasts.approach == "You try to deal with the threat.", "threat approach")
local hunt = beasts.options[1]
check(hunt.roll.attr == "Might or Agility (Endurance, Track)", "hunt attr")
local h2 = hunt.roll.effects[2]
check(#h2 == 2 and h2[1].kind == "stamina" and h2[1].qty == 5 and h2[2].kind == "vanquish", "lose 5, vanquished")
check(#hunt.roll.effects[3] == 1 and hunt.roll.effects[3][1].kind == "vanquish", "tier 3 vanquished")
local outsmart = beasts.options[2]
check(outsmart.roll ~= nil, "blank lines before the roll block are fine")
local o2 = outsmart.roll.effects[2]
check(#o2 == 2 and o2[1].kind == "malice" and o2[1].qty == 2 and o2[2].kind == "vanquish", "+2 malice, vanquished")

--- helpers -------------------------------------------------------------------
check(EncounterScript.FindEntry(montage, "r1-threat-dangerous-beasts") == beasts, "FindEntry")
check(#EncounterScript.EntriesForRound(montage, 1) == 3, "entries for round 1")
check(#EncounterScript.EntriesForRound(montage, 5) == 3, "entries persist into later rounds")
local items, monsters = EncounterScript.ReferencedNames(parse)
check(items["Healing Potion"] and monsters["Wode Elf Sentry"], "referenced names")
check(EncounterScript.ParseQuantity("three") == 3 and EncounterScript.ParseQuantity("12") == 12 and EncounterScript.ParseQuantity("an") == 1 and EncounterScript.ParseQuantity("lots") == nil, "quantities")

--ParseAttr with injected tables
local attributesInfo = {
    mgt = { description = "Might" }, agl = { description = "Agility" }, rea = { description = "Reason" },
    inu = { description = "Intuition" }, prs = { description = "Presence" },
}
local skillOptions = {
    { id = "empathize", text = "Empathize" }, { id = "lie", text = "Lie" }, { id = "flirt", text = "Flirt" },
    { id = "track", text = "Track" }, { id = "endurance", text = "Endurance" }, { id = "nature", text = "Nature" },
}
local chars, skills = EncounterScript.ParseAttr("Might or Agility (Endurance, Track)", attributesInfo, skillOptions)
check(chars.mgt and chars.agl and not chars.prs, "two characteristics")
table.sort(skills)
check(#skills == 2 and skills[1] == "endurance" and skills[2] == "track", "two skills")
chars, skills = EncounterScript.ParseAttr("Presence (Empathize, Lie, Flirt)", attributesInfo, skillOptions)
check(chars.prs and #skills == 3, "presence + three skills")

--Describe runs
local text = EncounterScript.Describe(parse)
check(string.find(text, "beat 1: Montage", 1, true) ~= nil, "describe")

--- edge cases ----------------------------------------------------------------
--no beats + island = implicit encounter
local implicit = EncounterScript.Parse("Some notes\n\n[[encounter]]\n")
check(#implicit.beats == 1 and implicit.beats[1].kind == "encounter" and implicit.beats[1].implicit, "implicit encounter beat")
check(#implicit.warnings == 0, "implicit encounter has no warnings")

--no island, no beats = nothing
local nothing = EncounterScript.Parse("Just prose.")
check(#nothing.beats == 0, "no beats")

--no round heading = implicit round 1; four-tier roll; unknown clause warns
local edge = EncounterScript.Parse([[
# Montage

Some intro prose.

## Threat: Rockfall

Rocks.

### Dodge

|Dodge Test: Agility (Jump)
|You lose 3 stamina and drop your torch
|You lose 1 stamina
|The threat is vanquished
|The threat is vanquished, you gain two Healing Potion
]])
check(#edge.beats == 1, "edge: one beat")
local eb = edge.beats[1]
check(eb.intro == "Some intro prose.", "intro captured")
check(#eb.rounds == 1 and eb.rounds[1].implicit and eb.rounds[1].number == 1, "implicit round")
local rock = eb.rounds[1].entries[1]
check(rock.id == "r1-threat-rockfall", "rock id")
check(#rock.options[1].roll.tiers == 4 and not rock.options[1].roll.critAuto, "four tiers, the critical written")
check(rock.options[1].roll.effects[4][2].kind == "item" and rock.options[1].roll.effects[4][2].qty == 2, "critical tier item x2")
check(rock.options[1].roll.effects[1][1].unrecognized == true, "unknown clause flagged")
local sawUnrecognized, sawNoConsequence = false, false
for _, w in ipairs(edge.warnings) do
    if string.find(w, "unrecognized effect", 1, true) then sawUnrecognized = true end
    if string.find(w, "has no Consequence", 1, true) then sawNoConsequence = true end
end
check(sawUnrecognized and sawNoConsequence, "warnings for unknown clause and missing consequence")

--initiative clauses: tier lines and a Consequence: line
local init = EncounterScript.Parse([[
# Montage

## Threat: Scouts

Enemy scouts watch the road.

Consequence: You begin the encounter surprised.

### Ambush them

|Stealth Test: Agility (Sneak)
|You lose initiative.
|You win the initiative
|You surprise the enemy, +1 malice
]])
local scouts = init.beats[1].rounds[1].entries[1]
check(scouts.consequence.effects[1].kind == "initiative" and scouts.consequence.effects[1].outcome == "surprised", "consequence: surprised")
local ie = scouts.options[1].roll.effects
check(ie[1][1].kind == "initiative" and ie[1][1].outcome == "lose", "tier 1: lose initiative")
check(ie[2][1].kind == "initiative" and ie[2][1].outcome == "win", "tier 2: win initiative")
check(ie[3][1].kind == "initiative" and ie[3][1].outcome == "surprise" and ie[3][2].kind == "malice", "tier 3: surprise the enemy + malice")
check(#init.warnings == 0, "initiative clauses are recognized: " .. table.concat(init.warnings, "; "))
check(EncounterScript.ParseInitiativeClause("you start the next encounter surprised") == "surprised", "start the next encounter surprised")
check(EncounterScript.ParseInitiativeClause("the party begins the encounter surprised") == "surprised", "the party begins surprised")
check(EncounterScript.ParseInitiativeClause("you are surprised") == "surprised", "you are surprised")
check(EncounterScript.ParseInitiativeClause("you surprise the enemies") == "surprise", "surprise the enemies")
check(EncounterScript.ParseInitiativeClause("the enemy is surprised") == "surprise", "the enemy is surprised")
check(EncounterScript.ParseInitiativeClause("you lose the initiative") == "lose", "lose the initiative")
check(EncounterScript.ParseInitiativeClause("you lose 5 stamina") == nil, "stamina is not initiative")
check(string.find(EncounterScript.DescribeEffect(ie[3][1]), "surprise the enemy", 1, true) ~= nil, "describe initiative")

--unknown beat kind, stray headings
local stray = EncounterScript.Parse("# Narration\n\nhello\n\n## Opportunity: X\n\n### Y\n")
check(stray.beats[1].kind == "unknown", "unknown beat kind")
check(#stray.warnings >= 3, "warnings for unknown beat and stray headings: " .. #stray.warnings)

--multiple rounds: entries introduced in round 2 are not available in round 1
local rounds = EncounterScript.Parse([[
# Montage
## Round 1
## Opportunity: A
### a
|T: Might
|x
|y
|z
## Round 2
## Threat: B
Consequence: +1 malice
### b
|T: Might
|x
|y
|z
]])
local mb = rounds.beats[1]
check(EncounterScript.RoundCount(mb) == 2, "two rounds")
check(#EncounterScript.EntriesForRound(mb, 1) == 1 and #EncounterScript.EntriesForRound(mb, 2) == 2, "round-2 entry appears from round 2")
check(mb.rounds[2].entries[1].consequence.effects[1].kind == "malice", "consequence malice")

--boon clauses: heal, temporary stamina, surges, recovery value, hero tokens.
--Every one of these has to beat the generic "you gain <qty> <item>" rule.
local boons = EncounterScript.Parse([[
# Montage
## Opportunity: Camp
### Cook a hearty meal
|Cooking Test: Reason
|You fail at the test.
|You heal 6 stamina. Your Recovery Value is increased by 2.
|Each party member heals 6 stamina. Each party member's Recovery Value is increased by 2.
### Receive a blessing
|Blessing Test: Presence
|You gain 5 temporary stamina.
|At the start of the next combat, you gain 2 surges.
|At the start of the next combat you gain 3 surges. +1 hero token.
]])
check(#boons.warnings == 0, "boon clauses are recognized: " .. table.concat(boons.warnings, "; "))
local meal = boons.beats[1].rounds[1].entries[1].options[1].roll.effects
check(meal[2][1].kind == "heal" and meal[2][1].target == "self" and meal[2][1].qty == 6, "you heal 6 stamina")
check(meal[2][2].kind == "recovery" and meal[2][2].target == "self" and meal[2][2].qty == 2, "recovery value +2")
check(meal[3][1].kind == "heal" and meal[3][1].target == "party", "each party member heals")
check(meal[3][2].kind == "recovery" and meal[3][2].target == "party", "each party member's recovery value")
local blessing = boons.beats[1].rounds[1].entries[1].options[2].roll.effects
check(blessing[1][1].kind == "temphp" and blessing[1][1].qty == 5, "5 temporary stamina, not an item")
check(blessing[2][1].kind == "narrative" and not blessing[2][1].unrecognized, "'at the start of the next combat' is recognized")
check(blessing[2][2].kind == "surges" and blessing[2][2].qty == 2, "2 surges after the comma")
check(blessing[3][1].kind == "surges" and blessing[3][1].qty == 3, "3 surges with the lead-in attached")
check(blessing[3][2].kind == "herotoken" and blessing[3][2].qty == 1, "+1 hero token")
--"you lose a recovery": the recovery is gone, with no healing for it
local lost = EncounterScript.ParseEffects(
    "You lose a recovery. You lose two recoveries. Each party member loses a recovery. Each party member loses two recoveries")
check(lost[1].kind == "loserecovery" and lost[1].target == "self" and lost[1].qty == 1, "you lose a recovery")
check(lost[2].kind == "loserecovery" and lost[2].target == "self" and lost[2].qty == 2, "you lose two recoveries")
check(lost[3].kind == "loserecovery" and lost[3].target == "party" and lost[3].qty == 1, "each party member loses a recovery")
check(lost[4].kind == "loserecovery" and lost[4].target == "party" and lost[4].qty == 2, "each party member loses two recoveries")
check(EncounterScript.ParseEffects("You lose 3 recoveries")[1].qty == 3, "digits work for a recovery loss")
check(EncounterScript.DescribeEffect(lost[2]) == "the hero loses 2 recoveries", "recovery loss is described with the irregular plural")
check(EncounterScript.DescribeEffect(lost[3]) == "every hero loses 1 recovery", "party recovery loss description")
--losing stamina and losing recoveries stay apart
check(EncounterScript.ParseEffects("You lose 6 stamina")[1].kind == "stamina", "losing stamina is not a recovery loss")
--the Recovery Value boon is still its own effect
check(EncounterScript.ParseEffects("Your Recovery Value is increased by 2")[1].kind == "recovery", "recovery value boon is not a loss")

--the generic item rule still wins for anything that is not a boon
local item = EncounterScript.Parse("# Montage\n## Opportunity: X\n### y\n|T: Might\n|You gain one Healing Potion\n|You gain 2 Rations\n|You regain 3 stamina\n")
local ie2 = item.beats[1].rounds[1].entries[1].options[1].roll.effects
check(ie2[1][1].kind == "item" and ie2[1][1].name == "Healing Potion", "healing potion is still an item")
check(ie2[2][1].kind == "item" and ie2[2][1].qty == 2 and ie2[2][1].name == "Rations", "rations are still an item")
check(ie2[3][1].kind == "heal" and ie2[3][1].qty == 3, "regain stamina is a heal")
--"you cannot be surprised" must NOT fall into the "^you .*surprised$"
--initiative rule, which would make it mean its own opposite.
local immune = EncounterScript.ParseEffects("+2 hero tokens. You cannot be surprised.")
check(immune[1].kind == "herotoken" and immune[1].qty == 2, "+2 hero tokens (plural)")
check(immune[2].kind == "nosurprise", "you cannot be surprised is immunity, not 'begins surprised'")
check(EncounterScript.ParseEffects("The party cannot be surprised")[1].kind == "nosurprise", "the party cannot be surprised")
check(EncounterScript.ParseEffects("Each party member cannot be surprised")[1].kind == "nosurprise", "each party member cannot be surprised")
check(EncounterScript.ParseEffects("You can't be surprised")[1].kind == "nosurprise", "you can't be surprised")
check(EncounterScript.ParseEffects("You are immune to surprise")[1].kind == "nosurprise", "you are immune to surprise")
local stillSurprised = EncounterScript.ParseEffects("You are surprised")
check(stillSurprised[1].kind == "initiative" and stillSurprised[1].outcome == "surprised", "'you are surprised' still means surprised")
check(string.find(EncounterScript.DescribeEffect(immune[2]), "cannot be surprised", 1, true) ~= nil, "describe surprise immunity")
--a "surprised" outcome announced while the party is already warded
--has to say both halves: the monsters go first, but nobody is
--Surprised. Without the second half the line contradicted the
--immunity the party had just been told it had.
check(EncounterScript.DescribeInitiativeOutcome("surprised") == "The heroes will begin the encounter surprised", "surprised, unwarded")
local warded = EncounterScript.DescribeInitiativeOutcome("surprised", true)
check(string.find(warded, "lose initiative", 1, true) ~= nil, "surprised under immunity still loses initiative")
check(string.find(warded, "cannot be surprised", 1, true) ~= nil, "surprised under immunity says so")
check(EncounterScript.DescribeInitiativeOutcome("surprise", true) == "The heroes will surprise the enemy", "immunity does not touch surprising the enemy")
--"you know the stamina of goblins": monster intelligence reveal by keyword
local know = EncounterScript.ParseEffects("You know the Stamina of Goblins.")
check(know[1].kind == "knowstamina" and know[1].keyword == "goblin", "you know the stamina of goblins -> goblin")
check(EncounterScript.ParseEffects("The party knows the stamina of the goblins")[1].keyword == "goblin", "the party knows ... the goblins")
check(EncounterScript.ParseEffects("Each party member knows the Stamina of every Goblin")[1].keyword == "goblin", "each party member ... every goblin")
check(EncounterScript.ParseEffects("You learn the stamina of all undead")[1].keyword == "undead", "learn ... all undead (no plural strip on -d)")
check(EncounterScript.ParseEffects("You know the stamina of Boss")[1].keyword == "boss", "double-s keyword keeps its s (exact)")
check(EncounterScript.ParseEffects("You know the stamina of the goblin warband")[1].kind == "narrative", "multi-word keyword is narrative")
check(EncounterScript.DescribeEffect(know[1]) == "The party knows the Stamina of Goblins", "describe know stamina")
--"you vanquish the threat" is the active spelling of "the threat is vanquished"
check(EncounterScript.ParseEffects("You vanquish the threat.")[1].kind == "vanquish", "you vanquish the threat")
check(EncounterScript.ParseEffects("You fail to vanquish the threat.")[1].kind == "narrative", "failing to vanquish is narrative")
check(not EncounterScript.ParseEffects("You fail to vanquish the threat.")[1].unrecognized, "failing to vanquish is recognized")

--- narrative beats ----------------------------------------------------------

local NARRATIVE = [==[
# Narrative

[[scene]]

The party sets out at dawn.

## The Crossroads

The road forks at a weathered shrine.

Choose together: Which way do you go?

### Take the high road

The long way, but the safer one.

|+1 hero token

### Take the low road

|+2 malice
|You gain one Healing Potion

## The Shrine

[[scene:shrine]]

Each of you may leave an offering.

Choose individually:

### Offer a coin

|You gain 1 Healing Potion

### Walk on

## A Quiet Mile

Nothing happens for a while.

# Encounter

[[encounter]]
]==]

local nar = EncounterScript.Parse(NARRATIVE)
check(#nar.beats == 2, "narrative script has two beats")
check(nar.beats[1].kind == "narrative", "beat 1 is a narrative")
check(nar.beats[2].kind == "encounter", "beat 2 is the encounter")
check(nar.beats[1].sceneTag == "scene", "narrative beat scene tag")
check(nar.beats[1].intro == "The party sets out at dawn.", "narrative intro")
check(#nar.beats[1].sections == 3, "three sections")

local sec1 = nar.beats[1].sections[1]
check(sec1.name == "The Crossroads", "section 1 name")
check(sec1.id == "s1-the-crossroads", "section 1 id")
check(sec1.mode == "together" and sec1.modeExplicit, "section 1 is an agreed choice")
check(sec1.prompt == "Which way do you go?", "section 1 prompt")
check(sec1.text == "The road forks at a weathered shrine.", "section 1 text")
check(#sec1.options == 2, "section 1 has two options")
check(sec1.options[1].name == "Take the high road", "option 1 name")
check(sec1.options[1].text == "The long way, but the safer one.", "option 1 description")
check(#sec1.options[1].effects == 1 and sec1.options[1].effects[1].kind == "herotoken", "option 1 grants a hero token")
check(sec1.options[1].effects[1].qty == 1, "option 1 grants one hero token")
check(#sec1.options[2].effects == 2, "option 2 has two effect lines")
check(sec1.options[2].effects[1].kind == "malice" and sec1.options[2].effects[1].qty == 2, "option 2 adds malice")
check(sec1.options[2].effects[2].kind == "item" and sec1.options[2].effects[2].name == "Healing Potion", "option 2 grants a potion")

local sec2 = nar.beats[1].sections[2]
check(sec2.mode == "individual" and sec2.modeExplicit, "section 2 is an individual choice")
check(sec2.sceneTag == "scene:shrine", "section 2 has its own scene")
check(nar.beats[1].sceneTag == "scene", "a section scene does not overwrite the beat's")
check(sec2.prompt == "", "section 2 has no prompt text")
check(#sec2.options == 2 and #sec2.options[2].effects == 0, "a bare option has no effects")

local sec3 = nar.beats[1].sections[3]
check(sec3.implicitOption and #sec3.options == 1, "a section with no options gets an implicit one")
check(sec3.options[1].name == "Proceed" and sec3.options[1].implicit, "the implicit option is Proceed")
check(sec3.mode == "together", "sections default to choosing together")

--an options block with no marker warns but still parses as "together"
local unmarked = EncounterScript.Parse("# Narrative\n## X\ntext\n### a\n### b\n")
check(unmarked.beats[1].sections[1].mode == "together", "unmarked multi-option section defaults to together")
check(not unmarked.beats[1].sections[1].modeExplicit, "unmarked section is not explicit")
local warned = false
for _, w in ipairs(unmarked.warnings) do
    if string.find(w, "Choose together", 1, true) ~= nil then
        warned = true
    end
end
check(warned, "unmarked multi-option section warns")

--alternate spellings of the two markers
local spellings = {
    ["Choose as a group:"] = "together",
    ["The party must agree:"] = "together",
    ["Decide together:"] = "together",
    ["Choose individually:"] = "individual",
    ["Each hero chooses:"] = "individual",
    ["Choose separately:"] = "individual",
    ["Each of you decides:"] = "individual",
}
for marker, mode in pairs(spellings) do
    local parse = EncounterScript.Parse("# Narrative\n## X\n" .. marker .. "\n### a\n### b\n")
    check(parse.beats[1].sections[1].mode == mode, marker .. " -> " .. mode)
end

--a bare "Options:" sets the prompt without changing the mode
local bare = EncounterScript.Parse("# Narrative\n## X\nOptions: pick one\n### a\n|+1 hero token\n### b\n")
check(bare.beats[1].sections[1].prompt == "pick one", "Options: sets the prompt")
check(not bare.beats[1].sections[1].modeExplicit, "Options: does not set the mode")

--the initiative and boon clauses work in a narrative option too
local boon = EncounterScript.Parse("# Narrative\n## X\nChoose together:\n### a\n|Each party member gains 5 temporary stamina. You win initiative.\n")
local beffects = boon.beats[1].sections[1].options[1].effects
check(beffects[1].kind == "temphp" and beffects[1].target == "party", "narrative party temp stamina")
check(beffects[2].kind == "initiative" and beffects[2].outcome == "win", "narrative initiative clause")

--an orphaned "|" line in a narrative warns instead of being read as a roll
local orphan = EncounterScript.Parse("# Narrative\n## X\n|+1 hero token\n")
check(#orphan.beats[1].sections[1].options == 1, "orphan effect line leaves the implicit option")
local orphanWarned = false
for _, w in ipairs(orphan.warnings) do
    if string.find(w, "### option", 1, true) ~= nil then
        orphanWarned = true
    end
end
check(orphanWarned, "orphan effect line warns")

--narrative names are collected for validation
local items, monsters = EncounterScript.ReferencedNames(nar)
check(items["Healing Potion"], "narrative item names are referenced")
check(next(monsters) == nil, "no monsters in the narrative sample")

--describe dumps sections
local described = EncounterScript.Describe(nar)
check(string.find(described, "section: The Crossroads", 1, true) ~= nil, "describe lists sections")
check(string.find(described, "the party gains 1 hero token", 1, true) ~= nil, "describe lists narrative effects")

--"teaser => full text" tier lines: players see the teaser until the tier
--lands; only the full text is parsed for effects.
local teased = EncounterScript.Parse([[
# Montage

## Opportunity: Hunter's Camp

An abandoned camp.

### Track the Goblins

|Tracking Test: Intuition (Track, Nature, Alertness)
|You fail at the test.
|A little wisdom => You learn some of the hunter's wisdom; +1 hero token.
|A wealth of wisdom=>+1 hero token. You know the Stamina of Goblins => really.
|=> A critical with an empty teaser, +2 hero tokens
]])
local track = teased.beats[1].rounds[1].entries[1].options[1].roll
check(track.teasers[1] == nil and track.tiers[1] == "You fail at the test.", "tier 1: no teaser")
check(track.teasers[2] == "A little wisdom", "tier 2 teaser")
check(track.tiers[2] == "You learn some of the hunter's wisdom; +1 hero token.", "tier 2 full text")
check(track.effects[2][2].kind == "herotoken" and track.effects[2][2].qty == 1, "tier 2 effects parsed from the full text only")
check(track.teasers[3] == "A wealth of wisdom", "tier 3 teaser, no spaces around =>")
check(track.tiers[3] == "+1 hero token. You know the Stamina of Goblins => really.", "first => splits; later ones are text")
check(track.teasers[4] == nil and track.tiers[4] == "A critical with an empty teaser, +2 hero tokens", "empty teaser dropped")
check(track.effects[4][2].kind == "herotoken" and track.effects[4][2].qty == 2, "tier 4 effects")
local sawEmptyTeaser = false
for _, w in ipairs(teased.warnings) do
    if string.find(w, "empty teaser", 1, true) then sawEmptyTeaser = true end
end
check(sawEmptyTeaser, "empty teaser warned")
check(EncounterScript.TierDisplayText(track, 2, false) == "A little wisdom", "display: teaser before landing")
check(EncounterScript.TierDisplayText(track, 2, true) == track.tiers[2], "display: full text once landed")
check(EncounterScript.TierDisplayText(track, 1, false) == track.tiers[1], "display: no teaser = full text")
check(EncounterScript.TierDisplayText({ tiers = { "a", "b", "c" } }, 2, false) == "b", "display: roll with no teasers table")
local t0, f0 = EncounterScript.SplitTeaser("plain line")
check(t0 == nil and f0 == "plain line", "SplitTeaser: no =>")

--the option card hides the skill list; only the characteristic(s) show
check(EncounterScript.AttrWithoutSkills("Presence (Empathize, Lie, Flirt, Persuade)") == "Presence", "skills stripped")
check(EncounterScript.AttrWithoutSkills("Might or Agility (Endurance, Track)") == "Might or Agility", "two characteristics kept")
check(EncounterScript.AttrWithoutSkills("Reason") == "Reason", "no skills = unchanged")

--- highlighting the recognized rules in a tier line -------------------------

--the clause offsets point at the clause inside the untouched line
local spans = EncounterScript.ParseEffectSpans("You slip past them! You gain 2 surges, and nothing else")
check(#spans == 3, "three clauses")
check(spans[1].effect.kind == "narrative" and spans[1].effect.unrecognized, "flavour is unrecognized")
check(spans[2].effect.kind == "surges", "the mechanical clause parses")
local line = "You slip past them! You gain 2 surges, and nothing else"
check(string.sub(line, spans[2].from, spans[2].to) == "You gain 2 surges", "span offsets bracket the clause exactly")
check(string.sub(line, spans[3].from, spans[3].to) == "and nothing else", "the trailing clause needs no terminator")

--only the mechanical clauses are wrapped; punctuation and flavour are left alone
local marked = EncounterScript.MarkupRules(line, "<b>", "</b>")
check(marked == "You slip past them! <b>You gain 2 surges</b>, and nothing else", "markup wraps only the recognized clause")
check(EncounterScript.MarkupRules("You fail at the test.", "<b>", "</b>") == "You fail at the test.", "recognized flavour is not marked")
check(EncounterScript.MarkupRules("Nothing here matches", "<b>", "</b>") == "Nothing here matches", "unrecognized text is not marked")
check(EncounterScript.MarkupRules("You gain 2 surges", nil, nil) == "You gain 2 surges", "no tags = text unchanged")
check(EncounterScript.MarkupRules(nil, "<b>", "</b>") == "", "nil text is empty")
local two = EncounterScript.MarkupRules("You lose 6 Stamina. Each party member gains one Healing Potion.", "[", "]")
check(two == "[You lose 6 Stamina]. [Each party member gains one Healing Potion].", "every mechanical clause is marked")
check(EncounterScript.EffectIsMechanical(spans[2].effect) and not EncounterScript.EffectIsMechanical(spans[1].effect), "EffectIsMechanical")

--montage parsing is untouched by the narrative branch
check(EncounterScript.SectionCount(nar.beats[1]) == 3, "SectionCount")
check(EncounterScript.FindSection(nar.beats[1], "s2-the-shrine") == sec2, "FindSection")

--- riders: requirements that gate or modify a test ------------------------

local RIDERS = table.concat({
    "# Montage", "## Round 1", "## Opportunity: Cottage", "Options: x", "### Consult her on the arcane",
    "|Arcana Test: Reason (Magic, Alchemy)", "|You fail.", "|You gain one Healing Potion", "|Each party member gains one Healing Potion",
    "|Allow: You are skilled in Magic, Alchemy or Psionics, or you are an Elementalist",
    "|Edge: You speak Caelian", "|Double Bane: You are a Dwarf", "|Requires: frobnicate", "|Edge:",
    "### Plain", "|Plain Test: Might", "|a", "|b", "|c", "|d", "|Edge: you are a Polder",
    "# Encounter", "[[encounter]]" }, "\n")
local rp = EncounterScript.Parse(RIDERS)
local arcane = rp.beats[1].rounds[1].entries[1].options[1].roll
check(#arcane.tiers == 4 and arcane.critAuto and #arcane.riders == 4, "riders are not tiers: 3 tiers (+ automatic critical), 4 riders")
check(arcane.riders[1].effect == "allow" and arcane.riders[2].effect == "edge" and arcane.riders[3].effect == "doublebane" and arcane.riders[4].effect == "allow", "rider effects, Requires = Allow")
local alts = arcane.riders[1].requirement.alternatives
check(#alts == 4 and alts[1].kind == "skill" and alts[1].name == "magic" and alts[2].name == "alchemy" and alts[3].name == "psionics", "comma list inherits the skill kind")
check(alts[4].kind == "kindred" and alts[4].name == "elementalist", "', or you are an X' is a kindred clause")
check(arcane.riders[2].requirement.alternatives[1].kind == "language" and arcane.riders[2].requirement.alternatives[1].name == "caelian", "you speak X")
check(arcane.riders[4].requirement.unrecognized and arcane.riders[4].requirement.alternatives[1].kind == "unknown", "unknown clause flagged")
local sawUnknown, sawEmpty = false, false
for _, w in ipairs(rp.warnings) do
    if string.find(w, "frobnicate", 1, true) then sawUnknown = true end
    if string.find(w, "no requirement", 1, true) then sawEmpty = true end
end
check(sawUnknown and sawEmpty, "unknown and empty riders warn")
local plain = rp.beats[1].rounds[1].entries[1].options[2].roll
check(#plain.tiers == 4 and #plain.riders == 1, "a rider after a 4th tier still parses")

check(EncounterScript.NormalizeName("Elf, High") == "high elf", "compendium 'Elf, High' normalizes to 'high elf'")
check(EncounterScript.ParseRiderLine("You succeed: something") == nil, "a tier line with a colon is not a rider")

local mage = { skill = { magic = true }, language = { caelian = true }, kindred = { ["high elf"] = true } }
local v = EncounterScript.EvaluateRiders(arcane.riders, mage)
check(v.gated and not v.allowed, "the unknown Requires line is never met, so the roll is locked")
check(v.unlockedBy == "You are skilled in Magic" and v.boons == 1 and v.banes == 0 and #v.applied == 1, "edge applied with its reason")
local v2 = EncounterScript.EvaluateRiders({ arcane.riders[1], arcane.riders[2], arcane.riders[3] }, mage)
check(v2.allowed and v2.unlockedBy == "You are skilled in Magic" and #v2.unmet == 1, "allowed once the bad line is gone; the Dwarf bane is unmet")
local dwarf = EncounterScript.EvaluateRiders({ arcane.riders[1], arcane.riders[3] }, { skill = {}, language = {}, kindred = { dwarf = true } })
check(not dwarf.allowed and dwarf.banes == 2 and dwarf.boons == 0, "a Dwarf with no magic: locked, double bane")
local elementalist = EncounterScript.EvaluateRiders({ arcane.riders[1] }, { kindred = { elementalist = true } })
check(elementalist.allowed and elementalist.unlockedBy == "you are an Elementalist", "an Elementalist unlocks by class")
local free = EncounterScript.EvaluateRiders({}, {})
check(free.allowed and not free.gated and free.boons == 0, "no riders = allowed")
check(EncounterScript.RequirementMet(EncounterScript.ParseRequirement("you are an Elf"), { kindred = { ["high elf"] = true } }), "a fact ending in the wanted name counts")
check(not EncounterScript.RequirementMet(EncounterScript.ParseRequirement("you are skilled in Magic"), { skill = { magician = true } }), "no substring match")
check(EncounterScript.RiderLabel("doubleedge") == "Double Edge" and EncounterScript.RiderBoons("doublebane") == -2, "labels and boons")

--the sample script has no riders and parses exactly as before
check(#negotiate.roll.riders == 0, "a roll without riders has an empty riders list")

--- traps: encounter setup instructions + zone reveals ----------------------

local TRAPS = table.concat({
    "# Montage", "## Round 1", "## Opportunity: Watchtower", "Options: x", "### Scout ahead",
    "|Scouting Test: Intuition (Alertness)", "|You fail.", "|You spot some tracks.", "|Reveal Traps during the next combat.",
    "# Encounter", "Some notes for the author.",
    "Trap: Place 4 Snare Trap objects in Trap zones and delete other Trap zones.",
    "Pit: Place one Pit object in the Pit zones",
    "Rubble: Place two Rubble Pile objects in Rubble zones and remove the remaining Rubble zones.",
    "Bogus: Do something else entirely.",
    "[[encounter]]" }, "\n")
local tp = EncounterScript.Parse(TRAPS)
local enc = tp.beats[2]
check(enc.kind == "encounter" and #enc.setup == 4, "four setup instructions under # Encounter")
local trap = enc.setup[1]
check(trap.kind == "placeobjects" and trap.label == "Trap" and trap.qty == 4 and trap.object == "Snare Trap" and trap.zone == "trap" and trap.deleteOthers, "Trap: place 4 Snare Trap objects ... and delete other Trap zones")
check(enc.setup[2].kind == "placeobjects" and enc.setup[2].qty == 1 and enc.setup[2].object == "Pit" and enc.setup[2].zone == "pit" and not enc.setup[2].deleteOthers, "Place one Pit object in the Pit zones (no delete)")
check(enc.setup[3].kind == "placeobjects" and enc.setup[3].qty == 2 and enc.setup[3].object == "Rubble Pile" and enc.setup[3].zone == "rubble" and enc.setup[3].deleteOthers, "remove the remaining X zones = delete")
check(enc.setup[4].kind == "unknown" and enc.setup[4].label == "Bogus", "an unknown instruction is kept as unknown")
local sawBogus = false
for _, w in ipairs(tp.warnings) do
    if string.find(w, "Bogus", 1, true) then sawBogus = true end
end
check(sawBogus, "an unknown setup instruction warns")
check(EncounterScript.ParseSetupInstruction("Place 4 Snare Trap objects in Trap zones and delete other Pit zones") == nil, "delete clause naming a different zone is rejected")
check(EncounterScript.ParseSetupInstruction("Place lots of things") == nil, "no quantity = not an instruction")
local reveal = tp.beats[1].rounds[1].entries[1].options[1].roll.effects[3]
check(reveal[1].kind == "revealzones" and reveal[1].zone == "trap", "Reveal Traps during the next combat -> trap")
check(EncounterScript.ParseEffects("Reveal the trap zones")[1].zone == "trap", "reveal the trap zones")
check(EncounterScript.ParseEffects("Reveal traps")[1].zone == "trap", "reveal traps")
check(EncounterScript.ParseEffects("The traps are revealed during the next encounter")[1].zone == "trap", "the traps are revealed ...")
check(EncounterScript.ParseEffects("Reveal all Pits in the next combat")[1].zone == "pit", "reveal all pits in the next combat")
check(EncounterScript.ParseEffects("Reveal the secret passage")[1].kind == "narrative", "a multi-word reveal is narrative")
check(EncounterScript.DescribeEffect(reveal[1]) == "The Traps will be revealed during the next combat", "describe reveal")
check(EncounterScript.EffectIsMechanical(reveal[1]), "reveal is mechanical")
check(string.find(EncounterScript.Describe(tp), "setup Trap: place 4 x 'Snare Trap' in trap zones, delete the other trap zones", 1, true) ~= nil, "dump lists setup")
check(#EncounterScript.Parse("[[encounter]]").beats[1].setup == 0, "implicit encounter has an empty setup list")

--- party-size scaling and "(Required)" ------------------------------------

local SCALING = [==[
# Montage

The party crosses the moor.

## Round 1
3-5 Players: -1 Opportunity, -1 Threat
3 Players: -1 Threat

## Opportunity: Hunter's Camp (Required)

### Search it
|Search: Might
|You lose 1 stamina
|You gain a Rope
|You gain two Ropes

## Opportunity: Standing Stones

### Read them
|Read: Reason
|You fail the test
|You gain 1 hero token
|You gain 2 hero tokens

## Threat: Mire

Consequence: You lose 2 stamina

### Wade
|Wade: Might
|You lose 1 stamina
|You gain a Rope
|You gain two Ropes

## Threat: Fog

Consequence: You lose the initiative

### Wait
|Wait: Reason
|You fail the test
|You gain 1 hero token
|You gain 2 hero tokens

## Round 2
6+ Heroes: -1 Opportunity

## Opportunity: Ford

### Cross
|Cross: Agility
|You fail the test
|You gain 1 hero token
|You gain 2 hero tokens
]==]

local sp = EncounterScript.Parse(SCALING)
local sb = sp.beats[1]
check(#sb.rounds[1].scaling == 2, "two party-size directives on round 1")
check(sb.intro == "The party crosses the moor.", "a directive is not montage intro prose")
check(sb.rounds[1].entries[1].required and sb.rounds[1].entries[1].name == "Hunter's Camp", "(Required) sets the flag and leaves the name")
check(sb.rounds[1].entries[2].required == false, "an untagged entry is not required")

local rem = EncounterScript.ScalingRemovals(sb.rounds[1], 3)
check(rem.opportunity == 1 and rem.threat == 2, "matching directives stack for a party of 3")
check(EncounterScript.ScalingRemovals(sb.rounds[1], 5).threat == 1, "only the range directive covers a party of 5")
check(next(EncounterScript.ScalingRemovals(sb.rounds[1], 6)) == nil, "a party of 6 is outside 3-5")
check(EncounterScript.ScalingRemovals(sb.rounds[2], 99).opportunity == 1, "6+ is open-ended")

--a deterministic draw: always the first of the pool
local first = function(n) return 1 end
local removed = EncounterScript.ChooseRemovedEntries(sb, 3, first)
check(removed["r1-opportunity-hunter-s-camp"] == nil, "(Required) is never drawn")
check(removed["r1-opportunity-standing-stones"] == true, "the removable opportunity is drawn instead")
check(removed["r1-threat-mire"] and removed["r1-threat-fog"], "two threats asked for, two threats drawn")
check(removed["r2-opportunity-ford"] == nil, "a round-1 directive does not reach round 2")
check(EncounterScript.ChooseRemovedEntries(sb, 7, first)["r2-opportunity-ford"] == true, "a round-2 directive draws from round 2")
check(next(EncounterScript.ChooseRemovedEntries(sb, 2, first)) == nil, "a party outside every range loses nothing")

--Challenge Mode's extra threat: restore one the scaling removed, else double one.
do
local challengePick = EncounterScript.ChooseChallengeThreat(sb, removed, first)
check(challengePick ~= nil and challengePick.restore == "r1-threat-mire" and challengePick.double == nil,
    "Challenge Mode restores a threat the scaling removed")
challengePick = EncounterScript.ChooseChallengeThreat(sb, {}, first)
check(challengePick ~= nil and challengePick.double == "r1-threat-mire" and challengePick.restore == nil,
    "with no threat removed, Challenge Mode doubles one of round 1's")
local lastPick = function(n) return n end
check(EncounterScript.ChooseChallengeThreat(sb, {}, lastPick).double == "r1-threat-fog", "the doubled threat is drawn at random")
check(EncounterScript.ChooseChallengeThreat(sb, { ["r1-opportunity-standing-stones"] = true }, first).double == "r1-threat-mire",
    "a removed opportunity is not a threat to restore")
check(EncounterScript.ChooseChallengeThreat(EncounterScript.Parse("# Montage\n\n## Opportunity: Rest\n\n### Sit\n|Sit: Might\n|a\n|b\n|c\n").beats[1], {}, first) == nil,
    "a montage with no threat gets no extra one")
end

--Difficulty notches: each one up is a Challenge Mode pick, each one down removes a threat.
do
local first = function(n) return 1 end
local up = EncounterScript.ChooseNotchThreats(sb, removed, 3, first)
check(#up.restored == 2 and up.removed["r1-threat-mire"] == nil and up.removed["r1-threat-fog"] == nil,
    "notches up restore every threat the scaling removed first")
check(up.times["r1-threat-mire"] == 2 and up.times["r1-threat-fog"] == nil, "the notch left over doubles a threat")
check(removed["r1-threat-mire"] == true, "the scaling draw passed in is not changed")
local spread = EncounterScript.ChooseNotchThreats(sb, {}, 3, first)
check(spread.times["r1-threat-mire"] == 3 and spread.times["r1-threat-fog"] == 2,
    "doubles spread across the threats before any is tripled")
local down = EncounterScript.ChooseNotchThreats(sb, {}, -2, first)
check(#down.dropped == 1 and down.removed["r1-threat-mire"] == true and down.removed["r1-threat-fog"] == nil,
    "notches down never remove a round's last threat")
check(next(EncounterScript.ChooseNotchThreats(sb, removed, -1, first).dropped) == nil,
    "a round already down to one threat loses no more")
local none = EncounterScript.ChooseNotchThreats(sb, removed, 0, first)
check(#none.restored == 0 and #none.dropped == 0 and none.removed["r1-threat-mire"] == true, "no notches change nothing")
end
check(EncounterScript.HasScaling(sb) and EncounterScript.RoundHasScaling(sb, 2), "HasScaling / RoundHasScaling")
check(not EncounterScript.HasScaling(EncounterScript.Parse(SAMPLE).beats[1]), "a montage with no directives has no scaling")

check(EncounterScript.ParseScalingDirective("4+ Players: -1 Threat").max == nil, "N+ is open-ended")
check(EncounterScript.ParseScalingDirective("3 Players: -2 Opportunities").removals.opportunity == 2, "plural kind")
check(EncounterScript.ParseScalingDirective("3-5 players: -one opportunity").removals.opportunity == 1, "a spelled-out quantity")
check(EncounterScript.ParseScalingDirective("3-5 Players: +1 Opportunity") == nil, "a directive never ADDS")
check(EncounterScript.ParseScalingDirective("5-3 Players: -1 Threat") == nil, "a backwards range is rejected")
check(EncounterScript.ParseScalingDirective("Options: approach the fire") == nil, "an Options: paragraph is not a directive")
check(EncounterScript.IsScalingDirectiveLine("3-5 Players: nonsense") and EncounterScript.ParseScalingDirective("3-5 Players: nonsense") == nil, "a malformed directive is recognized and rejected")

local overdraw = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "3 Players: -2 Threats", "",
    "## Threat: Mire", "", "Consequence: You lose 2 stamina", "",
    "### Wade", "|Wade: Might", "|You lose 1 stamina", "|You gain a Rope", "|You gain two Ropes" }, "\n"))
local sawOverdraw = false
for _, w in ipairs(overdraw.warnings) do
    if string.find(w, "introduces only 1", 1, true) then sawOverdraw = true end
end
check(sawOverdraw, "asking for more than the round has warns")
check(EncounterScript.ChooseRemovedEntries(overdraw.beats[1], 3, first)["r1-threat-mire"] == true, "and drops everything it can")
check(string.find(EncounterScript.Describe(sp), "scaling: 3-5 players -> -1 opportunity, -1 threat", 1, true) ~= nil, "dump lists the directives")
check(string.find(EncounterScript.Describe(sp), "Hunter's Camp (required)", 1, true) ~= nil, "dump marks required entries")

--- locked entries and "Unlock <name>" -------------------------------------

local LOCKED = table.concat({
    "# Montage", "",
    "## Round 1", "",
    "## Opportunity: Capture the Goblin", "",
    "A goblin scout blunders into you.", "",
    "### Grab it", "",
    "|Grab Test: Might (Grapple)",
    "|You fail at the test",
    "|You gain a Rope. {Unlock Interrogate the Goblin}",
    "|You gain a Rope, {Unlock Interrogate the Goblin}, and it squeals!", "",
    "## Opportunity: Interrogate the Goblin (Locked)", "",
    "The goblin, trussed up, eyes you sullenly.", "",
    "### Question it", "",
    "|Interrogation Test: Presence (Interrogate)",
    "|You fail at the test",
    "|+1 malice",
    "|You gain two Healing Potions. {Unlock the Pact}", "",
    "## Round 2", "",
    "## Threat: The Pact (Required, Locked)", "",
    "Consequence: Each party member loses 3 stamina", "",
    "### Break it", "",
    "|Ritual Test: Reason (Magic)",
    "|You fail at the test",
    "|The threat is vanquished",
    "|The threat is vanquished",
}, string.char(10))

local lk = EncounterScript.Parse(LOCKED)
local lkb = lk.beats[1]
local capture = lkb.rounds[1].entries[1]
local interrogate = lkb.rounds[1].entries[2]
local pact = lkb.rounds[2].entries[1]
check(interrogate.name == "Interrogate the Goblin" and interrogate.locked == true, "(Locked) sets the flag and leaves the name")
check(capture.locked == false, "an untagged entry is not locked")
check(pact.name == "The Pact" and pact.locked == true and pact.required == true, "(Required, Locked) sets both and leaves the name")

local unlockEffects = capture.options[1].roll.effects[2]
check(#unlockEffects == 2, "'You gain a Rope. {Unlock ...}' is two clauses")
check(unlockEffects[1].kind == "item" and unlockEffects[1].hidden == nil, "the visible clause is not hidden")
check(unlockEffects[2].kind == "unlock" and unlockEffects[2].hidden == true, "the braced clause is an unlock, hidden")
check(unlockEffects[2].name == "Interrogate the Goblin", "the unlock keeps the name as written")
check(unlockEffects[2].key == EncounterScript.MatchKey(interrogate.name), "the unlock key matches the locked entry")
check(EncounterScript.TierDisplayText(capture.options[1].roll, 2, true) == "You gain a Rope.", "a hidden clause is not shown")
check(EncounterScript.TierDisplayText(capture.options[1].roll, 3, true) == "You gain a Rope, and it squeals!", "a hidden clause mid-line leaves no stranded comma")
check(string.find(EncounterScript.MarkupRules(capture.options[1].roll.tiers[2], "<b>", "</b>"), "{", 1, true) == nil, "markup never shows a brace")
for _, w in ipairs(lk.warnings) do
    check(string.find(w, "Locked", 1, true) == nil and string.find(w, "unlock", 1, true) == nil,
        "a well-formed locked montage raises no lock warnings (got: " .. w .. ")")
end

check(EncounterScript.MatchKey("  The   Old Mill.  ") == "old mill", "the entry key drops 'the', case, spacing and punctuation")
check(EncounterScript.ParseUnlockClause("Unlocks the Old Mill") == "the Old Mill", "'Unlocks <name>' is an unlock")
check(EncounterScript.ParseUnlockClause("you unlock The Old Mill") == "The Old Mill", "'you unlock <name>' is an unlock")
check(EncounterScript.ParseUnlockClause("the party unlocks The Old Mill") == "The Old Mill", "'the party unlocks <name>' is an unlock")
check(EncounterScript.ParseUnlockClause("You unlock") == nil, "'You unlock' with no name is not an unlock")
check(EncounterScript.ParseUnlockClause("You gain a Rope") == nil, "an ordinary clause is not an unlock")

check(EncounterScript.VisibleText("You gain a Rope") == "You gain a Rope", "an unbraced line is untouched")
check(EncounterScript.VisibleText("{Unlock the Old Mill}") == "", "a wholly hidden line shows nothing")
check(EncounterScript.VisibleText("{Unlock the Old Mill}. You gain a Rope") == "You gain a Rope", "a leading hidden clause leaves no stranded separator")
check(EncounterScript.VisibleText("You gain a Rope. {Unlock the Old Mill") == "You gain a Rope.", "an unterminated brace hides the rest of the line")
local unterminated = EncounterScript.ParseEffects("You gain a Rope. {Unlock the Old Mill")
check(#unterminated == 2 and unterminated[2].kind == "unlock" and unterminated[2].hidden == true, "and still applies what is inside it")

--the draw never touches a locked entry, so an "Unlock" outcome cannot
--point at a card that was quietly removed.
local lockScaled = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "3 Players: -1 Opportunity", "",
    "## Opportunity: Interrogate the Goblin (Locked)", "",
    "### Question it", "|Ask: Presence", "|You fail at the test", "|+1 malice", "|+2 malice", "",
    "## Opportunity: Mysterious Cottage", "",
    "### Knock", "|Knock: Presence", "|You fail at the test", "|+1 malice", "|+2 malice",
}, string.char(10)))
local lockDrawn = EncounterScript.ChooseRemovedEntries(lockScaled.beats[1], 3, first)
check(lockDrawn["r1-opportunity-interrogate-the-goblin"] == nil, "(Locked) is never drawn by a party-size directive")
check(lockDrawn["r1-opportunity-mysterious-cottage"] == true, "the unlocked entry is the one that goes")
check(string.find(EncounterScript.Describe(lk), "Interrogate the Goblin (locked)", 1, true) ~= nil, "dump marks locked entries")
check(string.find(EncounterScript.Describe(lk), "The Pact (required) (locked)", 1, true) ~= nil, "dump marks both tags")

local badUnlock = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "",
    "## Opportunity: Capture the Goblin", "",
    "### Grab it", "|Grab: Might", "|You fail at the test", "|+1 malice", "|{Unlock Nobody At All}",
}, string.char(10)))
local sawBadUnlock, sawOrphanLock = false, false
for _, w in ipairs(badUnlock.warnings) do
    if string.find(w, "names no '(Locked)'", 1, true) then sawBadUnlock = true end
end
check(sawBadUnlock, "an unlock that names nothing warns")
local orphanLock = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "",
    "## Opportunity: Interrogate the Goblin (Locked)", "",
    "### Question it", "|Ask: Presence", "|You fail at the test", "|+1 malice", "|+2 malice",
}, string.char(10)))
for _, w in ipairs(orphanLock.warnings) do
    if string.find(w, "is (Locked) but nothing unlocks it", 1, true) then sawOrphanLock = true end
end
check(sawOrphanLock, "a locked entry nothing unlocks warns")

--a "When ...: unlock X" line under the montage heading counts as unlocking X,
--and one naming no locked entry warns like any other unlock.
do
local whenUnlock = EncounterScript.Parse(table.concat({
    "# Narrative: The Gate", "", "## At the Gate", "",
    "Choose together: How do you get in?", "",
    "### Bribe the guard", "", "### Climb the wall", "",
    "# Montage: Inside", "",
    "When the party chose \"Bribe the guard\": unlock Ask the Guard",
    "When the party chose \"Climb the wall\": unlock Nobody At All", "",
    "## Round 1", "",
    "## Opportunity: Ask the Guard (Locked)", "",
    "### Question him", "|Ask: Presence", "|You fail at the test", "|+1 malice", "|+2 malice",
}, string.char(10)))
local whenOrphan, whenBadName = false, false
for _, w in ipairs(whenUnlock.warnings) do
    if string.find(w, "is (Locked) but nothing unlocks it", 1, true) then whenOrphan = true end
    if string.find(w, "Nobody At All", 1, true) and string.find(w, "names no '(Locked)'", 1, true) then whenBadName = true end
end
check(not whenOrphan, "a When-line unlock counts as unlocking the entry")
check(whenBadName, "a When-line unlock that names nothing warns")
end

--- standing edges and banes: "Edge on <option>" -----------------------------

local function ModOf(text)
    return EncounterScript.ParseEffects(text)[1]
end
check(ModOf("Edge on Capture Them").kind == "testmod", "'Edge on X' is a test modifier")
check(ModOf("Edge on Capture Them").effect == "edge", "and carries the rider effect")
check(ModOf("Edge on Capture Them").name == "Capture Them", "and the option name as written")
check(ModOf("Edge on Capture Them").key == EncounterScript.MatchKey("capture them"), "and its match key")
check(ModOf("Double Edge on Capture Them").effect == "doubleedge", "'Double Edge on X'")
check(ModOf("Bane on Capture Them").effect == "bane", "'Bane on X'")
check(ModOf("Double Bane on Capture Them").effect == "doublebane", "'Double Bane on X'")
check(ModOf("you gain an edge on Capture Them").effect == "edge", "'you gain an edge on X'")
check(ModOf("The party has a bane on Capture Them").effect == "bane", "'the party has a bane on X'")
check(ModOf("Each party member gains a double edge on Capture Them").effect == "doubleedge", "'each party member gains ...'")
check(ModOf("you gain an edge on Capture Them").name == "Capture Them", "a lead-in does not eat the name")
check(ModOf("You gain a Rope").kind == "item", "an ordinary grant is still an item")
check(ModOf("Edge on").kind == "narrative", "'Edge on' with no name is not a modifier")
check(ModOf("You have the edge").kind == "narrative", "flavour about an edge is not a modifier")
check(ModOf("The party has a bane on Investigate the Corpse: the body is charred").name == "Investigate the Corpse", "a reason after a colon is not part of the name")
check(ModOf("The party has a bane on Investigate the Corpse: the body is charred").reason == "the body is charred", "and is kept as the reason")
check(ModOf("The party has a bane on Investigate the Corpse: the body is charred").key == EncounterScript.MatchKey("investigate the corpse"), "and the key is the name's")
check(ModOf("Bane on Capture Them").reason == nil, "no colon, no reason")
check(ModOf("Bane on Capture Them:").reason == nil and ModOf("Bane on Capture Them:").name == "Capture Them", "an empty reason is none")
check(ModOf("{The party has a bane on Investigate the Corpse: the body is charred}").hidden == true, "a braced clause with a reason is hidden")
check(EncounterScript.ClauseText({ kind = "testmod", effect = "bane", name = "Investigate the Corpse", reason = "the body is charred" }) == "The party has a bane on Investigate the Corpse: the body is charred", "the composer writes the reason back")
check(EncounterScript.DescribeTestMod("edge", "Capture Them") == "The party has an edge on Capture Them", "the applied line reads naturally")
check(EncounterScript.DescribeTestMod("bane", "Capture Them") == "The party has a bane on Capture Them", "and picks the right article")
check(EncounterScript.DescribeTestMod("doubleedge", "Capture Them") == "The party has a double edge on Capture Them", "and for a double edge")

local MODDED = table.concat({
    "# Montage", "",
    "## Round 1", "",
    "## Opportunity: Goblin Scouts", "",
    "### Spot Them", "",
    "|Watch Test: Intuition (Alertness)",
    "|You fail at the test",
    "|+1 malice. {Edge on Capture Them}",
    "|{Double Edge on Capture Them}", "",
    "## Opportunity: Capture the Goblin", "",
    "### Capture Them", "",
    "|Hunting Test: Agility or Intuition (Track, Alertness)",
    "|You scare them off",
    "|You capture them with a consequence",
    "|You capture them",
}, string.char(10))

local mod = EncounterScript.Parse(MODDED)
local spot = mod.beats[1].rounds[1].entries[1].options[1]
check(spot.roll.effects[2][2].kind == "testmod" and spot.roll.effects[2][2].hidden == true, "a braced modifier is hidden like any clause")
check(EncounterScript.TierDisplayText(spot.roll, 2, true) == "+1 malice.", "and is not shown")
check(EncounterScript.TierDisplayText(spot.roll, 3, true) == "", "a wholly hidden tier shows nothing")
for _, w in ipairs(mod.warnings) do
    check(string.find(w, "### option", 1, true) == nil, "a modifier naming a real option raises no warning (got: " .. w .. ")")
end

local badMod = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "",
    "## Opportunity: Goblin Scouts", "",
    "### Spot Them", "|Watch: Intuition", "|You fail at the test", "|+1 malice", "|Edge on Nothing At All",
}, string.char(10)))
local sawBadMod = false
for _, w in ipairs(badMod.warnings) do
    if string.find(w, "names no '### option'", 1, true) then sawBadMod = true end
end
check(sawBadMod, "a modifier that names no option warns")

--- "a fair roll": taking back an unfavourable initiative --------------------

local function KindOf(text)
    return EncounterScript.ParseEffects(text)[1].kind
end
for _, text in ipairs({
    "The encounter begins with a fair roll",
    "The encounter begins with a fair roll for initiative",
    "Combat starts with a fair roll",
    "A fair roll for initiative",
    "Initiative is rolled normally",
    "You roll for initiative normally",
    "The party rolls for initiative",
    "You are no longer surprised",
    "The party is no longer surprised",
    "You begin the encounter on even footing",
    "You start the next encounter on even terms",
}) do
    check(KindOf(text) == "fairinitiative", "'" .. text .. "' is a fair roll")
end
--the clauses it must NOT swallow: they read as their own opposite under
--the "^you .*surprised$" rules it is matched in front of.
check(KindOf("You cannot be surprised") == "nosurprise", "surprise immunity is untouched")
check(KindOf("You are not surprised") == "nosurprise", "and its 'are not' spelling")
check(EncounterScript.ParseEffects("You begin the encounter surprised")[1].outcome == "surprised", "being surprised is untouched")
check(EncounterScript.ParseEffects("You surprise the enemy")[1].outcome == "surprise", "surprising the enemy is untouched")
check(EncounterScript.ParseEffects("You win initiative")[1].outcome == "win", "winning initiative is untouched")
check(EncounterScript.ParseEffects("You lose the initiative")[1].outcome == "lose", "losing initiative is untouched")
check(KindOf("A fair roll of the dice was all it took") == "narrative", "prose about a fair roll is not the clause")
check(EncounterScript.DescribeEffect(EncounterScript.ParseEffects("The encounter begins with a fair roll")[1])
    == "The encounter begins with a fair roll for initiative", "the dump describes it")

--- "(Temporary)" entries ---------------------------------------------------

local TEMPORARY = table.concat({
    "# Montage", "",
    "## Round 1", "",
    "## Threat: Goblin Scouts (Temporary)", "",
    "They will raise the alarm if you let them go.", "",
    "Consequence: Each party member loses 3 stamina", "",
    "### Run Them Down", "",
    "|Chase Test: Might (Endurance)",
    "|You fail at the test",
    "|The threat is vanquished",
    "|The threat is vanquished", "",
    "## Opportunity: A Moment's Rest (Required, Temporary)", "",
    "### Breathe", "",
    "|Rest Test: Might (Endurance)",
    "|You fail at the test",
    "|You heal 3 stamina",
    "|You heal 6 stamina", "",
    "## Threat: The Long Road", "",
    "Consequence: Each party member loses 1 stamina", "",
    "### Walk It", "",
    "|Travel Test: Might (Endurance)",
    "|You fail at the test",
    "|The threat is vanquished",
    "|The threat is vanquished",
}, string.char(10))

local tmp = EncounterScript.Parse(TEMPORARY)
local scouts = tmp.beats[1].rounds[1].entries[1]
local rest = tmp.beats[1].rounds[1].entries[2]
local road = tmp.beats[1].rounds[1].entries[3]
check(scouts.temporary == true and scouts.name == "Goblin Scouts", "(Temporary) sets the flag and leaves the name")
check(rest.temporary == true and rest.required == true and rest.name == "A Moment's Rest", "(Required, Temporary) sets both")
check(rest.locked == false, "and leaves the tag it was not given alone")
check(road.temporary == false, "an untagged entry is not temporary")
check(#tmp.warnings == 0, "a well-formed temporary montage parses clean")
check(string.find(EncounterScript.Describe(tmp), "Goblin Scouts (temporary)", 1, true) ~= nil, "dump marks temporary entries")
check(string.find(EncounterScript.Describe(tmp), "A Moment's Rest (required) (temporary)", 1, true) ~= nil, "dump marks both tags")

--every combination of the three tags, in any order, off one heading
local combos = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "",
    "## Threat: The Pact (Temporary, Locked, Required)", "",
    "Consequence: You lose 1 stamina", "",
    "### Break It", "|Ritual: Reason", "|You fail at the test", "|The threat is vanquished", "|The threat is vanquished",
}, string.char(10)))
local pact = combos.beats[1].rounds[1].entries[1]
check(pact.name == "The Pact", "three tags in one parenthesis all come off the name")
check(pact.temporary and pact.locked and pact.required, "and all three are set")

local notATag = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "",
    "## Opportunity: The Cottage (Abandoned)", "",
    "### Knock", "|Knock: Presence", "|You fail at the test", "|+1 malice", "|+2 malice",
}, string.char(10)))
check(notATag.beats[1].rounds[1].entries[1].name == "The Cottage (Abandoned)", "a parenthesis that is not a tag stays in the name")


--- feature unlocks: "Unlock: Intelligence" in a narrative beat --------------

local intel = EncounterScript.Parse(table.concat({
    "# Narrative", "",
    "Unlock: Intelligence", "",
    "## The Briefing", "",
    "You study the ground.", "",
    "### Press on", "",
    "|+1 Intelligence", "",
    "## The Scouting", "",
    "Unlock: intelligence", "",
    "### Look closer", "",
    "|You gain two intelligence",
}, string.char(10)))
local nbeat = intel.beats[1]
check(#intel.warnings == 0, "a narrative beat with an Unlock: line parses clean: " .. table.concat(intel.warnings, "; "))
check(#(nbeat.unlocks or {}) == 1, "an Unlock: line above the first section is the beat's")
check(nbeat.unlocks[1].feature == "intelligence", "and names the feature by key")
check(nbeat.unlocks[1].name == "Intelligence", "with the feature's own spelling, not the author's")
check(#(nbeat.sections[1].unlocks or {}) == 0, "a beat-level unlock is not also the first section's")
check(#(nbeat.sections[2].unlocks or {}) == 1, "an Unlock: line inside a section is that section's")
check(nbeat.sections[1].text == "You study the ground.", "the Unlock: line is not left in the prose")
check(EncounterScript.UnlockedFeatures(intel).intelligence == true, "UnlockedFeatures reports it")

local effect1 = nbeat.sections[1].options[1].effects[1]
check(effect1.kind == "intelligence" and effect1.qty == 1, "'+1 Intelligence' is an intelligence clause")
local effect2 = nbeat.sections[2].options[1].effects[1]
check(effect2.kind == "intelligence" and effect2.qty == 2, "'You gain two intelligence' is too")
check(EncounterScript.EffectIsMechanical(effect1), "and it is mechanical, so a display lights it up")
check(string.find(EncounterScript.DescribeEffect(effect2), "2 Intelligence", 1, true) ~= nil,
    "described in plain English: " .. EncounterScript.DescribeEffect(effect2))
check(string.find(EncounterScript.Describe(intel), "unlocks feature: Intelligence", 1, true) ~= nil,
    "the dump names the feature")

for _, spelling in ipairs({ "+3 intelligence", "3 Intelligence", "gain +3 intelligence",
                            "The party gains 3 Intelligence", "Each party member gains 3 intelligence" }) do
    local one = EncounterScript.ParseEffects(spelling)[1]
    check(one.kind == "intelligence" and one.qty == 3, "spelling '" .. spelling .. "' is an intelligence clause")
end

--an unknown feature name, and an Unlock: written where it cannot work
local badFeature = EncounterScript.Parse(table.concat({
    "# Narrative", "", "Unlock: Telepathy", "", "## A Section", "", "Text.",
}, string.char(10)))
check(#badFeature.warnings == 1 and string.find(badFeature.warnings[1], "Telepathy", 1, true) ~= nil,
    "an unknown feature name warns")
check(#(badFeature.beats[1].unlocks or {}) == 0, "and unlocks nothing")

local inOption = EncounterScript.Parse(table.concat({
    "# Narrative", "", "## A Section", "", "### An Option", "", "Unlock: Intelligence", "",
}, string.char(10)))
check(#inOption.warnings == 1 and string.find(inOption.warnings[1], "under the option", 1, true) ~= nil,
    "an Unlock: under an option warns")
check(EncounterScript.UnlockedFeatures(inOption).intelligence == nil, "and does not unlock the feature")

local inMontage = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "", "## Opportunity: The Cottage", "", "Unlock: Intelligence", "",
    "### Knock", "|Knock: Presence", "|You fail at the test", "|+1 malice", "|+2 malice",
}, string.char(10)))
check(#inMontage.warnings == 1 and string.find(inMontage.warnings[1], "narrative beat", 1, true) ~= nil,
    "an Unlock: in a montage entry warns")

--Intelligence earned in a script that never unlocks the feature
local orphan = EncounterScript.Parse(table.concat({
    "# Montage", "", "## Round 1", "", "## Opportunity: The Cottage", "",
    "### Knock", "|Knock: Presence", "|You fail at the test", "|+1 Intelligence", "|+2 Intelligence",
}, string.char(10)))
check(#orphan.warnings == 1 and string.find(orphan.warnings[1], "nothing unlocks Intelligence", 1, true) ~= nil,
    "an intelligence clause with no unlock warns: " .. table.concat(orphan.warnings, "; "))

--- scenes -------------------------------------------------------------------------

local SCENE = table.concat({
    "# Montage",
    "",
    "## Round 1",
    "",
    "## Opportunity: Mysterious Cottage",
    "",
    "A mysterious cottage lays off the path. Dare you approach?",
    "",
    "---",
    "",
    "PC approaches the cottage...",
    "",
    "PC: I see a Witch within! What is she brewing?",
    "",
    "Witch (Hag) enters",
    "",
    "Witch: (in Hyrallic) Oh now ancient spirits, bless this brew I make.",
    "",
    "if PC speaks Hyrallic then",
    "    PC: She brews potion of healing, perhaps she is friendly?",
    "else",
    "    PC: I wonder of what she speaks? Is she wicked?",
    "end",
    "",
    "If you listen closely, you hear bubbling.",
    "",
    "Beware: the path is steep.",
    "",
    "### Negotiate with her for some aid",
    "",
    "PC: Good morrow! Might you offer us some aid?",
    "",
    "|Negotiation Test: Presence (Empathize, Lie, Flirt, Persuade)",
    "|You fail at the test => The witch is unimpressed.",
    "|You gain a small boon => You gain one Healing Potion",
    "|You gain a large boon => Each party member gains one Healing Potion",
    "",
    "if tier1 then",
    "    Witch: Begone, lest I turn you into a toad!",
    "elseif tier2 then",
    "    Witch: Very well take this and begone.",
    "else",
    "    Witch: Here take some potions for you and also your friends.",
    "    Witch exits",
    "end",
    "",
    "### Steal some potions",
    "",
    "|Thievery Test: Agility (Sneak)",
    "|You lose 6 Stamina.",
    "|You lose 6 Stamina. Each party member gains one Healing Potion.",
    "|Each party member gains one Healing Potion",
    "",
    "if PC chose Steal some potions and not tier1 then",
    "    PC: Got them!",
    "end",
}, string.char(10))

local sceneParse = EncounterScript.Parse(SCENE)
local sceneWarnings = {}
for _, w in ipairs(sceneParse.warnings) do
    --flavour text in a tier is the tier grammar's business, not the scene's
    if string.find(w, "unrecognized effect", 1, true) == nil then
        sceneWarnings[#sceneWarnings + 1] = w
    end
end
check(#sceneWarnings == 0, "the scene sample parses clean: " .. table.concat(sceneWarnings, "; "))
local cottage = EncounterScript.MontageEntries(sceneParse.beats[1])[1]
check(cottage.scripted == true, "--- marks the entry scripted")
check(cottage.description == "A mysterious cottage lays off the path. Dare you approach?", "the card text stops at ---")
check(cottage.actors["witch"] ~= nil and cottage.actors["witch"].monster == "Hag", "the witch is an actor played by the Hag")
check(#cottage.scene == 7, "the intro has 7 top-level steps, got " .. #cottage.scene)
check(cottage.scene[1].kind == "narrate" and cottage.scene[1].text == "PC approaches the cottage...", "narration")
check(cottage.scene[2].kind == "say" and cottage.scene[2].speaker == "PC", "PC speech")
check(cottage.scene[3].kind == "enter" and cottage.scene[3].name == "Witch", "an entrance")
check(cottage.scene[4].kind == "say" and cottage.scene[4].lang == "Hyrallic"
    and cottage.scene[4].text == "Oh now ancient spirits, bless this brew I make.", "a language tag is lifted off the line")
check(cottage.scene[5].kind == "if" and cottage.scene[5].elseSteps ~= nil, "an if/else block")
check(cottage.scene[6].kind == "narrate", "narration that starts with 'If' is not a branch")
check(cottage.scene[7].kind == "narrate", "'Beware:' is not a speaker")
local negotiate = cottage.options[1]
check(negotiate.text == "" and #negotiate.preScene == 1 and negotiate.preScene[1].kind == "say", "the option's line above the roll is its pre-roll scene")
check(negotiate.roll ~= nil and #negotiate.roll.tiers == 4, "the roll still parses under a pre-roll scene")
check(#negotiate.postScene == 1 and #negotiate.postScene[1].branches == 2, "the if/elseif/else after the roll is the outcome scene")

--flattening for one hero
local function Env(facts, tier, chose)
    return {
        tier = tier,
        actors = cottage.actors,
        test = function(atom)
            if atom.op == "speaks" then return facts.speaks == string.lower(atom.name) end
            if atom.op == "chose" then return chose ~= nil and string.lower(atom.name) == string.lower(chose) end
            return false
        end,
    }
end
local cast = {}
local intro = EncounterScript.FlattenScene(cottage.scene, Env({ speaks = "hyrallic" }), cast)
check(#intro == 6, "six lines play in the intro, got " .. #intro)
check(#intro[2].cast == 0 and #intro[3].cast == 1 and intro[3].cast[1].name == "Witch", "the witch is on stage from her first line")
check(string.find(intro[4].text, "potion of healing", 1, true) ~= nil, "the Hyrallic speaker gets the friendly branch")
check(#cast == 1, "the witch is still on stage when the intro ends")
local intro2 = EncounterScript.FlattenScene(cottage.scene, Env({}), {})
check(string.find(intro2[4].text, "Is she wicked", 1, true) ~= nil, "a hero without Hyrallic gets the else branch")
local out1 = EncounterScript.FlattenScene(negotiate.postScene, Env({}, 1), { { name = "Witch", monster = "Hag" } })
check(#out1 == 1 and string.find(out1[1].text, "toad", 1, true) ~= nil, "tier 1 outcome line")
local castAfter = { { name = "Witch", monster = "Hag" } }
local out3 = EncounterScript.FlattenScene(negotiate.postScene, Env({}, 4), castAfter)
check(#out3 == 1 and string.find(out3[1].text, "potions", 1, true) ~= nil and #castAfter == 0, "a critical takes the else branch, and the witch exits")
local steal = cottage.options[2]
check(#EncounterScript.FlattenScene(steal.postScene, Env({}, 2, "Steal some potions"), {}) == 1, "PC chose X and not tier1")
check(#EncounterScript.FlattenScene(steal.postScene, Env({}, 1, "Steal some potions"), {}) == 0, "not tier1 fails on tier 1")

--speech before an entrance brings the speaker on
local early = EncounterScript.Parse(table.concat({
    "# Montage", "## Opportunity: Shrine", "---", "Voice: Who goes there?", "Voice (Hag) enters",
    "### Pray", "|Prayer: Presence", "|a", "|b", "|c",
}, string.char(10)))
local shrine = EncounterScript.MontageEntries(early.beats[1])[1]
local earlyLines = EncounterScript.FlattenScene(shrine.scene, { actors = shrine.actors, test = function() return false end }, {})
check(#earlyLines == 1 and earlyLines[1].kind == "say" and #earlyLines[1].cast == 1 and earlyLines[1].cast[1].monster == "Hag",
    "a speaker is brought on stage by their first line")

--emotes: a stage direction or a tag on a speaker, landing on the next line
local emoteParse = EncounterScript.Parse(table.concat({
    "# Montage", "## Opportunity: Hut", "---",
    "Witch (Hag) enters", "Witch is alarmed", "PC is alert", "Witch: Who goes there?",
    "Witch (scared): Please, spare me!", "The forest is alert.", "Witch is sleepy",
    "### Knock", "|Knock: Presence", "|a", "|b", "|c",
}, string.char(10)))
local hut = EncounterScript.MontageEntries(emoteParse.beats[1])[1]
check(hut.scene[2].kind == "emote" and hut.scene[2].name == "Witch" and hut.scene[2].emote == "alarmed", "'Witch is alarmed' is an emote")
check(hut.scene[3].kind == "emote" and hut.scene[3].name == "PC" and hut.scene[3].emote == "alert", "'PC is alert' is an emote")
check(hut.scene[5].kind == "say" and hut.scene[5].speaker == "Witch" and hut.scene[5].emote == "scared"
    and hut.scene[5].text == "Please, spare me!", "'Witch (scared): ...' is speech with an emote")
check(hut.scene[6].kind == "narrate", "'The forest is alert.' names no character: narration")
check(hut.scene[7].kind == "narrate", "an unknown emote word is narration")
do
    local angryParse = EncounterScript.Parse(table.concat({
        "# Montage", "## Opportunity: Shore", "---",
        "Revenant (Zombie) enters", "Revenant is angry", "Revenant: Rarrgh!",
        "### Run", "|Run: Agility", "|a", "|b", "|c",
    }, string.char(10)))
    local shore = EncounterScript.MontageEntries(angryParse.beats[1])[1]
    check(shore.scene[2].kind == "emote" and shore.scene[2].name == "Revenant" and shore.scene[2].emote == "angry", "'Revenant is angry' is an emote")
end
local emoteLines = EncounterScript.FlattenScene(hut.scene, { actors = hut.actors, test = function() return false end }, {})
check(#emoteLines == 4, "emote directions are not lines of their own, got " .. #emoteLines)
check(emoteLines[1].emotes ~= nil and #emoteLines[1].emotes == 2 and emoteLines[1].emotes[1].emote == "alarmed"
    and emoteLines[1].emotes[2].name == "PC", "both emotes land on the next line")
check(emoteLines[2].emotes ~= nil and emoteLines[2].emotes[1].name == "Witch" and emoteLines[2].emotes[1].emote == "scared",
    "a speaker's own emote lands on their line")
check(emoteLines[3].emotes == nil, "a line with no emote carries none")

--off-stage voices: speech from someone who never enters, with no portrait
local voiceParse = EncounterScript.Parse(table.concat({
    "# Montage", "## Opportunity: Gate", "---",
    "??? (offstage): Who goes there?", "Guard (off-stage): (in Caelian) Halt!", "Stranger: Hello.",
    "### Knock", "|Knock: Presence", "|a", "|b", "|c",
}, string.char(10)))
local gate = EncounterScript.MontageEntries(voiceParse.beats[1])[1]
check(gate.scene[1].kind == "say" and gate.scene[1].speaker == "???" and gate.scene[1].offstage == true
    and gate.scene[1].text == "Who goes there?", "'??? (offstage): ...' is an off-stage voice")
check(gate.scene[2].kind == "say" and gate.scene[2].speaker == "Guard" and gate.scene[2].offstage == true
    and gate.scene[2].lang == "Caelian" and gate.scene[2].text == "Halt!", "'(off-stage)' with a language")
check(gate.scene[3].kind == "narrate", "an unmarked speaker who never entered is still narration")
check(gate.actors["guard"] == nil, "an off-stage voice is not a character")
local voiceLines = EncounterScript.FlattenScene(gate.scene, { actors = gate.actors, test = function() return false end }, {})
check(#voiceLines == 3 and #voiceLines[1].cast == 0 and #voiceLines[2].cast == 0 and voiceLines[1].speaker == "???",
    "an off-stage voice never comes on stage")
check(EncounterScript.SceneBranchLine("if PC speaks Caelian then") == "if", "SceneBranchLine: if")
check(select(2, EncounterScript.SceneBranchLine("Else if tier2")) == "tier2", "SceneBranchLine: else if, condition text")
check(EncounterScript.SceneBranchLine("If you listen closely, you hear it.") == nil, "SceneBranchLine: narration starting with If")
check(EncounterScript.SceneBranchLine("End if") == "end" and EncounterScript.SceneBranchLine("otherwise") == "else", "SceneBranchLine: end / else")

--delves: a "# Delve:" section of obstacles, a chest table and scenes,
--entered by an option's "Delve: <Name>" line
local DELVE = table.concat({
    "# Montage", "## Round 1",
    "## Opportunity: Forbidden Tomb", "A tomb.", "---", "PC reads the door.",
    "### Enter the tomb", "PC: In we go.", "Delve: Forbidden Tomb",
    "# Delve: Forbidden Tomb", "Chest: every 1-2 obstacles",
    "## Obstacle: The Restless Dead", "Bones stir.", "---", "Skeleton (Soulwight) enters", "Skeleton: Leave!",
    "### Fight them", "|Combat Test: Might or Agility", "|You lose two recoveries. The undead are destroyed.", "|You lose a recovery.", "|The undead are destroyed.",
    "## Obstacle: A Pit", "A pit.",
    "### Jump it", "|Jump Test: Agility", "|You lose a recovery.", "|You lose a recovery.", "|Nothing.",
    "## Chest", "PC pries open a chest.",
    "|Treasure: 1d6", "|1-2: You gain one Healing Potion", "|3: You gain one Black Ash Dart", "|4-6: You gain one Buzz Balm",
    "## Continue", "PC: Deeper, or back?",
    "## Forced Out", "PC staggers out.",
}, string.char(10))
local delveParse = EncounterScript.Parse(DELVE)
local delveWarns = {}
for _, w in ipairs(delveParse.warnings) do
    if string.find(w, "unrecognized effect", 1, true) == nil then delveWarns[#delveWarns + 1] = w end
end
check(#delveWarns == 0, "the delve sample parses clean: " .. table.concat(delveWarns, "; "))
check(#delveParse.beats == 1, "a delve is not a beat")
local tomb = EncounterScript.FindDelve(delveParse, "forbidden tomb")
check(tomb ~= nil and tomb.name == "Forbidden Tomb", "FindDelve by name, any case")
assert(tomb ~= nil) --narrows the type; check above already failed if nil
check(tomb.chestEvery[1] == 1 and tomb.chestEvery[2] == 2, "Chest: every 1-2 obstacles")
check(#tomb.obstacles == 2 and tomb.obstacles[1].id == "d-forbidden-tomb-the-restless-dead", "obstacles with ids")
check(tomb.obstacles[1].scripted and #tomb.obstacles[1].scene == 2 and tomb.obstacles[1].actors["skeleton"] ~= nil, "an obstacle's scene and cast")
check(#tomb.obstacles[1].options == 1 and #tomb.obstacles[1].options[1].roll.tiers == 4, "an obstacle's test")
check(tomb.obstacles[2].scripted == nil and tomb.obstacles[2].description == "A pit.", "an unscripted obstacle keeps its card text")
local chestSec = tomb.sections.chest
check(chestSec ~= nil and chestSec.scene ~= nil and #chestSec.scene == 1, "the chest scene")
check(chestSec.table ~= nil and chestSec.table.dice == "1d6" and #chestSec.table.rows == 3, "the chest table")
check(EncounterScript.ChestRow(chestSec.table, 2).text == "You gain one Healing Potion", "row 1-2")
check(EncounterScript.ChestRow(chestSec.table, 5).effects[1].kind == "item", "row 4-6 grants an item")
check(tomb.sections.continue ~= nil and tomb.sections.forced ~= nil and tomb.sections.leave == nil, "named sections")
local tombEntry = EncounterScript.MontageEntries(delveParse.beats[1])[1]
check(tombEntry.options[1].delve == "Forbidden Tomb" and tombEntry.options[1].roll == nil, "the option enters the delve")
check(#tombEntry.options[1].preScene == 1, "'Delve:' is not a scene line")
local noDelve = EncounterScript.Parse(table.concat({
    "# Montage", "## Opportunity: Hole", "### Go in", "Delve: Nowhere",
}, string.char(10)))
check(string.find(table.concat(noDelve.warnings, "; "), "there is no '# Delve: Nowhere'", 1, true) ~= nil, "a missing delve warns")
check(tomb.ordered == nil, "a delve is random unless it says otherwise")

--an in-order delve: a story chain with no chest, ending in its "## End"
local chain = EncounterScript.Parse(table.concat({
    "# Montage", "## Round 1",
    "## Opportunity: A Worried Mother", "A mother.",
    "### Help her", "Delve: The Lost Boy",
    "# Delve: The Lost Boy", "Order: in sequence",
    "## Obstacle: The Trail", "### Track", "|Tracking Test: Intuition", "|You lose a recovery.", "|Nothing.", "|Nothing.",
    "## Obstacle: The Cave", "### Climb", "|Rescue Test: Might", "|You lose a recovery. +3 hero tokens.", "|+3 hero tokens.", "|+3 hero tokens.",
    "## Turn Back", "PC turns back.",
    "## End", "The mother weeps.",
}, string.char(10)))
local chainWarns = {}
for _, w in ipairs(chain.warnings) do
    if string.find(w, "unrecognized effect", 1, true) == nil then chainWarns[#chainWarns + 1] = w end
end
check(#chainWarns == 0, "an in-order delve without a chest parses clean: " .. table.concat(chainWarns, "; "))
local boy = EncounterScript.FindDelve(chain, "The Lost Boy")
check(boy ~= nil and boy.ordered == true, "'Order: in sequence' marks the delve in-order")
assert(boy ~= nil)
check(boy.obstacles[1].name == "The Trail" and boy.obstacles[2].name == "The Cave", "in-order obstacles keep their written order")
check(boy.sections.finish ~= nil and boy.sections.leave ~= nil, "'## End' is the finish scene")
check(string.find(boy.intro, "Order", 1, true) == nil, "the order line is not delve prose")
for _, spelling in ipairs({ "Order: in order", "Obstacles: in order", "order: In Sequence." }) do
    local p = EncounterScript.Parse("# Delve: X" .. string.char(10) .. spelling)
    local d = EncounterScript.FindDelve(p, "X")
    check(d ~= nil and d.ordered == true, "in-order spelling: " .. spelling)
end
local randomEnd = EncounterScript.Parse(table.concat({
    "# Delve: Y", "## Obstacle: A", "### Go", "|T: Might", "|a", "|b", "|c", "## End", "Done.",
}, string.char(10)))
check(string.find(table.concat(randomEnd.warnings, "; "), "plays only in an in-order delve", 1, true) ~= nil, "'## End' in a random delve warns")

--authoring mistakes warn
local bad = EncounterScript.Parse(table.concat({
    "# Montage", "## Opportunity: Shrine", "---",
    "if tier2 then", "It glows.", "end", "else", "if PC speaks Caelian then", "Hello.",
    "### Pray", "PC chose Dance", "|Prayer: Presence", "|a", "|b", "|c",
    "if PC chose Dance then", "x", "end",
}, string.char(10)))
local warnText = table.concat(bad.warnings, "; ")
check(string.find(warnText, "only known in the lines below", 1, true) ~= nil, "a tier test before the roll warns")
check(string.find(warnText, "'else' has no 'if'", 1, true) ~= nil, "a stray else warns")
check(string.find(warnText, "never closed", 1, true) ~= nil, "an unclosed if warns")
check(string.find(warnText, "names no '### option'", 1, true) ~= nil, "PC chose <unknown option> warns")

--conditions
local tree, problems = EncounterScript.ParseCondition("not (PC is Polder or PC has Magic) and crit then")
check(#problems == 0 and tree.op == "and" and tree.a.op == "not" and tree.a.a.op == "or" and tree.b.op == "tier" and tree.b.tier == 4,
    "not / parentheses / or / and / crit")

--garbling
local g1 = EncounterScript.Garble("Oh now, ancient spirits!", "Hyrallic")
check(g1 ~= "Oh now, ancient spirits!" and #g1 == #"Oh now, ancient spirits!" and string.sub(g1, 3, 3) == " "
    and string.sub(g1, -1) == "!", "garbled text keeps its shape: " .. g1)
check(EncounterScript.Garble("Oh now, ancient spirits!", "Hyrallic") == g1, "garbling is deterministic")
check(EncounterScript.SubstitutePC("PC sees PC's reflection in PCB", "Shadow") == "Shadow sees Shadow's reflection in PCB", "PC substitution")

--an unscripted entry is unchanged: option prose is still its description
local plain = EncounterScript.MontageEntries(EncounterScript.Parse(SAMPLE).beats[1])[1]
check(plain.scripted == nil and plain.scene == nil, "an entry without --- has no scene")

--sub-documents: a line that is only a link splices that document in
do
    local NL = string.char(10)
    local docs = {
        cottage = { id = "cottage", name = "Mysterious Cottage", text = table.concat({
            "## Opportunity: Mysterious Cottage", "", "A cottage.", "",
            "### Knock", "|Test: Presence", "|a", "|b", "|c", "",
            "[:Cottage Extras]",
        }, NL) },
        extras = { id = "extras", name = "Cottage Extras", text = table.concat({
            "### Peek", "|Peek Test: Agility", "|a", "|b", "|c", "|oops: nothing",
        }, NL) },
        loop = { id = "loop", name = "Loop", text = "[Loop](document:Loop)" },
    }
    local byName = { ["mysterious cottage"] = docs.cottage, ["cottage extras"] = docs.extras, ["loop"] = docs.loop }
    local function resolve(target)
        local key = string.lower(target):gsub("^document:", "")
        if byName[key] ~= nil then
            return byName[key]
        end
        if key == "goblin" then
            return nil, nil --a monster: a link, not a document
        end
        return nil, "names no journal document"
    end

    check(EncounterScript.IncludeTarget("[:Cottage]") == "Cottage", "embed form")
    check(EncounterScript.IncludeTarget("  [Go there](document:Cottage)  ") == "document:Cottage", "full link form")
    check(EncounterScript.IncludeTarget("[Cottage]") == "Cottage", "shorthand form")
    check(EncounterScript.IncludeTarget("[[scene]]") == nil, "a rich tag is not a link")
    check(EncounterScript.IncludeTarget("[x]") == nil and EncounterScript.IncludeTarget("[ ]") == nil, "checkboxes are not links")
    check(EncounterScript.IncludeTarget("![map](img.png)") == nil, "an image is not a link")
    check(EncounterScript.IncludeTarget("See [Cottage] for more.") == nil, "a link inside a sentence is only a link")

    local root = { id = "root", name = "Encounter", text = table.concat({
        "# Montage", "", "[[scene]]", "", "## Round 1", "",
        "[The cottage](document:Mysterious Cottage)",
        "[Goblin]",
        "[Nowhere]",
        "[:Loop]",
        "", "# Encounter", "", "[[encounter]]",
    }, NL) }
    local expansion = EncounterScript.ExpandIncludes(root, resolve)
    local parse = EncounterScript.ParseExpanded(expansion, "root")
    local entries = EncounterScript.MontageEntries(parse.beats[1])
    check(#parse.beats == 2 and #entries == 1 and entries[1].name == "Mysterious Cottage", "the linked entry is spliced into the round")
    check(#entries[1].options == 2 and entries[1].options[2].name == "Peek", "a nested embed splices too")
    check(parse.included.cottage ~= nil and parse.included.extras ~= nil and parse.included.loop ~= nil, "included lists every spliced document")
    check(string.find(expansion.text, "[Goblin]", 1, true) ~= nil, "a link to a non-document stays as text")
    local warnText = table.concat(parse.warnings, "; ")
    check(string.find(warnText, "line 9: 'Nowhere' names no journal document", 1, true) ~= nil, "an unresolved link warns with its line: " .. warnText)
    check(string.find(warnText, "'Loop' line 1: 'Loop' includes itself", 1, true) ~= nil, "a cycle warns and stops")
    check(string.find(warnText, "'Cottage Extras' line 6:", 1, true) ~= nil, "a parser warning names the sub-document and its own line")
    local peek = entries[1].options[2]
    check(EncounterScript.LineLabel(parse, peek.line) == "'Cottage Extras' line 1", "LineLabel maps an expanded line home")
    check(EncounterScript.LineLabel(parse, parse.beats[1].sceneLine) == "line 3" and parse.beats[1].sceneTag == "scene", "sceneLine records the tag's line")

    --the journal's repeated-tag keys
    local tagged = table.concat({ "[[scene]]", "x", "[[scene]] and [[scene]]", "[[scene]]" }, NL)
    check(EncounterScript.AnnotationKey(tagged, "scene", 1) == "scene", "first tag")
    check(EncounterScript.AnnotationKey(tagged, "scene", 3) == "scene-1", "second tag")
    check(EncounterScript.AnnotationKey(tagged, "scene", 4) == "scene-3", "a line after a line with two tags")
end

--outcome icons: computed from the effects, never authored
do
    local NL = string.char(10)
    local function Kinds(list)
        local out = {}
        for _, o in ipairs(list) do
            out[#out + 1] = o.kind .. cond(o.fromConsequence, "*", "")
        end
        return table.concat(out, ",")
    end
    local op = EncounterScript.Parse(table.concat({
        "# Montage",
        "## Threat: Beasts",
        "Consequence: Each party member loses 5 stamina.",
        "### Hunt",
        "|Hunt: Might",
        "|You lose 4 stamina.",
        "|+1 Malice. The threat is vanquished.",
        "|The threat is vanquished. +1 Hero Token",
        "### Sneak",
        "|Sneak: Agility",
        "|A shadow => You lose a recovery.",
        "|You gain 5 temporary stamina. {+2 Intelligence}",
        "|You gain one Healing Potion. +1 Intelligence",
        "## Opportunity: Quiet Glade",
        "### Rest",
        "|Rest: Presence",
        "|Nothing happens.",
        "|You heal 5 stamina.",
        "|You heal 10 stamina.",
    }, NL))
    local entries = EncounterScript.MontageEntries(op.beats[1])
    local beasts, glade = entries[1], entries[2]
    check(Kinds(EncounterScript.OptionOutcomes(beasts.options[1], op)) == "herotoken,malice,harm", "an option's outcomes, in order: " .. Kinds(EncounterScript.OptionOutcomes(beasts.options[1], op)))
    check(Kinds(EncounterScript.OptionOutcomes(beasts.options[2], op)) == "intelligence,treasure,temphp,harm",
        "a teased tier counts, a hidden clause does not: " .. Kinds(EncounterScript.OptionOutcomes(beasts.options[2], op)))
    local all = EncounterScript.EntryOutcomes(beasts, op)
    check(Kinds(all) == "intelligence,herotoken,treasure,temphp,malice,harm*", "an entry merges its options and its consequence: " .. Kinds(all))
    check(all[6].fromOptions and all[6].fromConsequence, "harm comes from both")
    check(Kinds(EncounterScript.EntryOutcomes(glade, op)) == "other", "healing is an 'other' reward")

    local delveOut = EncounterScript.OptionOutcomes(tombEntry.options[1], delveParse)
    check(Kinds(delveOut) == "treasure,harm,other", "a delve option takes its obstacles and chest: " .. Kinds(delveOut))
    check(#EncounterScript.OptionOutcomes(tombEntry.options[1], nil) == 0, "no parse, no delve")

    --"other": anything the six icons do not cover, an unreadable clause
    --included. A threat counts only its consequence's.
    local otherParse = EncounterScript.Parse(table.concat({
        "# Montage",
        "## Opportunity: Shrine",
        "### Pray",
        "|Prayer: Presence",
        "|You fail the test.",
        "|You heal 5 stamina.",
        "|The spirits smile on you.",
        "### Leave an offering",
        "|Offering: Presence",
        "|Nothing happens.",
        "|{Unlock Shrine Vault}",
        "|+1 Hero Token",
        "## Opportunity: Shrine Vault (Locked)",
        "### Open",
        "|Open: Might",
        "|a",
        "|b",
        "|c",
        "## Threat: Scouts",
        "Consequence: The goblins are ready for you.",
        "### Outrun",
        "|Outrun: Agility",
        "|You heal 3 stamina.",
        "|The threat is vanquished.",
        "|The threat is vanquished.",
        "## Threat: Wolves",
        "Consequence: Each party member loses 3 stamina.",
        "### Fight",
        "|Fight: Might",
        "|The wolves howl.",
        "|The threat is vanquished.",
        "|The threat is vanquished.",
    }, NL))
    local oe = EncounterScript.MontageEntries(otherParse.beats[1])
    local shrine2, scouts, wolves = oe[1], oe[3], oe[4]
    check(Kinds(EncounterScript.OptionOutcomes(shrine2.options[1], otherParse, shrine2)) == "other",
        "healing and an unreadable clause are 'other'; 'you fail' is not")
    check(Kinds(EncounterScript.OptionOutcomes(shrine2.options[2], otherParse, shrine2)) == "herotoken",
        "a hidden unlock and 'nothing happens' are not 'other'")
    check(Kinds(EncounterScript.EntryOutcomes(shrine2, otherParse)) == "herotoken,other", "an opportunity's 'other'")
    local scoutsOut = EncounterScript.EntryOutcomes(scouts, otherParse)
    check(Kinds(scoutsOut) == "other*" and not scoutsOut[1].fromOptions, "a threat's 'other' is its consequence's only: " .. Kinds(scoutsOut))
    check(#EncounterScript.OptionOutcomes(scouts.options[1], otherParse, scouts) == 0, "a threat's option shows no 'other'")
    check(Kinds(EncounterScript.EntryOutcomes(wolves, otherParse)) == "harm*", "a fully readable consequence adds no 'other'")
end

--story sections: "# Town Gate", "# Conclusion", "# Defeat" are not beats.
do
    local NL = "\n"
    local storyParse = EncounterScript.Parse(table.concat({
        "# Town Gate",
        "",
        "Merchants have been complaining about the forest.",
        "",
        "A band of Heroes is sought!",
        "",
        "# Narrative",
        "",
        "## Ajax's Patrols",
        "",
        "### Press on",
        "",
        "# Encounter",
        "",
        "[[encounter]]",
        "",
        "# Conclusion",
        "",
        "[[scene]]",
        "",
        "With the Goblins defeated, you return to Blackbottom.",
        "",
        "# defeat",
        "",
        "The Goblins have triumphed today.",
    }, NL))
    check(#storyParse.warnings == 0, "story sections parse with no warnings: " .. table.concat(storyParse.warnings, " | "))
    check(#storyParse.beats == 2, "story sections are not beats: " .. #storyParse.beats)
    check(storyParse.beats[1].kind == "narrative" and storyParse.beats[2].kind == "encounter", "the beats around them are intact")
    local gate = storyParse.story.towngate
    check(gate ~= nil and gate.kind == "story" and gate.title == "Town Gate", "town gate section")
    check(gate.text == "Merchants have been complaining about the forest.\n\nA band of Heroes is sought!", "town gate text keeps its paragraphs: " .. tostring(gate.text))
    local conclusion = storyParse.story.conclusion
    check(conclusion ~= nil and conclusion.text == "With the Goblins defeated, you return to Blackbottom.", "conclusion text")
    check(conclusion.sceneTag == "scene" and conclusion.sceneLine ~= nil, "a story section takes a [[scene]] backdrop")
    check(storyParse.story.defeat ~= nil and storyParse.story.defeat.text == "The Goblins have triumphed today.", "defeat heading is case-insensitive")
    check(storyParse.beats[2].sceneTag == nil, "the conclusion's scene does not leak into the encounter beat")

    local dup = EncounterScript.Parse("# Conclusion\n\nOne.\n\n# Conclusion\n\nTwo.")
    check(#dup.warnings == 1 and dup.story.conclusion.text == "One.", "a second story section of a kind warns, the first wins")

    local noStory = EncounterScript.Parse("# Encounter\n\n[[encounter]]")
    check(next(noStory.story) == nil, "a script without story sections has an empty story table")

    local implicit = EncounterScript.Parse("# Town Gate\n\nThe gate.\n\n[[encounter]]")
    check(#implicit.beats == 1 and implicit.beats[1].implicit, "story sections alone still allow the implicit encounter beat")
    check(implicit.story.towngate.text == "The gate.", "the island line is not story text")
end


--- the Dwarvish Bandits additions: dice tables in entries, new boons and
--- curses, start zones, object reveals, bystanders, round scenes, riders.
do
    local function one(text)
        local effects = EncounterScript.ParseEffects(text)
        return effects[1]
    end

    local e = one("Roll twice on Tinkerer's Wares")
    check(e.kind == "rolltable" and e.qty == 2 and e.name == "Tinkerer's Wares" and e.key == "tinkerer's wares", "roll twice on a table")
    e = one("you roll on the Herb Pouch table")
    check(e.kind == "rolltable" and e.qty == 1 and e.name == "Herb Pouch", "roll on the X table: " .. tostring(e.name))
    e = one("roll 3 times on Loot")
    check(e.kind == "rolltable" and e.qty == 3, "roll N times")

    e = one("Your rolled damage is increased by 1 for the rest of the encounter")
    check(e.kind == "damageboon" and e.qty == 1 and e.target == "self", "rolled damage boon (self)")
    e = one("+1 to rolled damage")
    check(e.kind == "damageboon" and e.qty == 1, "+1 to rolled damage")
    e = one("Each party member's rolled damage is increased by 2")
    check(e.kind == "damageboon" and e.qty == 2 and e.target == "party", "rolled damage boon (party)")

    e = one("Your maximum Stamina is reduced by 5 this encounter")
    check(e.kind == "maxstamina" and e.qty == 5 and e.target == "self", "max stamina curse")
    e = one("each party member's stamina maximum is reduced by 3")
    check(e.kind == "maxstamina" and e.qty == 3 and e.target == "party", "party max stamina curse")

    e = one("You gain poison immunity 2 until the next respite")
    check(e.kind == "immunityboon" and e.qty == 2 and e.damageType == "poison" and e.target == "self", "poison immunity boon")
    e = one("Each party member gains 1 fire immunity")
    check(e.kind == "immunityboon" and e.qty == 1 and e.damageType == "fire" and e.target == "party", "party fire immunity boon")
    e = one("You gain 2 Healing Potions")
    check(e.kind == "item", "an item is not an immunity")
    e = one("Each party member loses 1d3 recoveries")
    check(e.kind == "loserecovery" and e.dice == "1d3" and e.qty == 3 and e.target == "party", "dice recovery loss")
    check(EncounterScript.DescribeEffect(e) == "every hero loses 1d3 recoveries (rolled for each hero)", "dice recovery loss description")

    e = one("You lose a consumable item")
    check(e.kind == "loseconsumable" and e.qty == 1 and e.target == "self", "lose a consumable")
    e = one("Each party member loses a consumable")
    check(e.kind == "loseconsumable" and e.target == "party", "party loses a consumable")

    e = one("The Start2 zone becomes a starting area")
    check(e.kind == "startzone" and e.zone == "start2", "start zone unlock")
    e = one("You may also start in the Start2 zone")
    check(e.kind == "startzone" and e.zone == "start2", "may also start in")

    e = one("Reveal the Treasure Chest object")
    check(e.kind == "revealobject" and e.object == "Treasure Chest", "reveal an object keeps its spelling")
    e = one("reveal the traps")
    check(e.kind == "revealzones" and e.zone == "trap", "a zone reveal is not an object reveal")

    local ins = EncounterScript.ParseSetupInstruction("Civilian tokens stay out of initiative.")
    check(ins ~= nil and ins.kind == "bystanders" and ins.names[1] == "Civilian", "bystander setup line")
    ins = EncounterScript.ParseSetupInstruction("Civilian 1 and Civilian 2 are bystanders")
    check(ins ~= nil and #ins.names == 2 and ins.names[2] == "Civilian 2", "named bystanders")

    local effect, req, round = EncounterScript.ParseRiderLine("|Edge (Round 1): you can climb or fly")
    check(effect == "edge" and round == 1 and req == "you can climb or fly", "round-limited rider line")
    local r = EncounterScript.ParseRequirement(req)
    check(#r.alternatives == 2 and r.alternatives[1].kind == "capability" and r.alternatives[2].kind == "capability"
        and r.alternatives[2].name == "fly", "climb or fly")
    r = EncounterScript.ParseRequirement("your Wealth is 2 or higher")
    check(#r.alternatives == 1 and r.alternatives[1].kind == "stat" and r.alternatives[1].name == "wealth" and r.alternatives[1].min == 2, "wealth threshold")
    check(EncounterScript.RequirementMet(r, { wealth = 3 }) and not EncounterScript.RequirementMet(r, { wealth = 1 }), "wealth compares")
    local riders = { { effect = "edge", round = 1, requirement = EncounterScript.ParseRequirement("you can fly") } }
    check(EncounterScript.EvaluateRiders(riders, { movement = { fly = true }, round = 1 }).boons == 1, "round rider applies in its round")
    check(EncounterScript.EvaluateRiders(riders, { movement = { fly = true }, round = 2 }).boons == 0, "round rider is off in another round")

    local script = EncounterScript.Parse(table.concat({
        "# Montage",
        "",
        "## Round 1",
        "",
        "[[scene:day]]",
        "",
        "## Opportunity: Dwarf Tinkerer",
        "",
        "A tinkerer sells wares.",
        "",
        "### Haggle",
        "",
        "|Haggle Test: Presence (Persuade)",
        "|You fail",
        "|Roll once on Tinkerer's Wares",
        "|Roll twice on Tinkerer's Wares",
        "|Edge: your Wealth is 2 or higher",
        "|Tinkerer's Wares: 1d6",
        "|1-3: You gain 1 Healing Potion",
        "|4-6: +1 hero token",
        "",
        "## Round 2",
        "",
        "[[scene:night]]",
        "",
        "## Threat: Toll Collectors",
        "",
        "Consequence: Each party member loses a consumable",
        "",
        "### Pay",
        "",
        "|Pay Test: Presence (Lie)",
        "|You lose a consumable",
        "|The threat is vanquished",
        "|The threat is vanquished",
        "",
        "# Encounter",
        "",
        "Hostages: Civilian tokens stay out of initiative",
        "",
        "[[encounter]]",
    }, "\n"))
    check(#script.warnings == 0, "dwarvish sample parses clean: " .. table.concat(script.warnings, " | "))
    local montage = script.beats[1]
    check(montage.rounds[1].sceneTag == "scene:day" and montage.rounds[2].sceneTag == "scene:night", "per-round scenes")
    check(montage.sceneTag == "scene:day", "the beat keeps its first scene")
    local tinkerer = montage.rounds[1].entries[1]
    local wares = tinkerer.tables["tinkerer's wares"]
    check(wares ~= nil and wares.dice == "1d6" and #wares.rows == 2, "an entry's own dice table")
    check(not wares.mystery, "a table without (Mystery) shows its rows")
    check(#tinkerer.options[1].roll.tiers == 4 and #tinkerer.options[1].roll.riders == 1, "the table header ends the roll block")
    check(script.beats[2].setup[1].kind == "bystanders", "bystander instruction on the encounter beat")

    local bad = EncounterScript.Parse("# Montage\n\n## Opportunity: X\n\n### Y\n\n|Test: Might (Lift)\n|a\n|Roll on Nothing\n|c\n")
    local warned = false
    for _, w in ipairs(bad.warnings) do
        if string.find(w, "names no dice table", 1, true) then
            warned = true
        end
    end
    check(warned, "rolling on a missing table warns")
end

do
    local mystery = EncounterScript.Parse(table.concat({
        "# Montage", "", "## Opportunity: The Riddle Statues", "", "### Search the statues", "",
        "|Search Test: Reason (Search)",
        "|You fail",
        "|Roll on Statue Hoard",
        "|Roll twice on Statue Hoard",
        "|Statue Hoard: 1d3 (Mystery)",
        "|1: You gain 1 Healing Potion",
        "|2-3: +1 hero token",
        "",
        "|Hard Labour: 1d6",
        "|1-6: You lose 2 stamina",
        "",
    }, "\n"))
    check(#mystery.warnings == 0, "a mystery table parses clean: " .. table.concat(mystery.warnings, " | "))
    local statues = mystery.beats[1].rounds[1].entries[1]
    local hoard = statues.tables["statue hoard"]
    check(hoard ~= nil and hoard.mystery == true and hoard.dice == "1d3" and hoard.name == "Statue Hoard" and #hoard.rows == 2, "a mystery table")
    --3 written tiers plus the automatic critical.
    check(#statues.options[1].roll.tiers == 4 and statues.options[1].roll.critAuto, "a mystery table header ends the roll block")
    local labour = statues.tables["hard labour"]
    check(labour ~= nil and not labour.mystery, "a plain table beside it stays plain")

    local anyCaseDice, anyCaseMystery = EncounterScript.TableHeaderDice("1D6 (mystery)")
    check(anyCaseDice == "1d6" and anyCaseMystery == true, "the tag is not case sensitive")
    local plainDice, plainMystery = EncounterScript.TableHeaderDice(" 2d6 ")
    check(plainDice == "2d6" and plainMystery == false, "plain dice")
    check(EncounterScript.TableHeaderDice("1d6 (Secret)") == nil, "an unknown tag is not a table")
    check(EncounterScript.TableHeaderDice("Might (Lift)") == nil, "a test's characteristic is not a table")
    check(EncounterScript.TableHeaderDice(nil) == nil, "no value")
end

--- knacks: secret options, free options, knack versions, the vocabulary ------
--(a function, not a do block: the main chunk is near Lua's 200-local limit)
;(function()
    local KNACKS = table.concat({
        "# Montage",
        "## Round 1",
        "## Threat: Treacherous Ravine",
        "A ravine.",
        "Consequence: Each party member loses 5 stamina.",
        "---",
        "PC: No way around it.",
        "### Climb Down and Across",
        "PC: We go down.",
        "|Climbing Test: Might or Agility (Climb, Endurance)",
        "|You lose a recovery.",
        "|You lose a recovery. The threat is vanquished.",
        "|The threat is vanquished.",
        "|Edge: you can climb",
        "if tier1 then",
        "    PC is scared",
        "end",
        "#### If you can fly",
        "PC spreads their wings.",
        "|You fly a line across. The threat is vanquished.",
        "PC: Easy.",
        "#### Instead, if you are a Dwarf:",
        "|Bridging Test: Reason (Mechanics)",
        "|You lose a recovery. The threat is vanquished.",
        "|The threat is vanquished.",
        "|The threat is vanquished. +1 hero token",
        "### Teleport across",
        "|Allow: you can teleport",
        "|You blink across with a rope. The threat is vanquished.",
        "PC: See you on the other side.",
        "### Note it down",
        "|Note: the ravine is deep",
        "|Allow: you have the Lucky Dog perk",
        "#### Knack: you can frobnicate",
        "|The threat is vanquished.",
        "# Encounter",
        "[[encounter]]",
    }, "\n")
    local kp = EncounterScript.Parse(KNACKS)
    local ravine = kp.beats[1].rounds[1].entries[1]
    local climb, teleport, note = ravine.options[1], ravine.options[2], ravine.options[3]
    check(climb.roll ~= nil and #climb.roll.riders == 1 and #climb.knacks == 2, "a rolled option with two knacks")
    local fly, dwarf = climb.knacks[1], climb.knacks[2]
    check(fly.requirementText == "you can fly" and fly.requirement.alternatives[1].kind == "capability", "#### If you can fly is a capability knack")
    check(fly.roll == nil and fly.free ~= nil and fly.free.effects[#fly.free.effects].kind == "vanquish", "a free knack applies its clauses")
    check(fly.preScene ~= nil and #fly.preScene == 1 and fly.postScene ~= nil and #fly.postScene == 1, "a knack's lines split around its rules")
    check(dwarf.requirementText == "you are a Dwarf" and dwarf.roll ~= nil and #dwarf.roll.tiers == 4, "'Instead, if ...:' knack with its own table")
    check(climb.postScene ~= nil and #climb.postScene == 1, "the option's own outcome lines end at the knack heading")
    check(not EncounterScript.OptionIsSecret(climb), "an option with only edge riders is not secret")
    check(teleport.roll == nil and teleport.free ~= nil and #teleport.riders == 1 and teleport.riders[1].effect == "allow", "a free option with an Allow line")
    check(EncounterScript.OptionIsSecret(teleport), "an Allow rider makes the option secret")
    check(note.free ~= nil and string.find(note.free.text, "Note: the ravine is deep", 1, true) ~= nil, "'|Note: x' with no characteristic is a rule, not a roll")
    check(EncounterScript.OptionTakeable(teleport) and EncounterScript.OptionTakeable(note), "free options are takeable")
    local unknownWarned, noRollWarned = false, false
    for _, w in ipairs(kp.warnings) do
        if string.find(w, "frobnicate", 1, true) and string.find(w, "not a known capability", 1, true) then
            unknownWarned = true
        end
        if string.find(w, "has no power roll", 1, true) then
            noRollWarned = true
        end
    end
    check(unknownWarned, "an unknown capability warns with the vocabulary")
    check(not noRollWarned, "free options are not 'no power roll'")

    --versions
    local v = EncounterScript.OptionVersion(climb, 1)
    check(v ~= climb and v.roll == nil and v.free == fly.free and v.knack == fly and v.name == climb.name, "OptionVersion swaps in the knack")
    check(#v.preScene == #(climb.preScene or {}) + 1, "the option's lines play before the knack's")
    check(v.postScene == fly.postScene, "a knack's own outcome lines")
    local v2 = EncounterScript.OptionVersion(climb, 2)
    check(v2.roll == dwarf.roll and v2.postScene == climb.postScene, "a rolled knack with no outcome lines reuses the option's")
    check(EncounterScript.OptionVersion(climb, nil) == climb and EncounterScript.OptionVersion(climb, 9) == climb, "no knack = the option")
    check(#EncounterScript.VersionRiders(climb, climb) == 1 and #EncounterScript.VersionRiders(climb, v2) == 0, "a knack's roll does not inherit the base roll's edges")
    check(#EncounterScript.VersionRiders(teleport, teleport) == 1, "a free option's Allow line is in its riders")
    --icons: the secret option's outcomes stay off the shared entry card
    local entryOutcomes = EncounterScript.EntryOutcomes({ kind = "opportunity", options = { teleport } }, kp)
    check(#entryOutcomes == 0, "secret options do not show on the entry card")

    --vocabulary
    local function Req(text)
        return EncounterScript.ParseRequirement(text)
    end
    local function Met(text, facts)
        return (EncounterScript.RequirementMet(Req(text), facts))
    end
    local function Kind(text)
        return Req(text).alternatives[1].kind, Req(text).alternatives[1].name
    end
    check(Kind("you can speak with animals") == "capability", "speak with animals is a capability")
    check(select(2, Kind("you can talk to the dead")) == "talk to the dead", "talk to the dead")
    check(select(2, Kind("you are able to read minds")) == "use telepathy", "a phrase alias resolves to its key")
    check(Kind("you can use Black Ash Teleport") == "ability", "you can use <not a capability> is an ability")
    check(Kind("you have the Lucky Dog perk") == "perk", "perk")
    check(Kind("you have the Frostheart complication") == "complication", "complication")
    check(Kind("you were a Farmer") == "career", "career")
    check(select(2, Kind("you were raised in a Wilderness culture")) == "wilderness", "culture aspect")
    check(Kind("you worship Grole the One-Handed") == "deity", "deity")
    check(select(2, Kind("you serve the Life domain")) == "life", "domain")
    check(Kind("your kit is Mountain") == "kit", "kit")
    check(Kind("you carry a Healing Potion") == "item", "item")
    check(Kind("you hold the Knight title") == "title", "title")
    check(Kind("you have Black Ash Teleport") == "has", "you have <anything>")
    check(Kind("you have the Magic skill") == "skill", "you have the X skill is still a skill")
    check(Kind("you are skilled in Magic") == "skill", "skilled")
    check(select(2, Kind("you are immune to fire")) == "fire" and Kind("you have fire immunity") == "immunity", "immunity")
    check(Kind("you have fire weakness") == "weakness", "weakness")
    check(select(2, Kind("you cannot be surprised")) == "surprised", "condition immunity")
    local s = Req("your Renown is 2 or higher").alternatives[1]
    check(s.kind == "stat" and s.name == "renown" and s.min == 2, "renown threshold")
    s = Req("your Might is 1 or lower").alternatives[1]
    check(s.kind == "stat" and s.name == "might" and s.max == 1 and s.min == nil, "or lower")
    s = Req("you are small").alternatives[1]
    check(s.kind == "stat" and s.name == "size" and s.max == 2, "small = 1S or smaller")
    s = Req("your size is 1L or larger").alternatives[1]
    check(s.kind == "stat" and s.name == "size" and s.min == 4, "size 1L or larger")
    s = Req("you have 3 or more victories").alternatives[1]
    check(s.kind == "stat" and s.name == "victories" and s.min == 3, "victories")
    s = Req("you are level 2 or higher").alternatives[1]
    check(s.kind == "stat" and s.name == "level" and s.min == 2, "level")
    local list = Req("you have the Ritualist perk, Lucky Dog or Brawny")
    check(#list.alternatives == 3 and list.alternatives[3].kind == "perk" and list.alternatives[3].text == "you have the Brawny perk", "bare names inherit the perk kind")
    check(not Req("you can climb or fly").unrecognized, "climb or fly is understood")

    --facts: capabilities come from every source that grants them
    local shadow = { kindred = { shadow = true, ["college of black ash"] = true, polder = true }, abilityTag = { teleport = "Black Ash Teleport" },
        ability = { ["black ash teleport"] = true }, perk = { ["lucky dog"] = true }, career = { criminal = true },
        stat = { size = 2, wealth = 1 }, trait = { shadowmeld = true } }
    check(Met("you can teleport", shadow), "a teleport ability is 'you can teleport'")
    local okTeleport, whyTeleport = EncounterScript.RequirementMet(Req("you can teleport"), shadow)
    check(okTeleport and whyTeleport == "you can teleport (Black Ash Teleport)", "the source is named: " .. tostring(whyTeleport))
    check(Met("you can go unnoticed", shadow), "Shadowmeld and the Shadow class: go unnoticed")
    check(Met("you have the Lucky Dog perk", shadow) and Met("you have Lucky Dog", shadow), "perk by kind and by bare name")
    check(Met("you were a Criminal", shadow) and Met("you are a Criminal", shadow) == false, "career (kindred holds it only via CreatureFacts)")
    check(Met("you are small", shadow) and not Met("you are large", shadow), "size words")
    check(not Met("your Wealth is 2 or higher", shadow), "wealth below threshold")
    check(not Met("you can fly", shadow), "no fly")
    local revenant = { kindred = { revenant = true }, immunity = { cold = 1, poison = 1 }, weakness = { fire = 5 } }
    check(Met("you are immune to cold", revenant) and Met("you can endure the cold", revenant), "immunity and its capability")
    check(Met("you have fire weakness", revenant) and not Met("you are immune to fire", revenant), "weakness")
    local talent = { language = { mindspeech = true }, trait = {} }
    check(Met("you can read minds", talent), "Mindspeech reads minds")
    local green = { kindred = { elementalist = true, green = true } }
    check(Met("you can speak with animals", green) and Met("you can talk to plants", green), "kindred: sources (the Green subclass)")
    local fury = { perk = { ["danger sense"] = true } }
    check(Met("you cannot be surprised", fury), "Danger Sense: cannot be surprised")
    local walker = { movement = { fly = true } }
    check(Met("you can fly", walker) and Met("you can fall safely", walker), "a fly speed")
    local packer = { item = { ["healing potion"] = true } }
    check(Met("you carry a Healing Potion", packer) and Met("you carry Healing Potions", packer), "items, singular or plural")
    local conduit = { kindred = { conduit = true, ["life domain"] = true, ["sun domain"] = true }, deity = { ["grole the one-handed"] = true } }
    check(Met("you serve the Life domain", conduit) and Met("you can make light", conduit), "a subclass domain counts as a domain and grants light")
    check(Met("you worship Grole the One-Handed", conduit), "deity")
    check(EncounterScript.ParseKnackHeading("If PC can fly") == "you can fly", "'If PC ...' reads as 'you'")
    check(EncounterScript.ParseKnackHeading("A heading") == nil, "a plain #### heading is not a knack")

    --a requirement splits on "or", so no capability may contain the word
    for _, cap in ipairs(TestRiders.CAPABILITIES) do
        for _, phrase in ipairs(cap.phrases) do
            check(not string.find(" " .. phrase .. " ", " or ", 1, true), "capability phrase without 'or': " .. phrase)
            check(not Req("you can " .. phrase).unrecognized, "every capability phrase parses: " .. phrase)
        end
    end

    --scene conditions take the vocabulary too
    local c1 = EncounterScript.ParseCondition("PC can fly")
    check(c1 ~= nil and c1.op == "req" and c1.text == "you can fly", "if PC can fly")
    local c2 = EncounterScript.ParseCondition("PC is skilled in Magic")
    check(c2 ~= nil and c2.op == "skilled", "PC is skilled in X")
    local c3 = EncounterScript.ParseCondition("PC was a Farmer or PC carries a lantern")
    check(c3 ~= nil and c3.op == "or" and c3.a.op == "req" and c3.a.text == "you were a farmer" and c3.b.text == "you carry a lantern", "was a / carries")
end)()

--- reinforcements and the clear-the-map victory -----------------------------
;(function()
    local S = EncounterScript.ParseReinforcementSchedule
    local s = S("every round from round 2")
    check(s ~= nil and s.every == 1 and s.from == 2 and s.to == nil, "every round from round 2")
    check(not EncounterScript.ScheduleIncludes(s, 1) and EncounterScript.ScheduleIncludes(s, 2) and EncounterScript.ScheduleIncludes(s, 5), "every round from 2 includes 2..")
    check(EncounterScript.ScheduleOrdinal(s, 2) == 1 and EncounterScript.ScheduleOrdinal(s, 3) == 2 and EncounterScript.ScheduleOrdinal(s, 1) == 0, "ordinals count arrivals")
    s = S("At the start of every other round, starting on round 3.")
    check(s ~= nil and s.every == 2 and s.from == 3, "every other round starting on round 3")
    check(EncounterScript.ScheduleIncludes(s, 3) and not EncounterScript.ScheduleIncludes(s, 4) and EncounterScript.ScheduleIncludes(s, 5), "every other round")
    s = S("every 3 rounds from round 2 until round 8")
    check(s ~= nil and s.every == 3 and s.from == 2 and s.to == 8, "every 3 rounds with an end")
    check(EncounterScript.ScheduleIncludes(s, 8) and not EncounterScript.ScheduleIncludes(s, 11), "the end round is honoured")
    s = S("every round after round 1")
    check(s ~= nil and s.from == 2, "after round 1 = from round 2")
    s = S("every round")
    check(s ~= nil and s.from == 1 and EncounterScript.ScheduleIncludes(s, 1), "every round includes round 1")
    s = S("Round 3")
    check(s ~= nil and s.rounds[3] and not s.rounds[2], "a single round")
    s = S("rounds 2, 4 and 6")
    check(s ~= nil and s.rounds[2] and s.rounds[4] and s.rounds[6] and not s.rounds[3], "a list of rounds")
    check(EncounterScript.ScheduleOrdinal(s, 6) == 3, "the third arrival of a list")
    s = S("rounds 2-4")
    check(s ~= nil and s.rounds[2] and s.rounds[3] and s.rounds[4], "a range of rounds")
    check(S("when they feel like it") == nil and S("rounds two and banana") == nil, "nonsense is not a schedule")
    check(EncounterScript.DescribeSchedule(S("every round from round 2")) == "Every round from round 2", "describe recurring")
    check(EncounterScript.DescribeSchedule(S("rounds 2, 4 and 6")) == "Rounds 2, 4 and 6", "describe a list")

    check(EncounterScript.ParseReinforcementZone("from the Stairs zone.") == "Stairs", "Enter: from the Stairs zone")
    check(EncounterScript.ParseShout('"Don\'t let them get away!"') == "Don't let them get away!", "shout quotes dropped")

    local V = EncounterScript.ParseVictoryInstruction
    local v = V("The heroes also win once every Dwarf on the map is defeated.")
    check(v ~= nil and v.condition == "clearmap" and v.who == "dwarf" and v.whoText == "Dwarf", "every Dwarf on the map")
    v = V("no dwarves are left on the map")
    check(v ~= nil and v.who == "dwarf", "no dwarves are left")
    v = V("every enemy on the map is defeated")
    check(v ~= nil and v.who == nil, "every enemy = anyone")
    v = V("defeat all the monsters on the map")
    check(v ~= nil and v.who == nil, "all the monsters")
    check(V("win the game") == nil, "not a victory line")

    local NL = string.char(10)
    local M = EncounterScript.ParseMarkInstruction
    local m = M("The Choir.")
    check(m ~= nil and m.kind == "mark" and #m.names == 1 and m.names[1].text == "choir" and m.whoText == "The Choir", "Mark: The Choir")
    m = M("every Chorister and the Bone Singers")
    check(m ~= nil and #m.names == 2 and m.names[1].text == "chorister" and m.names[2].text == "bone singers"
        and m.names[2].singular == "bone singer", "two names, plural kept with its singular")
    check(M("  ") == nil and M("the") == nil, "a Mark line naming nobody")
    local markParse = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Mark: The Choir" .. NL .. "Targets: nothing" .. NL .. NL .. "[[encounter]]" .. NL)
    local markSetup = markParse.beats[1].setup
    check(markSetup[1].kind == "mark" and markSetup[1].label == "Mark" and markSetup[2].kind == "mark", "Mark: and Targets: lines on the encounter beat")
    check(#markParse.warnings == 0, "Mark lines raise no warnings: " .. table.concat(markParse.warnings, " | "))
    check(EncounterScript.Parse("# Encounter" .. NL .. NL .. "Mark: ." .. NL .. NL .. "[[encounter]]" .. NL).beats[1].setup[1].kind == "unknown", "an empty Mark line is unknown")

    local text = [==[
# Encounter

Hostages: Civilian tokens stay out of initiative.
Victory: The heroes also win once every Dwarf on the map is defeated.

[[encounter]]

## Reinforcements: Golden Hand

Arrive: every round from round 2
Enter: the Stairs zone
Shout: Don't let them get away!
Shout: "After them!"

[[encounter]]

[[encounter]]

## Reinforcements: The Boss

Arrive: round 4

[[encounter]]
]==]
    local parse = EncounterScript.Parse(text)
    local b = parse.beats[1]
    check(b.kind == "encounter" and b.encounterTag == "encounter", "the opening island is the encounter's")
    check(#b.setup == 2 and b.setup[2].kind == "victory" and b.setup[2].who == "dwarf", "the victory line is on the beat")
    check(#b.reinforcements == 2, "two reinforcement sections")
    local r = b.reinforcements[1]
    check(r.name == "Golden Hand" and r.id == "rf1-golden-hand", "section name and id")
    check(r.zone == "Stairs" and #r.shouts == 2 and r.shouts[2] == "After them!", "zone and shouts")
    check(#r.islands == 2 and r.islands[1].line < r.islands[2].line, "two islands take turns")
    check(r.schedule.every == 1 and r.schedule.from == 2, "the schedule")
    local warned = { zone = false, island = false }
    for _, w in ipairs(parse.warnings) do
        if string.find(w, "The Boss", 1, true) and string.find(w, "Enter:", 1, true) then
            warned.zone = true
        end
        if string.find(w, "Golden Hand", 1, true) then
            warned.island = true
        end
    end
    check(warned.zone and not warned.island, "a section with no zone warns; a complete one does not")
    local dump = EncounterScript.Describe and EncounterScript.Describe(parse) or nil
    check(dump == nil or string.find(dump, "Golden Hand", 1, true) ~= nil, "the dump lists reinforcements")
end)()

--every test has a critical: one the author left out is tier 3 + a hero token,
--a hidden tier-3 clause stays hidden, and the icons never count the critical.
;(function()
    local NL = "\n"
    local p = EncounterScript.Parse(table.concat({
        "# Montage",
        "## Opportunity: Ford",
        "### Wade",
        "|Wade: Might",
        "|You lose 2 stamina.",
        "|Nothing.",
        "|A dry crossing => You heal 3 stamina. {+1 Intelligence}",
        "### Swim",
        "|Swim: Agility",
        "|You lose 4 stamina.",
        "|Nothing.",
        "|",
        "### Leap",
        "|Leap: Might",
        "|Nothing.",
        "|Nothing.",
        "|You gain one Healing Potion.",
        "|You gain two Healing Potions.",
    }, NL))
    local ford = EncounterScript.MontageEntries(p.beats[1])[1]
    local wade = ford.options[1].roll
    check(wade.critAuto and wade.tiers[4] == "You heal 3 stamina. {+1 Intelligence}. The party gains an additional hero token.",
        "auto critical copies tier 3's full text (not its teaser): " .. tostring(wade.tiers[4]))
    check(wade.teasers[3] == "A dry crossing" and wade.teasers[4] == nil, "the teaser stays on tier 3")
    local kinds = {}
    for _, e in ipairs(wade.effects[4]) do kinds[#kinds + 1] = e.kind .. (e.hidden and "(h)" or "") end
    check(table.concat(kinds, ",") == "heal,intelligence(h),herotoken", "auto critical effects: " .. table.concat(kinds, ","))
    check(string.find(EncounterScript.VisibleText(wade.tiers[4]), "{", 1, true) == nil, "the hidden clause is not shown")
    local swim = ford.options[2].roll
    check(swim == nil or (swim.critAuto and swim.tiers[4] == EncounterScript.AUTO_CRITICAL_BONUS), "an empty tier 3 gives just the bonus")
    local leap = ford.options[3].roll
    check(not leap.critAuto and leap.tiers[4] == "You gain two Healing Potions.", "a written critical is kept")
    for _, o in ipairs(EncounterScript.OptionOutcomes(ford.options[1], p)) do
        check(o.kind ~= "herotoken", "the critical's hero token is not an outcome icon")
    end
    local lists = EncounterScript.OptionEffectLists(ford.options[3])
    check(#lists == 4, "reference checks still see the critical")
    check(#EncounterScript.OptionEffectLists(ford.options[3], true, false) == 3, "includeCritical false drops it")
    check(EncounterScript.ParseEffects("You gain an extra hero token")[1].kind == "herotoken", "'an extra hero token'")
end)()

--the skill a test is made with: the first listed one the hero is trained in.
;(function()
    local listed = { "persuade", "lie", "flirt" }
    local function set(...)
        local s = {}
        for _, v in ipairs({ ... }) do s[v] = true end
        return s
    end
    check(EncounterScript.MainTestSkill(listed, set("lie", "flirt")) == "lie", "the first listed skill the hero has")
    check(EncounterScript.MainTestSkill(listed, set("persuade")) == "persuade", "the hero's first skill")
    check(EncounterScript.MainTestSkill(listed, {}) == nil, "no skill, no Skilled bonus")
end)()

--series: a "# Part N: Title" heading says which part of a series a script
--is. It is not a beat, and prose under it is not text anywhere.
;(function()
    local n, t = EncounterScript.ParsePartHeading("Part 2: The Ossuary")
    check(n == 2 and t == "The Ossuary", "part heading with a title")
    n, t = EncounterScript.ParsePartHeading("part 3")
    check(n == 3 and t == nil, "part heading without a title")
    n, t = EncounterScript.ParsePartHeading("Part 1 - The Gate")
    check(n == 1 and t == "The Gate", "a dash works like a colon")
    check(EncounterScript.ParsePartHeading("Partisans") == nil, "not a part heading")
    check(EncounterScript.ParsePartHeading("Montage") == nil, "a beat is not a part")

    local parse = EncounterScript.Parse([==[
# Part 2: The Ossuary

Notes for the author.

# Town Gate

The bones remember.

# Encounter

[[encounter]]
]==])
    check(parse.part ~= nil and parse.part.number == 2 and parse.part.title == "The Ossuary", "parse.part is set")
    check(#parse.beats == 1 and parse.beats[1].kind == "encounter", "the part heading is not a beat")
    check(parse.story.towngate ~= nil and parse.story.towngate.text == "The bones remember.", "story sections still work")
    check(#parse.warnings == 0, "a part script has no warnings: " .. table.concat(parse.warnings, "; "))

    local two = EncounterScript.Parse("# Part 1\n\n# Part 2\n\n# Encounter\n\n[[encounter]]\n")
    check(two.part.number == 1 and #two.warnings == 1, "a second part heading warns and the first counts")

    local plain = EncounterScript.Parse("# Encounter\n\n[[encounter]]\n")
    check(plain.part == nil, "a plain script is not a part")
end)()

--Carrying the story forward: tracks, "# Results", story conditions, When
--lines, gated islands and reinforcements, story text "If" blocks.
;(function()
    local function has(list, pattern)
        for _, w in ipairs(list or {}) do
            if string.find(w, pattern, 1, true) then
                return true
            end
        end
        return false
    end

    --comparisons
    local c = EncounterScript.ParseComparison("2 or more")
    check(c ~= nil and c.cmp == ">=" and c.n == 2, "2 or more")
    check(EncounterScript.ParseComparison("at least 0.5").n == 0.5, "at least 0.5")
    check(EncounterScript.ParseComparison("-0.25 or lower").cmp == "<=", "-0.25 or lower")
    check(EncounterScript.ParseComparison("at most 3").cmp == "<=", "at most 3")
    check(EncounterScript.ParseComparison("3").cmp == "==", "a bare number is equality")
    check(EncounterScript.ParseComparison("lots") == nil, "not a comparison")

    --track clauses
    local name, delta = EncounterScript.ParseTrackClause("Rite's Progress +2")
    check(name == "Rite's Progress" and delta == 2, "Track +N")
    name, delta = EncounterScript.ParseTrackClause("Rite's Progress -1")
    check(name == "Rite's Progress" and delta == -1, "Track -N")
    name, delta = EncounterScript.ParseTrackClause("Rite's Progress rises by 2")
    check(name == "Rite's Progress" and delta == 2, "rises by")
    name, delta = EncounterScript.ParseTrackClause("Rite's Progress falls by one")
    check(name == "Rite's Progress" and delta == -1, "falls by")
    name, delta = EncounterScript.ParseTrackClause("lower Rite's Progress by 2")
    check(name == "Rite's Progress" and delta == -2, "lower ... by")
    check(EncounterScript.ParseTrackClause("roll 1d6+2") == nil, "dice are not a track")
    check(EncounterScript.ParseEffects("+2 malice")[1].kind == "malice", "+2 malice is still malice")

    --declarations
    local decl = assert(EncounterScript.ParseTrackDeclaration("Rite's Progress (Hidden) -- how close the cult is"))
    check(decl.name == "Rite's Progress" and decl.hidden and decl.description == "how close the cult is", "a hidden track with a description")
    check(not EncounterScript.ParseTrackDeclaration("Dread").hidden, "a shown track")

    --the condition parser keeps "or more" together, and still splits on "or"
    local tree, problems = EncounterScript.ParseCondition("Rite's Progress is 2 or more or Part 1 was a failure")
    check(#problems == 0 and tree.op == "or" and tree.a.op == "track" and tree.b.op == "part", "'or more' inside an or")
    tree = EncounterScript.ParseCondition("the previous part's fight lasted 5 or more rounds")
    check(tree.op == "part" and tree.part == "previous" and tree.what == "rounds", "previous part's fight")
    tree = EncounterScript.ParseCondition("Part 1 scored 0.5 or more")
    check(tree.op == "part" and tree.what == "score" and tree.comparison.n == 0.5, "scored")
    tree = EncounterScript.ParseCondition("Part 2 was not recorded")
    check(tree.op == "part" and tree.what == "notrecorded", "not recorded")
    tree = EncounterScript.ParseCondition("total success")
    check(tree.op == "this" and tree.outcome == "total", "this part's outcome")

    --evaluation
    local story = { part = 3, parts = { [1] = { outcome = "partial", score = 0.2, rounds = 4 }, [2] = "not recorded" }, tracks = { ["rite's progress"] = 2 } }
    local function holds(text)
        return EncounterScript.EvalStoryCondition(EncounterScript.ParseCondition(text), story)
    end
    check(holds("Rite's Progress is 2 or more"), "track >= 2")
    check(not holds("Rite's Progress is 3 or more"), "track >= 3")
    check(holds("Part 1 was a partial success"), "part 1 partial")
    check(not holds("Part 1 was a failure"), "part 1 not a failure")
    check(holds("Part 2 was not recorded"), "part 2 not recorded")
    check(not holds("Part 1 was not recorded"), "part 1 recorded")
    check(not holds("Part 2 scored 0 or more"), "an unrecorded part's score is never true")
    check(holds("the previous part was not recorded"), "previous part of 3 is 2")
    check(holds("Part 1's fight lasted 4 or fewer rounds"), "rounds")
    check(holds("not Part 1 was a failure and Rite's Progress is 2"), "not / and")
    check(not EncounterScript.EvalStoryCondition(EncounterScript.ParseCondition("Dread is 0"), {}) == false, "an unset track is 0")

    --Part 1: tracks, a hidden track clause, "# Results"
    local p1 = EncounterScript.Parse([==[
# Part 1: The Road Off the Moor

Track: Rite's Progress (Hidden) -- how close the cult is to finishing the rite
Track: Renown

# Montage

## Threat: The Bell Tolls

The bell.

Consequence: Rite's Progress +1. Each party member loses 2 stamina

### Muffle the bell

|Muffle Test: Might (Climb)
|You fail the test. Rite's Progress +2
|You succeed. Renown +1
|The threat is vanquished

# Encounter

[[encounter]]

# Results

Outcome: total success at 1, partial at 0
Total success: nothing happens
Partial success: Rite's Progress +1
Failure: Rite's Progress +2
The fight lasted 5 or more rounds: Rite's Progress +1
]==])
    check(#p1.tracks == 2 and p1.trackKeys["rite's progress"].hidden, "two tracks, one hidden")
    local bars = p1.results ~= nil and p1.results.bars or nil
    ---@cast bars {total: number, partial: number}?
    check(bars ~= nil and bars.total == 1 and bars.partial == 0, "the Outcome bars")
    check(#p1.results.lines == 4, "four Results lines")
    check(p1.results.lines[2].effects[1].kind == "track" and p1.results.lines[2].effects[1].delta == 1, "a Results line changes a track")
    check(p1.results.lines[4].cond.op == "this" and p1.results.lines[4].cond.what == "rounds", "this part's rounds")
    local threat = p1.beats[1].rounds[1].entries[1]
    local bell = threat.consequence.effects[1]
    check(bell.kind == "track" and bell.hidden and bell.trackName == "Rite's Progress", "a clause on a hidden track is hidden")
    local renown = threat.options[1].roll.effects[2][2]
    check(renown.kind == "track" and not renown.hidden, "a clause on a shown track is not hidden")
    check(#p1.warnings == 0, "part 1 has no warnings: " .. table.concat(p1.warnings, "; "))
    --a hidden track's clause never shows, braced or not; a shown one does.
    check(EncounterScript.VisibleText("You fail the test. Rite's Progress +2") == "You fail the test.", "a hidden track clause is not shown: " .. EncounterScript.VisibleText("You fail the test. Rite's Progress +2"))
    check(not string.find(EncounterScript.VisibleText("You fail. {Rite's Progress +1}, and run"), "Rite", 1, true), "a braced hidden track clause stays hidden")
    check(EncounterScript.VisibleText("You succeed. Renown +1") == "You succeed. Renown +1", "a shown track clause shows")

    --undeclared track, "this" outside Results, a later part, and no part at all
    local bad = EncounterScript.Parse([==[
# Part 1

# Narrative

## The Road

Rite's Progress +1

### Walk on

|Dread +1

# Montage

## Threat: X

---
if total success then
It worked.
end
if Part 2 was a failure then
No.
end

Consequence: nothing happens

### Go

|Go Test: Might (Climb)
|a
|b
|c
]==])
    check(has(bad.warnings, "'Dread' which") or has(bad.warnings, "changes 'Dread'"), "an undeclared track warns")
    check(bad.beats[1].sections[1].options[1].effects[1].undeclared, "the undeclared clause does nothing")
    check(has(bad.warnings, "only known in '# Results'"), "this part's outcome outside Results warns")
    check(has(bad.warnings, "about Part 2 in Part 1"), "a later part warns")

    local nopart = EncounterScript.Parse("Track: Dread\n\n# Results\n\nFailure: Dread +1\n\n# Encounter\n\n[[encounter]]\n")
    check(has(nopart.warnings, "'# Results' only does anything in a series part"), "Results outside a part warns")
    --tracks may remember choices in any script now, so no warning.
    check(not has(nopart.warnings, "only matters in a series part"), "Track outside a part is allowed")

    --Part 2: When lines, gated islands and reinforcements, story text
    local p2 = EncounterScript.Parse([==[
# Part 2: The Ossuary

Track: Rite's Progress (Hidden)

# Town Gate

The bones remember.

If Part 1 was a failure:
The bells still ring.
Otherwise:
The moor is quiet.
End

Go on.

# Encounter

When Rite's Progress is 2 or more: +2 malice
When Part 1 was not recorded: +1 malice

When Rite's Progress is 3 or more:

[[encounter]]

[[encounter]]

When the previous part was a failure:

## Reinforcements: The Choir

Arrive: round 2
Enter: the Reinforcements zone

[[encounter]]

# Conclusion

If Rite's Progress is 2 or more:
The rite nears completion.
End
]==])
    check(#p2.warnings == 0, "part 2 has no warnings: " .. table.concat(p2.warnings, "; "))
    local enc = p2.beats[1]
    check(#enc.when == 2 and enc.when[1].effects[1].kind == "malice", "two When lines")
    check(#enc.setup == 0, "When lines are not setup instructions")
    check(#enc.islands == 2 and enc.islands[1].gate ~= nil and enc.islands[2].gate == nil, "a gated island and a fallback")
    check(enc.encounterTag ~= nil, "encounterTag is still the first island")
    check(enc.reinforcements[1].gate ~= nil and enc.reinforcements[1].gate.cond.part == "previous", "a gated reinforcement section")
    local gate = p2.story.towngate
    check(gate.storyBlocks ~= nil and gate.rawText ~= nil, "the Town Gate has story blocks")
    check(gate.text == "The bones remember.\n\nThe moor is quiet.\n\nGo on.", "with no story the Otherwise shows: " .. gate.text)
    local failed = { part = 2, parts = { [1] = { outcome = "failure", score = -1, rounds = 3 } }, tracks = {} }
    check(EncounterScript.ResolveStoryText(gate, failed) == "The bones remember.\n\nThe bells still ring.\n\nGo on.", "a failed Part 1 rings the bells")
    check(EncounterScript.ResolveStoryText(p2.story.conclusion, nil) == "", "an If with no Otherwise shows nothing with no story")
    check(EncounterScript.ResolveStoryText(p2.story.conclusion, { part = 2, tracks = { ["rite's progress"] = 2 } }) == "The rite nears completion.", "the conclusion's branch")

    --misplaced gates and When lines
    local misplaced = EncounterScript.Parse([==[
# Part 2

# Encounter

When Part 1 was a failure:
Trap: Place 2 Snare Trap objects in Trap zones

[[encounter]]

[[encounter]]

# Montage

When Part 1 was a failure:

## Threat: X

When Part 1 was a failure: +1 malice

Consequence: nothing happens

### Go

|Go Test: Might (Climb)
|a
|b
|c
]==])
    check(has(misplaced.warnings, "is not directly above an [[encounter]] island"), "a gate separated from its island warns")
    check(has(misplaced.warnings, "comes after one with no 'When' line"), "an island after an ungated one warns")
    check(has(misplaced.warnings, "only in an encounter beat does that gate"), "a bare When in a montage warns")
    check(has(misplaced.warnings, "only works directly under the '# Montage' heading"), "a When inside an entry warns")
    local nudge = EncounterScript.Parse([==[
# Part 2

# Encounter

When Part 1 was a failure: +1 malice

[[encounter]]
]==])
    check(has(nudge.warnings, "never says what happens when an earlier part 'was not recorded'"), "the not-recorded nudge")
    local handled = EncounterScript.Parse([==[
# Part 2

# Encounter

When Part 1 was a failure: +1 malice
When Part 1 was not recorded: +1 malice

[[encounter]]
]==])
    check(#handled.warnings == 0, "no nudge once 'not recorded' is handled: " .. table.concat(handled.warnings, "; "))

    --prose that starts with If and ends in a colon is not a block
    local prose = EncounterScript.Parse("# Conclusion\n\nIf you listen closely:\nthe wind sings.\n")
    check(prose.story.conclusion.storyBlocks == nil and #prose.warnings == 0, "prose 'If ...:' stays prose")

    check(EncounterScript.DescribeEffect(bell) == "Rite's Progress +1", "describe a track clause")
end)()

--a part marked "Coming soon"
;(function()
    local plain = EncounterScript.Parse([==[
# Part 2: The Hall
Coming soon

# Encounter
]==])
    check(plain.part ~= nil and plain.part.comingSoon ~= nil and plain.part.comingSoon.text == nil, "Coming soon with no text")
    local told = EncounterScript.Parse([==[
# Part 2
Coming soon: The doors are still sealed.
Track: Alarm

# Encounter
]==])
    check(told.part ~= nil and told.part.comingSoon ~= nil and told.part.comingSoon.text == "The doors are still sealed.", "Coming soon with hover text")
    check(#told.tracks == 1, "a Track line after Coming soon still counts")
    local loose = EncounterScript.Parse([==[
Coming soon

# Encounter
]==])
    check(loose.part == nil and #loose.warnings > 0, "Coming soon outside a part warns")
    local above = EncounterScript.Parse([==[
Coming soon: Not yet.

# Part 3: The Crypt

# Encounter
]==])
    check(above.part ~= nil and above.part.comingSoon ~= nil and above.part.comingSoon.text == "Not yet.", "Coming soon above the part heading counts")
    local dotted = EncounterScript.Parse("# Part 2\nComing soon.\n\n# Encounter\n")
    check(dotted.part ~= nil and dotted.part.comingSoon ~= nil and dotted.part.comingSoon.text == nil, "Coming soon. with a full stop")
    local prose = EncounterScript.Parse([==[
# Part 1
Coming soon to a theater near you

# Encounter
]==])
    check(prose.part ~= nil and prose.part.comingSoon == nil, "other prose starting 'Coming soon' is a note")
end)()

--- "Monster AI:" lines switch Monster AI behavior modules for the fight.
;(function()
    local P = EncounterScript.ParseAIBehaviorInstruction
    local ins = P("Bully on")
    check(ins ~= nil and ins.kind == "aibehavior" and ins.behavior == "Bully" and ins.enabled and ins.names == nil, "behavior on for every monster")
    ins = P("Avoid Opportunity Attacks off for Goblin Sniper.")
    check(ins ~= nil and ins.behavior == "Avoid Opportunity Attacks" and not ins.enabled and #ins.names == 1 and ins.names[1] == "Goblin Sniper", "behavior off for one monster type")
    ins = P("turn on Bully for the Goblin Sniper and Goblin Spinecleaver")
    check(ins ~= nil and ins.enabled and ins.behavior == "Bully" and #ins.names == 2 and ins.names[1] == "Goblin Sniper" and ins.names[2] == "Goblin Spinecleaver", "turn on ... for two names")
    ins = P("Switch off Bully for every monster")
    check(ins ~= nil and not ins.enabled and ins.names == nil, "switch off for every monster")
    check(P("Bully") == nil, "no on/off is not understood")
    check(P("on") == nil, "no behavior is not understood")
    local script = EncounterScript.Parse([==[
# Encounter

Monster AI: Bully on for Goblin Sniper
AI: Avoid Opportunity Attacks on

[[encounter]]
]==])
    local setup = script.beats[1].setup
    check(#script.warnings == 0, "Monster AI lines parse clean: " .. table.concat(script.warnings, " | "))
    check(#setup == 2 and setup[1].kind == "aibehavior" and setup[1].label == "Monster AI" and setup[2].kind == "aibehavior" and setup[2].names == nil, "Monster AI lines on the encounter beat")
    local unknown = EncounterScript.Parse([==[
# Encounter

Monster AI: be scary

[[encounter]]
]==])
    check(#unknown.warnings > 0 and unknown.beats[1].setup[1].kind == "unknown", "a Monster AI line with no on/off warns")
end)()

--A negotiation beat: its fields, traits, arguments, riders and offers.
;(function()
    local parsed = EncounterScript.Parse([==[
# Negotiation: Hask, Toll Captain

[[scene]]

Played by: Human Bandit Chief
Pronouns: he
Attitude: Suspicious
Language: Zaliac
Impression: 2
Renown: Famous
Want: Get the party across.
Opening: Bridge is closed.

## Motivation: Greed
Clue: He never takes his hand off the strongbox.

## Pitfall: Higher Authority
Start: Known

## Pitfall: Justice
Start: Unlocked by the ledger

## Argument: Offer him a cut
Appeals: Greed
PC: There is more in this road.
|Test: Presence (Persuade)
|Edge: you speak Zaliac
Lands: Now that is a sound I know.
Falls short: Show me coin.

## Argument: Show the writ
Appeals: Higher Authority
PC: By order of the baron.
Fails: Mention him again and you can swim.

## Argument: Share a drink
Appeals: Nothing
|Test: Presence (Flirt)
Lands: Ha!
Falls short: I am working.
Backfires: Bought with bad wine?

## Argument: Swear on the old road
Appeals: Greed
|Allow: you speak Zaliac
|Test: Intuition (Persuade)

## Offer: Yes, but...
You may cross, for 20 gold a head.
|+2 malice

## Offer: No
Nobody crosses tonight.
]==])
    check(#parsed.warnings == 0, "a clean negotiation has no warnings: " .. tostring(parsed.warnings[1]))
    local b = parsed.beats[1]
    check(b.kind == "negotiation" and b.name == "Hask, Toll Captain", "the beat and its name")
    check(b.sceneTag == "scene", "its backdrop")
    check(b.playedBy == "Human Bandit Chief" and b.pronouns == "he" and b.attitude == "suspicious", "NPC fields")
    check(b.language == "Zaliac" and b.impression == 2 and b.renown == "famous", "more NPC fields")
    check(b.want == "Get the party across." and b.opening == "Bridge is closed.", "want and opening")
    check(#b.traits == 3 and b.traits[1].clue ~= "" and b.traits[1].start == "hidden", "a hidden motivation with a clue")
    check(b.traits[2].start == "known", "a known pitfall")
    check(b.traits[3].start == "unlock" and b.traits[3].unlock == "the ledger", "an unlockable pitfall")
    local cut, writ, drink, oath = b.arguments[1], b.arguments[2], b.arguments[3], b.arguments[4]
    check(cut.kind == "motivation" and cut.traitId == b.traits[1].id, "an argument ties to its motivation")
    check(cut.roll.attr == "Presence (Persuade)" and cut.say ~= "" and cut.lands ~= "" and cut.fallsShort ~= "", "argument fields")
    check(#cut.riders == 2 and cut.riders[1].effect == "edge" and cut.riders[2].renown, "an edge rider, and the Renown edge on Persuade")
    check(writ.kind == "pitfall" and writ.roll == nil and writ.backfires ~= "", "a pitfall argument needs no test")
    check(drink.kind == "neutral" and drink.traitId == nil and drink.backfires ~= "", "a neutral argument")
    check(oath.riders[1].effect == "allow", "a secret argument")
    local oathKnackEdge = false
    for _, r in ipairs(oath.riders) do
        if r.effect == "edge" and r.text == oath.riders[1].text then
            oathKnackEdge = true
        end
    end
    check(not oathKnackEdge, "a knack argument gets no automatic edge")

    local knacks = EncounterScript.Parse([==[
# Negotiation: Hask

## Argument: Bribe
Appeals: Nothing
|Allow: your Wealth is 3 or higher
|Test: Presence (Persuade)

## Argument: Boast
Appeals: Nothing
|Allow: your Renown is 2 or higher
|Edge: your Renown is 2 or higher
|Test: Presence (Brag)
]==])
    local bribe, boast = knacks.beats[1].arguments[1], knacks.beats[1].arguments[2]
    check(#bribe.riders == 1, "an Allow alone adds no edge")
    local boastEdges = 0
    for _, r in ipairs(boast.riders) do
        if r.effect == "edge" then
            boastEdges = boastEdges + 1
        end
    end
    check(boastEdges == 1, "a written edge on a knack is kept")
    check(b.offers[4].text ~= "" and #b.offers[4].effects == 1 and b.offers[4].effects[1].kind == "malice", "an offer and its rules")
    check(b.offers[2].text == "Nobody crosses tonight." and b.offers[1] == nil, "offers sit at interest + 1")

    local bad = EncounterScript.Parse([==[
# Negotiation: Hask

Attitude: Grumpy
Nonsense: here

## Argument: One
Appeals: Vanity

## Offer: Maybe

## Round 1
]==])
    local text = table.concat(bad.warnings, "\n")
    check(string.find(text, "attitude 'Grumpy'", 1, true) ~= nil, "a bad attitude warns")
    check(bad.beats[1].attitude == "suspicious", "and the default stands")
    check(string.find(text, "'Vanity'", 1, true) ~= nil and bad.beats[1].arguments[1].kind == "neutral", "an unknown appeal warns and is neutral")
    check(string.find(text, "no test line", 1, true) ~= nil, "a missing test warns")
    check(string.find(text, "'## Offer: Maybe'", 1, true) ~= nil, "an unknown offer warns")
    check(string.find(text, "'## Round 1'", 1, true) ~= nil, "a foreign heading warns")
    check(string.find(text, "Unknown beat", 1, true) == nil, "the heading is a known beat")

    --the Renown rule is an edge rider on arguments of the right kind
    local famous = EncounterScript.Parse([==[
# Negotiation: Hask

Impression: 2
Renown: Famous

## Argument: Charm
Appeals: Nothing
|Test: Presence (Flirt)

## Argument: Threaten
Appeals: Nothing
|Test: Presence (Intimidate)
]==])
    local charm, threaten = famous.beats[1].arguments[1], famous.beats[1].arguments[2]
    check(#charm.riders == 1 and charm.riders[1].effect == "edge" and charm.riders[1].renown, "famous: an edge on Flirt")
    check(#threaten.riders == 0, "famous: no edge on Intimidate")

    --the validator's checks
    local thin = EncounterScript.Parse([==[
# Negotiation: Hask

## Motivation: Greed

## Argument: Cut
Appeals: Nothing
|Test: Presence (Persuade)
]==]).beats[1]
    local said = table.concat(EncounterScript.NegotiationProblems(thin), "\n")
    check(string.find(said, "no argument appeals to Greed", 1, true) ~= nil, "a motivation with no argument")
    check(string.find(said, "Greed has no clue", 1, true) ~= nil, "a motivation with no clue")
    check(string.find(said, "at least two motivations", 1, true) ~= nil, "too few motivations")
    check(string.find(said, "no 'Opening:' line", 1, true) ~= nil, "no opening")
    check(string.find(said, "'## Offer: yes, but'", 1, true) ~= nil, "a missing offer")
    check(string.find(said, "argument 'Cut' has no 'PC:' line", 1, true) ~= nil, "an argument the hero has no words for")

    local uncover = EncounterScript.ParseEffects("You uncover the ledger")[1]
    check(uncover.kind == "uncover" and uncover.name == "the ledger", "the uncover clause")

    check(EncounterScript.NegotiationOfferInterest("Yes but") == 3, "'Yes but' reads as 'Yes, but'")
    check(EncounterScript.NegotiationOfferInterest("No, and...") == 0, "the ellipsis is dropped")
    check(EncounterScript.NegotiationOfferInterest("Perhaps") == nil, "an unknown offer")
end)()

--Narrative sections as the Gauntlet built them (it folded into Narrative):
--challenges, routes, party-size tags, custom event points, No Roll options
--and the arrival-scene PC rule (GAUNTLET_PLAN.md).
;(function()
    local function has(warnings, fragment)
        for _, w in ipairs(warnings) do
            if string.find(w, fragment, 1, true) ~= nil then
                return true
            end
        end
        return false
    end

    local parsed = EncounterScript.Parse([==[
# Narrative

The road east runs through the Wyrmwood.

## The Rushing River

Snowmelt has swollen the river.

Go to: The Fork

### Build a raft

|Build a Raft: Reason (Alertness, Endurance)
|It breaks up => Each party member loses 1 recovery
|It holds => You lose 1 recovery
|A sturdy craft

### Fly a rope across

|Allow: you can fly
|Rope Line: Agility (Climb)
|The rope slips => Each party member loses 4 stamina
|A wet crossing
|A taut line => +1 hero token

### Swim it

|Swim the Torrent: Might (Swim)
|Swept away. You lose 2 recoveries. Go to The Rapids
|Exhausting. You lose 1 recovery
|Strong strokes

## The Rapids (Detour)

You wash up a mile downstream.

Go to: The Fork

### Climb back up the bank

|Climb: Might (Climb)
|You lose 3 stamina
|You lose 1 stamina
|An easy climb

## The Fork

Choose together: The path splits around a hill.

### Take the high path

Go to: The Old Watchtower

### Take the low path

|+1 hero token. Go to The Bramble Hollow

## The Old Watchtower

Go to: The Clearing

### Search the tower

|Search the Tower: Intuition (Search)
|You lose 2 stamina
|Dust and bones
|You gain 1 Healing Potion

### Walk past

## The Bramble Hollow

Exotic berries hang heavy on the thorns.

### Pick and eat them

|Forage: Intuition (Nature)
|You lose 3 stamina
|You heal 5 stamina
|Each party member heals 5 stamina

### Leave them

## Custom Event: Campfire

## The Clearing

---

Wolf (Wolf) enters
PC: Easy now.
The wolf watches PC.
Wolf: Grr.
if PC speaks Caelian then
Wolf: (in Caelian) Who are you?
end

### Back away slowly

|Calm the Wolf: Presence (Handle Animals)
|You lose 4 stamina
|You lose 1 stamina
|It lets you pass

## Wolves on the Ridge (5+ Players)

### Fight them off

|Fight the Pack: Might (Endurance)
|Each party member loses 3 stamina
|You lose 2 stamina
|They scatter
]==])
    local beat = parsed.beats[1]
    check(beat.kind == "narrative" and beat.gauntlet == true, "gauntlet: a narrative beat, read as sections")
    check(beat.intro == "The road east runs through the Wyrmwood.", "gauntlet: intro prose")
    local sections = EncounterScript.GauntletSections(beat)
    check(#sections == 8, "gauntlet: eight sections, got " .. #sections)
    check(EncounterScript.NarrativeSections(beat) == sections, "gauntlet: the narrative's sections are the same list")
    check(beat.rounds == nil and #EncounterScript.MontageEntries(beat) == 0, "gauntlet: a narrative has no rounds")

    local river, rapids, fork, tower, hollow, event, clearing, wolves =
        sections[1], sections[2], sections[3], sections[4], sections[5], sections[6], sections[7], sections[8]
    check(river.id == "s1-the-rushing-river" and EncounterScript.FindEntry(beat, river.id) == river, "gauntlet: section ids and FindEntry")
    check(rapids.id == "s2-the-rapids", "gauntlet: a tag is not part of the id, got " .. rapids.id)
    check(river.kind == "challenge" and river.exitId == fork.id, "gauntlet: a challenge with its own exit")
    check(river.description == "Snowmelt has swollen the river.", "gauntlet: the exit line is not card text")
    check(river.text == river.description and river.mode == "together" and not river.modeExplicit, "gauntlet: the narrative's section text")
    check(#river.options == 3, "gauntlet: river has three options")
    check(EncounterScript.OptionIsSecret(river.options[2]), "gauntlet: the flying option is secret")
    check(EncounterScript.GotoTarget(river.options[3].roll.effects[1]) == rapids.id, "gauntlet: tier 1 of Swim routes to the Rapids")
    check(EncounterScript.GotoTarget(river.options[3].roll.effects[2]) == nil, "gauntlet: tier 2 of Swim does not route")
    local kinds = {}
    for _, e in ipairs(river.options[3].roll.effects[1]) do
        kinds[#kinds + 1] = e.kind
    end
    check(table.concat(kinds, ",") == "narrative,loserecovery,goto", "gauntlet: tier 1 clauses, got " .. table.concat(kinds, ","))
    local shown = EncounterScript.VisibleText(river.options[3].roll.tiers[1])
    check(shown == "Swept away. You lose 2 recoveries.", "gauntlet: the route is hidden from players, got " .. shown)
    check(EncounterScript.VisibleText(river.options[3].roll.tiers[4]) == "Strong strokes. The party gains an additional hero token.", "gauntlet: the automatic critical is untouched")

    check(rapids.detour == true and rapids.exitId == fork.id, "gauntlet: a detour with an exit")
    check(rapids.options[1].routeId == nil, "gauntlet: an exit above the options is not an option route")

    check(fork.kind == "choice" and fork.prompt == "The path splits around a hill.", "gauntlet: Choose together makes a vote")
    check(fork.options[1].routeId == tower.id, "gauntlet: a vote option's Go to line")
    check(fork.mode == "together" and fork.modeExplicit == true and fork.choose == true, "gauntlet: a vote is a together section")
    local low = fork.options[2]
    check(low.free ~= nil and EncounterScript.GotoTarget(low.free.effects) == hollow.id, "gauntlet: a go to clause on a rules line")
    check(low.free.effects[1].kind == "herotoken", "gauntlet: the rest of the rules line still applies")
    check(low.effects == low.free.effects and low.ruleLines ~= nil and #low.ruleLines == 1, "gauntlet: a narrative option's effects and rules lines")

    local walk = tower.options[2]
    check(walk.roll == nil and walk.free ~= nil and walk.free.text == "" and #walk.free.effects == 0, "gauntlet: an option with nothing is No Roll")
    check(EncounterScript.OptionTakeable == nil or EncounterScript.OptionTakeable(walk), "gauntlet: a No Roll option is takeable")

    check(event.kind == "event" and event.label == "Campfire" and event.id == "s6-custom-event-campfire", "gauntlet: a custom event point, got " .. event.id)
    check(#event.options == 0, "gauntlet: an event point has no options")

    check(wolves.minPlayers == 5 and wolves.maxPlayers == nil and wolves.name == "Wolves on the Ridge", "gauntlet: a party-size tag")

    --the arrival scene keeps only the lines that need no hero.
    local kept = {}
    for _, step in ipairs(clearing.scene or {}) do
        kept[#kept + 1] = step.kind .. ":" .. tostring(step.speaker or step.name or step.text)
    end
    check(table.concat(kept, "|") == "enter:Wolf|say:Wolf", "gauntlet: PC lines dropped from the arrival, got " .. table.concat(kept, "|"))
    check(has(parsed.warnings, "PC: Easy now."), "gauntlet: PC speaking in the arrival warns")
    check(has(parsed.warnings, "The wolf watches PC."), "gauntlet: narration naming PC in the arrival warns")
    check(has(parsed.warnings, "'if ...' uses PC"), "gauntlet: an if on PC in the arrival warns")

    check(hollow.kind == "challenge" and tower.kind == "challenge", "gauntlet: a section with a test and no marker is a challenge")
    for _, fragment in ipairs({ "loop", "never reached", "falls through", "names no section", "does not say 'Choose together:'" }) do
        check(not has(parsed.warnings, fragment), "gauntlet: no '" .. fragment .. "' warning in the sample")
    end

    --routing, for a party of four and of five.
    local function Name(s)
        return s ~= nil and s.name or "END"
    end
    check(Name(EncounterScript.GauntletFirst(beat, 4)) == "The Rushing River", "route: first section")
    check(Name(EncounterScript.GauntletNext(beat, river, river.options[1], nil, 4)) == "The Fork", "route: the section exit")
    check(Name(EncounterScript.GauntletNext(beat, river, river.options[3], rapids.id, 4)) == "The Rapids", "route: a tier clause wins")
    check(Name(EncounterScript.GauntletNext(beat, rapids, rapids.options[1], nil, 4)) == "The Fork", "route: the detour rejoins")
    check(Name(EncounterScript.GauntletNext(beat, fork, fork.options[1], nil, 4)) == "The Old Watchtower", "route: an option's Go to")
    check(Name(EncounterScript.GauntletNext(beat, fork, low, EncounterScript.GotoTarget(low.free.effects), 4)) == "The Bramble Hollow", "route: a clause on a vote option")
    check(Name(EncounterScript.GauntletNext(beat, tower, walk, nil, 4)) == "The Clearing", "route: the watchtower's exit")
    check(Name(EncounterScript.GauntletNext(beat, hollow, hollow.options[2], nil, 4)) == "Custom Event: Campfire", "route: falls through to the event point")
    check(Name(EncounterScript.GauntletNext(beat, event, nil, nil, 4)) == "The Clearing", "route: an event point with nothing ready")
    check(Name(EncounterScript.GauntletNext(beat, clearing, clearing.options[1], nil, 5)) == "Wolves on the Ridge", "route: five heroes meet the wolves")
    check(Name(EncounterScript.GauntletNext(beat, clearing, clearing.options[1], nil, 4)) == "END", "route: four heroes skip the wolves and finish")
    check(Name(EncounterScript.GauntletNext(beat, wolves, wolves.options[1], nil, 5)) == "END", "route: the last section ends it")
    check(Name(EncounterScript.GauntletNext(beat, river, river.options[1], EncounterScript.GAUNTLET_END, 4)) == "END", "route: go to End")

    --every way through, for authors (the validator's route map).
    local function Routes(size)
        local list = {}
        local routes = EncounterScript.GauntletRoutes(beat, size)
        for _, r in ipairs(routes) do
            local names = {}
            for _, s in ipairs(r.sections) do
                names[#names + 1] = s.name
            end
            list[#list + 1] = string.format("%s (%d)", table.concat(names, " > "), r.tests)
        end
        return list
    end
    local four = Routes(4)
    check(#four == 4, "routes: four ways through for four heroes, got " .. #four)
    check(four[1] == "The Rushing River > The Fork > The Old Watchtower > The Clearing (3)", "routes: the first route, got " .. tostring(four[1]))
    check(four[4] == "The Rushing River > The Rapids > The Fork > The Bramble Hollow > Custom Event: Campfire > The Clearing (4)", "routes: the long way round, got " .. tostring(four[4]))
    local five = Routes(5)
    check(#five == 4 and string.find(five[1], "Wolves on the Ridge (4)", 1, true) ~= nil, "routes: five heroes meet the wolves too, got " .. tostring(five[1]))
    local capped, more = EncounterScript.GauntletRoutes(beat, 4, 2)
    check(#capped == 2 and more == true, "routes: the cap")
    check(EncounterScript.DescribeEffect(river.options[3].roll.effects[1][3]) == "the party goes to 'The Rapids'", "routes: a go to described")

    --party-size tags and Go to lines.
    local function Range(text)
        local lo, hi = EncounterScript.ParsePartySizeTag(text)
        return tostring(lo) .. "-" .. tostring(hi)
    end
    check(Range("5+ Players") == "5-nil", "size tag: 5+")
    check(Range("3-4 players") == "3-4", "size tag: range")
    check(Range("6 Player") == "6-6", "size tag: exact")
    check(Range("4 - 2 Players") == "nil-nil", "size tag: backwards range")
    check(Range("Detour") == "nil-nil", "size tag: not one")
    check(EncounterScript.ParseGotoLine("Go to: The Fork.") == "The Fork", "go to line")
    check(EncounterScript.ParseGotoLine("go to:") == "", "go to line with no name")
    check(EncounterScript.ParseGotoLine("Going to the fork") == nil, "not a go to line")

    --outside a narrative "go to" in a roll is prose, as it always was; a
    --"Go to:" line is where the whole montage leads.
    local montage = EncounterScript.Parse([==[
# Montage

## Opportunity: Market

### Haggle

Go to: The Docks

|Haggle: Presence (Persuade)
|Go to the docks
|Fine
|Better
]==])
    local haggle = montage.beats[1].rounds[1].entries[1].options[1]
    check(haggle.roll.effects[1][1].kind == "narrative", "montage: 'go to' stays prose")
    check(not has(montage.warnings, "only works in a narrative"), "montage: a Go to line does not warn")
    check(montage.beats[1].exit ~= nil and montage.beats[1].exit.name == "The Docks", "montage: a Go to line is the beat's exit")
    check(haggle.routeId == nil and haggle.route == nil, "montage: no option route recorded")

    --problems the parser reports.
    local function WarningsOf(text)
        return EncounterScript.Parse(text).warnings
    end
    local loop = WarningsOf([==[
# Narrative
## A
Go to: B
### Go on
## B
Go to: A
### Go back
]==])
    check(has(loop, "makes a loop: A -> B -> A"), "warn: a loop")

    local unknown = WarningsOf([==[
# Narrative
## A
### Leap
|Leap: Agility (Jump)
|Go to Nowhere
|Fine
|Better
]==])
    --a "go to" naming no section may name another beat, so it is checked
    --against the beats too, and reported as a "Go to:" that matches nothing.
    check(has(unknown, "Go to: 'Nowhere' does not match any beat."), "warn: an unknown target")
    local unknownCount = 0
    for _, w in ipairs(unknown) do
        if string.find(w, "'Nowhere' does not match", 1, true) then
            unknownCount = unknownCount + 1
        end
    end
    check(unknownCount == 1, "warn: an unknown target warns once despite the automatic critical")

    local detour = WarningsOf([==[
# Narrative
## A
### Go on
## B (Detour)
### Climb out
]==])
    check(has(detour, "section 'A' falls through into the detour 'B'"), "warn: falling into a detour")

    local unreachable = WarningsOf([==[
# Narrative
## A
Go to: End
### Go on
## B
### Climb
]==])
    check(has(unreachable, "section 'B' is never reached"), "warn: an unreachable section")

    local misc = WarningsOf([==[
# Narrative
## Round 1
## A (Required)
### Fly
|Allow: you can fly
## B
Choose together: Which way?
### Left
|Left: Might (Climb)
|x
|y
|z
## C
Choose individually:
### Go
## Custom Event
### Not allowed
## Custom Event: Second
Stray prose.
## D
Consequence: Everyone loses 2 stamina.
Go to: End
## End
### Go
## E
### Tomb
Delve: The Tomb
]==])
    check(has(misc, "'(Required)' is a montage tag"), "warn: a montage tag")
    check(has(misc, "section 'A': every option is secret"), "warn: every option secret")
    check(has(misc, "option 'Left' is in a section the party decides by choosing"), "warn: a roll in a vote")
    check(has(misc, "custom event point 'Custom Event' cannot have options"), "warn: options on an event point")
    check(has(misc, "takes only a 'Go to:' line; 'Stray prose.'"), "warn: prose on an event point")
    check(has(misc, "a section named 'End' can never be reached"), "warn: a section named End")
    check(has(misc, "a narrative cannot enter a delve"), "warn: a delve option")
    --what a narrative has always allowed: a section called "Round 1", an
    --individual choice, "Consequence:" as prose, a section with no options.
    local miscBeat = EncounterScript.Parse([==[
# Narrative
## Round 1
## C
Choose individually:
### Go
|Climb: Might (Climb)
|x
|y
|z
### Stay
## D
Consequence: Everyone loses 2 stamina.
]==])
    local mb = miscBeat.beats[1]
    check(mb.sections[1].name == "Round 1" and mb.sections[1].implicitOption == true, "narrative: 'Round 1' is a section name")
    check(mb.sections[2].kind == "individual" and mb.sections[2].mode == "individual", "narrative: Choose individually")
    check(mb.sections[2].options[1].roll == nil, "narrative: an individual choice has no tests")
    check(mb.sections[3].text == "Consequence: Everyone loses 2 stamina.", "narrative: 'Consequence:' is prose")
    check(mb.sections[3].options[1].implicit == true and mb.sections[3].kind == "choice", "narrative: a section with no options proceeds")
    check(not has(miscBeat.warnings, "has no options"), "narrative: no warning for a section with no options")
    local badSize = WarningsOf([==[
# Narrative
## Wolves (Five Players)
### Run
]==])
    check(has(badSize, "'(Five Players)' looks like a party size"), "warn: an unreadable party-size tag")
    local scened = EncounterScript.Parse([==[
# Narrative

[[scene]]

## A

[[scene:river]]

### Go
]==]).beats[1]
    check(scened.sceneTag == "scene" and scened.gauntletSections[1].sceneTag == "scene:river", "a section's own [[scene]]")

    local misc2 = EncounterScript.Parse([==[
# Narrative
## B
Choose together: Which way?
### Left
|Left: Might (Climb)
|x
|y
|z
]==]).beats[1]
    check(misc2.gauntletSections[1].options[1].roll == nil and misc2.gauntletSections[1].options[1].free ~= nil, "a vote option's roll is dropped")
    check(misc2.gauntletSections[1].kind == "choice", "a section with Choose together is a vote even with a test")
    --"# Gauntlet" is gone: Narrative has every feature it had.
    local gone = EncounterScript.Parse("# Gauntlet\n## A\n### Go\n")
    check(gone.beats[1].kind == "unknown" and has(gone.warnings, "Gauntlet"), "'# Gauntlet' is an unknown beat")
end)()

--Interrupted rolls, (Spotlight) sections and "Everyone rolls:" tests
--(the Horizon's Grave narrative, 2026-11-07).
;(function()
    local function has(list, needle)
        for _, w in ipairs(list) do
            if string.find(w, needle, 1, true) then
                return true
            end
        end
        return false
    end

    local parse = EncounterScript.Parse([==[
# Narrative

## The Body

### Investigate the Body

|Investigate the Body: Intuition (Alertness, Search) -> Interrupted
|You find nothing
|Something of interest...
|Something of interest and more!

Sailor Revenant (Zombie Lumberer) enters
Sailor Revenant: Rarrrrgh!

## The Lunge (Spotlight)

### Avoid the Lunge

|Avoid the Lunge: Agility (Alertness)
|You lose 8 stamina
|You lose 4 stamina
|You avoid it

## Swim

All party members make this roll:

### Swim Across

|Swim Across: Might (Endurance, Swim)
|You lose 2 recoveries
|You lose a recovery
|You swim across without trouble
|Edge: you can fly or teleport

## The Cave

Draw steel.
]==])
    local real = {}
    for _, w in ipairs(parse.warnings) do
        if not string.find(w, "unrecognized effect", 1, true) then
            real[#real + 1] = w
        end
    end
    check(#real == 0, "interrupted/spotlight/everyone parse clean: " .. table.concat(real, " | "))
    local sections = parse.beats[1].gauntletSections
    local investigate = sections[1].options[1]
    check(investigate.roll ~= nil and investigate.roll.interrupted == true, "'-> Interrupted' marks the roll")
    check(investigate.roll.attr == "Intuition (Alertness, Search)", "the marker is stripped from the characteristic")
    check(investigate.roll.tiers[4] == nil and not investigate.roll.critAuto, "an interrupted roll has no critical")
    check(#investigate.roll.effects[1] == 0 and #investigate.roll.effects[3] == 0, "an interrupted roll's tiers apply nothing")
    check(investigate.roll.teasers[1] == "You find nothing" or investigate.roll.tiers[1] == "You find nothing", "its tiers are still shown")
    check(sections[1].kind == "challenge", "an interrupted test is a challenge")
    check(sections[2].spotlight == true and sections[2].name == "The Lunge", "(Spotlight) is a tag, stripped from the name")
    check(sections[3].kind == "group" and sections[3].options[1].roll ~= nil, "'All party members make this roll:' is a group test")
    check(#sections[3].options[1].roll.riders == 1, "a group test keeps its riders")
    local routes = EncounterScript.GauntletRoutes(parse.beats[1], 4)
    check(#routes == 1, "a straight narrative has one route")

    --"|Interrupted" as a line, and with no tiers at all.
    local line = EncounterScript.Parse("# Narrative\n## A\n### Look\n|Look: Reason (Search)\n|Interrupted\n")
    check(#line.warnings == 0, "a bare interrupted roll needs no tiers: " .. table.concat(line.warnings, " | "))
    check(line.beats[1].gauntletSections[1].options[1].roll.interrupted == true, "'|Interrupted' marks the roll")

    --what does not fit warns.
    local bad = EncounterScript.Parse([==[
# Narrative
## A (Spotlight)
Choose together: Which?
### Left
### Right
## B
Everyone rolls:
### Climb
|Climb: Might (Climb)
|You lose a recovery. Go to D
|x
|y
### Rest
## C
### Peek
|Peek: Reason (Search) -> Interrupted
|+1 hero token
|x
|y
## D
]==])
    check(has(bad.warnings, "(Spotlight)"), "spotlight on a vote warns")
    check(bad.beats[1].gauntletSections[1].spotlight == nil, "and the tag is dropped")
    check(has(bad.warnings, "option 'Rest' is ignored"), "a group test's extra options warn")
    check(has(bad.warnings, "leaves by the section's own exit"), "a group test's route warns")
    check(has(bad.warnings, "never lands"), "a reward on an interrupted roll warns")
    local montage = EncounterScript.Parse("# Montage\n## Opportunity: X\n### Look\n|Look: Reason (Search) -> Interrupted\n|a\n|b\n|c\n")
    check(has(montage.warnings, "only works in a narrative"), "an interrupted roll outside a narrative warns")
end)()

--A narrative's cast stays on stage from section to section (playtest
--N12/N13, 2026-11-07): every section knows the characters the whole beat
--brings on, so a later section can make one exit or speak.
;(function()
    local parse = EncounterScript.Parse([==[
# Narrative

## The Body

---

### Investigate the Body

|Investigate the Body: Intuition (Search) -> Interrupted

Sailor Revenant (Zombie Lumberer) enters
Sailor Revenant: Rarrrrgh!

## A Dark Foe

A dark foe to fight.

---

Sailor Revenant: Dieeee!

### Destroy the Revenant

|Destroy the Revenant: Might
|You lose 6 stamina
|You lose 3 stamina
|Destroyed

## From Whence It Came

A foul thing.

---

Sailor Revenant exits

### Look Around

|Look Around: Reason (Search)
|a
|b
|c
]==])
    local sections = parse.beats[1].gauntletSections
    local foe, whence = sections[2], sections[3]
    check(foe.actors["sailor revenant"] ~= nil and foe.actors["sailor revenant"].monster == "Zombie Lumberer",
        "a later section knows a character the beat brought on earlier")
    check(whence.scene[1] ~= nil and whence.scene[1].kind == "exit", "'X exits' in a later section is an exit, not narration")
    local env = { actors = whence.actors, test = function() return false end }
    local cast = { { name = "Sailor Revenant", monster = "Zombie Lumberer" } }
    local steps = EncounterScript.FlattenScene(whence.scene, env, cast)
    check(#steps == 0 and #cast == 0, "an arrival of only an exit plays no line but empties the cast")
    local foeSteps = EncounterScript.FlattenScene(foe.scene, { actors = foe.actors, test = function() return false end },
        { { name = "Sailor Revenant", monster = "Zombie Lumberer" } })
    check(#foeSteps == 1 and foeSteps[1].kind == "say" and #foeSteps[1].cast == 1, "a carried character speaks without entering again")
    --a montage keeps each entry's characters to itself.
    local montage = EncounterScript.Parse([==[
# Montage
## Round 1
## Opportunity: A
---
Witch (Hag) enters
Witch: Hello.
### Talk
|Talk: Presence
|a
|b
|c
## Opportunity: B
---
Witch exits
### Look
|Look: Reason
|a
|b
|c
]==])
    local entries = EncounterScript.MontageEntries(montage.beats[1])
    local b = entries[2]
    check(b ~= nil and b.actors["witch"] == nil and b.scene[1] ~= nil and b.scene[1].kind ~= "exit",
        "a montage entry does not know another entry's characters")
end)()

--- "Level:" under "# Encounter": the hero Level the fight is balanced for.
;(function()
    local NL = string.char(10)
    local P = EncounterScript.ParseHeroLevelInstruction
    local ins = P("2")
    check(ins ~= nil and ins.kind == "herolevel" and ins.level == 2, "Level: 2")
    check((P("Level 3 heroes") or {}).level == 3, "the first number is the Level")
    check(P("0") == nil and P("11") == nil and P("high") == nil, "out of range or no number is not a Level")
    local none = EncounterScript.Parse("# Encounter" .. NL .. NL .. "[[encounter]]" .. NL)
    check(EncounterScript.FindHeroLevel(none) == 1, "no Level line means Level 1")
    local script = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Hero Level: 4" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#script.warnings == 0, "a Level line parses clean: " .. table.concat(script.warnings, " | "))
    check(script.beats[1].setup[1].kind == "herolevel" and EncounterScript.FindHeroLevel(script) == 4, "Hero Level: 4 on the encounter beat")
    local bad = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Level: very hard" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#bad.warnings > 0 and bad.beats[1].setup[1].kind == "unknown" and EncounterScript.FindHeroLevel(bad) == 1, "a Level line with no Level warns and leaves Level 1")
end)()

--- "Minimum Victories:" under "# Encounter": the Victories heroes count as having in the fight.
;(function()
    local NL = string.char(10)
    local P = EncounterScript.ParseMinimumVictoriesInstruction
    local ins = P("2")
    check(ins ~= nil and ins.kind == "minvictories" and ins.count == 2, "Minimum Victories: 2")
    check((P("3 Victories") or {}).count == 3, "the first number is the count")
    check(P("16") == nil and P("lots") == nil, "out of range or no number is not a count")
    local none = EncounterScript.Parse("# Encounter" .. NL .. NL .. "[[encounter]]" .. NL)
    check(EncounterScript.FindMinimumVictories(none) == 0, "no line means no minimum")
    local script = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Level: 2" .. NL .. "Minimum Victories: 2" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#script.warnings == 0, "a Minimum Victories line parses clean: " .. table.concat(script.warnings, " | "))
    check(EncounterScript.FindMinimumVictories(script) == 2 and EncounterScript.FindHeroLevel(script) == 2, "Minimum Victories: 2 beside Level: 2")
    local bad = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Minimum Victories: some" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#bad.warnings > 0 and EncounterScript.FindMinimumVictories(bad) == 0, "a Minimum Victories line with no number warns")
end)()

--- "Consequence:" under "# Encounter": what happens to a hero who dies.
;(function()
    local NL = string.char(10)
    local P = EncounterScript.ParseConsequenceInstruction
    check((P("Retreat") or {}).consequence == "retreat", "Consequence: Retreat")
    check((P("Death") or {}).consequence == "death", "Consequence: Death")
    check((P("they are lost") or {}).consequence == "lost", "Consequence: they are lost")
    check((P("the hero dies") or {}).consequence == "death", "'dies' reads as Death")
    check(P("retreat or death") == nil and P("nothing") == nil, "two consequences, or none, is not understood")
    local none = EncounterScript.Parse("# Encounter" .. NL .. NL .. "[[encounter]]" .. NL)
    check(EncounterScript.FindConsequence(none) == "retreat", "no Consequence line means Retreat")
    local script = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Consequence: Lost" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#script.warnings == 0, "a Consequence line parses clean: " .. table.concat(script.warnings, " | "))
    check(script.beats[1].setup[1].kind == "consequence" and EncounterScript.FindConsequence(script) == "lost", "Consequence: Lost on the encounter beat")
    local alias = EncounterScript.Parse("# Encounter" .. NL .. NL .. "If a hero dies: Death" .. NL .. NL .. "[[encounter]]" .. NL)
    check(EncounterScript.FindConsequence(alias) == "death", "'If a hero dies:' is the same line")
    local bad = EncounterScript.Parse("# Encounter" .. NL .. NL .. "Consequence: sad" .. NL .. NL .. "[[encounter]]" .. NL)
    check(#bad.warnings > 0 and bad.beats[1].setup[1].kind == "unknown" and EncounterScript.FindConsequence(bad) == "retreat", "a Consequence line not understood warns and leaves Retreat")
end)()

--- the validator: a reinforcement island that brings nobody.
;(function()
    --the validator registers its panel when loaded; give it a sink. stub():
    --a plain global assignment here would retype DockablePanel codex-wide.
    local function stub(name, value)
        if rawget(_G, name) == nil then
            rawset(_G, name, value)
        end
    end
    stub("DockablePanel", { Register = function() end })
    dofile("EncounterOfTheWeek/EncounterScriptValidator.lua")

    local script = { parse = EncounterScript.Parse([==[
# Encounter

[[encounter]]

## Reinforcements: The Portal Spews

Arrive: every round from round 2
Enter: the Reinforcements zone

[[encounter:empty]]

[[encounter:missing]]

[[encounter:full]]

## Reinforcements: The Choir

Arrive: round 3

[[encounter:full]]
]==]) }
    local byTag = {
        ["encounter:empty"] = { groups = {} },
        ["encounter:full"] = { groups = { { monsters = { goblin = 2 } }, { monsters = {} } } },
    }
    local function resolve(_, island)
        return byTag[island.tag]
    end
    local problems = EncounterScriptValidator.ReinforcementProblems(script, resolve)
    check(#problems == 2, "two islands bring nobody: " .. table.concat(problems, " | "))
    check(string.find(problems[1], "The Portal Spews", 1, true) ~= nil and string.find(problems[1], "island 1", 1, true) ~= nil
        and string.find(problems[1], "no monsters", 1, true) ~= nil, "an encounter with zero groups is reported: " .. tostring(problems[1]))
    check(string.find(problems[2], "island 2", 1, true) ~= nil and string.find(problems[2], "no encounter", 1, true) ~= nil,
        "an island with no encounter is reported: " .. tostring(problems[2]))
    check(string.find(problems[1], "^line %d+:") ~= nil, "a problem says where: " .. tostring(problems[1]))

    --groups whose rosters are all zero still bring nobody.
    byTag["encounter:empty"] = { groups = { { monsters = { goblin = 0 } } } }
    byTag["encounter:missing"] = byTag["encounter:full"]
    problems = EncounterScriptValidator.ReinforcementProblems(script, resolve)
    check(#problems == 1 and string.find(problems[1], "no monsters", 1, true) ~= nil, "zero-quantity groups count as empty")

    byTag["encounter:empty"] = byTag["encounter:full"]
    check(#EncounterScriptValidator.ReinforcementProblems(script, resolve) == 0, "every island with monsters: no problems")
    check(#EncounterScriptValidator.ReinforcementProblems(nil, resolve) == 0, "no script: no problems")
end)()

--Branching scripts, the parser: named beats, quoted names, the
--remembered-choice conditions, "Only if:", journal headers, beat exits,
--offer exits and the start-only clause.
;(function()
    local function has(list, needle)
        for _, warning in ipairs(list or {}) do
            if string.find(warning, needle, 1, true) then
                return true
            end
        end
        return false
    end

    --named beat headings
    local named = EncounterScript.Parse("# Narrative: The Crossroads\n\n## The Camp\n\nSmoke.\n\n# Montage: The Ambush\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n\n# Encounter: The Fight\n\n[[encounter]]\n")
    check(not has(named.warnings, "Montage: The Ambush"), "a named montage heading is not an unknown beat: " .. tostring(named.warnings[1]))
    check(named.beats[1].kind == "narrative" and named.beats[1].name == "The Crossroads", "named narrative")
    check(named.beats[2].kind == "montage" and named.beats[2].name == "The Ambush", "named montage")
    check(named.beats[3].kind == "encounter" and named.beats[3].name == "The Fight", "named encounter")
    local plain = EncounterScript.Parse("# Montage\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n")
    check(plain.beats[1].kind == "montage" and plain.beats[1].name == nil, "an unnamed beat keeps no name")

    --quoted names are one word
    local tree, problems = EncounterScript.ParseCondition("the party chose \"Fight or flee\"")
    check(#problems == 0 and tree.op == "remembered" and tree.who == "party" and tree.key == "fight or flee", "a quoted 'or' is part of the name")
    tree = EncounterScript.ParseCondition("the party chose \"A\" or the party chose \"B\"")
    check(tree.op == "or" and tree.a.key == "a" and tree.b.key == "b", "an 'or' between quoted names still splits")
    tree = EncounterScript.ParseCondition("the party chose \u{201C}Let her go\u{201D}")
    check(tree.op == "remembered" and tree.key == "let her go", "curly quotes work")
    tree = EncounterScript.ParseCondition("the party chose \"Walk away\" at \"The Camp\"")
    check(tree.op == "remembered" and tree.key == "walk away" and tree.atKey == "camp", "'at' names the section")

    --every new atom parses to a story atom
    local function Atom(text)
        local tree, problems = EncounterScript.ParseCondition(text)
        check(#problems == 0, "parses: " .. text .. " " .. tostring(problems[1]))
        check(EncounterScript.IsStoryAtom(tree), "story atom: " .. text)
        return tree
    end
    check(Atom("a hero chose \"Offer a coin\"").who == "any", "a hero chose")
    check(Atom("every hero chose \"Offer a coin\"").who == "every", "every hero chose")
    check(Atom("most heroes chose \"Offer a coin\"").who == "most", "most heroes chose")
    check(Atom("the party went to \"The Parley\"").op == "wentto", "went to")
    local result = Atom("\"The Ambush\" was a failure")
    check(result.op == "beatresult" and result.key == "ambush" and result.outcome == "failure", "a montage's result")
    local deal = Atom("the party took the \"Yes, but\" deal")
    check(deal.op == "deal" and deal.interest == EncounterScript.NegotiationOfferInterest("Yes, but"), "a deal by its offer")
    check(Atom("5 or more heroes").op == "heroes", "party size")
    check(Atom("there was no fight").op == "nofight", "no fight")
    local partNoFight = Atom("Part 1 ended without a fight")
    check(partNoFight.op == "part" and partNoFight.what == "nofight", "an earlier part without a fight")
    check(EncounterScript.ParseCondition("pc chose \"Look\"").op == "chose", "'PC chose' is still the current turn")

    --evaluating them against a remembered story
    local story = {
        choices = {
            { beat = "The Crossroads", section = "The Camp", mode = "together", option = "Walk in under a white flag",
                picks = { ["Walk in under a white flag"] = 2, ["Circle round"] = 1 }, asked = 3 },
            { beat = "The Shrine", section = "The Shrine", mode = "individual",
                picks = { ["Offer a coin"] = 2, ["Walk past"] = 2 }, asked = 4 },
        },
        path = { "The Crossroads", "The Parley" },
        beatResults = { ambush = "failure" },
        deals = { { beat = "Skrag", offer = "Yes, but", interest = EncounterScript.NegotiationOfferInterest("Yes, but") } },
        heroCount = 4,
        fought = false,
        parts = { [1] = { outcome = "total", fought = false } },
    }
    local function Eval(text)
        local tree = EncounterScript.ParseCondition(text)
        return EncounterScript.EvalCondition(tree, function(node) return EncounterScript.EvalStoryAtom(node, story) end)
    end
    check(Eval("the party chose \"Walk in under a white flag\""), "party chose: yes")
    check(not Eval("the party chose \"Circle round\""), "party chose: the losing vote is not the party's choice")
    check(Eval("a hero chose \"Circle round\""), "a hero chose: a single vote counts")
    check(not Eval("the party chose \"Offer a coin\""), "an individual choice is not a party choice")
    check(Eval("a hero chose \"Offer a coin\""), "a hero chose an individual option")
    check(not Eval("every hero chose \"Offer a coin\""), "not every hero")
    check(not Eval("most heroes chose \"Offer a coin\""), "a tie is not most")
    check(Eval("most heroes chose \"Walk in under a white flag\""), "2 of 3 is most")
    check(Eval("the party chose \"Walk in under a white flag\" at \"The Camp\""), "'at' the right section")
    check(not Eval("the party chose \"Walk in under a white flag\" at \"The Shrine\""), "'at' the wrong section")
    check(Eval("the party went to \"The Parley\"") and not Eval("the party went to \"The Ambush\""), "went to")
    check(Eval("\"The Ambush\" was a failure") and not Eval("\"The Ambush\" was a total success"), "a montage's result")
    check(Eval("the party took the \"Yes but\" deal") and not Eval("the party took the \"No, and\" deal"), "a deal, by its offer")
    check(Eval("4 or more heroes") and not Eval("5 or more heroes"), "party size")
    check(Eval("there was no fight"), "no fight yet")
    check(Eval("Part 1 ended without a fight"), "Part 1 had no fight")
    story.fought = true
    check(not Eval("there was no fight"), "a fight happened")

    --"Only if:" under a beat heading, and where it does not belong
    local gated = EncounterScript.Parse("# Montage: The Ambush\n\nOnly if: the party chose \"Circle round\"\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n")
    check(not has(gated.warnings, "Only if"), "Only if under a beat heading is clean: " .. tostring(gated.warnings[1]))
    check(gated.beats[1].playIf ~= nil and gated.beats[1].playIf.op == "remembered", "the beat is gated")
    local misplaced = EncounterScript.Parse("# Narrative\n\n## The Camp\n\nOnly if: there was no fight\n\nSmoke.\n")
    check(has(misplaced.warnings, "only works directly under a beat heading"), "Only if inside a section warns")
    check(misplaced.beats[1].playIf == nil, "and gates nothing")

    --journals: a header gates every beat in the journal; a lone beat takes
    --the journal's name; journal and beat conditions both hold.
    local docs = {
        root = { id = "root", name = "Mill Road", text = "[The Crossroads]\n\n[The Ambush]\n\n[The Fight]\n" },
        ["The Crossroads"] = { id = "c", name = "The Crossroads", text = "# Narrative\n\n## The Camp\n\nChoose together: How?\n\n### Walk in under a white flag\n\nGo to: The Fight\n\n### Circle round\n\nGo to: The Ambush\n" },
        ["The Ambush"] = { id = "a", name = "The Ambush", text = "Only if: the party chose \"Circle round\"\n\n# Montage\n\nOnly if: 3 or more heroes\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n\nGo to: The Fight\n" },
        ["The Fight"] = { id = "f", name = "The Fight", text = "# Encounter\n\nWhen there was no fight: +1 malice\n\n[[encounter]]\n\nGo to: Conclusion\n" },
    }
    local expansion = EncounterScript.ExpandIncludes(docs.root, function(target) return docs[target] end)
    check(#expansion.spans == 3, "three journal spans")
    local branched = EncounterScript.ParseExpanded(expansion, "root")
    check(#branched.beats == 3, "three beats: " .. #branched.beats)
    local crossroads, ambush, fight = branched.beats[1], branched.beats[2], branched.beats[3]
    check(crossroads.name == "The Crossroads" and ambush.name == "The Ambush" and fight.name == "The Fight", "lone beats take their journal's names")
    check(ambush.playIf ~= nil and ambush.playIf.op == "and" and ambush.playIf.a.op == "remembered" and ambush.playIf.b.op == "heroes", "journal and beat conditions both hold")
    check(#ambush.playIfParts == 2, "both conditions are listed")
    check(crossroads.playIf == nil and fight.playIf == nil, "ungated beats play")
    check(ambush.exit ~= nil and ambush.exit.name == "The Fight", "the montage's exit")
    check(fight.exit ~= nil and fight.exit.name == "Conclusion", "the fight's exit")
    check(not has(branched.warnings, "unknown setup") and not has(branched.warnings, "Go to"), "Go to lines read cleanly: " .. tostring(branched.warnings[1]))
    local camp = crossroads.sections[1]
    check(camp.options[1].route.name == "The Fight" and camp.options[2].route.name == "The Ambush", "options route to beats by name")

    --a journal's header works with no blank line before its heading too.
    local tight = {
        root = { id = "root", name = "Root", text = "# Montage: A\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n\n[J]\n" },
        J = { id = "j", name = "J", text = "Only if: 5 or more heroes\n# Montage: B\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n" },
    }
    local tightParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(tight.root, function(target) return tight[target] end), "root")
    check(tightParse.beats[2].playIf ~= nil and tightParse.beats[1].playIf == nil, "a header right above the heading gates the journal's beat")
    check(not has(tightParse.warnings, "only works directly under"), "and is not called misplaced")

    --a journal of beats linked from inside a section warns; a journal of
    --montage entries linked into a beat (the builder's sub-documents) does not.
    local inside = {
        root = { id = "root", name = "Root", text = "# Narrative\n\n## The Camp\n\nSmoke.\n[Branch]\n" },
        Branch = { id = "b", name = "Branch", text = "# Montage\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n" },
    }
    local insideParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(inside.root, function(target) return inside[target] end), "root")
    check(has(insideParse.warnings, "This journal link is inside the section 'The Camp'"), "a journal of beats inside a section")
    local entries = {
        root = { id = "root", name = "Root", text = "# Montage\n\n## Opportunity: X\n\n[Entry]\n" },
        Entry = { id = "e", name = "Entry", text = "### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n" },
    }
    local entriesParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(entries.root, function(target) return entries[target] end), "root")
    check(not has(entriesParse.warnings, "This journal link"), "a sub-document of entries is fine")
    local headerOnly = {
        root = { id = "root", name = "Root", text = "# Montage\n\n## Opportunity: X\n\n[Entry]\n" },
        Entry = { id = "e", name = "Entry", text = "Only if: there was no fight\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n" },
    }
    local headerParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(headerOnly.root, function(target) return headerOnly[target] end), "root")
    check(has(headerParse.warnings, "does nothing: that journal has no beat heading"), "a journal header with no beat warns")

    --negotiation exits: a "|Go to:" under an offer, a plain "Go to:" for the beat
    local negotiation = EncounterScript.Parse("# Negotiation: Skrag\n\nAttitude: Suspicious\n\n## Motivation: Greed\n\n## Pitfall: Justice\n\n## Argument: Cut\nAppeals: Greed\n|Test: Presence (Persuade)\n\n## Offer: Yes, but\nYou may cross.\n|Go to: Conclusion\n\n## Offer: No, and\nHe bars the bridge.\n|+3 malice\n\nGo to: The Fight\n\n# Encounter: The Fight\n\n[[encounter]]\n")
    local skrag = negotiation.beats[1]
    check(skrag.name == "Skrag", "a negotiation keeps its name")
    check(skrag.offers[4] ~= nil and skrag.offers[4].exit ~= nil and skrag.offers[4].exit.name == "Conclusion", "an offer's exit")
    check(#skrag.offers[4].effects == 0, "the Go to is not an effect")
    check(skrag.exit ~= nil and skrag.exit.name == "The Fight", "the negotiation's own exit")
    check(not has(negotiation.warnings, "Go to"), "negotiation Go to lines are clean: " .. tostring(negotiation.warnings[1]))

    --an exit that names no beat is an error; Conclusion and Defeat are ends
    local typo = EncounterScript.Parse("# Montage\n\nGo to: The Fihgt\n\n# Encounter: The Fight\n\n[[encounter]]\n\nGo to: Defeat\n")
    check(has(typo.warnings, "Go to: 'The Fihgt' does not match any beat."), "for a typo")
    check(not has(typo.warnings, "'Defeat' does not match"), "Defeat is an end, not a beat")

    --the start-only clause replaces the Start zone; the old clause adds one
    local only = EncounterScript.ParseEffects("the heroes start only in the Ridge zone")[1]
    check(only.kind == "startzone" and only.only == true and only.zone == "ridge", "start only in a zone")
    local only2 = EncounterScript.ParseEffects("the Ridge zone is the only starting area")[1]
    check(only2.kind == "startzone" and only2.only == true, "the only starting area")
    local also = EncounterScript.ParseEffects("the Start2 zone becomes a starting area")[1]
    check(also.kind == "startzone" and not also.only, "the add clause is unchanged")
end)()

--Branching scripts: the beat graph (NextBeat, BeatPaths) and the checks
--that run on it.
;(function()
    local function has(list, needle)
        for _, warning in ipairs(list or {}) do
            if string.find(warning, needle, 1, true) then
                return true
            end
        end
        return false
    end
    local MONTAGE_BODY = "## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n\n"
    local NEGOTIATION_BODY = "Attitude: Suspicious\n\n## Motivation: Greed\n\n## Pitfall: Justice\n\n## Argument: Cut\nAppeals: Greed\n|Test: Presence (Persuade)\n\n## Offer: Yes, but\nYou may cross.\n|Go to: Conclusion\n\n## Offer: No, and\nHe bars the bridge.\n|+3 malice\n\n"
    local CROSSROADS = "# Narrative: The Crossroads\n\n## The Camp\n\nChoose together: How?\n\n### Walk in under a white flag\n\nGo to: The Parley\n\n### Circle round\n\nGo to: The Ambush\n\n"
    local function Script(parleyExit, ambushExit, tail)
        return CROSSROADS
            .. "# Negotiation: The Parley\n\n" .. NEGOTIATION_BODY .. (parleyExit or "")
            .. "# Montage: The Ambush\n\n" .. MONTAGE_BODY .. (ambushExit or "")
            .. "# Encounter: The Fight\n\n[[encounter]]\n\n" .. (tail or "")
    end

    --a vote between a parley and an ambush: three ways through, one peaceful
    local example = EncounterScript.Parse(Script("Go to: The Fight\n\n", "Go to: The Fight\n\n"))
    check(#example.errors == 0, "the example has no errors: " .. tostring(example.errors[1]))
    check(EncounterScript.ScriptBranches(example), "it branches")
    local CROSS, PARLEY, AMBUSH, FIGHT = 1, 2, 3, 4
    check(EncounterScript.ResolveBeatTarget(example, "the ambush") == AMBUSH and EncounterScript.ResolveBeatTarget(example, "Conclusion") == "conclusion", "targets resolve")
    check(EncounterScript.NextBeat(example, CROSS, { key = "ambush" }, {}) == AMBUSH, "a Go to lands on its beat")
    check(EncounterScript.NextBeat(example, PARLEY, "Conclusion", {}) == "conclusion", "Go to: Conclusion ends the part")
    check(EncounterScript.NextBeat(example, CROSS, nil, {}) == PARLEY, "no Go to runs on")
    check(EncounterScript.NextBeat(example, FIGHT, nil, {}) == nil, "past the last beat: the script has run out")
    check(EncounterScript.NextBeat(example, CROSS, "Nowhere", {}) == PARLEY, "a target naming nothing runs on")
    local crossExits = EncounterScript.BeatExits(example, CROSS)
    check(#crossExits.gotos == 2 and not crossExits.falls, "the vote leaves only by its two routes")
    local parleyExits = EncounterScript.BeatExits(example, PARLEY)
    check(#parleyExits.gotos == 2 and not parleyExits.falls, "the parley: a deal to Conclusion, else The Fight")
    local walk = EncounterScript.BeatPaths(example)
    check(#walk.paths == 3 and not walk.truncated and #walk.loops == 0, "three paths: " .. #walk.paths)
    local described = {}
    for _, path in ipairs(walk.paths) do
        described[EncounterScript.DescribeBeatPath(example, path) .. " | " .. path.ending] = path
    end
    check(described["The Crossroads -> The Parley | conclusion"] ~= nil, "the peaceful path")
    check(described["The Crossroads -> The Parley -> The Fight | end"] ~= nil, "the parley gone wrong")
    check(described["The Crossroads -> The Ambush -> The Fight | end"] ~= nil, "the ambush")
    check(has(example.warnings, "The path The Crossroads -> The Parley ends without a fight"), "the fightless path is pointed out")
    check(not has(example.warnings, "runs on into") and not has(example.warnings, "No path reaches"), "no leak, nothing unreachable")

    --"Only if:" skips a beat when its condition is false
    local gated = EncounterScript.Parse("# Montage: A\n\n" .. MONTAGE_BODY .. "# Montage: B\n\nOnly if: the party chose \"Look\"\n\n" .. MONTAGE_BODY .. "# Encounter: C\n\n[[encounter]]\n")
    local chose = { choices = { { section = "X", mode = "together", option = "Look", picks = { Look = 1 }, asked = 1 } } }
    check(EncounterScript.NextBeat(gated, 1, nil, chose) == 2, "Only if true: B plays")
    check(EncounterScript.NextBeat(gated, 1, nil, {}) == 3, "Only if false: B is skipped")
    check(#EncounterScript.BeatPaths(gated).paths == 2, "a gated beat makes two paths")

    --a forgotten Go to runs on into the other choice
    local leak = EncounterScript.Parse(Script("", "Go to: The Fight\n\n"))
    check(has(leak.warnings, "'The Parley' runs on into 'The Ambush', the other choice at 'The Crossroads'. Did you forget a Go to?"), "the leak")

    --a Go to back to an earlier beat is an error
    local loop = EncounterScript.Parse(Script("Go to: The Fight\n\n", "Go to: The Crossroads\n\n"))
    check(has(loop.errors, "'The Ambush' goes back to 'The Crossroads': a script may only go forward."), "the loop is an error")

    --two fights on one path (only checked in a branching script)
    local twoFights = EncounterScript.Parse(Script("Go to: The Fight\n\n", "Go to: The Fight\n\n", "# Encounter: The Boss\n\n[[encounter]]\n"))
    check(has(twoFights.errors, "Two fights on one path are not supported yet: 'The Fight' and 'The Boss'."), "two fights")
    local linear = EncounterScript.Parse("# Montage\n\n" .. MONTAGE_BODY .. "# Encounter\n\n[[encounter]]\n\n# Encounter\n\n[[encounter]]\n")
    check(#linear.errors == 0 and not has(linear.warnings, "Two fights"), "an old linear two-fight script plays as before")

    --a beat no path reaches
    local unreachable = EncounterScript.Parse(Script("Go to: The Fight\n\n", "Go to: The Fight\n\n", "Go to: Conclusion\n\n# Montage: Side Room\n\n" .. MONTAGE_BODY))
    check(has(unreachable.warnings, "No path reaches 'Side Room'."), "unreachable")

    --every version of a beat gated
    local allGated = EncounterScript.Parse("# Montage: A\n\nOnly if: 5 or more heroes\n\n" .. MONTAGE_BODY .. "# Montage: B\n\nOnly if: 4 or fewer heroes\n\n" .. MONTAGE_BODY .. "# Encounter: C\n\n[[encounter]]\n")
    check(has(allGated.warnings, "'A' and 'B' may both be skipped"), "all versions gated")
    local lastOpen = EncounterScript.Parse("# Montage: A\n\nOnly if: 5 or more heroes\n\n" .. MONTAGE_BODY .. "# Montage: B\n\n" .. MONTAGE_BODY .. "# Encounter: C\n\n[[encounter]]\n")
    check(not has(lastOpen.warnings, "may both be skipped"), "the last version open is fine")

    --remembered choices must name an option, and name it once
    local badOption = EncounterScript.Parse(CROSSROADS .. "# Montage: The Ambush\n\nOnly if: the party chose \"Nope\"\n\n" .. MONTAGE_BODY .. "# Montage: The Parley\n\n" .. MONTAGE_BODY)
    check(has(badOption.errors, "\"Nope\" is not an option in this part."), "no such option")
    local twice = EncounterScript.Parse("# Narrative: N\n\n## Camp\n\nChoose together: ?\n\n### Rest\n\n### Go\n\n## Shrine\n\nChoose together: ?\n\n### Rest\n\n### Pray\n\n# Montage: M\n\nOnly if: the party chose \"Rest\"\n\n" .. MONTAGE_BODY)
    check(has(twice.warnings, "\"Rest\" is an option in 'Camp' and 'Shrine'. Add at \"<section>\" to say which."), "ambiguous option")
    local qualified = EncounterScript.Parse("# Narrative: N\n\n## Camp\n\nChoose together: ?\n\n### Rest\n\n### Go\n\n## Shrine\n\nChoose together: ?\n\n### Rest\n\n### Pray\n\n# Montage: M\n\nOnly if: the party chose \"Rest\" at \"Shrine\"\n\n" .. MONTAGE_BODY)
    check(not has(qualified.warnings, "is an option in") and #qualified.errors == 0, "'at' settles it")

    --names used twice, and names kept for endings
    local clash = EncounterScript.Parse(CROSSROADS .. "# Montage: The Camp\n\n" .. MONTAGE_BODY .. "# Montage: The Parley\n\n" .. MONTAGE_BODY .. "# Montage: The Ambush\n\n" .. MONTAGE_BODY)
    check(has(clash.errors, "The name 'The Camp' is used twice (a beat, a section of 'The Crossroads')."), "a beat and a section share a name")
    local dupBeats = EncounterScript.Parse("# Montage: Twin\n\n" .. MONTAGE_BODY .. "# Montage: Twin\n\n" .. MONTAGE_BODY)
    check(has(dupBeats.errors, "The name 'Twin' is used twice (a beat, a beat)."), "two beats share a name")
    local reserved = EncounterScript.Parse("# Montage: Conclusion\n\n" .. MONTAGE_BODY)
    check(has(reserved.errors, "A beat cannot be named 'Conclusion'."), "a reserved name")

    --Defeat after a won fight
    local afterFight = EncounterScript.Parse("# Montage: A\n\nOnly if: 5 or more heroes\n\n" .. MONTAGE_BODY .. "# Encounter: F\n\n[[encounter]]\n\n# Montage: After\n\n" .. MONTAGE_BODY .. "Go to: Defeat\n")
    check(has(afterFight.errors, "After the fight, Go to: Defeat cannot change how the part ended."), "Defeat after the fight")

    --one fork mixing End with an ending
    local mixed = EncounterScript.Parse("# Narrative: N\n\n## Gate\n\nChoose together: ?\n\n### Leave\n\nGo to: Conclusion\n\n### Stay\n\nGo to: End\n\n# Encounter: F\n\n[[encounter]]\n")
    check(has(mixed.warnings, "'Gate' mixes Go to: End (carry on) with Go to: Conclusion (end the part). Is that meant?"), "End mixed with Conclusion")
    check(#EncounterScript.BeatPaths(mixed).paths == 2, "leave ends the part, stay runs on to the fight")

    --a narrative leaves for another beat by an option's route, a
    --section's exit or a result's "go to"; routes inside it do not leave.
    local leaving = EncounterScript.Parse("# Narrative: Road\n\n## Fork\n\nChoose together: ?\n\n### Talk\n\nGo to: Parley\n\n### Wait\n\nGo to: Camp\n\n### Run\n\nGo to: Conclusion\n\n## Camp\n\nA fire.\n\nGo to: The Fight\n\n## Ditch\n\n### Sneak\n\n|Sneak: Agility (Sneak)\n|go to The Fight\n|You stay hidden.\n|You stay hidden.\n\n# Montage: Parley\n\n" .. MONTAGE_BODY .. "Go to: The Fight\n\n# Encounter: The Fight\n\n[[encounter]]\n")
    local road = leaving.beats[1]
    local fork, camp, ditch = road.sections[1], road.sections[2], road.sections[3]
    check(road.leavesTo ~= nil and road.leavesTo["parley"] and road.leavesTo["fight"] and road.leavesTo["conclusion"], "the beats a narrative leaves for")
    check((EncounterScript.GauntletLeave(road, fork, fork.options[1], {}) or {}).key == "parley", "an option's route to a beat leaves")
    check(EncounterScript.GauntletLeave(road, fork, fork.options[2], {}) == nil, "a route to a section stays")
    check((EncounterScript.GauntletLeave(road, fork, fork.options[3], {}) or {}).key == "conclusion", "Go to: Conclusion leaves")
    check((EncounterScript.GauntletLeave(road, camp, camp.options[1], {}) or {}).key == "fight", "a section's own exit to a beat leaves")
    local sneak = ditch.options[1]
    check((EncounterScript.GauntletLeave(road, ditch, sneak, sneak.roll.effects[1]) or {}).key == "fight", "a result's go to a beat leaves")
    check(EncounterScript.GauntletLeave(road, ditch, sneak, sneak.roll.effects[2]) == nil, "another result runs on")
    check(EncounterScript.NextBeat(leaving, 1, EncounterScript.GauntletLeave(road, fork, fork.options[1], {}), {}) == 2, "the host lands on the beat left for")

    --a "Go to:" back to an earlier beat is blamed on the beat that has it,
    --with or without a loop, and does not make the other beats unreachable.
    local backward = EncounterScript.Parse("# Montage: A\n\n" .. MONTAGE_BODY .. "Go to: C\n\n# Montage: B\n\n" .. MONTAGE_BODY .. "Go to: Conclusion\n\n# Encounter: C\n\n[[encounter]]\n\nGo to: B\n")
    check(has(backward.errors, "'C' goes back to 'B': a script may only go forward."), "the backward jump is on C")
    check(not has(backward.errors, "'B' goes back"), "B is not blamed")
    check(not has(backward.warnings, "No path reaches"), "a backward jump does not hide the other beats")

    --a beat named after its journal is not checked as if the author named it
    local journalNamed = {
        root = { id = "root", name = "Root", text = "[The Shrine]\n\n# Encounter: F\n\n[[encounter]]\n" },
        ["The Shrine"] = { id = "s", name = "The Shrine", text = "# Narrative\n\n## The Shrine\n\nA shrine.\n" },
    }
    local journalNamedParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(journalNamed.root, function(target) return journalNamed[target] end), "root")
    check(journalNamedParse.beats[1].name == "The Shrine" and #journalNamedParse.errors == 0, "a journal named like its section is fine: " .. tostring(journalNamedParse.errors[1]))
    local endingNamed = {
        root = { id = "root", name = "Root", text = "[Conclusion]\n\n# Encounter: F\n\n[[encounter]]\n" },
        Conclusion = { id = "c", name = "Conclusion", text = "# Narrative\n\n## Outro\n\nThe end.\n" },
    }
    local endingNamedParse = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(endingNamed.root, function(target) return endingNamed[target] end), "root")
    check(endingNamedParse.beats[1].name == nil and #endingNamedParse.errors == 0, "a journal named after an ending gives its beat no name")

    --running on into the fight is how branches meet again: no warning
    local rejoin = EncounterScript.Parse("# Narrative: Cross\n\n## Fork\n\nChoose together: ?\n\n### Flag\n\nGo to: The Fight\n\n### Circle\n\nGo to: The Ambush\n\n# Montage: The Ambush\n\n" .. MONTAGE_BODY .. "# Encounter: The Fight\n\n[[encounter]]\n")
    check(not has(rejoin.warnings, "runs on into"), "a detour that runs on into the fight is fine")

    --"went to" and "was a failure" must name a beat, and a montage
    local badBeat = EncounterScript.Parse("# Montage: A\n\n" .. MONTAGE_BODY .. "# Encounter: F\n\nOnly if: the party went to \"Aa\" or \"F\" was a failure\n\n[[encounter]]\n")
    check(has(badBeat.errors, "No beat is named 'Aa'."), "went to a beat that does not exist")
    check(has(badBeat.errors, "'F' is not a montage, so it has no result."), "a result of a beat that is not a montage")

    --"Only if:" under a round heading is not the beat's, and lines after an
    --"Only if:" keep their own line numbers
    local roundGate = EncounterScript.Parse("# Montage: A\n\n## Round 1\n\nOnly if: 5 or more heroes\n\n## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n")
    check(roundGate.beats[1].playIf == nil and has(roundGate.warnings, "only works directly under a beat heading"), "Only if under a round is misplaced")
    local numbered = EncounterScript.Parse("# Montage: A\n\nOnly if: 5 or more heroes\nGo to: Nowhere\n\n" .. MONTAGE_BODY)
    check(has(numbered.errors, "line 4: Go to: 'Nowhere'"), "the Go to keeps its own line number: " .. tostring(numbered.errors[1]))

    --errors keep their document names through ParseExpanded
    local docs = {
        root = { id = "root", name = "Root", text = "[Loop]\n" },
        Loop = { id = "l", name = "Loop", text = "# Montage: A\n\n" .. MONTAGE_BODY .. "# Montage: B\n\n" .. MONTAGE_BODY .. "Go to: A\n" },
    }
    local expanded = EncounterScript.ParseExpanded(EncounterScript.ExpandIncludes(docs.root, function(target) return docs[target] end), "root")
    check(#expanded.errors == 1 and string.find(expanded.errors[1], "^'Loop' line") ~= nil, "an error names its journal: " .. tostring(expanded.errors[1]))
end)()

--Branching scripts: the validator's path list (the validator was loaded above).
;(function()
    local body = "## Opportunity: X\n\n### Look\n\n|Look: Reason (Search)\n|a\n|b\n|c\n\n"
    local branching = EncounterScript.Parse("# Narrative: Road\n\n## Fork\n\nChoose together: ?\n\n### Talk\n\nGo to: Conclusion\n\n### Fight\n\nGo to: The Fight\n\n### Flee\n\nGo to: Defeat\n\n# Encounter: The Fight\n\n[[encounter]]\n")
    local rows = EncounterScriptValidator.BeatPathRows(branching)
    local texts = {}
    for _, row in ipairs(rows) do
        texts[#texts + 1] = row.text
    end
    local all = table.concat(texts, "\n")
    check(rows[1] ~= nil and rows[1].text == "Paths", "the path list has its heading")
    check(#rows == 4, "a heading and three paths: " .. all)
    check(string.find(all, "Road (no fight)", 1, true) ~= nil, "the talk path is tagged (no fight)")
    check(string.find(all, "Road (defeat)", 1, true) ~= nil, "the flee path is tagged (defeat)")
    check(string.find(all, "Road -> The Fight\n", 1, true) ~= nil or string.find(all, "Road -> The Fight$") ~= nil, "the fight path is untagged")
    local linear = EncounterScript.Parse("# Montage\n\n" .. body .. "# Encounter\n\n[[encounter]]\n")
    check(#EncounterScriptValidator.BeatPathRows(linear) == 0, "a linear script lists no paths")
end)()

--"Consequence in <Mode> Mode:" lines override the plain Consequence line in that mode.
;(function()
    local parsed = EncounterScript.Parse([==[
# Encounter
Consequence: Retreat
Consequence in Challenge Mode: Death
Consequence in Deadly Mode: Lost
Consequence in Heroic Mode: Lost

[[encounter]]
]==])
    check(EncounterScript.FindConsequence(parsed, "normal") == "retreat", "normal mode reads the plain line")
    check(EncounterScript.FindConsequence(parsed, "challenge") == "death", "challenge mode reads its own line")
    local deadly, fromModeLine = EncounterScript.FindConsequence(parsed, "deadly")
    check(deadly == "lost" and fromModeLine == true, "deadly mode reads its own line")
    check(EncounterScript.FindConsequence(parsed) == "retreat", "no mode: the plain line")
    local ok, mode = EncounterScript.ConsequenceLabel("If a hero dies in Challenging Mode")
    check(ok and mode == "challenge", "label aliases and 'challenging' work")
    check(EncounterScript.ConsequenceLabel("Consequence in Heroic Mode") == false, "an unknown mode is not a consequence label")
end)()

--"If the consequence is <X>:" picks Defeat / Conclusion text by what a fallen hero meets.
;(function()
    local node = EncounterScript.ParseStoryAtom("the consequence is lost")
    check(node ~= nil and node.op == "consequence" and node.consequence == "lost", "consequence atom parses")
    check(EncounterScript.ParseStoryAtom("the consequence is soup") == nil, "an unknown consequence is not an atom")
    local blocks = EncounterScript.ParseStoryBlocks([==[
If the consequence is Retreat:
You limp home.
Otherwise, if the consequence is Death:
The moor claims you.
Otherwise:
The skull drinks your souls.
End]==], function() end)
    check(blocks ~= nil, "consequence conditions open story blocks")
    check(EncounterScript.ResolveStoryBlocks(blocks, { consequence = "retreat" }) == "You limp home.", "retreat branch")
    check(EncounterScript.ResolveStoryBlocks(blocks, { consequence = "death" }) == "The moor claims you.", "death branch")
    check(EncounterScript.ResolveStoryBlocks(blocks, { consequence = "lost" }) == "The skull drinks your souls.", "lost falls to Otherwise")
end)()

--- combat narration --------------------------------------------------------
;(function()
    --a moment, or {} when the text is none (Raw keeps the nil).
    local Raw = EncounterScript.ParseNarrationEvent
    ---@return table
    local function P(text) return Raw(text) or {} end
    local e = P("The Zombies move and use Clobber and Clutch.")
    check(e ~= nil and e.kind == "use" and e.names[1] == "zombies" and e.ability == "Clobber and Clutch" and e.moved == true, "moves and uses")
    e = P("Decrepit Skeletons use Bone Bow without moving")
    check(e ~= nil and e.kind == "use" and e.ability == "Bone Bow" and e.moved == false, "uses ... without moving")
    e = P("A monster uses their Bone Shards")
    check(e ~= nil and e.kind == "use" and e.names == nil and e.ability == "Bone Shards" and e.moved == nil, "any monster, 'their' dropped")
    e = P("The Skeleton spends Malice on Dread March")
    check(e ~= nil and e.kind == "use" and e.malice == true and e.ability == "Dread March", "spends Malice on X")
    check(P("A monster uses Malice").kind == "malice" and P("Zombies spend malice").kind == "malice", "plain Malice")
    check(P("The Lich uses a villain action").kind == "villain", "villain action")
    check(P("Zombie or Skeleton acts").kind == "act" and #P("Zombie or Skeleton acts").names == 2, "two names")
    check(P("The zombies charge").kind == "charge" and P("A monster advances").kind == "advance", "charge / advance")
    check(P("Zombies attack").kind == "attack" and P("A zombie moves").kind == "move", "attack / move")
    check(P("The goblins flee").kind == "retreat", "retreat")
    check(P("A Zombie is winded").kind == "winded" and P("A Zombie is destroyed").kind == "destroyed", "winded / destroyed")
    check(P("The fight begins").kind == "fightstart" and P("The monsters' first turn").kind == "firstturn", "fight moments")
    e = P("Round 3 begins")
    check(e.kind == "round" and e.round == 3 and P("Each round begins").round == nil, "rounds")
    check(P("Half the monsters are destroyed").kind == "half" and P("One monster remains").kind == "oneleft", "half / one left")
    check(P("The captain is destroyed").kind == "captain" and P("The captain is destroyed").minionsRemain == nil, "captain")
    e = P("The captain is destroyed while minions remain")
    check(e.kind == "captain" and e.minionsRemain == true and P("The captain falls while its squad remains").minionsRemain == true, "captain while minions remain")
    check(P("Reinforcements arrive").kind == "reinforcements" and P("The Golden Hand arrive").reinforcements == "Golden Hand", "reinforcements")
    e = P("The last Zombie is destroyed")
    check(e.kind == "lastdestroyed" and e.names[1] == "zombie" and P("The last monster is destroyed").names == nil, "last one")
    check(P("A hero is winded").kind == "herowinded" and P("A hero is dying").kind == "herodying" and P("A hero dies").kind == "herodies", "heroes")
    check(Raw("A hero sings") == nil and Raw("The moon rises") == nil and Raw("") == nil, "nonsense is no moment")

    --every moment the builder writes reads back the same.
    local samples = {
        { kind = "firstturn" }, { kind = "fightstart" }, { kind = "round" }, { kind = "round", round = 2 },
        { kind = "half" }, { kind = "oneleft" }, { kind = "captain" }, { kind = "captain", minionsRemain = true }, { kind = "reinforcements" },
        { kind = "reinforcements", reinforcements = "Golden Hand" },
        { kind = "herowinded" }, { kind = "herodying" }, { kind = "herodies" },
        { kind = "lastdestroyed" }, { kind = "lastdestroyed", names = { "Zombie" } },
        { kind = "use", ability = "Bone Bow" }, { kind = "use", names = { "Zombie" }, ability = "Clobber", moved = true },
        { kind = "use", ability = "Bone Bow", moved = false }, { kind = "use", ability = "Dread March", malice = true },
    }
    for _, ev in ipairs(EncounterScript.NARRATION_EVENTS) do
        samples[#samples + 1] = { kind = ev.kind, names = ev.monster and { "Decrepit Skeleton" } or nil, ability = ev.ability and "Bone Bow" or nil }
        if ev.monster then
            samples[#samples + 1] = { kind = ev.kind, ability = ev.ability and "Bone Bow" or nil }
        end
    end
    for _, ev in ipairs(samples) do
        local text = EncounterScript.NarrationEventText(ev)
        local back = P(text)
        check(back.kind == ev.kind, "round trip kind: " .. text)
        check(back.ability == ev.ability and back.round == ev.round and back.reinforcements == ev.reinforcements
            and back.moved == ev.moved and (back.malice == true) == (ev.malice == true)
            and (back.minionsRemain == true) == (ev.minionsRemain == true), "round trip fields: " .. text)
        check((back.names == nil) == (ev.names == nil) and (ev.names == nil or back.names[1] == string.lower(ev.names[1])), "round trip names: " .. text)
    end

    ---@return table
    local function R(text) return EncounterScript.ParseNarrationRepeat(text) or {} end
    check(R("once").kind == "once" and R("every time").kind == "always" and R("once per round").kind == "round", "repeat words")
    check(R("twice").kind == "times" and R("twice").times == 2 and R("up to 3 times").times == 3, "repeat counts")
    check(EncounterScript.ParseNarrationRepeat("whenever") == nil, "unknown repeat")
    for _, r in ipairs({ { kind = "once" }, { kind = "always" }, { kind = "round" }, { kind = "times", times = 2 }, { kind = "times", times = 3 } }) do
        local back = R(EncounterScript.NarrationRepeatText(r))
        check(back.kind == r.kind and back.times == r.times, "repeat round trip " .. r.kind)
    end

    local text = [==[
# Encounter

[[encounter]]

## Narration: Zombies Charge

When: The Zombies move and use Clobber and Clutch
Narrate: "The zombies lurch forward."
Narrate: "Rotting hands reach for you."
Repeat: twice

## Narration

When: The fight begins
Narrate: The dead stir.

## Narration: Broken

When: the moon rises
Repeat: whenever

## Reinforcements: More Dead

Arrive: round 3
Enter: the Crypt zone

[[encounter]]
]==]
    local parse = EncounterScript.Parse(text)
    local b = parse.beats[1]
    check(b.kind == "encounter" and #b.narrations == 3, "three narrations: " .. tostring(b.narrations and #b.narrations))
    local n = b.narrations[1]
    check(n.name == "Zombies Charge" and n.id == "nr1-zombies-charge", "name and id: " .. tostring(n.id))
    check(n.event.kind == "use" and n.event.ability == "Clobber and Clutch" and n.event.moved == true, "the When line")
    check(#n.lines == 2 and n.lines[1].text == "The zombies lurch forward." and n.lines[2].line > n.lines[1].line, "two versions, quotes dropped")
    check(n["repeat"].kind == "times" and n["repeat"].times == 2 and n.repeatLine ~= nil, "Repeat: twice")
    local n2 = b.narrations[2]
    check(n2.name ~= "" and n2.event.kind == "fightstart" and n2["repeat"] == nil and n2.lines[1].text == "The dead stir.", "an unnamed narration plays once by default (no Repeat line)")
    check(b.narrations[3].event == nil and #b.reinforcements == 1 and b.reinforcements[1].zone == "Crypt", "a broken narration; the reinforcements after it still parse")
    local warned = { when = false, lines = false, rep = false, good = false }
    for _, w in ipairs(parse.warnings) do
        if string.find(w, "Broken", 1, true) then
            if string.find(w, "moon", 1, true) then warned.when = true end
            if string.find(w, "whenever", 1, true) then warned.rep = true end
            if string.find(w, "Narrate", 1, true) then warned.lines = true end
        end
        if string.find(w, "Zombies Charge", 1, true) then warned.good = true end
    end
    check(warned.when and warned.rep and warned.lines and not warned.good, "a broken narration warns, a complete one does not: " .. table.concat(parse.warnings, " | "))
end)()

print(string.format("encounter_script_test: %d checks passed", passed))
