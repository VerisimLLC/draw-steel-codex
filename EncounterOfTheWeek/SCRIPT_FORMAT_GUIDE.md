# Encounter of the Week: Script Format Guide

How to write an Encounter of the Week script, with one example per structure.
The full technical reference is `.claude/skills/eotw/script-reference.md`; the
parser (`EncounterScript.lua`) is the final word.

---

## 1. The basics

- The script is a normal journal document in the encounter map's **Map Documents** folder.
- `#` headings split it into **beats** (things that happen in order) and a few special sections.
- Capitals don't matter. Shift+Enter counts as a new line.
- Run `/eotwvalidate` to check your script. Recognised effects show green.

### The overall shape

```
# Town Gate
(story shown in town before the party sets off)

# Narrative
(a story scene with choices)

# Montage
(rounds of opportunities and threats)

# Encounter
[[encounter]]

# Conclusion
(story after a win)

# Defeat
(story after a loss)
```

| Heading | What it is |
|---|---|
| `# Narrative` | A story scene: text, votes, choices, tests. |
| `# Montage` | Rounds where each hero tackles one opportunity or threat. |
| `# Negotiation: <NPC>` | Talk an NPC into a deal. |
| `# Encounter` | The fight. |
| `# Town Gate` | Teaser text shown in town. Not a beat. |
| `# Conclusion` | Shown after a victory. Not a beat. |
| `# Defeat` | Shown after a defeat. Not a beat. |
| `# Delve: <Name>` | A solo dungeon run, entered from a montage option. |
| `# Part <n>: <Title>` | Marks the document as one part of a series. |
| `# Results` | What a series part's outcome does to the story. |

Beats written **after** `# Encounter` play only if the fight is won (an "Aftermath").

### Splitting the script into several documents

A line that is **only** a link to another document is replaced by that document's text.

```
# Montage

## Round 1
[Reed Cutter's Hut]
[Sunken Shrine]
[The Tolling]
```

Keep linked documents in the same Map Documents folder.

### Encounter Rules document

A document named `Encounter Rules` is not part of the script. Players can open it
from a book button during the fight. Use it for special terrain, objectives, and so on.

---

## 2. Story sections: Town Gate, Conclusion, Defeat

Plain paragraphs.

```
# Town Gate

Fishermen speak of a bell tolling beneath the flooded chapel at Brackwater.

# Conclusion

The bell falls silent. Brackwater sleeps soundly for the first time in a month.

# Defeat

The tolling goes on, and now it calls your names.
```

---

## 3. Effects

Any rules line (a test result, a consequence, a `|` line under a choice) is read
as **effects**. The line is split at `. , ; ! ?` and each piece is matched on its
own. Anything not recognised is just shown as text.

Wrap a piece in `{ }` to apply it **without showing it** to players:

```
|You find a hidden cache. {+1 hero token}
```

"You" means the hero who acted. "Each party member" means every hero.

| Write | Does |
|---|---|
| `you gain 2 Healing Potions` | Gives items. |
| `you lose 5 stamina` / `each party member loses 3 stamina` | Damage. |
| `you heal 5 stamina` | Healing. |
| `you gain 5 temporary stamina` | Temporary Stamina. |
| `each party member gains 1 surge` | Surges at the start of the fight. |
| `you lose a recovery` / `each party member loses 1d3 recoveries` | Lose Recoveries. |
| `+2 recovery value` | Bigger Recovery Value until the next respite. |
| `you gain fire immunity 2` | Damage immunity until the next respite. |
| `your rolled damage is increased by 1` | +1 damage until the next respite. |
| `your maximum Stamina is reduced by 5` | Lower max Stamina until the next respite. |
| `you lose a consumable` | Lose a random consumable. |
| `+1 hero token` | Party Hero Token. |
| `+2 malice` | Director's Malice. |
| `+2 intelligence` | Intelligence (needs `Unlock: Intelligence`). |
| `a Wolf joins you` | An allied monster fights with the heroes. |
| `the threat is vanquished` | Clears a montage threat. |
| `you begin the encounter surprised` | Heroes surprised; monsters go first. |
| `you surprise the enemy` | Monsters surprised; heroes go first. |
| `you win initiative` / `you lose initiative` | Sets initiative. |
| `you cannot be surprised` | Heroes can't be surprised. |
| `PC is surprised` | Only the acting hero is surprised. |
| `the encounter begins with a fair roll` | Cancels bad initiative/surprise effects. |
| `you know the stamina of every Goblin` | Shows those monsters' exact Stamina. |
| `reveal traps` | Shows the Trap zones in the fight. |
| `unlock Interrogate the Goblin` | Reveals a `(Locked)` montage entry. |
| `the party has an edge on Climb the Cliff` | Edge (or bane) on that option's test later. |
| `the party has a bane on X: the body is charred` | Same, with a reason players see. |
| `roll twice on Tinkerer's Wares` | Rolls the entry's own dice table. |
| `the Start2 zone becomes a starting area` | Heroes may also start there. |
| `reveal the Treasure Chest object` | Switches on an inactive map object. |
| `Alarm +1` | Changes a story track (see Series). |
| `you uncover the ledger` | Unlocks a negotiation trait. |

