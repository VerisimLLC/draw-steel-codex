# Encounter of the Week script reference

The script is ordinary journal markdown in the encounter map's **Map Documents**
folder. The parser is `EncounterOfTheWeek/EncounterScript.lua`;
when this file and the parser disagree, the parser wins (and fix this file).

Everything is case-insensitive unless noted. A journal soft break
(shift+enter) counts as a line break.

## Which document is the script

- Candidates: every non-hidden markdown document filed under the encounter
  map's journal folder, sorted by name.
- The first candidate that declares beats (and is not included by another
  document) is the script; a document with explicit `#` beats beats one without.
- **Sub-documents.** A line that is ONLY a link to another journal document --
  `[Name]`, `[:Name]` (embed) or `[label](document:Name)` -- is replaced by that
  document's text before parsing (nested up to 8 deep; cycles warn). A link in
  the middle of a sentence stays a link. Resolution prefers a document in the
  same map folder. Keep sub-documents directly in the Map Documents folder
  (that is what gets published). A sub-document is a "part", never a script
  of its own.
- **Encounter Rules.** A document named `Encounter Rules` in the same folder
  is never a script: it is the players' rules reference for the fight
  (special terrain, objectives, what the villain's tricks do). Once combat
  begins a book button appears in the bottom-left corner of the EotW
  interface, above Journal, and opens it in a read-only reading window. It is
  ordinary journal markdown (images, links and embeds render as in the
  journal) and is published with the map. A series may give one part its own,
  `Encounter Rules: Part 2` (also `- Part 2` or `(Part 2)`), which that part
  shows instead of the general one.
- Warnings name the document they came from (`'Mysterious Cottage' line 29: ...`).
- Rich tags (`[[scene]]`, `[[encounter]]`) stay with the document they are in.

## Top-level sections

`#` headings divide the script. Beats run in document order, unless the
script branches (see "Branching between beats"):

| Heading | What it is |
|---|---|
| `# Narrative` / `# Narrative: <Name>` | a story beat on the stage: sections, choices, votes |
| `# Montage` / `# Montage: <Name>` | a montage of rounds: opportunities and threats, tests |
| `# Negotiation: <NPC>` | a negotiation on the stage: arguments, clues, a deal |
| `# Encounter` / `# Encounter: <Name>` | the fight: setup instructions (traps, bystanders, an extra `Victory:`, `Mark:`, `Parallax:`, `Level:`), then the `[[encounter]]` island, then any `## Reinforcements: <Name>` sections |

Not beats (can sit anywhere, including in a sub-document):

| Heading | What it is |
|---|---|
| `# Town Gate` | backstory shown in town under the encounter choice while a party forms (copied into the module record at publish) |
| `# Conclusion` | story screen after a victory, before "Return to Blackbottom" |
| `# Defeat` | story screen after a defeat |
| `# Delve: <Name>` | a delve entered from a montage option (see Delves) |
| `# Part <n>: <Title>` | marks the document as one part of a series (see Series) |
| `# Results` | a series part's outcome bars and what its outcome does to the story (see "Carrying the story forward") |

Beats after the `# Encounter` (an "Aftermath" narrative, say) play once the
fight is **won**: after the victory screen's Proceed, the stage comes back
with them, and the `# Conclusion` screen (or, in a test, the end of the test)
follows when the last one is done. A defeat skips them and goes straight to
`# Defeat`. Only one fight is played on any path: a second `# Encounter` in
a straight-line script ends the script, and a branching script may hold
several fights as long as no path reaches two (see "Branching between beats").
Their rewards and story effects apply as before the fight, but a series part
has already decided its `# Results` at the victory, so they do not change it.

Any other `#` heading warns and is ignored. A document with no beats but an
`[[encounter]]` island plays as a plain fight.

Story sections: everything up to the next `#` heading, as paragraphs. `##`
headings and `[[tag]]` lines inside are not text, except a `[[scene]]` there
is the section's backdrop.

## Effect clauses (shared by every beat)

Any rules line -- a tier line, a `Consequence:`, a narrative option's `|` line,
a chest row -- is split into **clauses** on `. , ; ! ?`, and each clause is
matched on its own. Quantities: digits, `one`..`ten`, or `a`/`an` (= 1).
Anything unmatched is narrative text (shown, no effect). Recognized clauses
show green in the validator.

`{...}` around a clause: applied but **never shown** to players (stage, roll
dialog, log). Use it for hidden mechanics.

| Write | Effect |
|---|---|
| `you gain 2 Healing Potions` / `each party member gains 1 Healing Potion` | item(s) to the acting hero / every hero. Name = a gear item, trailing `s` tolerated |
| `you lose 5 stamina` / `each party member loses 3 stamina` | damage |
| `you heal 5 stamina` (`regain`, `recover`) / `each party member heals ...` | healing |
| `you gain 5 temporary stamina` / `each party member gains ...` | temporary Stamina (the higher of old and new) |
| `you gain 2 surges` / `[at the start of the next combat] each party member gains 1 surge` | surges, banked and paid when combat starts |
| `your recovery value is increased by 2` / `+2 recovery value` / `each party member's recovery value is increased by 2` | Recovery Value boon until the next respite |
| `you lose a recovery` / `each party member loses two recoveries` / `each party member loses 1d3 recoveries` | recoveries lost (no Stamina back). Dice are rolled on screen by each hero's own player, separately |
| `you gain poison immunity 2` / `each party member gains fire immunity 1` | damage immunity N to that damage type (acid, cold, corruption, fire, holy, lightning, poison, psychic, sonic) until the next respite |
| `+1 hero token` / `you gain 2 hero tokens` / `the party gains 1 hero token` | party Hero Token pool |
| `+2 intelligence` / `the party gains 1 intelligence` | Intelligence pool (needs `Unlock: Intelligence` somewhere; warns otherwise) |
| `+2 malice` / `gain 2 malice` | Director's Malice pool (carries into combat) |
| `Alarm +1` / `Alarm falls by 2` / `raise Alarm by 1` | a story track of a series part (needs `Track: Alarm`; see "Carrying the story forward") |
| `a Wode Hag joins you` / `Wolf joins you` | allied monster (bestiary name), on a free Start tile, controlled by the acting player, fights on the heroes' side |
| `the threat is vanquished` / `you vanquish the threat` | resolves the threat (no consequence) |
| `you begin the encounter surprised` / `you are surprised` | monsters go first; Surprised on every hero (sticky) |
| `you surprise the enemy` / `the enemies are surprised` | heroes go first; monsters Surprised at combat start |
| `you win initiative` / `you lose initiative` | forced initiative, no die |
| `you cannot be surprised` / `the party is immune to surprise` | Surprised withheld from heroes (and lifted); a later surprise still loses initiative |
| `PC is surprised` / `the hero is surprised` / `you alone are surprised` | Surprised on the acting hero only (in an `Everyone rolls:` test, each hero who lands it). Initiative is rolled as normal, unless every creature on the heroes' side ends up surprised: then the monsters go first. `you cannot be surprised` and a fair roll cancel it |
| `the encounter begins with a fair roll` / `you roll for initiative normally` / `you are no longer surprised` | cancels what went AGAINST the party (their Surprised, a lose/surprised outcome); keeps anything in their favour |
| `you know the stamina of goblins` / `the party learns the stamina of every undead` | exact Stamina shown for monsters with that stat-block keyword |
| `reveal traps` / `reveal the trap zones during the next combat` / `traps are revealed` | that zone type becomes visible to players at the encounter beat |
| `unlock Interrogate the Goblin` / `you unlock ...` | a `(Locked)` entry joins the board |
| `you gain an edge on Climb the Cliff` / `the party has a double bane on Sneak Past` | standing edge/bane on that `###` option's test for whoever takes it |
| `the party has a bane on Investigate the Corpse: the body is charred` | the same, with a reason after the colon: the option card shows "Bane: the body is charred" (and the roll chip says it) instead of "Bane: earned at <section>". The reason ends with the clause, so no `. , ; ! ?` in it. Usually braced: `{The party has a bane on X: why}` |
| `the party has a bane on Sense the Spectre: Distracted (you were distracted by the skeletons)` | a short reason with the longer explanation in brackets: the card and roll chip say "Bane: Distracted", and hovering the card line (or the roll chip) shows the bracketed words |
| `roll twice on Tinkerer's Wares` / `roll on Herb Pouch` / `you roll 3 times on X` | rolls the entry's own dice table (see "Dice tables in an entry") that many times on the host and applies each row landed on |
| `your rolled damage is increased by 1` / `+1 to rolled damage` / `each party member's rolled damage is increased by 1` | +N to the damage of every damaging power roll, until the next respite |
| `your maximum Stamina is reduced by 5` / `you lose 5 maximum stamina` / `each party member's maximum stamina is reduced by 5` | Stamina maximum curse, until the next respite |
| `you lose a consumable` / `each party member loses a consumable` | one random consumable item leaves the inventory; a hero carrying none silently loses 1 Recovery instead |
| `one of the fleeing monsters is destroyed` / `you kill one of the fleeing undead` | in a series part: one fewer of the monsters that fled an earlier part joins this part's fight (a random one; see Monsters that fled the last fight below). Usually braced: `{One of the fleeing monsters is destroyed}` |
| `the Start2 zone becomes a starting area` / `you may also start in the Start2 zone` | that zone type joins the Start zone for pre-combat confinement (heroes may stand there before the fight; it is revealed at the encounter beat) |
| `reveal the Treasure Chest object` / `the Treasure Chest object is revealed` | a map object the author left INACTIVE (Object Properties -> deactivate) is switched on at the encounter beat. The word "object" is required |
| `you fail ...`, `you succeed ...`, `nothing happens` | narrative only (recognized, no effect) |

Initiative: the last initiative outcome wins, but surprise overrides it -- a
surprised party always loses the initiative, a surprised enemy always hands it
to the heroes.

Timing words on the boons and curses ("this encounter", "for the rest of the
encounter", "until the next respite") are flavour. Write "of every Dwarf", not
"of dwarves", for a stamina reveal: the keyword is singularised by dropping a
trailing "s", so "dwarves" would become "dwarve".

Prose names (items, monsters) are looked up when the effect applies. Anything
that is not in the core data must ship in the module (tick it when publishing),
or it silently grants nothing for players.

## Montage beats

```
# Montage

[[scene]]

Intro prose: shown in the header for the whole montage (about 7 lines max).

## Round 1
4 Players: -2 Opportunity, -1 Threat
5 Players: -1 Opportunity

## Opportunity: Mysterious Cottage

A cottage sits off the path, smoke curling from its chimney.

---

PC approaches the cottage door.
Witch (Wode Hag) enters
Witch: (in Hyrallic) Who comes knocking?
Witch is alert

### Negotiate with her for aid

PC: Good morrow! We seek help.

|Negotiation Test: Presence (Empathize, Persuade, Lie)
|Unimpressed => You fail
|A small gift => You gain one Healing Potion
|Generous => Each party member gains one Healing Potion
|Edge: You speak Hyrallic

if tier1 then
    Witch: Begone!
else
    Witch: Take these, and go.
end

### Search the garden

|Search Test: Intuition (Search, Alertness)
|Nettles => You lose 3 stamina
|a small find => You gain 1 Healing Potion
|a great find => You gain 1 Healing Potion. +1 hero token

## Threat: Goblin Scouts (Temporary)

Two goblins shadow the party. They will raise the alarm.

### Ambush them

|Ambush Test: Agility (Sneak, Hide)
|They escape and warn the camp. You begin the encounter surprised
|The threat is vanquished
|The threat is vanquished. You surprise the enemy

Consequence: You begin the encounter surprised

## Round 2
...
```

**Rounds.** `## Round N` opens a round. No round heading = one round. Entries
**persist into later rounds** until taken or vanquished (except `(Temporary)`).
Each hero acts once per round: they approach one entry. When everyone has acted
(or nothing is left) the round ends. After the last round, every unvanquished
threat delivers its consequence.

**Entries.** `## Opportunity: <Name>` or `## Threat: <Name>`, with optional tags
in parentheses after the name, in any combination, e.g. `(Locked, Temporary)`:
- `(Required)` -- never removed by party-size scaling.
- `(Locked)` -- hidden until a clause `unlock <Name>` lands; then appears at
  once if its round has come, else when it does. Never scaled away. A locked
  threat that never unlocks has no consequence.
- `(Temporary)` -- gone at the end of the round it appeared in (for a locked
  entry, the round it unlocked). An unvanquished temporary threat pays its
  consequence at that round's end.

Entry body:
- Paragraphs = the card's description.
- `Options:` paragraph = the approach text.
- `Consequence: <clauses>` (threats) = applied at the end if never vanquished.
  A threat without one warns.

**Options and tests.** `### <Option name>` under an entry is a choice. Its test
is a journal power-roll block:

```
|<Test name>: <Characteristic> (<Skill>, <Skill>)
|<tier 1 text: 11 or lower>
|<tier 2 text: 12-16>
|<tier 3 text: 17+>
|<optional 4th line: critical, a natural 19-20>
|<optional rider lines>
```

- Every line starts with `|`. The header needs a space after the colon.
- Exactly one roll per option, and **it must sit under a `###` heading** or it
  is dropped.
- Characteristic: Might, Agility, Reason, Intuition, Presence (a name anywhere
  in the attr text -- a `|Name: X` line naming none is a rule, not a roll).
  The roll is 2d10 + the characteristic; a hero trained in a listed skill adds
  +2 (Skilled).
- **Skill names must match the game's skill list exactly** (e.g. `Track`, not
  "Tracking"; `Handle Animals`). Check with the toolkit.
- **An option with no roll** -- `|` clause lines and no `|Name: Characteristic`
  header -- is taken without a test: its clauses apply at once. Lines above
  its rules are its own scene; lines below are its outcome scene.
- Tier text is clauses (see the table). Make every tier say something.
- **A tier line is a short label plus effects. The narration goes in the
  scene block.** Write `|<Label> => <effects>`, for example
  `|Shaken => {The threat is vanquished}. You lose 1d3 stamina`. The label
  is the teaser players see before the roll. Say what happens in story terms
  in the test's `if tier1 then ... elseif tier2 then ... else ... end` scene
  block. It plays in the central montage box and is written with `PC` and
  the pronoun tokens. Do not put a prose sentence in the tier line. It is
  said a second time next to the scene, and each prose clause is an
  unrecognized-effect warning. Put `{The threat is vanquished}` first, then
  costs (stamina, recoveries, malice), then rewards. A knack version with its
  own roll gets its own scene block. The one exception is a timing phrase
  that belongs to an effect, such as
  `At the start of the next combat, each party member gains 1 surge`.
- **Every test has a critical** (natural 19 or 20). Leave the 4th line out
  and it is built for you: tier 3's full text plus "The party gains an
  additional hero token." Write a 4th line only when a critical should give
  something different. Players never see the critical tier (stage, roll
  dialog, outcome icons) until one is rolled; then the stage reveals it.

**Teasers.** `|<teaser> => <full text>` on a tier line: players see the teaser
until that tier lands; tiers never reached keep their teaser. Only the full
text is parsed for effects.

**Dice tables in an entry.** A table written anywhere in a montage entry (or
delve obstacle) is that entry's own, rolled by a `roll on <name>` clause in
any of its tiers or rows:

```
|Tinkerer's Wares: 1d6
|1-2: You gain 1 Healing Potion
|3: You gain 1 Black Ash Dart
|6: You gain 2 Healing Potions
```

The acting hero's player rolls the dice on screen (one roll per "roll on",
so "roll twice" is two rolls), with the table shown and the landed rows lit;
the party then sees "Tinkerer's Wares: rolled 4" and what the row gave. A
roll nobody makes within 45 seconds is rolled by the host. A hidden
(`{...}`) roll clause is rolled quietly on the host instead. A table header straight after a roll block ends the
roll block (a blank line between them is still tidier). A `roll on` that
names no table of its entry warns.

