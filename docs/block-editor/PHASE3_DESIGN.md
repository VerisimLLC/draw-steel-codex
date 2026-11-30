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
| The triggering creature in formulas | `Subject.` | `Triggerer.` |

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
  type's fields. Block formulas are rewritten between `Subject.` and `Triggerer.`; raw formulas
  get a warning. Before turning it on, check everything that finds a modifier by guid or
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

- **Roles:** "you" and "the triggering creature" (written `Subject.` or `Triggerer.` by the
  kind being saved), plus one role per `creature` symbol of the event ("the attacker"). Every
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

1. **Verify in the app** (4h coding step 5): which symbols `targetFilter` sees, how `rollType`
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

## Open questions for the owner

- Should power roll triggers get the Simple tab inside their own editor rather than a floating
  window (needs a view strip in the modifier editor too)?
- Phase 3 or later for aura-embedded triggers?
