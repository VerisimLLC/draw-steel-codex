# Phase 3 design note: the triggered ability editor

Written 2026-11-29, before any phase 3 code, as [`PHASE2_FINAL_AUDIT.md`](PHASE2_FINAL_AUDIT.md)
section 4 asked. It settles the five open questions (which records, trigger symbols, the test
picker, the "This is" switch, the Simple tab hook) and gives a build order.

It follows the original design ([`ABILITY_BLOCKS_DESIGN.md`](ABILITY_BLOCKS_DESIGN.md) 4h, 4j, 4q,
4r, 4s) and the prototype (`ui-mockup/ability-blocks-stack.html` on
`origin/claude/vibrant-mayer-tzljkn`: `kindBar`, `renderTriggeredHeader`, `compileTriggered`,
`EVENTS`, `TRIG_WHO`, `trigCondDoc`). That work exists only in the prototype; none of it is in Lua
yet. "Checked against the prototype" at the end lists where this note corrects or adds to them.

## What exists today

| Piece | State |
|---|---|
| Ability host (`MCDMAbilityBlocks.lua`) | Claims only `typeName == "ActivatedAbility"`. The round trip uses the same filter, so no trigger has been opened or checked in Lua. |
| `Block.RegisterTrigger` (`Block.lua:427`) | A shell (`id`, `words`, `order`), with no callers. |
| Test picker (`Slots._testGroups`) | Lists every registered test for every record; it cannot be scoped to an event. |
| `kindChoice` (`Page.lua:422`) | Drawn from a host field and only sets a model field. Only the stub host declares it. |
| Triggered editor (`NewTriggeredAbilityEditor.lua`) | `TriggeredAbility:GenerateEditor` (line 7059) always builds its own sectioned editor. It never goes through `AbilityEditor.GenerateEditor`, so the `AbilityEditor.RegisterView` tabs never appear on it. It edits the inner `TriggeredAbility`, not the modifier around it. |
| Power roll triggers (`PowerTableTriggers.lua`) | Edited inline in the modifier editor (event dropdown at line 639, `g_triggerChoices` at line 43). |
| Engine events | `TriggeredAbility.triggers` (`TriggeredAbility.lua:259`) plus `RegisterTrigger` calls elsewhere; `TriggeredAbility.GetTriggerById` finds both. Each entry has `id`, `text` and, for most, a `symbols` table (`name`, `type`, `desc`, `prose`, sometimes `valueOptionsSource`). |

## 1. The records a triggered host claims

One new host, `ds.trigger`, in a new file `Draw Steel Core Rules/MCDMTriggerBlocks.lua`. Both
kinds are **CharacterModifiers**, and the host claims the modifier, not what is inside it:

| | Triggered Ability | Power Roll Trigger |
|---|---|---|
| Modifier `behavior` | `trigger` | `powertabletrigger` |
| The event | `triggeredAbility.trigger` (`TriggeredAbility.triggers`) | `trigger` (`g_triggerChoices`) |
| Who sets it off | `triggeredAbility.subject` (+ `subjectRange`) | `targetType` (+ `range`) |
| Action | `triggeredAbility.actionResourceId` | `type`: trigger / free / passive |
| "Only triggers if" | `triggeredAbility.conditionFormula` | `targetFilter` (the engine reads it at `PowerTableTriggers.lua:464`; 4h's "filterCondition" was wrong) |
| Who its steps affect | `triggeredAbility.targetType` (subject / self / attacker) | the follow-up's `targetType` |
| The steps | `triggeredAbility.behaviors` | `powerRollModifier.customTrigger.behaviors` (a `TriggeredAbility` with `trigger: "d20roll"`, `hasCustomTrigger: true`) |
| Changing the roll | none | the `powerRollModifier` fields (`damageMultiplier`, `changeTarget`, `modtype`, `damageModifier`, `potencymod`) |
| Cost | `resourceCost` / `resourceNumber` | `powerRollModifier.resourceCostType: "cost"` / `resourceCostAmount` |
| The triggering creature in formulas | `Subject.` | `Caster.` (powerroll, dealdamage, casting) or `Target.` (takedamage, strike, forcemoved). **`Triggerer` and `Self` are you**, the trigger's owner (checked 2026-11-30, see "Step 1 findings") |

- **One model.** Both open into the same model that the prototype's `ab` is: name, action, cost,
  keywords, `trig` (event, who, range, action, affects, display), the condition and the steps. The
  model remembers which kind it was opened from (`source.behavior`).
- **Opening the Advanced editor's record.** `TriggeredAbility:GenerateEditor` is given the inner
  `TriggeredAbility`, so the host finds the modifier holding it (its owner path, as
  `_uploadOwner` does by guid). That lookup also checks the name, because guids are shared (F20).
- **Aura-embedded triggers** (`GenerateEmbeddedEditor`) are not claimed in phase 3: they keep the
  embedded editor.
- **The display record.** A trigger's Triggered Ability Display (`triggerdisplay`) is found by
  name, as `FindLivePartner` does, and opened with it (4q). Card edits save to the display. The
  trigger itself is untouched unless its blocks changed. Generated card text that replaces
  displays (4j) is engine work and stays out of phase 3.

## 2. Which kind it saves as

As the prototype's `compileTriggered` does:

- **An opened trigger saves as the kind it was opened as.** Saving untouched gives back the same
  record.
- **A new trigger is decided by its steps.** It is a Power Roll Trigger exactly when it has a
  "Change the roll" step and its event has a power roll trigger id. The ordinary steps then go
  into `powerRollModifier.customTrigger`. Removing the last roll-change step turns it back into a
  Triggered Ability. Each flip shows a toast ("Now happens during the roll: a step changes the
  roll." / "Now happens after the event: no step changes the roll any more."). The header's
  timing chip says which it is.
- **Converting an opened trigger is later work** (4h coding steps 2-4). It keeps the guid,
  switches `behavior`, runs the new type's defaults, copies the mapped fields and removes the old
  type's fields. Block formulas are rewritten between the two kinds' names for the triggering
  creature (`Subject.` against `Caster.` or `Target.`, by event); raw formulas get a warning. Before turning it on, check everything that finds a modifier by guid or
  behaviour: `sourceguid` links, `triggerdisplay` cards on the sheet, the character builder's
  filter on `activated/triggerdisplay/routine`, and the action bar. Until then, a roll-change step
  on an opened Triggered Ability is dimmed: "This trigger is saved as a triggered ability; making
  it change the roll is not supported yet."

## 3. Trigger events and their symbols, read from the engine

`BlockTrigger` gains fields, and a source fills them:

```lua
--- @class BlockTrigger
--- @field id string the editor's event id ("damaged"), one per row of the merged list
--- @field you string the event after "When you" ("take damage")
--- @field other string the event after "When an ally" ("takes damage")
--- @field ta? string the Triggered Ability event id ("losehitpoints")
--- @field prt? string the Power Roll Trigger event id ("takedamage")
--- @field common? boolean listed first, as the prototype's EVENT_OPTS
--- @field symbols? table<string, {name: string, type: string, prose?: string, options?: string}> what the event provides
```

- **One merged list** (the prototype's `EVENTS`): five events exist in both systems (takes damage,
  is targeted by a strike, makes a power roll, deals damage, is force moved). Two exist only as
  power roll triggers (`forcemove` "force moves a creature", `casting`). The rest exist only as
  Triggered Abilities. The 14 common events come first, then the rest.
- `Block.RegisterSource{ id = "ds.triggers", kind = "trigger", gather = ... }` walks
  `TriggeredAbility.triggers` on each gather, copying `symbols`. An engine event the Draw Steel
  list does not know still appears, with its `text` as its words, so events added by any mod show
  up without a Block Editor change.
- `MCDMTriggerBlocks.lua` registers the Draw Steel words (`you`/`other`), the `ta`/`prt` pairs and
  the common order. Every event in the content gets words: 4 rare ids opened with raw names in the
  prototype.
- **Who sets it off** (the prototype's `TRIG_WHO`): you, you or an ally, an ally, an enemy, any
  creature (both kinds), and another hero, you or another hero, another creature (Triggered
  Ability only). Choosing a Triggered-Ability-only "who" dims the roll-change steps with the reason.

## 4. How the test picker learns an event's values

The picker is given a **scope**: the condition's doc, built from the event. With no scope it
behaves as it does today, so abilities are unchanged. This is the prototype's `trigCondDoc`.

- **Roles:** "you" and "the triggering creature", plus one role per `creature` symbol of the
  event ("the attacker"). In a triggered ability they are written `Self.` and `Subject.`. In a
  power roll trigger, "you" is `Self.` (or `Triggerer.`, as content often writes it) and the
  triggering creature is `Caster.` or `Target.` by event. The prototype wrote `Triggerer.` for the
  triggering creature, which the engine reads as you. Every
  creature test works with each role ("the attacker is prone").
- **Values:** each non-creature symbol becomes a value with plain wording. Prose comes from the
  symbol's `prose`, else a Draw Steel wording table (the prototype's `SYM_PROSE`). Content needs
  a few extras the engine lists elsewhere: `Path.Forced` and `Path.Shift` for events with a path,
  `Used Ability.Free Strike` for events with an ability, and `Has Ability` / `Ability.Does Damage`
  for damage events.
- **"About this event" group** at the top of the picker (4r): yes/no symbols as tests; for each
  creature, "is you", "is within [1] square of you" and "is your ally"; for text values with
  options, "the damage type is [fire]".
- In Lua: a `testFormula` slot gets `scope = function(model) ... end`, `_openTestPicker` passes
  the scope to `_testGroups`, and `BlockTest` gains `needs? string[]` (the symbols a test reads).
  The per-event tests are generated, not registered, so `Block.ReadTest` takes the scope and tries
  them first. The creature tests take a role slot instead of hard-coding `Self`/`Target`: this is
  the biggest change to existing tests and needs a round trip of its own.
- The Who line (prototype wording): "Checked when the event happens. 'You' own this ability; 'the
  triggering creature' is whoever set it off."
- **Power roll trigger conditions see fewer symbols.** The engine evaluates `targetFilter` with
  only Caster, Target, Triggerer, Ability and Cast (`PowerTableTriggers.lua:466`). The prototype
  borrows the Triggered Ability event's symbols, Attacker and Damage included. That is wrong for
  a saved power roll trigger, as 4h coding step 5 warned. The scope for a Power Roll Trigger
  lists only what the engine provides. Verify in the app before building step 4.
- Target from the prototype: 346 of 571 conditions read entirely as blocks. Behind that are the
  readings table in 4r. "Your companion" and "your summoner" come next.

## 5. The page

As the prototype's `renderTriggeredHeader` draws it:

- **What is it:** "[Name] is a [Triggered action / Free triggered action / Passive (no action)]",
  "which costs [nothing | 3 Heroic Resource]", "and has the keywords [...]". These are the same
  rows as an ability's. Then "It [shows a triggered ability card / has no card (works in the
  background)]". New triggers default by action: triggered and free triggered show a card; no
  action shows none (4q).