**Mystery tables.** Add `(Mystery)` after the dice to hide a treasure table's
rows until they are won, like a delve chest:

```
|Grave Goods: 1d6 (Mystery)
|1-3: You gain 1 Healing Potion
|4-6: +1 hero token
```

Rows the party has never landed on read `???` on the dice card; when the dice
land on a new row, it types its prize in. Rows stay known for the rest of the
game. The name stays `Grave Goods`, so `roll on Grave Goods` still finds it.
Leave the tag off tables the players should read before rolling, such as
damage tables. In the montage builder it is the "Mystery" tick box on a table.

**Knacks: riders, secret options, knack versions.** Reward what makes each hero
different. The full vocabulary, the perks the montage plays by their real
rules, and the authoring STANDARD are in `EncounterOfTheWeek/KNACKS_REFERENCE.md`
-- read it before writing a montage. In short:

- **Riders** (lines after the tiers, or under an option with no roll):
  `|<Effect>: <requirement>`. Effects: `Edge`, `Double Edge`, `Bane`,
  `Double Bane`, and `Allow` (aliases `Secret`, `Only`, `Requires`).
  `|Edge (Round 1): ...` counts only in round 1.
- **`Allow` makes the option SECRET**: a hero who does not meet it never sees
  it (nor does anyone watching that hero). It is not shown locked.
