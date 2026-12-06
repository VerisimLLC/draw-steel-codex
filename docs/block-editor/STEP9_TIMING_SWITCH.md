# Step 9 brief: when a trigger acts (after the event, or during the roll)

Status: **LOCKED** (2026-12-04): all decisions made. Started 2026-12-04. Decisions are added to the ledger at the end as they
are made; where the text and the ledger disagree, the ledger wins.

## 1. The problem

A trigger is stored as one of two modifier types, picked in "+ Add Modifier" before the editor
opens: a **Triggered Ability** (`trigger`, acts after its event) or a **Power Roll Trigger**
(`powertabletrigger`, acts while a power roll is open and can change it). Authors do not know
these names or the difference; they know *when* the trigger should act. Today an opened trigger
cannot change type, so an author who picked wrong must delete it and start again (Hodent review
P4; PHASE3_DESIGN.md section 2 "Converting an opened trigger is later work").

**For whom:** both personas. The set-and-forget author must never meet the type names; the
director gets the switch without rebuilding the trigger.

**Done when:** an opened trigger can be switched between acting after its event and acting during
the roll from "What sets it off", saved in place (same guid), with a warning naming anything the
switch loses.

## 2. Standing decisions this builds on

- Step 8 (STEP8_KIND_SWITCH.md): the "This is an ability / a triggered ability" switch converts a
  copy and writes on Save; switching back before Save restores the original; the Save model holds
  edits until Save.
- Phase 3 step 7: on a power roll trigger, "Change the roll" holds its roll-change blocks.
- 4h (ABILITY_BLOCKS_DESIGN.md): the mapping tables (event, who, range, action, condition), the
  guid-keeping type change, and the checks of everything that finds a modifier by guid or type.
- Hodent review 2026-12-04: "block" and "requirement" vocabulary; plain menus for value choices.

## 3. Decided design (so far)

- **The choice lives in "What sets it off"**, in words about timing, never the type names.
- **What does not carry over is lost, with a warning.** No stash for switching back after Save.
- **The words:** a row in "What sets it off" reads **"It happens [after the event | during the
  roll, so it can change it]"**, one editable choice like every other row. It replaces today's fixed
  lines ("It happens after the event. To change the roll instead, use a Power Roll Trigger." and
  "It happens during the roll, and can change it.").
- **Events that have only one timing show the row with the other choice dimmed and why.** After-only
  events (start your turn, die, ...): "during the roll" is dimmed, "Only events with a roll can
  change it." The two roll-only events (start using an ability, force move a creature): "after the
  event" is dimmed, "This event only happens during a roll." (copy to sign off).
- **The loss warning is a Checks row while the switch is unsaved**, naming what Save will drop
  ("Saving drops: Halve the damage"); it goes away after Save or when switched back.

- **Who sets it off, switching to "during the roll":** "another hero" becomes "an ally", "you or
  another hero" becomes "you or an ally", "another creature" becomes "any creature"; the warning
  names each change.
- **A requirement the editor cannot read** (a hand-written formula) is dropped on the switch, and
  the warning says so; requirements read as blocks are rewritten to the other kind's names.
- **Copy (signed off):** "Only events with a roll can change it." / "This event only happens during
  a roll." / "Saving drops: {list}."
- **Edge cases checked in the app (2026-12-04):** Display Tooltip cards link by name, which the
  switch keeps (198 of 1,633 triggered abilities and 113 of 152 power roll triggers have one);
  both kinds live as modifiers in feature lists, monsters included (699 and 63), so the in-place
  type change works there too; the guid is kept, so `sourceguid` links hold.

## 4. Scope found while designing (2026-12-04)

Neither of these was covered by phases 1-3:

| Where | Count in content | Simple editor today |
|---|---|---|
| Power roll trigger, ordinary blocks (`customTrigger`) | 58 of 152 | shown as "When it's used" |
| Power roll trigger, before-the-roll blocks (`triggerBefore`) | 29 of 152 | kept as saved, not shown or editable |
| Modify Power Roll modifiers (`power`) | about 850 | no Simple editor |
| ... with custom-trigger blocks | about 60 | Advanced editor only |
| ... with before-the-roll blocks | about 20 | Advanced editor only |

The trigger host claims only `trigger` / `powertabletrigger` modifiers and the ability host only
`ActivatedAbility`, so a bare inner `TriggeredAbility` (a Modify Power Roll's `customTrigger` or
`triggerBefore`) opens in the Advanced editor only.

**Correction (owner, 2026-12-04):** Modify Power Roll is already in blocks. The "Change the roll"
blocks (Halve the damage, Edge or bane, Change the damage, Change potency, Add surges, Change the
target) each write a field of the `power` modifier inside a power roll trigger
(`powerRollModifier`), and its custom trigger is "When it's used". So:

- **In this step:** that same modifier's before-the-roll trigger (`triggerBefore`) gets its own
  section, shown and editable like "When it's used". It "must come through".
- **Not a separate step:** standalone Modify Power Roll modifiers (in features, classes, gear,
  ongoing effects) open in the Simple editor when feature modifiers do (the feature and class
  editor work). They will reuse the "Change the roll" blocks and both trigger lists.