Write "every Dwarf", not "dwarves" (the plural is made by dropping an `s`).

---

## 4. Tests (power rolls)

Used in montages, narratives, delves and negotiations. Every line starts with `|`.
A test must sit under a `###` option heading.

```
|Climb Test: Might (Climb, Lift)
|Slip => You lose 3 stamina
|Scramble up => {The threat is vanquished}. You lose 1 stamina
|Easy climb => {The threat is vanquished}. +1 hero token
```

- Line 1: `|<Test name>: <Characteristic> (<Skill>, <Skill>)`. Characteristic is
  Might, Agility, Reason, Intuition or Presence. Skill names must match the game exactly.
- Lines 2-4: tier 1 (11 or less), tier 2 (12-16), tier 3 (17+).
- Optional line 5: a critical (natural 19-20). Leave it out and you get tier 3 plus a hero token.
- `Label => effects`: players see the label before rolling. Only the part after `=>` is applied.
- Keep tier lines short. Put the story of what happened in the scene (section 5).
- Order: `{The threat is vanquished}` first, then costs, then rewards.

### An option with no test

Just `|` effect lines with no test header. It applies straight away.

```
### Take the supplies

|You gain 2 Healing Potions
```

---

## 5. Scenes (dialogue and staging)

A scene is a list of lines, one step per line. Used in montage entries,
under options, and in narratives.

```
PC approaches the cottage door.
Witch (Wode Hag) enters
Witch: (in Hyrallic) Who comes knocking?
Witch is alert
PC: Good morrow! We seek help.
Guard (offstage): Halt!
Witch exits
```

| Line | Does |
|---|---|
| `PC` | The hero acting. |
| `Name (Monster) enters` | Brings a character on stage. The monster gives the portrait. |
| `Name exits` | Takes them off. |
| `Name: text` | Speech. |
| `Name: (in Hyrallic) text` | Garbled for heroes who don't speak it. |
| `Name is alert` / `alarmed` / `scared` / `angry` / `pleased` | Emote. |
| `Goblin (scared): text` | Speech with an emote. |
| `Name (offstage): text` | Voice with no portrait. |
| any other line | Narration. |

**Pronouns** for the acting hero: `pcsubject` (they), `pcobject` (them),
`pcpossessive` (their), `pcpossessivealone` (theirs), `pcreflexive` (themself).
Capitalise the first letter for a capital word: `Pcsubject`. Verbs don't change,
so use past tense: "Pcsubject drew", not "Pcsubject draws".

### Branches in a scene

```
if tier1 then
    Witch: Begone!
elseif tier2 then
    Witch: Take this, then.
else
    Witch: Take these, and go.
end
```

Conditions: `tier1`, `tier2`, `tier3`, `crit`, `PC speaks X`, `PC is X`
(class, ancestry, `small`), `PC has X`, `PC is skilled in X`, `PC can fly`,
`PC was a Farmer`, `PC carries X`, `PC worships X`, `PC chose <option>`.
Combine with `and`, `or`, `not` and brackets.

Under an option: lines **above** the test play before the roll, lines **below**
play after. Effects apply after the outcome scene.

### Backdrops

`[[scene]]` (or `[[scene:name]]`) sets the stage image. Place it under the beat
heading, a narrative section, or a montage round.

---

## 6. Narrative beats

A narrative is a series of `##` sections played in order.

```
# Narrative

[[scene]]

Intro text for the beat.

## The Crossroads

The road forks beneath a lightning-split oak.

Choose together: which way do you go?

### Take the high road

The ridge path is longer but safer.

|+1 hero token

### Take the low road

## Ambush!

Arrows hiss from the trees. Draw steel!
```

- A section with no options shows a **Proceed** button.
- `###` options: their text is the description, `|` lines are effects.