- **`#### If <requirement>`** under an option is a KNACK VERSION of it for a
  hero who meets the requirement, normally with its own `|Name: Characteristic`
  roll: a Better or Spicy table (KNACKS_REFERENCE.md section 4). `|` clauses
  with no roll are allowed, but only for flavour: a knack never skips the
  roll to win something.
  First knack met wins. Also `#### Instead, if ...:` / `#### Knack: ...`.
- **Requirements** are INTENT, joined by `or`: `you can teleport` (a speed OR
  an ability such as Black Ash Teleport), `you can speak with animals`,
  `you can use telepathy`, `you can go unnoticed`, `you can make light`,
  `you can deal fire damage` (any ability of theirs deals it; `you can deal
  fire or holy damage` is two alternatives),
  `you are immune to fire`, `you have fire weakness`, `you have the Lucky Dog
  perk`, `you were a Farmer`, `you were raised in the Wilderness`, `you worship
  Grole the One-Handed`, `you serve the Life domain`, `your kit is Mountain`,
  `you carry a Healing Potion`, `you are small`, `your Wealth is 2 or higher`,
  `your Renown is 2 or higher`, `you speak Zaliac`, `you are a Dwarf`,
  `you are skilled in Track`. Never name a pregen.
- The validator's **Knack coverage** section checks the standard: every test
  has a knack, opportunities have secret options, each pregen meets 3+.

**Heroes act alone.** A hero approaches an entry by themselves: there are
no companions and no assists, so every knack, secret option, language and
rider reads only the hero making the test.

**Party-size scaling.** Lines directly under `## Round N`:
`<range> Players: -<n> Opportunity, -<n> Threat`, where range is `4`, `4-5`
or `5+` (`Heroes` works too). Every line covering the party size applies,
cumulatively, removing entries at random **from those this round
introduces** (never `(Required)` or `(Locked)` ones). Removal is silent.
Parties are 4-6 heroes: author each round for 6 and trim for 4 and 5.

**Scenes.** A `---` line in an entry (above its first option) ends the card text
and starts a scripted scene; each non-blank line after it is one step:
- `PC` = the approaching hero.
- Pronoun tokens read as that hero's sheet Pronouns (Description tab), and
  as they/them when it is blank or unknown: `pcsubject` (they), `pcobject`
  (them), `pcpossessive` (their), `pcpossessivealone` (theirs), `pcreflexive`
  (themself). A capital first letter gives a capital word (`Pcsubject`).
  They work wherever `PC` does (scenes, tiers, free results). Verbs are not
  changed, so write around them ("Pcsubject drew", not "Pcsubject draws").
- `Name (Monster) enters` / `appears` / `arrives`; `Name exits` / `leaves` /
  `departs`. The monster (a bestiary name) gives the portrait; a bare `Name`
  must itself be a monster name.
- `Name: text` = speech (PC, or a character who enters in this entry).
  `Name: (in Hyrallic) text` is garbled for anyone whose hero does not speak it.
- Emotes: `Witch is alert` / `alarmed` / `scared` / `angry` / `pleased`, or `Goblin (scared): text`.
  `scared` trembles, `angry` shakes harder; `alert`, `alarmed` and `pleased` (a heart) put a mark over the head.
- Off-stage voice: `??? (offstage): Who goes there?` / `Guard (offstage): Halt!`
  -- a speaker who never enters: their name shows over the line, no portrait.
  Without `(offstage)`, a speaker who never entered is plain narration.