- **What sets it off:** "When [who] within [N] squares [event]", with "within N squares" hidden
  for "you". Then the timing chip "Happens during the roll" / "Happens after the event", and
  "Only triggers if [+ test]".
- **Who its steps affect:** "[the triggering creature / you / the attacker]". "The attacker" is
  offered only for events with one (damaged, struck, forcemoved).
- **When it's used:** the steps. "Change the roll" is a shelf category with Halve the damage,
  Change the damage, Edge or bane, Change potency and Change the target. Its blocks go only in the
  top list. They are not allowed inside a Logic block ("use 'Only triggers if' instead"). They are
  dimmed with the reason on events with no power roll trigger. `listNames` reads "the steps".
- **Card:** the trigger card from the display (Trigger and Effect paragraphs), editable like the
  ability card.
- **Advanced settings:** power-roll-only settings with no block yet open as Advanced settings and
  keep their values: `triggerBefore`, `multitarget`, `abilityFilter`, `rollType`,
  `additionalCostModifiers`, `armEffect`.
- **Addition to the prototype:** the usage limit row ("and can only be used [once per round]"),
  worded as the ability header now is. The prototype keeps `usageLimitOptions` but has no row.
  Triggers need it (memory: triggered abilities need a usage limit).

## 6. What the "This is" switch does

As the prototype's `kindBar`: "This is [an ability | a triggered ability]" flips the model's kind,
and the page and the save follow it.

- **One model holds both kinds' parts**, so switching back loses nothing. In Lua the two hosts
  read and write the same model shape, and the model's kind picks the host the page uses.
- **Saving a switched record changes what is saved.** An ability becomes a `trigger` modifier;
  a triggered ability becomes an ActivatedAbility. For a new record that is just the first save.
  For an opened one it replaces the record in its owner: the same kind of move as section 2's
  conversion, with the same checks. It stays off for opened records until that work is done.