### Vote together

One vote per **player**. A tie is settled at random.

```
## The Gate

Choose together: how do you get in?

### Pick the lock
### Climb the wall
```

### Choose individually

One choice per **hero**.

```
## The Shrine

Choose individually:

### Offer a coin

|You gain 1 Healing Potion

### Walk on
```

### A hero takes on a test

No `Choose` line, and options have tests. One hero claims an option and rolls.

```
## The Locked Chest

Options: How do you open it?

### Force it

|Force Test: Might (Lift)
|Jammed => You lose 2 stamina
|It gives => You gain 1 Healing Potion
|Wide open => You gain 2 Healing Potions

### Leave it
```

A tier line can send play elsewhere: `|Collapse => go to The Pit`.

### Spotlight

Only the hero who took the last test may take this one.

```
## It Turns On You (Spotlight)

### Dodge

|Dodge Test: Agility (Jump)
|Hit => You lose 4 stamina
|Grazed => You lose 2 stamina
|Clear => nothing happens
```

### Everyone rolls

Every hero makes the same test at once. Each result applies to that hero.

```
## The Cold

Everyone rolls:

### Endure the cold

|Endure Test: Might (Endurance)
|Frozen => You lose 2 recoveries
|Chilled => You lose 1 recovery
|Warm => nothing happens
```

### Party result

Add `Party result: median` to an "Everyone rolls" section to apply one shared
result: the middle roll. `Party result: best` applies the highest roll's
result instead (one sharp-eyed hero is enough).

```
## The Climb

Everyone rolls:

Party result: median

### Climb together

|Climb Test: Might (Climb)
|...
```

### Interrupted test

The dice are thrown but never land; the scene after the roll plays instead.

```
### Search the Body

|Search the Body: Intuition (Search) -> Interrupted

The corpse's eyes snap open.
```

### Options only offered sometimes

```
### Ask about the stragglers

When the previous part had 1 or more retreats:

|+1 intelligence
```

Put a gated option after a normal one, so there is always something to pick.

### Turning on Intelligence

```
Unlock: Intelligence
```

Turns on the Intelligence pool and the Tactical Preparation screen for the rest of the game.

---

## 7. Montage beats

A montage runs in rounds. Each round, every hero tackles **one** entry.
Entries stay until taken, unless marked `(Temporary)`. At the end, every threat
still standing applies its consequence.

```
# Montage

[[scene]]

The chapel looms ahead. You have time to prepare, but not much.

## Round 1
4 Players: -2 Opportunity, -1 Threat
5 Players: -1 Opportunity

## Opportunity: Mysterious Cottage

A cottage sits off the path, smoke curling from its chimney.

---

PC approaches the cottage door.
Witch (Wode Hag) enters

### Ask her for aid

|Aid Test: Presence (Persuade, Lie)
|Unimpressed => You fail
|A small gift => You gain one Healing Potion
|Generous => Each party member gains one Healing Potion

if tier1 then
    Witch: Begone!
else
    Witch: Take these, and go.
end

## Threat: Goblin Scouts (Temporary)

Two goblins shadow the party.

### Ambush them

|Ambush Test: Agility (Sneak, Hide)
|They escape => You begin the encounter surprised
|Caught => {The threat is vanquished}
|Silent work => {The threat is vanquished}. You surprise the enemy

Consequence: You begin the encounter surprised

## Round 2

...
```

### Rounds

- `## Round N` starts a round. No round heading means one round.
- **Party-size lines** sit right under the round heading. Write each round for 6
  heroes and trim for smaller parties:
  `4 Players: -2 Opportunity, -1 Threat`. Ranges: `4`, `4-5`, `5+`.
- A `[[scene:name]]` right under a round heading changes the backdrop from that round on.

### Entries

`## Opportunity: <Name>` or `## Threat: <Name>`, with optional tags:

| Tag | Means |
|---|---|
| `(Required)` | Never removed by party-size trimming. |
| `(Locked)` | Hidden until an `unlock <Name>` effect. |
| `(Temporary)` | Gone at the end of its round. A threat pays its consequence then. |

Tags combine: `## Threat: The Watch (Locked, Temporary)`.

Inside an entry:

| Part | What it is |
|---|---|
| Paragraphs | The card's description. |
| `---` | Ends the card text and starts the entry's scene (section 5). |
| `Options: <text>` | The prompt above the choices. |
| `### <Option>` | A choice, usually with a test (section 4). |
| `Consequence: <effects>` | Threats only: what happens if it is never cleared. |