- Narration: any other line.
- Branches: `if <cond> then` ... `elseif <cond> then` ... `else` ... `end`.
  Conditions: `PC speaks X`, `PC is X` (class/ancestry, or `PC is small` /
  `PC is immune to fire`), `PC has X` (anything by name: skill, perk, ability,
  item...), `PC is skilled in X`, `PC can X` (any capability: `PC can fly`,
  `PC can deal fire damage`; a condition's `or` joins whole conditions, so
  write `PC can deal fire damage or PC can deal holy damage`),
  `PC was a X` (career), `PC carries X`, `PC worships X`, `PC chose <option>`,
  `tier1`/`tier2`/`tier3`, `crit`, combined with `not`, `and`, `or` and
  parentheses. In a series part, the story conditions work too
  (`Alarm is 2 or more`, `Part 1 was a failure`; see "Carrying the
  story forward").
- Under an option: lines above its roll are the pre-roll scene, lines below
  are the outcome scene. **Effects apply after the outcome scene is read.**
- Entries without a scene get an automatic intro.

**Scene art.** `[[scene]]` under `# Montage` (or `[[scene:name]]`) sets the stage
backdrop; its image lives on the tag's `RichScene` object (see the toolkit, "Rich tags").
A `[[scene:name]]` directly under a `## Round N` heading (above its entries) is
that round's backdrop from then on: a day scene for round 1, a night scene for
round 2. A scene image may be a video (.webm/.mp4 uploaded as the scene's
image): the stage loops it, muted.

## Delves

A montage option whose body has the line `Delve: <Name>` (and no roll) sends the
hero into `# Delve: <Name>`, anywhere in the script (usually a sub-document):

```
# Delve: Forbidden Tomb

Chest: every 1-2 obstacles

## Obstacle: Collapsing Stair
The steps crumble underfoot.
### Leap across
|Leap Test: Agility (Jump)
|You lose 4 stamina
|You lose 2 stamina
|You clear it

## Obstacle: ...

## Chest
PC pries open a dusty chest.
|Treasure: 1d6
|1-2: You gain 1 Healing Potion
|3-5: You gain 2 Healing Potions
|6: +1 hero token

## Continue
PC peers deeper into the dark.

## Leave
PC turns back toward the light.

## Forced Out
Exhausted, PC staggers out.
```

The whole delve is that hero's one turn, and they go in alone. They meet random
obstacles (shaped exactly like opportunities); a chest comes due every 1-2
obstacles (dice table rows are clauses; unfound rows read `???`). Then "Press
deeper (lose 1 Recovery)" or "Turn back" (`## Leave` or `## Turn Back`); at 0
Recoveries they are forced out. Deeper is not harder, just more chests.

**In-order delve (a story chain).** For a quest that runs step by step from
one starting point (a rescue: find the trail, descend the gully, climb into the
sinkhole), add the line `Order: in sequence` under the `# Delve:` heading:

```
# Delve: The Lost Boy

Order: in sequence

## Obstacle: Where Did He Go?
...
## Obstacle: Down the Gully
...
## Obstacle: The Sinkhole Cave
...  (the reward goes in this last step's tiers, e.g. +3 hero tokens)

## Continue
PC: He's still out there.

## Turn Back
PC: I can't go any further tonight.

## End
The mother weeps and laughs and hugs everyone.
```

- Obstacles come in the order written, never at random.
- After every step but the last, the `## Continue` scene plays and the hero
  chooses "Press on" (free) or "Turn back".
- `## Chest` is optional (no warning without one).
- Finishing the last step plays `## End` (also `## Finish`) and ends the turn,
  even if that step left the hero on 0 Recoveries.
- A hero on 0 Recoveries before a later step is still forced out.
- Use this instead of a chain of `(Locked)` entries unlocked one by one, which
  spends a different hero's turn on each step.

## Narrative beats

```
# Narrative

[[scene]]

Intro prose for the beat.

## The Crossroads

The road forks beneath a lightning-split oak.

Choose together: which way do you go?

### Take the high road

The ridge path is longer but safer.

|+1 hero token

### Take the low road

## The Shrine

Choose individually:

### Offer a coin

|You gain 1 Healing Potion

### Walk on

## Ambush!

Arrows hiss from the trees. Draw steel!
```

- `## <Section>` sections play in order; a section's own `[[scene:x]]` overrides
  the backdrop while it is up.
- Mode marker paragraph: words like "together", "agree", "as a group" -> one
  vote per **player**; "individually", "each hero", "separately" -> one choice
  per **hero**. Default is together (warns if a section has 2+ options and no
  marker).
- `### Option`: prose is its description; `|` lines are rules text (clauses).
  A vote (`Choose together:` / `Choose individually:`) has no tests: a roll
  under its options is ignored.
- **Tests (challenge sections).** A section with no `Choose ...:` line whose
  options have power-roll blocks (written as in a montage, "Options and
  tests") is a challenge: one hero claims an option and makes its test, and
  others may assist. Options with no roll are taken without a test. Put the
  question on an `Options: <question>` line. Tier lines may `go to <beat>`.
  The Encounter Builder's narrative form edits these: pick "A hero takes on a
  test" or "Everyone rolls" in the scene's dropdown.
- A section with no options gets a Proceed button.
- Together: rules text is aimed at the whole party; a split vote is settled by
  a random voter (with a dramatic flash). Individually: each option applies once
  for the group that took it.
- **Interrupted (fake) test.** `|Search the Body: Intuition (Search) ->
  Interrupted` (or a `|Interrupted` line in the roll block) in a narrative
  challenge: the hero claims it and throws the dice, but the dice fade 0.8 s
  into the throw, the stage flashes "Interrupted!" with the Malice sting, and
  the option's lines after the roll play (the corpse leaps up). The roll never
  lands: no tier, no effects, no Weary, no assist step, no critical. Tier lines
  are optional and only dress the roll dialog; a reward in them warns. The
  fade needs an engine with `dmhub.Roll{ interruptAfter }` (without one the
  dice land and the result is ignored). The roller is shown **alarmed**
  automatically (a `PC is alert` / `alarmed` in those lines wins), and the
  party goes straight from those lines into the next section.
- **The cast stays on stage.** In a narrative, a character who `enters` stays
  on the right through the following sections (their boards and the claimed
  test screens) until an `exits` line or the end of the beat. Every section
  knows the characters the whole beat brings on, so `Sailor Revenant exits`
  (or a line of their speech) works in a later section's scene. An arrival
  scene of only `X exits` plays no line, so the character simply leaves as
  that section comes up. The hero's last `alert` / `alarmed` stays on their
  portrait until a test of theirs lands.
- **`(Spotlight)` section tag.** Only the hero who took the last challenge's
  option may take this section's test ("it attacks YOU"). With one option they
  can take, it is claimed for them at once and they cannot step back; with
  several, only they may claim. Others may still assist. A spotlight on the
  first section, or with that hero gone, is open to anyone.
- **Everyone rolls.** A marker paragraph `Everyone rolls:` (also `All party
  members make this roll:`, `Each hero rolls:`) makes the section a group
  test: every hero makes its first option's test at the same time on their
  own player's screen, with their own knack version, riders and Weary. Each
  result applies to that roller ("You lose 2 recoveries"). No assists, no
  option routes: the party leaves by the section's exit once everyone has
  rolled (a player who never rolls is rolled for by the host after 4 minutes;
  `/eotwnarrative force` rolls for everyone left).
- **Party result.** Add the paragraph `Party result: median` to an
  `Everyone rolls:` section and the party shares ONE result instead: once
  everyone has rolled, the middle tier of the rolls (for an even party, the
  lower of the two middle ones) applies once, as the hero with the highest
  total (so `You gain 1 Healing Potion` goes to them). Each hero's own roll
  still shows, without its own effects. `Party result: best` works the
  same way, but the tier is the highest total's (a party noticing danger).
- **Options the story offers.** `When <condition>:` with nothing after the
  colon, under a narrative option's `###` heading, offers that option only
  while a series story condition holds (`When the previous part had 1 or
  more retreats:`). Otherwise nobody sees it. Put a story-gated option after
  an ungated one, so a section always has something to choose. Story text
  in the section (`If ...:` ... `End`) can say why it is there.
- `Unlock: Intelligence` (a paragraph in a narrative beat or section) turns on
  the Intelligence pool and the Tactical Preparation screen for the rest of the
  game; earn it with `+N intelligence` clauses. With it on, the party starts
  with no enemy Stamina display and can buy it, surprise and trap knowledge
  with Intelligence before the fight.

## Negotiation beats

A `# Negotiation: <NPC>` beat runs with no Director. The party picks who speaks
and which authored argument they make, and the book's rules work out interest
and patience. You write what people say, not the numbers.

```
# Negotiation: Hask

[[scene]]

Played by: Human Bandit Chief
Pronouns: he
Attitude: Suspicious
Language: Zaliac
Impression: 1
Renown: Unknown
Want: Get the party across before the Golden Hand arrives.
Opening: Bridge is closed. Toll is what I say it is.

## Motivation: Greed
Clue: He never takes his hand off the strongbox.

## Pitfall: Higher Authority
Start: Known

## Pitfall: Justice
Start: Unlocked by the ledger

## Argument: Offer him a cut of what the road earns
Appeals: Greed
PC: There is more in this road than you are collecting.
|Test: Presence (Persuade)
|Edge: you speak Zaliac
Lands: Now that is a sound I know.
Falls short: Show me coin, not promises.

## Argument: Show him the baron's writ
Appeals: Higher Authority
PC: By order of the baron.
Fails: The baron is three days away and I am standing right here.

## Argument: Share a drink with his crew
Appeals: Nothing
PC: Long night on a cold bridge.
|Test: Presence (Flirt)
Lands: Ha! That earns you a hearing.
Falls short: Drink your own.
Backfires: You think I can be bought with bad wine?

## Offer: Yes, but
You may cross, for 20 gold a head.
|The encounter begins with a fair roll
```

- **NPC fields:** `Attitude` is Hostile, Suspicious, Neutral, Open, Friendly or
  Trusting. `Played by` is the bestiary monster that gives the portrait.
  `Language` is the NPC's native language: one speaker in the party adds 1
  patience, three add 2, and Caelian never counts. `Renown` says whether the NPC
  knows the heroes: `Famous` gives a hero whose Renown reaches `Impression` an
  edge on Flirt, Lead and Persuade arguments, `Infamous` on Brag, Interrogate and
  Intimidate.
- **Traits:** `Clue:` is the hint players see before they have confirmed
  anything. `Start:` is `Hidden`, `Known` or `Unlocked by <label>`; a montage or
  narrative clause `You uncover <label>` unlocks it.
- **Arguments:** `Appeals:` names a motivation, a pitfall or `Nothing`, and is
  never shown. `PC:` is what the hero says out loud when the argument is
  chosen; the validator asks for one on every argument. Every argument needs a
  test except a pitfall, which fails whatever is rolled. Riders work as in montages. `|Allow:` makes a knack argument: it
  shows (in purple, naming who can make it) only while someone in the party
  qualifies, and only they can make it. It has no edge unless an `|Edge:`
  rider gives one. Replies are `Lands:`, `Falls short:` and
  `Backfires:` (`Fails:` is the same line on a pitfall). A missing reply uses a
  stock line. On the stage the hero steps on and says the `PC:` line, then the
  NPC replies and reacts: `pleased` when interest rises, `angry` when it falls
  or a pitfall is hit, `alarmed` when only patience is lost.
- **Offers:** `## Offer: No, and`, `No`, `No, but`, `Yes, but`, `Yes`, `Yes, and`,
  for interest 0 to 5. `|` lines are effect clauses, applied to the whole party
  if the party takes that deal. `No, and` applies when interest reaches 0.
- **Intelligence:** if the feature is unlocked, a player may spend 1 before the
  first argument to reveal a trait, motivations first.
- **Writing it well:** knowing the NPC matters more than anything else. Simulated
  with 4 motivations, 4 pitfalls and 4 neutral arguments, a Suspicious NPC reaches
  interest 3 about 1 time in 5 when the party knows nothing, and about 4 in 5 when
  it knows two of each and reads them. Give every motivation a clue, and let
  earlier beats uncover something.
- **The builder:** Game > Encounter Builder has "+ Negotiation" and a form for
  all of the above, with stock arguments and "Test this negotiation" (a rehearsal:
  its deal applies nothing). The validator also checks that every `Unlocked by`
  label has a `You uncover` somewhere in the script.
- **Testing:** `/eotwnegotiation preview` plays a built-in scene on the real
  stage, and `endpreview` closes it.

## The encounter beat

```
# Encounter

Trap: Place 4 Snare Trap objects in Trap zones and delete the other Trap zones.

[[encounter]]
```

- **Setup instructions**, one per line: `<Label>: Place <n> <Object> objects in
  [the] <Zone> zones [and delete the other <Zone> zones]`. The host pools every
  tile of that zone type on the map, picks `n` at random, places the object
  asset (matched by its display name) there, and with the delete clause trims
  the zones to the picked tiles. Missing object or zone: logged and skipped.
  Other prose in the beat is notes.
- Trap zones should be hidden from players; `reveal traps` (or Tactical
  Preparation) reveals them.
- **Bystanders**: `Hostages: Civilian tokens stay out of initiative.` (also
  `... take no turns`, `Civilian 1 and Civilian 2 are bystanders`). Tokens
  already on the map whose name is the given name, starts with "<name> ", or
  whose bestiary type is that name, never join initiative: they take no turns,
  the Monster AI never targets them, and they do not count as monsters to
  defeat. Pair it with an Encounter Script on the `[[encounter]]` (e.g. a
  hostage rescue) for what happens to them.
- **Monster AI behaviors**: `Monster AI: Bully on`, `Monster AI: Avoid
  Opportunity Attacks off for Goblin Sniper`, `Monster AI: turn on Bully for
  Goblin Sniper and Goblin Spinecleaver` (the label may also be `AI:`). Each
  line switches one of the Monster AI's behavior modules on or off for this
  fight, for every monster (no `for`, or `for every monster`) or the ones named
  (token name, `<name> 2`, or bestiary type, as for bystanders). Later lines win
  over earlier ones, so `... on` then `... off for Goblin Sniper` means
  everyone but the snipers. Behaviors: **Bully** (goes after the heroes with
  the smallest share of their Stamina left) and **Avoid Opportunity Attacks**
  (won't walk away from an adjacent hero unless it gains a lot by it). The
  validator flags a behavior name it does not know.
- **Arranging the heroes**: when the heroes win the initiative (the die, or
  `you win initiative` / `you surprise the enemy`), the fight pauses after the
  Draw Steel banner so players can move their heroes anywhere in the start
  zone (plus zones a `... becomes a starting area` clause unlocked) and press
  Ready (2 minutes at most). A party that loses initiative, or is surprised,
  goes straight in. Nothing to write in the script.
- **Encounter Scripts** on the `[[encounter]]` (the encounter builder's
  Scripts section, or `EncounterScriptInstance` in Lua) run on the EotW host
  and may replace the victory condition and add a defeat condition.
- **Victories**: a win is worth the encounter builder's "Victories awarded"
  on the opening `[[encounter]]` (default 1; Challenge Mode adds one; a hero
  who already won the encounter gets none). To make an ending worth more, an
  Encounter Script calls `ctx:SetVictories(2)` BEFORE its victory condition
  is met (the award reads the number a few seconds after the victory screen
  appears). The validator shows the number and warns when a Challenge Mode
  win would be worth more than 3.
- The **first** `[[encounter]]` island is the start-of-combat fight; its monsters
  spawn behind the stage at their saved positions, scaled to the party size,
  then the stage dissolves and Draw Steel begins.
- **Extra victory**: `Victory: The heroes also win once every Dwarf on the map
  is defeated.` (also `every enemy on the map ...`, `no dwarves are left on the
  map`, `defeat all the monsters on the map`). Victory comes when the
  encounter's own condition is met (an Encounter Script's, or every monster
  defeated) OR when no enemy of that kind is left standing on the map. A
  keyword (`Dwarf`) matches a monster keyword or a word of its bestiary type;
  `enemy`/`monster`/`foe` means every enemy. Bystanders and allies never count,
  and reinforcements still to come do not either: clear the map and the fight
  is won before the next wave arrives.
- **Marked targets**: `Mark: The Choir` (also `Mark: Chorister and Bone
  Singer`, `Targets: every Cultist`). While the fight runs, every living enemy
  it names gets a red arrow on every player's screen: bobbing over it when it
  is in view, at the edge of the view pointing toward it when it is not. A
  name matches a `## Reinforcements:` section's name (a leading "The" is
  ignored), a token's name (or `<name> 2`), a monster keyword or a word of its
  bestiary type. Marks only point the way: pair them with a `Victory:` line or
  an Encounter Script if killing them should win the fight.
- **Parallax**: `Parallax: Slight` (or `None`/`Off`, `Normal`, `Pronounced`)
  fixes the game's Parallax setting for the whole encounter -- narrative and
  montage beats included, from the moment the heroes arrive. The host keeps it
  applied; with no line the game's setting is left alone. Each part of a
  series reads its own line, so Part 2 can turn parallax off and Part 3 back
  on. A player's own Disable Parallax preference still wins on their screen.
  An authoring test puts the old value back when it ends.
- **Hero Level**: `Level: 2` (also `Hero Level:` / `Party Level:`, 1 to 10)
  is the hero Level the fight is balanced for; with no line it is Level 1.
  The game levels every monster by the party's average Level minus this (up
  for a stronger party, down for a weaker one); the fraction left over levels
  the strongest monsters (by EV) one more, until that fraction of the EV is
  levelled. Reinforcement waves are levelled the same way, the opening fight
  is re-levelled when heroes join late, and monsters an enemy summons
  mid-fight move by the difference rounded (a 1.5 party in a Level 1
  encounter meets Level 2 summons). Each part of a series reads its own line.