- **Addition to the prototype:** hide the switch where the owner can hold only one kind (a
  monster's trigger list, an aura).
- Build it last. The editor is useful without it.

## 7. The Simple tab in the triggered editor

`TriggeredAbility:GenerateEditor` gets the same view strip the ability editor has. That avoids a
second view registry:

- Move the strip code out of `AbilityEditor.GenerateEditor` (`_availableViews`, `_chosenView`,
  the "Simple | Advanced" tabs) into one function both editors call:
  `AbilityEditor.WrapWithViews(record, buildAdvanced, options)`.
- `TriggeredAbility:GenerateEditor` calls it with `generateSectionedEditor` as the Advanced
  builder. The existing Block Editor view's `available` (`BlockEditor.CanOpen`) already asks
  whether a host claims the record, so once `ds.trigger` claims it the Simple tab appears, behind
  the `blockeditor:simple` setting, and is the default.
- Power roll triggers have no dialog of their own. In phase 3 they open in the Simple editor
  from an "Edit as blocks" button in their modifier editor (`PowerTableTriggers.lua:639`), in the
  floating `/blockeditor` window. The Advanced editor stays the inline modifier editor.
- `GenerateEmbeddedEditor` (auras) is unchanged.

## 7a. Every string in a text file

David wants the new UI's strings in a text file, so writers can edit the words without touching
code. That applies to **the editor's own words**. Block registrations keep their words beside the
game rules they describe (block names, sentences, hover text, `help`/`who`/`groupHelp`), as
`BlockEditorText.lua` already says.

- The editor's words are in `Block Editor/BlockEditorText.lua` (`UIText.Define`, checked by
  `tests/uitext_check.lua`). As of 2026-11-29 nothing in the editor skips it: the two settings,
  the Simple tab's name and tooltip, and the "and" / "or" / "not" joins were moved there. The
  settings and the Simple tab are now declared in `MainPanel.lua`, which loads after the text file.
- Phase 3's editor words go there too: the toasts, the timing chip, the dimmed-step reasons, the
  "About this event" heading, the "Edit as blocks" button, and the view strip's words once it is
  shared with the triggered editor.
- The trigger host's event words, "who" options and header rows are block words: they are
  declared in `MCDMTriggerBlocks.lua` with the host.

## 8. Round trip and checks

`/blockroundtrip` gains the trigger host: every Triggered Ability and Power Roll Trigger in every
table, opened and saved untouched, forced, and renamed. Its display is checked with it. Recount
first: 4h counted 1,532 + 152 modifiers; the prototype's poll opened 1,148 triggers (it counted
differently). Targets are the prototype's numbers (4q, 4s):

| Check | Target |
|---|---|
| Opens without error / saves back identical / display saves back identical | all |
| Event has words | all |
| Condition entirely as blocks | 346 of 571 or better |
| Opens entirely as blocks | 823 of 1,132 or better |

## 9. Build order

1. **Verify in the app** (4h coding step 5; done 2026-11-30, see "Step 1 findings"): which symbols `targetFilter` sees, how `rollType`
   (`ability_power_roll` vs `enemy_ability_power_roll`) relates to the event and the "who",
   whether "other" and "any" both map to `anycreature`, and where a power roll trigger's keywords
   and a Malice cost are saved (the prototype left both open).
2. **Trigger source** (section 3): fill `BlockTrigger` from the engine; a test lists every event
   with words and symbols.
3. **Host, read only:** `ds.trigger` claims both modifier kinds and opens them into one model; the
   round trip opens all of them; saving untouched is identical.
4. **Simple tab hook** (section 7) and the page (section 5) without roll changes; editing and
   saving the header.
5. **Scoped test picker** (section 4), then the readings from 4r; condition coverage in the round
   trip.
6. **Display card editing** (4q) and the card toggle.
7. **"Change the roll" blocks** and choosing the kind for new triggers (section 2).
8. **The "This is" switch** (section 6) for new records.
9. Later: converting opened records (section 2), with the switch for opened records.

Every step puts the editor's own words in `BlockEditorText.lua` (section 7a).

Steps 1-3 have no UI and can be checked by tests and the round trip alone.

## Step 1 findings (2026-11-30)