## 5. Build order

1. **Before the roll** on power roll triggers: a section "Before the roll" above "Change the roll",
   shown only during the roll, holding `powerRollModifier.triggerBefore`'s blocks (a second inner
   steps list, as "When it's used" holds `customTrigger`'s) and its requirement
   (`triggerBeforeCondition`, "Only if + requirement"). Round-trip all 152 power roll triggers
   unchanged before going on.
2. **The timing row** in "What sets it off", replacing the two fixed lines, with the dimmed choice
   and its reason on events that have one timing.
3. **The converter** (both directions, on a copy, written on Save like step 8's switch): keep the
   guid; switch `behavior`; run the new type's defaults; move "When it's used" between
   `triggeredAbility` and `powerRollModifier.customTrigger`; map event, who (nearest match), range,
   action and requirement (rewritten names; unreadable ones dropped); drop roll changes and
   before-the-roll blocks going to "after"; clear the old type's fields.
4. **The warning row** in Checks while the switch is unsaved, listing everything Save drops.
5. **Save and refresh** as step 8 does (upload at once, caches by guid cleared, the modifier
   form rebuilt), then test in the app: switch each way on real records, save, reopen, and check
   the card, the action bar and the roll dialog.

## 6. Decision ledger

| Date | Decision | Why |
|---|---|---|
| 2026-12-04 | The timing choice lives in "What sets it off", worded as timing; the type names never show. | Owner: "The user has no idea what a triggered ability vs a power roll trigger is." |
| 2026-12-04 | What does not carry over in a switch is simply lost, with a warning. | Owner. |
| 2026-12-04 | D1: "It happens [after the event \| during the roll, so it can change it]". | Owner picked the plain timing sentence over "reacts / changes" and event-specific words. |
| 2026-12-04 | D2: events with one timing show the row with the other choice dimmed and the reason (both directions). | Owner: show it dimmed with why, which teaches that the option exists. |
| 2026-12-04 | D3: the loss warning is a Checks row until Save. | Owner: quiet, always visible, no extra click. |
| 2026-12-04 | Who: nearest match, warned. A requirement the editor cannot read: dropped, warned. Copy signed off as written. | Owner accepted the recommendations ("Submit"). |
| 2026-12-04 | Edge cases: cards (linked by name), monsters (modifiers in features) and `sourceguid` (guid kept) all carry over. | Checked in the app. |
| 2026-12-04 | A power roll trigger's before-the-roll blocks (`powerRollModifier.triggerBefore`) are shown and editable in this step. Standalone Modify Power Roll modifiers are not a separate step: they come with the feature editors and reuse these blocks. | Owner: "That must come through"; Modify Power Roll is already in blocks ("Change the roll"). |
| 2026-12-04 | Switching to "after the event" drops before-the-roll blocks, with the warning; they are not moved into "When it's used". | Owner. |
| 2026-12-04 | Before-the-roll section: "Before the roll", above "Change the roll", shown only during the roll. | Proposed in chat; not objected to. |
| 2026-12-04 | **Brief locked.** | All decisions made. |
| 2026-12-04 | Build: parts 1-4 done (Before the roll; the timing row; the converter as `FIELDS.kind` with `reshapes`; the Checks rows). An action the editor has no word for becomes a triggered action, warned ("Its action becomes a triggered action."); who changes get their own row ("Who sets it off changes from ... to ..."). Verified on copies: all 1,785 triggers save back unchanged; all 548 that can switch convert and read back, and switching back before Save restores them exactly. Part 5 (Save on a real record in the dialog) is next. | Build. |
| 2026-12-04 | Part 5 checked on a scratch trigger in the Edit Ability dialog (in memory, no upload): switched each way and saved; the modifier changed type in place with the same guid, and the dialog and its form reopened on the new type. Fix found: the converter now sets the power modifier's name to the trigger's, as the Advanced form keeps them alike; renaming a power roll trigger keeps the two in step. Not yet checked: the card, the action bar and the roll dialog in play. | Build. |
| 2026-12-05 | **Checked in play** (switched in memory through the editor's Save, upload stopped, then restored; nothing uploaded). Ward of Delightful Consequences (Polder Elementalist, triggered ability on losing Stamina) became a power roll trigger (passive, on taking damage); the owner confirmed it works as a power roll trigger, its card unchanged. Resist the Unnatural (Human ancestry, power roll trigger) became a triggered ability (triggered action, on losing Stamina); its card still shows, but nothing happened after damage: its only effect was the roll change "halve the damage", which switching to after the event drops (warned in Checks before Save), so the converted trigger has no steps. Working as designed; it shows a switch can leave a trigger with nothing to do. | Owner, in the app. |
| 2026-12-05 | **Checks warns when a switch leaves nothing to do** (owner, after the Resist check): "After saving it does nothing: add a step to \"When it's used\"." going to after the event with no steps; "After saving it does nothing: add a roll change or a step." going to during the roll with none of either. Checked live on a copy of Resist the Unnatural (not saved). Tests: `block_trigger_test` had a stale check (a roll change on a triggered ability flagged), which step 9 replaced with "Saving drops"; it now checks that, and stubs the engine's `trim`. | Owner. |