- **Minimum Victories**: `Minimum Victories: 2` (also `Min Victories:`, 0 to
  15): every hero plays this fight as if they had at least that many
  Victories -- the heroic resource they start combat with, and any
  `Victories` formula. A hero with more keeps their own. Only for the fight:
  the hero's real count (what their sheet shows, and what a respite turns
  into XP) is untouched, and they take home only the Victories the win
  awards. Use it on a later series part balanced for the Victories the
  earlier parts give, so a party that rested in town between parts is not
  short. Each part of a series reads its own line.
- **Consequence**: `Consequence: Retreat`, `Consequence: Death` or
  `Consequence: Lost` (also `If a hero dies:`) is what happens to a hero who
  dies in this encounter, the whole party falling included. **Retreat** (the
  default, with no line): home to Blackbottom at full Stamina and Recoveries,
  with no Victory and no treasure. **Death**: buried in the Graveyard, as
  before (an undying ancestry can still awaken; a Rite of Return can raise
  them). **Lost**: in the Graveyard marked Lost, and nothing can bring them
  back. Deadly Mode is always Death. Survivors of a defeat are unaffected
  (they come home with their wounds). Each part of a series reads its own
  line. The Encounter Builder's "If a hero dies" dropdown writes this line.
- **Monsters that fled the last fight**: not a script line. Attach the
  **Monsters Fled from Last Fight** Encounter Script (built-in) to the part's
  opening encounter in the encounter builder, then draw its **Stragglers
  Zone** (the button appears under the Start zone once the script is on).
  The monsters that escaped the previous part's fight through its Retreat
  Zone (its result's `retreated` list) spawn with the opening fight, one
  initiative group per monster type, on the Stragglers Zone's tiles, less one
  for each `one of the fleeing monsters is destroyed` clause this part
  applied. Levelled like the rest of the fight. A part recorded with a count
  but no list (Test Encounter's Story so far) takes the missing ones from
  that part's own opening fight, non-minions first. Part 1, or a game outside
  a series, brings nobody.
- **Reinforcements**: a `## Reinforcements: <Name>` section, written AFTER the
  opening `[[encounter]]` and after every setup line (everything below it
  belongs to it until the next `##` or `#`):

  ```
  ## Reinforcements: The Golden Hand

  Arrive: every round from round 2
  Enter: the Reinforcements zone
  Shout: Don't let them get away!
  Shout: After them, lads!

  [[encounter]]

  [[encounter]]
  ```

  - `Arrive:` when they come, at the START of the round (they act that round):
    `round 3`, `rounds 2 and 4`, `rounds 2-4`, `every round`, `every round
    from round 2`, `every other round starting round 3`, `every 2 rounds from
    round 2 until round 6`.
  - `Enter:` the zone type they appear in (paint it in Map Markup -> Zones, keep
    it hidden from players). They fill its free tiles in random order; extras
    spill onto free neighbours. With no `Enter:` they use their island's saved
    positions.
  - `Shout:` lines (any number): one arriving creature (a captain or other
    non-minion first) says one of them at random, as a speech bubble.
  - The section's `[[encounter]]` islands are the groups that arrive. Several
    islands take turns, one per arrival (gunners, then trappers, then gunners
    ...). Build each in the encounter builder: party-size scaling (`Appears:`
    gates and per-size balancing) works exactly as for the opening fight.
  - Several sections may run side by side (a recurring squad plus a boss on
    round 4). A section with no `Arrive:` or no island warns and never comes.
  - `/eotwreinforce` lists what the script will send and what has arrived;
    `/eotwreinforce arrive 1` brings section 1's next group in now.
- **Reinforcement waves in the encounter builder** also work, with no script
  lines: "Add Reinforcements" in the opening `[[encounter]]`'s combat builder
  makes a wave (a name and Round 2-6 or Every round) and its groups. The EotW
  host brings a wave in at the START of its round (they act that round) at
  the groups' saved positions, scaled and levelled like the opening fight;
  "Every round" sends the wave again at the start of every round from round
  2. A group with no saved positions comes in beside the wave's (or the
  fight's) first saved position. Waves have no `Enter:` zone, no `Shout:` and
  no taking turns between groups -- use a `## Reinforcements:` section for
  those. Until a wave arrives its monsters count toward the encounter's own
  victory condition (as monsters still to defeat).
- **Narration**: a `## Narration: <Name>` section under `# Encounter` (after
  the opening `[[encounter]]`, like Reinforcements) is read-aloud text that
  types out in italics at the top of every player's screen when its moment
  comes, as a Director would read it to the table:

  ```
  ## Narration: The Dead Charge

  When: Zombies move and use Clobber and Clutch
  Narrate: "The zombies lurch forward, hands grasping."
  Narrate: "Rotting fingers close on you."
  Repeat: once
  ```

  - `Narrate:` lines (any number) are versions: one is picked at random each
    time, never the same one twice running. Quotes are optional.
  - `Repeat:` how often it may play in this fight: `once` (the default when
    left out), `every time`, `once per round`, `twice`, `up to 3 times`.
  - `When:` the moment. Monster moments, played as the Monster AI is about to
    act (the AI waits until the text has typed and been read, pauses on or
    off): `The monsters' first turn`, `<who> acts`, `<who> moves`, `<who>
    advances` (moves without attacking), `<who> charges`, `<who> attacks`,
    `<who> uses <ability>` (add `without moving`, or write `<who> moves and
    uses <ability>`), `<who> spends Malice` / `<who> spends Malice on
    <feature>`, `<who> uses a villain action`, `<who> retreats`. The fight's
    own moments: `The fight begins`, `Round 3 begins`, `Each round begins`,
    `<who> is winded`, `<who> is destroyed`, `The last <who> is destroyed`,
    `The captain is destroyed` (add `while minions remain` to play it only
    when that captain's squad still has minions standing; when the captain is
    also the last of its type, the captain line plays instead of `The last
    <who> is destroyed`), `Half the monsters are destroyed`, `One
    monster remains`, `Reinforcements arrive` / `<Name> arrive` (a
    `## Reinforcements:` section's name), `A hero is winded`, `A hero is
    dying`, `A hero dies`.
  - `<who>` is a monster type as the bestiary spells it, singular or plural
    (`Zombie`, `Decrepit Skeletons`), several joined with `or`, or `A monster`
    for any. Matching is by exact type: `Skeleton` is not `Decrepit Skeleton`.
  - When several narrations fit one beat the most specific plays (a named
    ability over "attacks" over "acts"); only one per beat, except that the
    monsters' first turn may play before it. A monster hidden from the players
    is never narrated.
  - The Encounter Builder's encounter page has "+ Narration": menus built from
    the fight's own monsters and the abilities the Monster AI uses with them.
    The validator flags a monster the fight does not have, an ability no named
    monster has or the AI never uses, and an unknown reinforcements name.
  - `/narrate <text>` (dev mode) shows a line on the banner to try the look.

## Series: several encounters, one after another

A **series** is several encounters played in order, unlocked one after
another: a party plays Part 1; once the player's account has won it, Part 2
opens; and so on. Every part is a separate game (the map starts fresh each
time).

- **Each part can have its own map.** Name it after the series with
  ` (Part <n>)` on the end: `Encounter: The Sunken Keep (Part 1)`,
  `Encounter: The Sunken Keep (Part 2)`, and so on. The series is named
  (and listed in town) by what comes before the suffix,
  `Encounter: The Sunken Keep`, whether or not a map has that plain name.
  A part map is never an encounter of its own in town; it ships and is listed
  with its series. Its script documents go in its own Map Documents folder,
  and every one of them says that map's part (`# Part 2`). A part with no map
  of its own plays on the plain-named map, so several parts can still share
  one map (see the region below).
- **One script document per part**, in its map's Map Documents folder, each
  starting with a part heading: `# Part 1: The Gatehouse`, `# Part 2: The
  Flooded Hall`, `# Part 3` (the title is optional). It is not a beat. Number the
  parts 1, 2, 3... with no gaps or repeats (publishing refuses otherwise).
  Once any document on the map has a part heading, documents without one are
  never the script.
- **A part that is not ready yet**: put a `Coming soon` line under its part
  heading or above it (or `Coming soon: <text>` to choose the hover text). The
  town shows the part's button locked, with that text (default: "Coming
  soon.") on hover, so nobody can play it, even after winning the part before;
  a game that somehow reaches it does not run it (Test Encounter still can).
  The publisher only warns about that part's problems (a missing `# Encounter`
  beat) and ships it apart from the playable parts, so apps older than this
  feature do not offer it at all. A series can ship with its first parts
  playable and the rest as placeholders. Remove the line and publish an update
  to open it.
- **Locked at the Town Gate only**: `Coming soon at the Town Gate` (or
  `Coming soon at the Town Gate: <text>`) locks the part at the Gate, where the
  weekly Encounter of the Week is played, but the Proving Pits can play it,
  unlocked by a Pits win of the part before as usual. Use it to test later
  parts in the Pits before they release at the Gate. This holds while the
  series is (or was) the Encounter of the Week too: the Pits then list the
  series with only those parts playable, the parts before them stay at the
  Gate, and a Gate win of the part before unlocks the first of them. Their
  votes are filed per part (`<key>#<n>`), apart from the series. The publisher treats the
  part as playable (a missing `# Encounter` is an error), and apps older than
  this feature still show it locked on both boards.
- **Rests and later parts**: by default a part is playable only while the
  part before it is still fresh: won since the account last rested at the
  inn (Catching Breath keeps it). A rest locks it again until that part is won
  again. For a series where heroes may rest between parts, put
  `Rest does not lock this part` under the heading of each later part: once
  the part before is won, it stays unlocked.
- Each part is a whole script: its own beats, its own `# Encounter` and
  `[[encounter]]` island, and its own `# Town Gate` / `# Conclusion` /
  `# Defeat`. Sub-documents work as usual, per part.
- **Parts sharing one map: the encounter's region.** In the encounter
  builder, draw the encounter's **region** (the rectangle of the map it takes
  place in) and its **hero start zone**, then load that saved encounter into
  the part's `[[encounter]]` island ("Load saved..."). The game bounds the map
  to the region from the moment the party arrives (the camera, movement, fog
  and lighting stop at its edges) and places the heroes on the start tiles.
  The region does NOT hide the rest of the map: players can still see art
  outside it, and an upper floor shows every floor below. That is why a part
  map is usually the better choice. A part alone on its map needs no region.
  With no start tiles,
  heroes start on the map's `Start` zone tiles inside the region, so a shared
  map can carry one Start zone per part. Trap zones and reinforcement `Enter:`
  zones only count inside the region too.
- The validator panel says which part a document is, and flags a part whose
  encounter has no region when its map holds other parts too.
- **Testing**: Test Encounter has a **Part** dropdown listing the parts on the
  map you are on; to test Part 2 on its part map, go to that map. The test
  bounds the map like a real game and puts the bounds back at End Test.
- **In town**: the series is one entry (it is scheduled and voted on as a
  whole). Form a Party opens on the next part the player has to play, with
  a chip per part: won parts are ticked, locked ones greyed. At the Town Gate a
  part unlocks when any of the account's heroes has won the part before it;
  in the Proving Pits, when the account has won it there. Proving Pits wins do
  not carry over to the Gate. Each part is worth its own Victory at the Gate.

### Carrying the story forward

A part can leave a mark that later parts read: **story tracks** (named
numbers such as Alarm or Renown) and its **result** (the montage outcome, its
score and the round the fight was won in). It belongs to the host's account:
a party plays with its host's story, and the latest win of a part replaces
that part's result (replaying never clears later parts). Danger Room and Town
Gate stories are separate.

**Declare** each track in every part document that uses it, under the
`# Part N` heading (or above the first heading):

```
# Part 1: The Gatehouse
Track: Alarm (Hidden) -- how alert the keep's defenders are
Track: Renown -- how well the town knows the party
```

A track starts at 0. A name with `and`, `or` or `not` in it cannot be read in
a condition (the parser warns).

- **Visible track** (no tag): a change shows in the result text players read
  ("Renown +1"), and the recap after a win lists it with its description.
- **Hidden track** (`(Hidden)`): players never see the number. Any clause that
  changes it is stripped from what they read, as if it were in `{...}`, and the
  recap leaves it out. Players only notice what it causes (more Malice, a
  different paragraph, a harder fight).
- **Secret track** (`(Hidden, Secret)`, or just `(Secret)`): hidden like
  any hidden track, but a test or choice result that **raises** it also shows
  one line so players know they learned something (by default "You learned
  something that may matter later."). It shows on the landed tier and in the
  result, whatever else the result gives. Lowering the track, a threat's
  consequence, and a hidden track without the mark never show it, so a
  looming threat like Rite's Progress stays plain `(Hidden)`.
- **Secret result line**: set a part's own line with `Secret result: <text>`
  above the first heading or under `# Part N`, next to the `Track:` lines
  (`Secret result: You learn something about Velkhara.`). It is used for
  every Secret track in that document. The parser warns about an empty one,
  a second one (the first counts), one anywhere else, or one in a document
  with no Secret track.
- The town shows no track values. The validator panel lists each declared
  track (and whether it is hidden or secret), and the app log prints every change
  ("EotW story: Alarm +1 -> 2").

**Change** a track with a clause anywhere clauses go (tiers, consequences,
narrative options, chest rows, `# Results`): `Alarm +1`, `Alarm -2`,
`Alarm rises by 2` / `falls by 1`, `raise Alarm by 1` / `lower Alarm by 2`. A
name that is not declared warns and does nothing.

**The outcome.** Every montage in the part adds up to one score: each
tier-3 result (or critical) +1, each tier-1 result -1, each threat whose
consequence landed -1. Delve tests do not count. The score is divided by the
heroes who began the part, so the bars mean the same for 4 heroes or 6.
`# Results` (not a beat; runs once, at victory) sets the bars and what each
outcome does:

```
# Results
Outcome: total success at 1, partial at 0
Total success: nothing happens
Partial success: Alarm +1
Failure: Alarm +2
The fight lasted 5 or more rounds: Alarm +1
```

Without an `Outcome:` line the bars are total success at 0.5, partial at -0.25.
Each `<condition>: <clauses>` line whose condition holds applies, in order. A
threat's consequence that changes a track stacks with `# Results` (and the
threat already cost the score), so do one or the other unless you mean both.
A defeat carries nothing forward.

**Read it** with these conditions (joined with `not`, `and`, `or` and
parentheses; comparisons are `2 or more` / `or higher` / `at least 2`,
`2 or less` / `or fewer` / `at most 2`, or `2`; scores are per hero):

- `Alarm is 2 or more`, `Renown is 1 or less`
- `Part 1 was a total success` / `a partial success` / `a failure`
- `Part 1 was not recorded` (the host never won it on this board, e.g. they
  joined someone else's party for it). Every other condition about that part is
  false and its track shares count 0. The parser nudges you to handle it.
- `Part 1 scored 0.5 or more`, `Part 1's fight lasted 5 or more rounds`
- `Part 2 had 2 or more retreats` (also `had 2 or more monsters retreat`): how
  many monsters escaped through the Retreat Zone in that part's fight (each
  creature counts, minions too). The part's result also keeps who they were
  (`seriesResult.retreated`: name, monster type, keywords, minion).
- `the previous part ...` works in place of `Part n ...`
- in `# Results` only, about this part: `total success`, `partial success`,
  `failure`, `score 0.5 or more`, `the fight lasted 5 or more rounds`,
  `2 or more monsters retreated` / `there were 2 or more retreats`

Where they go:

- **Scenes**: `if Alarm is 2 or more then` ... `end`.
- **When lines**, directly under `# Montage`, `# Narrative` or `# Encounter`,
  applied once as the beat starts: `When Alarm is 2 or more: +2 malice`;
  `When Part 1 was a failure: unlock The Watch Doubles` (a harder `(Locked)`
  threat). Inside an entry or section they warn and do nothing.
- **Fight variants**: `When <condition>:` with nothing after the colon,
  directly above an `[[encounter]]` island: the first island whose gate holds
  (or that has none) is the fight. Give the last island no `When` line so
  there is always a fight. Above a `## Reinforcements:` heading it decides
  whether that section comes at all.
- **Story text**: in `# Town Gate`, `# Conclusion`, `# Defeat` and a narrative
  section, `If <condition>:` ... `Otherwise:` ... `End` lines (also
  `Else if <condition>:`). With no story (the town before a party forms), each
  block shows its `Otherwise` lines. Prose such as "If you listen closely:"
  stays prose, because its condition does not parse.

```
# Conclusion

The portcullis grinds shut behind you.

If Alarm is 3 or more:
Somewhere above, horns are sounding.
Otherwise:
The keep is quiet. For now.
End
```

After a win the Conclusion screen adds a recap: "Montage: Partial success.",
"Won in round 4." and each shown track ("Renown rose to 2."). **Test
Encounter** on Part 2 and later has a **Story so far** box: set each earlier
part's outcome, score and round (or Not recorded) and each track's value. The
test applies no City rows; its result is printed in the console
("EotW story: Part 2 result: ...").

**Not built yet: the handoff between real games.** A won part saves its result
and track values in the game, but nothing passes them to the City yet, so in a
real game every later part starts as if the earlier parts were "not recorded"
and every track is 0. Until that lands, only Test Encounter's Story so far
exercises the branches; write the `Otherwise` / "not recorded" text so a part
still reads well from a fresh start.

## Branching between beats

A script can fork: a choice, a montage's result or a deal decides which
Narrative, Montage, Negotiation or fight comes next, and a choice made earlier
can pay off later. A script that uses none of this plays top to bottom as
always.

### Naming beats

A beat that a `Go to:` points at needs a name: `# Montage: The Ambush`,
`# Narrative: The Crossroads`, `# Encounter: The Fight`, `# Negotiation: Skrag`.
A beat that sits alone in its own journal (a sub-document) with no name in
its heading takes the journal's name. Names match loosely (case, a leading
"the" and trailing punctuation do not matter). A name used twice -- two beats,
or a beat and a narrative section or delve -- is an error, and so is a beat
named End, Conclusion or Defeat.