### Dice tables

A table inside an entry can be rolled from a result with `roll on <name>`.

```
### Haggle

|Haggle Test: Presence (Persuade)
|No sale => nothing happens
|A deal => roll on Tinkerer's Wares
|A bargain => roll twice on Tinkerer's Wares

|Tinkerer's Wares: 1d6
|1-2: You gain 1 Healing Potion
|3-5: You gain 1 Black Ash Dart
|6: You gain 2 Healing Potions
```

Add `(Mystery)` after the dice to hide rows until they are won:

```
|Grave Goods: 1d6 (Mystery)
|1-3: You gain 1 Healing Potion
|4-6: +1 hero token
```

---

## 8. Knacks: rewarding what makes each hero different

Full rules: `KNACKS_REFERENCE.md`. Heroes always act alone, so knacks check only the hero rolling.

### Riders

Extra `|` lines after the tiers.

```
|Climb Test: Might (Climb)
|...
|...
|...
|Edge: you can fly
|Bane: you are small
|Edge (Round 1): you were a Farmer
```

Effects: `Edge`, `Double Edge`, `Bane`, `Double Bane`, `Allow`.

### Secret options

`Allow` hides the option from any hero who doesn't qualify.

```
### Talk to the wolves

|Allow: you can speak with animals
|You gain 1 hero token
```

### Knack versions

`#### If <requirement>` gives a different version of the option to heroes who qualify.
The first one that matches wins.

```
### Cross the chasm

|Leap Test: Agility (Jump)
|...

#### If you can teleport

|Blink Test: Reason (Magic)
|...
```

### Requirements

Join with `or`. Examples: `you can teleport`, `you can fly`, `you can speak with animals`,
`you can deal fire damage`, `you are immune to fire`, `you have the Lucky Dog perk`,
`you were a Farmer`, `you worship Grole the One-Handed`, `your kit is Mountain`,
`you carry a Healing Potion`, `you are small`, `you speak Zaliac`, `you are a Dwarf`,
`you are skilled in Track`, `your Renown is 2 or higher`.

---

## 9. Delves

A montage option containing `Delve: <Name>` (and no test) sends that hero into a
solo delve. The whole delve is their one turn.

```
### Enter the tomb

Delve: Forbidden Tomb
```

### Random delve

Obstacles come in random order. A chest comes every 1-2 obstacles. The hero
pays 1 Recovery to press deeper.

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

### In-order delve (a story chain)

Add `Order: in sequence`. Obstacles come in the written order and pressing on is free.

```
# Delve: The Lost Boy

Order: in sequence

## Obstacle: Where Did He Go?
...
## Obstacle: The Sinkhole Cave
...

## Continue
PC: He's still out there.

## Turn Back
PC: I can't go any further tonight.

## End
The mother weeps and hugs everyone.
```

---

## 10. Negotiation beats

The party picks who speaks and what they say. The game works out the numbers.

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

## Argument: Offer him a cut
Appeals: Greed
PC: There is more in this road than you are collecting.
|Test: Presence (Persuade)
|Edge: you speak Zaliac
Lands: Now that is a sound I know.
Falls short: Show me coin, not promises.
Backfires: You take me for a fool?

## Argument: Show him the baron's writ
Appeals: Higher Authority
PC: By order of the baron.
Fails: The baron is three days away.

## Offer: Yes, but
You may cross, for 20 gold a head.
|The encounter begins with a fair roll

## Offer: No, and
|+2 malice
```

| Line | Means |
|---|---|
| `Played by:` | Bestiary monster for the portrait. |
| `Attitude:` | Hostile, Suspicious, Neutral, Open, Friendly or Trusting. |
| `Language:` | NPC's language. Speakers in the party add patience. |
| `Renown:` | `Unknown`, `Famous` or `Infamous`. |
| `## Motivation:` / `## Pitfall:` | What the NPC wants / hates. |
| `Clue:` | A hint players see. |
| `Start:` | `Hidden`, `Known`, or `Unlocked by <label>` (unlocked by `you uncover <label>`). |
| `## Argument:` | Something the heroes can say. |
| `Appeals:` | Which motivation or pitfall it hits, or `Nothing`. Never shown. |
| `PC:` | What the hero says. |
| `Lands:` / `Falls short:` / `Backfires:` | NPC replies. `Fails:` for a pitfall. |
| `\|Allow:` | Makes it a knack argument, only for heroes who qualify. |
| `## Offer:` | `No, and` / `No` / `No, but` / `Yes, but` / `Yes` / `Yes, and`. `\|` lines are its effects. |