Read from the engine code and checked against all of the content (draw-steel-data YAML and the
live app):
- **A power roll trigger's formulas.** `targetFilter` and `abilityFilter` are evaluated on the
  trigger's owner with Caster, Target, Triggerer, Ability and Cast (`PowerTableTriggers.lua:450-470`).
  `Triggerer` is the owner (`triggerer = token.properties`), so `Self` and `Triggerer` both mean
  you. The creature that set it off is Caster for powerroll, dealdamage and casting, and Target
  for takedamage, strike and forcemoved (`triggerontarget`). Content agrees:
  `caster.ConditionCaster("Judged") = triggerer` ("the caster is judged by you").
- **A power roll trigger has three conditions:** `targetFilter` (29 in content), `abilityFilter`
  (25: the ability used, `Ability.Keywords has "Strike"`) and the modifier's own `filterCondition`
  (14: your state, `Strained > 0`, `Monster Mode = 1`). "Only triggers if" maps to `targetFilter`;
  the other two need their own rows or stay Advanced settings (step 5).
- **rollType** sits on the inner power modifier: `ability_power_roll` 123, `enemy_ability_power_roll`
  26 (mostly with targetType self), `all` 2. The trigger path (`applyTriggerToPowerRoll`) does not
  read it. It is kept as saved; a new power roll trigger writes `ability_power_roll`, as the
  Advanced editor does.
- **"Who sets it off".** A triggered ability's `any` includes you and `other` does not
  (`TriggeredAbility.lua:1549`). A power roll trigger's `anycreature` has no branch, so it
  includes you. So `any` maps to `anycreature`, and `other` (133 in content) has no power roll
  form.
- **Cost and keywords.** A power roll trigger's cost is `powerRollModifier.resourceCostType`:
  `cost` spends Heroic Resource or Malice, whichever the owner has
  (`GetHeroicOrMaliceResourcesAvailableToSpend`), so a monster's Malice cost is `cost` too, and
  `epic` spends the epic resource. Its keywords are `powerRollModifier.keywords` (all 151 have it).