### Go to: where a beat leads

`Go to: <beat>` sends play to that beat; `Go to: Conclusion` ends the part as
a victory and `Go to: Defeat` as a defeat. `Go to: End` keeps its old meaning
inside a narrative: the end of THIS narrative, and play runs on.

| Where | What it does |
|---|---|
| under a narrative option, or as a section's own exit | the narrative ends and play goes to that beat |
| `go to <beat>` in a narrative test's tier line | the same, for that result |
| the last line of a montage, encounter or negotiation | where that beat leads once it is over |
| `\|Go to: <beat>` under a negotiation `## Offer:` | where taking that deal leads |

A beat with no `Go to:` runs on to the next beat written. A negotiation with
no deal (refused, walked away), or a deal with no `Go to:`, leaves by the
negotiation's own `Go to:` line.

```markdown
# Narrative: The Crossroads
## The Camp
Choose together: How do you approach?
### Walk in under a white flag
Go to: The Parley
### Circle round and strike first
Go to: The Ambush

# Negotiation: The Parley
...
## Offer: Yes, but
You may pass.
|Go to: Conclusion
## Offer: No, and
|+2 malice

Go to: The Fight

# Montage: The Ambush
...
Go to: The Fight

# Encounter: The Fight
When the party went to "The Parley":
[[encounter]]
[[encounter]]
```