Give every motivation a clue, and let earlier beats uncover something.

---

## 11. The encounter beat (the fight)

```
# Encounter

Trap: Place 4 Snare Trap objects in Trap zones and delete the other Trap zones.
Hostages: Civilian tokens stay out of initiative.
Monster AI: Bully on
Victory: The heroes also win once every Dwarf on the map is defeated.
Mark: Chorister
Parallax: Slight
Level: 2
Consequence: Retreat

[[encounter]]
```

The first `[[encounter]]` is the fight. Build it in the encounter builder.

| Line | Does |
|---|---|
| `<Label>: Place <n> <Object> objects in <Zone> zones [and delete the other <Zone> zones]` | Scatters objects (traps) on random tiles of a zone. |
| `<Label>: <Name> tokens stay out of initiative.` | Bystanders: no turns, AI ignores them. |
| `Monster AI: <Behavior> on/off [for <monsters>]` | Behaviors: `Bully`, `Avoid Opportunity Attacks`. |
| `Victory: ... every <Keyword> on the map is defeated.` | An extra way to win. |
| `Mark: <names>` | Red arrows point at those enemies. |
| `Parallax: None / Slight / Normal / Pronounced` | Fixes parallax for the encounter. |
| `Level: N` | Hero Level the fight is built for. Monsters scale to the party. |
| `Minimum Victories: N` | Heroes fight as if they had at least N Victories. None go home. |
| `Consequence: Retreat / Death / Lost` | What happens to a hero who dies. Default Retreat. |

### Reinforcements

Written **after** the `[[encounter]]` and the setup lines.

```
## Reinforcements: The Golden Hand

Arrive: every round from round 2
Enter: the Reinforcements zone
Shout: Don't let them get away!
Shout: After them, lads!

[[encounter]]

[[encounter]]
```

- `Arrive:` `round 3`, `rounds 2 and 4`, `rounds 2-4`, `every round`,
  `every other round starting round 3`, `every 2 rounds from round 2 until round 6`.
- `Enter:` the zone they appear in. Without it they use their saved positions.
- `Shout:` one is said at random when they arrive.
- Each `[[encounter]]` is a group. Several groups take turns arriving.

### Narration

Read-aloud text that types across the top of the screen at a set moment.

```
## Narration: The Dead Charge

When: Zombies move and use Clobber and Clutch
Narrate: "The zombies lurch forward, hands grasping."
Narrate: "Rotting fingers close on you."
Repeat: once
```

- `Narrate:` lines are alternatives; one is picked at random.
- `Repeat:` `once` (default), `every time`, `once per round`, `twice`, `up to 3 times`.
- `When:` examples:
  - Monsters: `The monsters' first turn`, `Goblin acts`, `Goblin moves`, `Goblin charges`,
    `Goblin attacks`, `Goblin uses Spear Charge`, `Goblin spends Malice`,
    `Goblin uses a villain action`, `Goblin retreats`.
  - The fight: `The fight begins`, `Round 3 begins`, `Each round begins`,
    `Goblin is winded`, `Goblin is destroyed`, `The last Goblin is destroyed`,
    `The captain is destroyed`, `Half the monsters are destroyed`, `One monster remains`,
    `Reinforcements arrive`, `A hero is winded`, `A hero is dying`, `A hero dies`.
- Monster names must match the bestiary exactly. `A monster` means any.

---

## 12. Branching

By default beats play top to bottom. To fork, name the beats and use `Go to:`.

```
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

Go to: The Fight

# Montage: The Ambush
...
Go to: The Fight

# Encounter: The Fight
[[encounter]]
```

| Where | Does |
|---|---|
| Under a narrative option | Ends the narrative and goes there. |
| `go to X` in a tier line | Goes there on that result. |
| Last line of a montage, encounter or negotiation | Where it goes when done. |
| `\|Go to: X` under a negotiation offer | Where taking that deal goes. |

- `Go to: Conclusion` ends in a win (a win with no fight if no fight happened yet).
- `Go to: Defeat` ends in a loss.
- `Go to: End` inside a narrative ends just that narrative.
- **Forgetting a `Go to:` is the common mistake**: play runs on into the next beat.
- Only one fight per path.

### Skipping a beat

```
# Montage: The Second Wave
Only if: the party chose "Circle round and strike first"
```