- **A triggered ability's action** is `actionResourceId`: `CharacterResource.triggerResourceId`
  and `freeTriggeredActionResourceId`, or `none` (the type's default). Content also uses Maneuver
  (2) and Free Maneuver (3).
- **Counts:** 1,620 triggered abilities and 152 power roll triggers in the live app (1,772).

## Steps 2 and 3 done (2026-11-30)

- `Draw Steel Core Rules/MCDMTriggerBlocks.lua` (registered after `MCDMAbilityBlocks`): the merged
  event list (58 events, every engine event included), the read-only `trigger` host, and its
  header fields (name, event, who, range, action, affects, condition). Values the editor has no
  word for are kept as `<kind>:<saved value>` and written back as they were.
- Generic changes: `BlockHost.stepsOwner` (steps kept in an inner ability) and `BlockHost.preview`
  (a host draws its own side-panel card); `BlockTrigger` has its new shape.
- `MCDMAbilityBlocks.lua` shares its helpers as `AbilityBlocks` (field helpers, header slots,
  finding, saving and listing records).
- **Round trip, live:** 1,772 of 1,772 save back identical, plain and forced. **1,477 open with
  every step as a block** (83%; the prototype's target was 823 of 1,132). No header slot locked.
  Only 6 values have no word: Maneuver (2) and Free Maneuver (3) as a trigger's action, and one
  `hit` event that the engine does not define (a dead trigger in content).
- `tests/block_trigger_test.lua` (25 checks): the event list, both kinds reading the same values,
  edits written to each kind's field, unknown values kept, a power roll trigger with no follow-up.

## Step 4 done (2026-11-30)

- **The Simple tab in the triggered editor.** `AbilityEditor.WrapWithViews(record, args)` puts any
  editor in the same frame as the ability editor's tabs (title, subtitle, Simple | Advanced
  editor), so the tabs stay put when switching. `TriggeredAbility:GenerateEditor` uses it when it
  is given `options.owner`, the trigger modifier. The trigger modifier's "Edit Ability" button
  passes it (`CharacterModifier.lua`), and `ShowEditActivatedAbilityDialog` takes it out of its
  options so it does not reach `gui.Panel`.
- **Power roll triggers:** an "Edit as blocks" button at the top of their modifier form opens the
  floating Block Editor window with the new `inPlace` option: it writes into the modifier and calls
  the form's Refresh, and the form saves as it saves its own changes. The words are in
  `BlockEditorText.lua`.
- **The page** follows section 5: What it is (name and action, cost, keywords, usage limit), What
  sets it off ("When [who] within [N] squares [event]", worded "When you ..." for you; "after the
  event" or "during the roll"; Only triggers if), Who its steps affect, When it's used. Rows show by
  kind (a `kind` field the model reads and never writes). Each kind offers only what it can save:
  a power roll trigger lists its 7 events and 5 "who" choices. A value with no word is still
  offered as it is saved (a Maneuver action). The trigger host uses the ability host's shelf.
- **Usage limit, found on the way:** a triggered ability's limit is kept in three places. The
  game reads the inner ability's `usageLimitOptions`. The Advanced editor shows the modifier's
  `resourceRefreshType` and `numCharges` and copies them in, counting uses against the modifier's
  guid. The limit and charges fields write all three.
- **Checked:** the round trip is still 1,772 of 1,772 identical, plain and forced, with no slot
  locked; `block_trigger_test.lua` has 44 checks; the type check and the generic-UI check are clean.
  In DMHub: Entropy Ward (Talent) opened on the Simple tab inside its dialog and switched to the
  Advanced tab and back; Arrest (Censor) opened in the Edit Trigger window. Not yet done by hand
  in the app: an edit made through the page and saved, and the "Edit as blocks" button inside a
  real modifier form. Unit tests cover the writes.
- **Left for later steps:** the condition is still a formula (step 5); a power roll trigger has
  no card preview (step 6); the window's "Advanced editor" tab does nothing for a power roll
  trigger (as in any floating Block Editor window).

## Step 5 done (2026-11-30)

- **Test scopes (generic).** `BlockTestScope` says whose names a test formula reads (its roles:
  a bare name, `Subject.`, `Caster.`...) and which tests are its own. A `testFormula` slot gets
  one through `slot.scope(values)` from its row's values. `Block.ReadTest(node, scope)` tries the
  scope's own tests first. `Block.TestsFor(scope)` lists them first, then the registered tests whose
  `scopes` fit; a test with `scopes = {"default"}` is for formulas with no scope (an ability's).
  Tests get the scope in `make`, `read`, `words` and `write`. A scope's `labelWords` swaps words
  in the picker's labels ("The target" -> "The triggering creature").
- **The ability's tests are role-aware** (`MCDMAbilityBlocks.lua`): `_subject(path, scope)` reads
  names by the scope's roles (an ability's are unchanged: bare or `Target.` is the target,
  `Caster.` is you). Enemy, potency and "distance from you" stay ability-only. New: "is concealed,
  or affected by a save-ends effect" (`ds.state`). Also fixed for abilities: a "has" test written
  `not (X has Y)` kept its brackets and the case of its keywords when rewritten.
- **Trigger scopes** (`TriggerBlocks.ConditionScope(kind, event)`):
  - a triggered ability's condition: you (bare, `Self`), the triggering creature (`Subject`),
    each creature and ability the event names, and "About this event" tests made from the event's
    values (yes/no, numbers, text such as the damage type, sets such as keywords), plus "is you",
    "distance from you", "is your ally", "the ability used is a free strike" and "the ability
    used's name is ...". Path and damage events get the extra values content uses.
  - a power roll trigger's condition: you (bare, `Self`, `Triggerer`), the creature using the
    ability (`Caster`), its target (`Target`; first for takedamage, strike and forcemoved) and the
    ability. It has no event values (the engine gives none).
- **Result, live:** of 936 trigger conditions, **664 read entirely as blocks (71%)** (prototype:
  346 of 571, 61%). Every part a test reads writes back exactly as written when edited (0 of 936
  differ); all 1,772 triggers and 3,013 abilities still save back identical. Most common parts
  still formulas: `LineOfSight(Subject, Self)` (11), `Self.CompanionRampaging` (9),
  `Path.DistanceToCreature(Self)` (8), `Cast.*` reads (~25), `(Stamina + Damage)` sums (~12).
  Next candidates: "your companion" / "your summoner" roles (design 4r).
- **Tests:** `block_trigger_test.lua` 58 checks (scopes, each generated test reads and writes back),
  `block_test_picker_test.lua` 13 (a scope's tests first, other scopes' hidden).
- **Checked, no change needed:** an ability's "Can only be used when" requirement (its
  `reasonedFilters`) reads a bare name as the target's. That is right: the engine checks each one
  against each target (`ActivatedAbility.lua:1896`, `targetToken.properties:LookupSymbol`). The
  prototype's "checked against you" describes a different field.

## Step 6 done (2026-11-30)

- **Partner records (generic).** `BlockHost.partner` names a second record edited with the host's
  own, kept beside it rather than inside it: `find` (from the live record), `fields` (the slots it
  holds), `toggle` (a slot whose "off" removes it, "on" adds one), `create` and `remove`.
  `BERecordCache.Open(record, host, partner)` reads its slots into the model (and keeps a copy as
  `model.partnerSource`); `SavePartner` writes them into a copy; `SavesUnchanged` checks it too.
  The window's upload writes the partner, or adds or removes it, after the record. The side
  panel's `preview` and `cardLines` now also get the model.
- **The trigger's card** (`MCDMTriggerBlocks.lua`): the Triggered Ability Display beside the
  trigger, found as the game finds it, by name in any case (the inner ability's name for a
  triggered ability, the modifier's for a power roll trigger), anywhere in the same table row or
  monster. Its trigger, effect, flavor, distance and target lines are typed over on the card in
  the side panel, which now draws the display itself. Renaming the trigger renames its card, so
  the link holds (a name that already matches in another case is left alone).
- **The card toggle:** "It [shows a triggered ability card / has no card (works in the
  background)]" in What it is. Off removes the display on save; on adds one right after the
  trigger, named and typed to match, with the trigger's source and domains.