**Forgetting a `Go to:` is the common mistake.** Above, without
`Go to: The Fight` at the end of The Parley, play would run on into The
Ambush and the party would play both branches. The validator warns: "'The
Parley' runs on into 'The Ambush', the other choice at 'The Crossroads'. Did
you forget a Go to?"

### Only if: skipping a beat

`Only if: <condition>` directly under a beat heading plays that beat only when
the condition holds; otherwise it is skipped and play runs on to the next beat
written (the same happens when a `Go to:` lands on it). At the top of a
journal (before its first heading) it covers every beat in that journal, and
then the journal's and the beat's conditions must both hold. Do not use
`When` for this: `When <condition>: <clauses>` under a beat heading applies
clauses, it does not skip the beat.

When several versions of a beat sit in a row, leave the LAST one without an
`Only if:`, as with gated `[[encounter]]` islands; otherwise every version can
be skipped and the validator warns.

### Conditions that remember the part

These work in `Only if:`, `When` lines, island gates, scenes (`if ... end`)
and story text. Quote names; a quoted name may contain "or" / "and".

| Condition | True when |
|---|---|
| `the party chose "Walk away"` | a together vote picked it (in this part) |
| `the party chose "Walk away" at "The Camp"` | the same, in that section (needed when two sections share option text) |
| `a hero chose "Offer a coin"` / `every hero chose ...` / `most heroes chose ...` | in an individual choice (or the votes of a together one); a tie is not "most" |
| `the party went to "The Parley"` | that beat was played |
| `"The Ambush" was a failure` / `a partial success` / `a total success` | that montage's own result, against the part's outcome bars |
| `the party took the "Yes, but" deal` | a negotiation ended on that offer |
| `5 or more heroes` | party size (any comparison) |
| `there was no fight` | no fight has begun in this part |
| `Part 1 ended without a fight` | an earlier series part was won with `Go to: Conclusion` |