Leave the last of several versions without `Only if:` so one always plays.

### Different fights

Put `When <condition>:` (nothing after the colon) above an `[[encounter]]`. The
first one that matches is the fight. Leave the last one ungated.

```
# Encounter: The Fight
When the party went to "The Parley":
[[encounter]]
[[encounter]]
```

### Conditions that remember choices

| Condition | True when |
|---|---|
| `the party chose "Walk away"` | The group voted for it. |
| `the party chose "Walk away" at "The Camp"` | Same, in that section. |
| `a hero chose "X"` / `every hero chose "X"` / `most heroes chose "X"` | Individual choices. |
| `the party went to "The Parley"` | That beat was played. |
| `"The Ambush" was a failure` / `a partial success` / `a total success` | That montage's result. |
| `the party took the "Yes, but" deal` | Negotiation result. |
| `5 or more heroes` | Party size. |
| `there was no fight` | No fight yet. |

Test a branch with `/eotwstartat The Ambush; chose Circle round and strike first`.

---

## 13. Series: several parts played in order

Each part is its own game. Name each part's map `Encounter: The Sunken Keep (Part 1)`,
`(Part 2)` and so on. Each part's script starts with a part heading.

```
# Part 1: The Gatehouse
Track: Alarm (Hidden) -- how alert the defenders are
Track: Renown -- how well the town knows the party
Secret result: You learn something about Velkhara.
```

| Line under the part heading | Does |
|---|---|
| `Track: <Name>` | A story number shown to players. Starts at 0. |
| `Track: <Name> (Hidden)` | Players never see it. |
| `Track: <Name> (Secret)` | Hidden, but raising it shows "You learned something...". |
| `Secret result: <text>` | Replaces that "learned something" line. |
| `Coming soon` / `Coming soon: <text>` | Part is locked. |
| `Coming soon at the Town Gate` | Locked at the Gate, playable in the Proving Pits. |
| `Rest does not lock this part` | Resting doesn't relock this part. |

Change a track with an effect: `Alarm +1`, `Alarm -2`, `raise Alarm by 1`.

### Results

Every montage result adds to a score (tier 3 +1, tier 1 -1, failed threat -1).
`# Results` decides what each outcome does.

```
# Results
Outcome: total success at 1, partial at 0
Total success: nothing happens
Partial success: Alarm +1
Failure: Alarm +2
The fight lasted 5 or more rounds: Alarm +1
```

### Reading the story in later parts

Conditions: `Alarm is 2 or more`, `Renown is 1 or less`, `Part 1 was a failure`,
`Part 1 was not recorded`, `Part 1 scored 0.5 or more`,
`Part 1's fight lasted 5 or more rounds`, `Part 2 had 2 or more retreats`,
`the previous part ...`.

**When lines**: right under a beat heading, applied once as the beat starts.

```
# Montage
When Alarm is 2 or more: +2 malice
When Part 1 was a failure: unlock The Watch Doubles
```

**Story text**: in Town Gate, Conclusion, Defeat and narrative sections.

```
# Conclusion

The portcullis grinds shut behind you.

If Alarm is 3 or more:
Somewhere above, horns are sounding.
Otherwise:
The keep is quiet. For now.
End
```

Always write the `Otherwise` text: until the handoff between real games is
built, later parts start as if nothing was recorded.

**Monsters that fled**: attach the built-in **Monsters Fled from Last Fight**
Encounter Script to the part's fight and draw its Stragglers Zone. Remove one
with `{One of the fleeing monsters is destroyed}`.

---

## 14. A complete small example

Master document:

```
# Town Gate

Fishermen speak of a bell tolling beneath the flooded chapel at Brackwater.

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

The chapel looms ahead.

## Round 1
4 Players: -2 Opportunity
5 Players: -1 Opportunity

[Reed Cutter's Hut]
[Sunken Shrine]
[The Tolling]

## Round 2

[Flooded Nave]

# Encounter

[[encounter]]

# Conclusion

The bell falls silent.

# Defeat

The tolling goes on, and now it calls your names.
```

Sub-document `The Tolling`:

```
## Threat: The Tolling (Required)

Each toll of the bell draws something closer from the deep.

### Muffle the bell

|Muffle Test: Might (Lift, Climb)
|Too loud => You lose 3 stamina
|Muffled => {The threat is vanquished}
|Silenced => {The threat is vanquished}. +1 hero token
|Edge: you are skilled in Climb

Consequence: You begin the encounter surprised
```