- **Checked:** 309 of 1,772 triggers have a card (197 triggered abilities, 112 power roll
  triggers); all 1,772 save back identical with their cards, plain and forced, nothing locked.
  `block_trigger_test.lua` has 68 checks (finding, reading, editing, renaming, removing and adding
  a card). In DMHub, Summoner's *Halt!* opened with its card drawn and editable.
- **Not done by hand in the app:** typing over a card line and saving, and turning a card on or
  off. That writes into real class data, so it was left to the unit tests.
- **Left:** a new trigger's toggle should default by action (4q); there is no "new trigger" path
  in the Simple editor yet. A power roll trigger's card has no "Trigger:" line drawn when it is
  passive, so its "+ trigger text" link shows under the card instead.

## Step 7 done (2026-11-30)

- **"Change the roll" is its own section and list** (`rollChanges`), shown only on a power roll
  trigger (sections now take a `when`). This differs from the prototype, which put the blocks in
  the top list of steps: here they are fields of the power modifier, not steps, so a host list
  (as an ability's requirements are) reads and writes them, and the steps stay steps.
- **Six blocks**, in the "Rolls" colour, each standing for power modifier fields:
  - the roll deals half damage / no damage (`damageMultiplier`, 70 in content);
  - the roll gets an edge, bane, tier... (`modtype`, the engine's own list; 29);
  - the roll's damage changes by [formula] (`damageModifier`, 5);
  - the roll's potency changes by [n] (`potencymod`, 6);
  - the roll gains [n] surges (`surges`, 2);
  - the roll targets another creature within [n] squares (`changeTarget`, `changeTargetRange`;
    42). A saved range of "none" reads as no limit and is saved back as written.
  Taking a block away clears its fields; fields no block reads (`changeTargetFilter`,
  `triggerBefore`, `adjustments`...) are kept as saved. The shelf has a "Change the roll"
  category.
- **On a triggered ability** the section is hidden, "It happens after the event, so it cannot
  change the roll" says why, and a roll change placed anyway is flagged in the checks (it is not
  saved). The trigger host also reports "Saves back unchanged" like the ability host.
- **Kind of a new trigger:** not built. The Simple editor has no way to start a new trigger yet,
  so there is nothing to choose a kind for; opened triggers keep theirs (section 2).
- **Checked:** 136 of 152 power roll triggers open with their roll changes as blocks; all 1,772
  triggers and 3,013 abilities save back identical, plain and forced. `block_trigger_test.lua` has
  76 checks. In DMHub, *Did This Really Happen?* (Vampire) shows "The roll deals no damage" and
  "The roll targets another creature".

## Starting a new trigger (2026-11-30)

**How a trigger is created today:** "+ Add Modifier" in a feature opens the modifier picker,
where the author picks "Triggered Ability" or "Power Roll Trigger". The new modifier opens in the
Simple editor: a triggered ability from "Edit Ability" (the Simple tab), a power roll trigger from
"Edit as blocks". So the kind is chosen when the trigger is added, by its modifier type.

**Built:** "Start from" on a blank trigger (no steps, no roll changes, no condition), with
starters of its own kind. Its hint says that a trigger's type decides whether it changes the roll.
- Triggered ability: "Strike back when hit" (take damage, the attacker, a damage step), "Help an
  ally who takes damage" (an ally within 5, a heal step), "At the start of your turn" (passive,
  a resource step).