`PC chose "X"` still means the current hero's option in a scene, not a
remembered choice. Choices are remembered for the rest of the part only; to
carry one to a later part, raise a `Track:` (now allowed in any script, not
only series parts) and read the track there.

### Fights on a path

- Any one path may reach **one** fight. Two fights on one path are an error
  ("not supported yet"); use a series for skirmish-then-boss.
- The fight played is the encounter beat the path reached: its own islands,
  `When` lines, reinforcements, bystanders and AI lines. With several
  fights, each fight's island may be in its own region of the map.
- `the heroes start only in the Ridge zone` (or `the Ridge zone is the only
  starting area`) in a fight's `When` line makes that zone THE start area,
  instead of the Start zone and the encounter's own start tiles; heroes are
  moved into it before combat.
- `Go to: Conclusion` before any fight is a **victory without a fight**: the
  Conclusion story, the town's Victories and treasure, `# Results` for a
  series part. The validator points such a path out so it is never an
  accident. `Go to: Defeat` before the fight is a defeat in which nobody
  dies. After a won fight `Go to: Conclusion` just ends the beats after it;
  `Go to: Defeat` there is an error (the part is already won).

### Writing good branches

- **Name the choice in the branch.** Players never see the branching itself
  (no recap, no "1 of 3 paths"), so open each branch with a line that shows
  their choice mattered: "Skrag lowers his axe at the sight of the white flag."
- Give every fork's branches their own `Go to:` back to where they meet.
- Test each branch with `/eotwstartat` (below) instead of playing the others.

### Testing a branch

`/eotwstartat <beat>; chose <option> [at <section>]; track <name> <value>`
resets the test (as `/eotwmontage reset`), remembers each `chose` as the
party's vote, sets each track, and starts the script at `<beat>`. Example:
`/eotwstartat The Ambush; chose Circle round and strike first`.

The validator (`/eotwvalidate`) lists every way through a branching script
under **Paths**, one line each, tagged `(no fight)` or `(defeat)`, and shows
the branching errors first among its problems.

## Full worked example (master + one sub-document)

Master document `Encounter` (in Map Documents of map `Encounter: The Drowned Bell`):

```
# Town Gate

Fishermen speak of a bell tolling beneath the flooded chapel at Brackwater.
Those who went to look have not come back.

# Narrative

[[scene]]

## The Causeway

The old causeway is half under water. Choose together: how do you cross?

### Wade straight across

|Each party member loses 2 stamina

### Wait for low tide

|You lose initiative

# Montage

[[scene:marsh]]

The chapel looms ahead. You have time to prepare -- but not much.

## Round 1
4 Players: -2 Opportunity
5 Players: -1 Opportunity

[Reed Cutter's Hut]
[Sunken Shrine]
[Heron Watch]
[Drowned Graves]
[Bog Lights]
[Smugglers' Cache]
[The Tolling]

## Round 2

[Flooded Nave]
[Bell Ringers]

# Encounter

[[encounter]]

# Conclusion

The bell falls silent. Brackwater sleeps soundly for the first time in a month.

# Defeat

The tolling goes on, and now it calls your names.
```

Sub-document `The Tolling` (same folder):

```
## Threat: The Tolling (Required)

Each toll of the bell draws something closer from the deep.

### Muffle the bell

|Muffle Test: Might (Lift, Climb)
|The bell rings louder. You lose 3 stamina
|The threat is vanquished
|The threat is vanquished. {+1 hero token}
|Allow: you are skilled in Climb or Lift

Consequence: You begin the encounter surprised
```