- Power roll trigger: "Halve the damage" (you or an ally within 1 takes damage), "Give an enemy's
  strike a bane", "Redirect a strike".
- Generic: a template item can have `when(values)` (offered only for some records), and
  `BlockTemplates` gains `hint` and `blank(model)`.

**Fixed on the way (a step 4 bug):** the slots that show one field in different rows (the event
worded for "you", a power roll trigger's own "who", the condition) now move together. Changing a
power roll trigger's "who" in the page left the row reading the old value.

**Checked:** in DMHub, a blank trigger of each kind (built in memory, kept in no table) showed only
its own starters, and a starter wrote its event, who, range, action and step or roll change into
the trigger. `block_trigger_test.lua` has 85 checks.

**Not done, and why:**
- **Switching the kind inside the Simple editor.** The trigger is shown by a feature editor built
  for its modifier type; changing the type under it leaves that editor showing the wrong form.
  The feature's modifier type is where the kind is changed.
- **Adding a card to a trigger that was never saved.** The card goes beside the trigger in its
  stored entry, which a brand-new trigger does not have yet: save the feature first.

**Superseded (2026-11-30): see [`STEP8_KIND_SWITCH.md`](STEP8_KIND_SWITCH.md), the locked step 8 brief. The recommendation below rested on a wrong assumption (heroes' abilities and triggers share feature lists).** ~~Step 8 ("This is an ability / a triggered ability") is not needed as designed.~~ An ability and
a trigger are created in different places (a class's ability list, a feature's modifiers), and the
author chooses between them there. A switch would have to move the record between those places,
under the editor showing it. Recommendation: drop step 8, and keep step 9 (converting an opened
trigger between its two kinds) for later, with the checks in section 2.

## Checked against the prototype and 4h (2026-11-29)

Corrections to the first draft of this note:
- The host claims the **CharacterModifier** (`trigger` / `powertabletrigger`), not the inner
  `TriggeredAbility`. The draft also had the field mapping crossed: `subject`/`subjectRange` are
  the Triggered Ability's, `targetType`/`range`/`type` are the power roll trigger's.
- An opened trigger **keeps its kind** (prototype). Only new triggers are decided by their steps.
  The draft converted opened records on save, which is 4h's later work.
- Roll-change steps are **dimmed with a reason**, not hidden, and are top-level only.
- The header follows the prototype's sections and wording (What is it / What sets it off / Who
  its steps affect / When it's used, the timing chip), not the draft's own rows.
- Added from 4h and the prototype: the merged event list's shape, the 8 "who" options, `Subject.`
  vs `Triggerer.`, the "Who its steps affect" choice, the Advanced settings list, the guid checks,
  and verifying in the app as step 1.

Where this note corrects the prototype and 4h:
- A power roll trigger's condition field is `targetFilter`, not `filterCondition` (4h). It does not
  see the Triggered Ability event's symbols (the prototype assumes it does).

Additions not in either: the usage limit row, hiding the switch where the owner holds one kind,
the shared view strip (`WrapWithViews`), and "Edit as blocks" for power roll triggers.

## Owner's answers (2026-11-30)

- **Power roll triggers use the same editor as triggered abilities.** "A user shouldn't see a
  difference between triggered abilities and power roll triggers." Built the same day: a power
  roll trigger's form in a feature shows what a triggered ability's shows (its filter condition
  and an "Edit Ability" button), and the button opens the same Edit Ability dialog, titled with
  its name, subtitled "Triggered Ability Editor", with the Simple tab and its full old form as
  the Advanced tab (`PowerTableTriggers.lua`, `_powerRollTriggerSummary`). The floating "Edit as
  blocks" button is gone. Still different: no "This is" switch on a power roll trigger (step 9).
- **Triggers inside auras: later,** not phase 3.
