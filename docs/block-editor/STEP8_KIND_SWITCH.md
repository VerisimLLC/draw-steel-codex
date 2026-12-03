# Step 8 brief: "This is an ability / a triggered ability"

Status: **LOCKED** (2026-11-30): all decisions made, critique round folded in. All copy is signed off. Decisions are added to the ledger at the end as they
are made; where the text and the ledger disagree, the ledger wins. Supersedes the "drop step 8"
recommendation in [`PHASE3_DESIGN.md`](PHASE3_DESIGN.md) ("Starting a new trigger"), which rested
on an assumption the evidence below disproves.

## 1. Frame

**Problem.** An author who has built something as an ability and realises it should fire by
itself when something happens (or the other way round) has to rebuild it from scratch. The
Advanced editor's modifier type dropdown discards the ability when the type changes
(`CharacterModifier.lua` ~3219: `init` makes a fresh one). The prototype answers this with a
switch at the top of the page: "This is [an ability | a triggered ability]".

**For whom.**
- The set-and-forget author (most homebrewers): reads a card in a book and wants it working. They
  do not know that "triggered action" in the rules can be built two ways in DMHub, and should not
  have to.
- The power author (content team): knows the engine, wants to convert existing content
  (a monster's hand-used trigger made automatic) without losing work.

**Done looks like.** In the Simple editor an author can turn an ability into a triggered ability
and back, keeping everything both share, with the change saved in the right place for the record
and the editors around it showing the result.

**Standing decisions to respect** (ledger, `ABILITY_BLOCKS_DESIGN.md` 4h and the framework):
- 2026-11-21 (exploring): the author never picks between a Triggered Ability and a Power Roll
  Trigger; storage follows whether a "Change the roll" step exists, and switches silently, shown
  only by the timing chip. Phase 3 step 7 kept an opened trigger's kind fixed instead; this brief
  reopens that.
- One model holds both kinds' parts (design section 6).
- Saving never changes what the author did not change (round trip rule).

## 2. Evidence

**Where abilities and triggers live** (draw-steel-data, 2026-11-30):

| Owner | Abilities | Triggers |
|---|---|---|
| Classes, subclasses, gear, templates, kits | `CharacterModifier` behavior `activated` (`.activatedAbility`) in a feature's `modifiers` list: classes 434, subclasses 207, gear 54, templates 89 | `trigger` / `powertabletrigger` modifiers **in the same lists**: classes 160, subclasses 77, gear 75 |
| Monsters | `info.properties.innateActivatedAbilities` (1,473), plus 78 `activated` modifiers in features | modifiers in `characterFeatures[].modifiers` (641 `trigger`, 64 `powertabletrigger`) |
| Ongoing effects, condition riders | `activated` modifiers (45) | `trigger` modifiers (285 + 49) |
| Standard abilities | rows of their own table (140) | none |

So for every owner except monsters' innate list, switching is **a change of modifier type within
one list**, not a move between containers. Monsters' innate abilities are the exception.

**A third shape.** 109 abilities use the Trigger or Free Triggered Action but are used by hand
(mostly monsters': 46 signature, 25 heroic, 15 trigger category). In the rules these are
triggered actions; in DMHub they are ordinary abilities the player clicks when the trigger
happens. An automatic trigger and a hand-used one are both "triggered actions" to the reader.

**Engine facts.**
- `TriggeredAbility` is registered as a subclass of `ActivatedAbility`
  (`TriggeredAbility.lua:19`); `TriggeredAbility.Create` is `ActivatedAbility.StandardArgs()` plus
  `trigger = "losehitpoints"` (`:1006`). Every ability field exists on a trigger.
- Both "Edit Ability" buttons (`CharacterModifier.lua` ~2113 trigger, ~2250 activated) go through
  `editCompendiumFeature` with `destroy = savefn`. The trigger one also passes `reopen` (re-opens
  the dialog) and `owner` (step 4).
- The modifier type dropdown (`CharacterModifier.lua` ~3210) sets `behavior`, deletes a leftover
  `triggeredAbility`, runs the new type's `init` (a fresh ability) and rebuilds its panel.
- The Simple editor today: abilities open through the ability host (records typed
  `ActivatedAbility`), triggers through the trigger host (the modifier). Neither knows the other's
  record shape.

## 2b. What the prototype and design already settle

Read from `ui-mockup/ability-blocks-stack.html` (`kindBar`, `newAbility`, `compileAbility`,
`compileTriggered`, `STARTERS`, the embedded mode) and `ui-mockup/class-builder/app.js`, and from
`ABILITY_BLOCKS_DESIGN.md` (4h, 4i, 4j, 4q, ledger 2026-11-21).

- **One model holds both kinds** (prototype `newAbility`): the ability's parts (distance, target
  count and kind, target filter, requirements, its action) and the trigger's (`trig`: event, who,
  range, its own action, who its steps affect; the condition) live side by side. The switch only
  flips `kind`, so switching back loses nothing while the editor is open. Shared: name, keywords,
  cost, flavor, the steps and their modes, the card overrides.
- **The two kinds keep separate actions**: an ability's "Main action" and a trigger's "Triggered
  action" are different fields, so a switch shows the one the other kind last had (or its default).
- **What each kind saves** (`compileTriggered` / `compileAbility`): a trigger saves name, keywords,
  cost, modes, steps, event, who, range, action, who its steps affect and condition; it does not
  save distance, target count, target filter or requirements. An ability saves its own parts and
  none of the trigger's.
- **Power roll trigger or triggered ability** (ledger 2026-11-21, `compileTriggered`): an opened
  trigger keeps its kind; a new one is a power roll trigger exactly when it has a "Change the roll"
  step and its event has a power roll form. "Change the roll" in an ability is dimmed: "Changing the
  roll only works in a triggered ability."
- **The card** (4q, `compileTriggered`): a trigger shows a card or not; a new one defaults by action
  (triggered and free triggered: card; no action: none). A trigger whose card would go reports
  "This trigger's card (its Triggered Ability Display) will be removed when you save." An ability
  has no Triggered Ability Display: its card is generated from the ability.
- **Starters per kind** (`STARTERS`): the "Start from" row offers the current kind's starters.
- **Feedback** (4i problem 4, ledger 2026-11-21 "smaller fixes"): a change that alters the rules
  is never silent: the timing chip shows during/after, and a toast says when timing flips.
- **Who places the record** (embedded mode): the editor returns `{kind, rec, display}` and the
  page that opened it (the class builder) stores it. **Gap:** the class builder ignores `kind`: its
  "Gain an ability" sentence wraps any returned record in an `activated` modifier, so a flipped
  kind is not handled. The design never said what the opener does when the kind changes.
- **Not covered anywhere:** monsters (the prototype has no monster owner), when a switch takes
  effect inside a dialog that edits the record as it goes, and phasing.

**From the content** (2026-11-30): a monster's trigger is almost always its own feature named
after it: 587 of the 609 monster features holding a trigger carry a trigger with the feature's
name; 233 hold only the trigger and 151 the trigger and its card.

## 3. Decision map

| # | Decision | Status |
|---|---|---|
| D1 | What the switch chooses between (two kinds, three, or the timing as well) | **decided** |
| D2 | Which records it works on (new only, or any opened record) | **decided** |
| D3 | How each owner stores the change (modifier type in place; monsters' innate list) | **decided** |
| D4 | What carries over, what is kept aside while switching, what is dropped on save | **from the prototype** |
| D5 | When it takes effect (at once, or on save) and how the editors around it follow | **decided** (with the save model) |
| D6 | Links and side effects: the card, `sourceguid`, the action bar, the builder, category | **decided** |
| D7 | Safety: confirmation, undo, what is said before saving | **decided** |
| D8 | Copy: the switch's words and every message | **decided** (copy manifest) |
| D9 | Power roll trigger vs triggered ability: chosen by steps (ledger 2026-11-21) or fixed | **from the prototype** |
| D10 | Phasing: what ships first | **decided** |

## 5. Decided: how the Simple editor saves

Raised by the owner with D5: "Should we have a Save button instead of constantly updating? Then
the save button can flash/highlight when they need to save any changes."

Today: inside the Edit Ability dialog both tabs write into the record as you edit; the dialog
itself uploads nothing (the "Edit Ability" buttons pass it no save function,
`CharacterModifier.lua:2125`), and the editor around it uploads the record. Nothing can be
discarded. (Corrected 2026-11-30: this first said the dialog's `destroy` uploads.) The floating window uploads 2 seconds
after the last change. The implementation plan (section 12, items 3 and 7) planned autosave plus an
explicit Save, and Done / Cancel for the editor inside the class builder; the prototype's embedded
mode has Done and Cancel.

**Decided (2026-11-30):** the Simple editor holds its edits until **Save**, everywhere (the Simple
tab, the "Edit as blocks" window, the floating window). Save is highlighted, with "Unsaved
changes", while anything is pending, and "Saved" otherwise. Save writes the record, and a kind
switch is applied then (the record's type changes on Save, never as the author clicks). Closing, or
going to the Advanced tab, with unsaved changes asks "Save your changes?" (Save / Discard / Keep
editing). Undo keeps working step by step. The Advanced tab is unchanged (it still writes into
the record as it goes, and the editor around the dialog uploads it).

## 6. The decided design, in one place (locked 2026-11-30, after the critique round)

**The switch.** At the top of the page: "This is [an ability | a triggered ability]", with a hint
under it (copy 10). The page, the shelf and the starters follow the choice at once; nothing is
written until Save. Phase 1 switches between an ability and a triggered ability only (R4).

**What carries over** (R1, replacing the prototype's rule). One model holds both kinds' parts while
the editor is open, and each kind keeps its own action.
- To a triggered ability: every ability field is kept (a TriggeredAbility is an ActivatedAbility)
  except its category: name, keywords, cost, flavor, description, modes, steps, distance,
  targets, target filter, requirements, usage limit. Its category is dropped, since a triggered
  ability's is always "Triggered Ability" (`TriggeredAbility.lua:8`, `:33`); a Signature or
  Heroic Ability stops being one (copy 12). It starts on "asks the player first" (R2).
- To an ability: the trigger's own parts go (event, who sets it off and its range, condition, ask
  first). It starts as a plain "Ability", unless it was switched back before Save, when the editor
  still holds its old category. A trigger-only target type (`subject`, `attacker`, `departedcreature`) becomes "creatures
  you target", said before Save (copy 13).
- Usage limits move explicitly: an ability's `usageLimitOptions` to the modifier's
  `resourceRefreshType` / `numCharges` and the trigger's copy, and back.

**Where it is saved** (D3). In a feature's modifier list the modifier's type changes in place
(`activated` <-> `trigger`), keeping the modifier's guid and the inner ability's guid. The
conversion is a modifier-level step: build the new inner ability from the kept fields, replace the
sub-key, delete the other kind's key, call `SetDomains`. A monster's ability list does not switch
yet (copy 6).

**The card** (R3). Switching to a triggered ability reuses a card with the same name if one exists,
else adds one when the action calls for it (triggered, free triggered: on; no action: off).
Switching to an ability never removes a card another modifier still matches.

**Saving** (section 5, R5, R6). The Simple editor holds edits until Save, highlighted while
unsaved; the mark is text ("Unsaved changes") and also shows in the Simple tab's label and the
minimized title. Ctrl+S saves. X, Escape, Close and the Advanced tab ask (copy 8; Escape = Keep
editing, Enter = Save); a close that cannot ask (Delete, the outer editor closing, a reload,
quitting) keeps the edits. In the dialog, Save writes into the record and the outer editor uploads,
so the mark there says "Applied". A kind is changed on Save. Undo works until Save; after a
kind-changing Save, switching back is the way to reverse it.

**Before Save** (D2, D7). A saved record whose kind was switched shows what will happen (copy 3-5),
and warnings when other abilities use it by name (copy 11) or it has a category that other pages
pick from, such as Signature or Heroic Ability (copy 12).

**Safety in the code.** The activated "Edit Ability" button passes `owner` too; the dialog re-binds
to the new ability after a kind-changing Save; `_uploadOwner` refuses an object whose type differs
from what is stored; caches by guid are cleared; a kind-changing Save uploads at once so sheets and
the action bar follow, and the modifier editor rebuilds its panel; on Save the live record is
compared with what this editor last saw, and the conflict flow runs if another editor changed it.

**Later:** monsters' ability lists (most hand-used triggered actions, 73 of about 100, are there);
switching to or from a power roll trigger (step 9); the class builder honouring the returned kind.

## 7. Copy manifest (all rows signed off 2026-11-30)

| # | Where | Words |
|---|---|---|
| 1 | The switch | This is [an ability \| a triggered ability] |
| 2 | (dropped: no toast after switching) | |
| 3 | Before Save, ability to trigger, card on | When you save, this becomes a triggered ability. It leaves the action bar and appears with its card among the triggered actions. You can switch it back later. |
| 4 | Before Save, ability to trigger, card off | When you save, this becomes a triggered ability. It leaves the action bar and is listed with the feature, with no card. You can switch it back later. |
| 5 | Before Save, trigger to ability | When you save, this becomes an ability. It moves to the action bar, and what sets it off and its condition are removed. You can switch it back later. |
| 6 | Switch turned off on a monster's ability list | A monster's abilities can't become triggered abilities here yet. Add a trigger to one of the monster's features instead. |
| 7 | Save button and marks | Save · Unsaved changes · Saved (in the dialog: Applied) |
| 8 | Close or Advanced tab with unsaved changes | **Save your changes?** You have changes you haven't saved. [Save] [Discard Simple editor changes] [Keep editing] |
| 9 | Trigger page, What sets it off | It [asks the player first \| happens automatically] |
| 10 | Hint under the switch | A triggered ability fires by itself when something happens. If a player uses it by hand, even as a triggered action, keep it an ability. |
| 11 | Warning before Save | {names} use this ability by name. As a triggered ability, they won't find it. |
| 12 | Warning before Save, when the ability has a category other pages pick from (signed off 2026-11-30) | It will no longer be a {category}, so anything that offers a choice of {category}s won't list it. |
| 13 | Before Save, a trigger-only target | Its steps affected {who}. As an ability, they affect creatures you target. |

## 8. Critique round (2026-11-30): what it found (folded into sections 6 and 7)

Three independent reviews (usability, a content author checking real data, engine risk). Their
key engine claims were re-checked: the direct "Edit Ability" buttons pass no save function
(`CharacterModifier.lua:2125`), triggers have a `mandatory` setting (`TriggeredAbility.lua:56-85`;
647 `mandatory: false` in content) and target types including `target`, `all`, `attacker`
(`TriggeredAbility.lua:146-200`).

**Findings that overturn a decision (proposed revisions, for sign-off):**
- **R1, D4 was wrong: triggers do have distance, targets and a target filter.** 75 triggers target
  creatures with their own range, 71 have a target filter (Beastheart "Death and Violence", Land's
  Guardian). Since a TriggeredAbility *is* an ActivatedAbility, **a switch to a trigger keeps every
  ability field**; a switch to an ability drops only the trigger's own (event, who, range of who,
  condition, ask-first) and maps trigger-only target types (`subject`, `attacker`,
  `departedcreature`) to "creatures you target", said before Save. Usage limits move explicitly both
  ways (the modifier's `resourceRefreshType`/`numCharges` and `usageLimitOptions`); the category is
  kept. The prototype's `compileTriggered` dropped these; the data says it should not.
- **R2, optional triggers.** A converted ability must not fire by itself without asking: the trigger
  page gains "It [asks the player first / happens automatically]" (`mandatory`), and an ability
  switched to a trigger starts on "asks the player first" (it was used by choice).
- **R3, D6 card rules.** Cards link by name and names repeat (Censor "Wrath" x4; 15 cards match no
  trigger; 22 hand-used abilities already have a card). Revised: switching to a trigger **reuses**
  a same-named card if one exists, else adds one; switching to an ability **never removes a card
  another modifier still matches**, and keeps it when the ability already had one before.
- **R4, D9 for phase 1.** A power roll trigger has no inner ability (steps live in
  `powerRollModifier.customTrigger`), so a switch cannot land on one without losing steps. Phase 1
  switches between an ability and a triggered ability only; "Change the roll" stays dimmed on a
  switched record until it is saved as a triggered ability.
- **R5, D7 undo.** An editor is bound to one record and host for its life, so undo cannot reach
  back across a kind-changing Save. Revised: undo works until Save; the before-Save line says "You
  can switch it back later", and switching back is the way to reverse it.
- **R6, the save model's close paths.** The dialog has several ways to close that cannot ask
  (Delete, the outer editor closing, a reload, quitting); X, Escape, Close and the tab switch close
  at once today. Proposed: X, Escape, Close and the Advanced tab ask (a close guard is added to
  the dialog); **any close that cannot ask keeps the edits** (today's behaviour). Escape in the
  prompt = Keep editing, Enter = Save; Ctrl+S saves. In the dialog, Save writes into the record and
  the outer editor uploads, so the mark says "Applied" there, not "Saved". The unsaved mark also
  shows in the Simple tab's label and the minimized title, as text, not a flash.

**Findings that only add to the design (folded in, no decision changes):**
- Warn before Save when the ability is **used by name** by other abilities (Censor "Judgment" is
  invoked by name three times) or is a **Signature Ability** (Rival picks index them).
- The conversion is a modifier-level step: build the new inner ability from the kept fields,
  replace the sub-key, delete the other kind's key, call `SetDomains`; the activated "Edit Ability"
  button passes `owner` too; the dialog re-binds to the new ability; `_uploadOwner` refuses an
  object whose type differs from what is stored; caches by guid are cleared; a kind-changing Save
  uploads at once so sheets and the action bar follow; the modifier editor rebuilds its panel.
- On Save, compare the live record with what this editor last saw and run the conflict flow if
  another editor changed it meanwhile (held edits widen that window).
- The class builder (not built in DMHub yet) must honour the returned kind.
- **Phasing honesty:** most hand-used triggered actions (73 of about 100) are in monsters' ability
  lists, which ship later; phase 1's value is hero, gear and ongoing-effect content.

**Copy changes proposed:**
- Row 2 (toast): drop it; the switch itself shows the state (the prototype's switch has no toast).
- Rows 3-5 add what is dropped and that it can be switched back; row 4 is wrong ("works in the
  background": a trigger with no card is listed with the feature's text): "...It leaves the
  action bar and is listed with the feature, with no card."
- Row 7 in the dialog: "Save · Unsaved changes · Applied".
- Row 8: "Discard" becomes "Discard Simple editor changes" (Advanced tab edits are already in).
- New: the ask-first row; the used-by-name and Signature warnings; a hint under the switch: "A
  triggered ability fires by itself when something happens. If a player uses it by hand, even as a
  triggered action, keep it an ability."

## 4. Decision ledger

| Date | Decision | Why |
|---|---|---|
| 2026-11-30 | **D1: two kinds, "an ability / a triggered ability".** A power roll trigger is not a third choice (its storage is D9). An ability used by hand with the Trigger action stays an ability. | Matches the rules (no third kind) and the prototype; the engine split stays hidden. Wording left to D8. |
| 2026-11-30 | **D2: any record can switch; a saved one says what will change before it saves**, and undo restores it. A new record switches freely. | The pain is a saved ability built as the wrong kind; new-only would not reach it. Saved records can be linked elsewhere, so the change is never silent. |
| 2026-11-30 | **D4 (from the prototype): one model holds both kinds' parts.** Switching keeps both while the editor is open; saving writes only the chosen kind's parts. A trigger keeps name, keywords, cost, modes and steps, and drops distance, targets, target filter and requirements; an ability drops event, who, condition and who its steps affect. Each kind keeps its own action. | Prototype `newAbility` / `compileTriggered` / `compileAbility`. **Superseded by R1** (a switch to a trigger keeps every ability field). |
| 2026-11-30 | **D9 (from the prototype and ledger 2026-11-21): an opened trigger keeps its kind; a switched or new one is a power roll trigger exactly when it has a "Change the roll" step** (and its event has a power roll form), else a triggered ability. | Prototype `compileTriggered`; matches phase 3 step 7. **Superseded by R4 and phase 3 step 7** (phase 1 never lands on a power roll trigger; "Change the roll" is hidden on a triggered ability; a new trigger's kind is its modifier type). |
| 2026-11-30 | **D6, the card (from 4q):** switching to a trigger turns its card on or off by its action (triggered, free triggered: on; no action: off); switching a trigger to an ability removes its card, said before saving. | 4q and the prototype's removal note. **Superseded by R3** (cards are reused; never removed while another modifier matches them). |
| 2026-11-30 | **D3: in a feature's modifier list (heroes, gear, templates, ongoing effects, monster features) the switch changes the modifier's type in place,** keeping its guid and converting the inner ability. **A monster's ability list does not switch yet:** the switch shows there but is turned off, saying why. | Heroes' abilities and triggers share lists, so it is a type change; moving a monster's ability into a feature is later work. |
| 2026-11-30 | **D10: feature lists ship first;** monsters' ability list later. | Follows D3. |
| 2026-11-30 | **D5 (leaning): the record's type changes when the dialog closes,** not as the author switches, so the editors around it never show a stale form. The owner asked whether the Simple editor should save with a Save button rather than writing as it goes; see section 5. | Owner, 2026-11-30. |
| 2026-11-30 | **Save model: the Simple editor holds edits until Save,** highlighted while unsaved; Close or the Advanced tab with unsaved changes asks Save / Discard / Keep editing; the same in every Simple editor surface. **D5: a kind switch is applied on Save.** | Owner, 2026-11-30; matches the prototype's Done / Cancel and the plan's explicit Save; the switch then needs no special timing. |
| 2026-11-30 | **D6: links follow the modifier type** (action bar for `activated`, triggered actions drawer for `triggerdisplay`); guids unchanged. **D7: a switched saved record says what will happen before Save; undo reverses a switch.** **D8: copy manifest rows 1-8 signed off.** | Owner sign-off; `FeatureCache.lua:1959`. |
| 2026-11-30 | **Critique round folded in (R1-R6 signed off).** R1: a switch to a trigger keeps every ability field; to an ability drops only the trigger's own parts; limits and category move explicitly. R2: a converted ability starts on "asks the player first". R3: cards are reused, never deleted while another modifier matches them. R4: phase 1 is ability <-> triggered ability only. R5: undo until Save; switch back to reverse. R6: X, Escape, Close and the Advanced tab ask; closes that cannot ask keep the edits; "Applied" in the dialog; Ctrl+S. Copy changes signed off. | Real data (75 triggers with targets, 647 optional triggers, repeated card names) and the engine (no inner ability on a power roll trigger, no save function on the direct buttons). |
| 2026-11-30 | **Category on a switch (corrects R1's "the category is kept").** To a triggered ability the category is dropped: a triggered ability's is always "Triggered Ability", so a Signature or Heroic Ability stops being one, and the editor warns before Save (copy row 12, revised and signed off). To an ability it starts as a plain "Ability", or the category it had if switched back before Save. | Owner, 2026-11-30: "If it's a triggered ability, it can't be a signature ability." Engine: `TriggeredAbility.lua:8`, `:33`; content: 1,599 of 1,611 triggers leave the category at that default. |
| 2026-11-30 | **Copy rows 11 and 13 signed off as drafted.** The copy manifest is complete. | Owner, 2026-11-30. |
| 2026-11-30 | **Built: the Save model and the ask-first row (the kind switch itself is next).** The Simple editor holds edits until Save (`BEState:Save` / `Discard` / `HasUnsaved`; nothing written on a timer). The title bar has Save and its mark ("Unsaved changes", then "Saved", or "Applied" inside the dialog and the "Edit as blocks" window); Ctrl+S saves. X, Escape, Close and the Advanced tab ask through a `beforeClose` event the dialog (`askClose`) and the tab strip fire; Enter saves, Escape keeps editing; a close that cannot ask writes the edits; Discard writes nothing. Save checks for a change made in place by another editor first (`changedInPlace`) and runs the conflict flow. The Simple tab reads "Simple (unsaved)" (`AbilityEditorView.labelFor`), and a minimized window "{name} (unsaved)". **Fixed on the way:** saving wrote a new copy of a trigger's inner ability, so the dialog's Advanced tab edited an orphan; `_writeInto` now writes parts of the same type in place. The trigger page has "It [asks the player first / happens automatically]" (`mandatory`), with words for the engine's three other settings ("happens automatically, on this machine only", "asks a player on another machine first, and happens automatically here", "follows the Automated Heroic Resource Gains setting"). Checked live on in-memory triggers (nothing stored); 1,772 triggers still save back identical, plain and forced. | Build order: the save model first, because the switch applies on Save. |
| 2026-11-30 | **Built and tested live: the kind switch.** `Block.RegisterKindSwitch` (DMHub Utils/Block.lua), the Draw Steel switch at the end of MCDMTriggerBlocks.lua, the switch row in Page.lua and `editorSwitchKind` in MainPanel.lua; both Edit Ability buttons in a feature pass the modifier and rebuild their form after a switching Save. Tested on copies of real modifiers: ability to trigger and Save (asks first, dialog reopens as the trigger, the Advanced editor shows it); trigger to ability and Save (plain Ability, target Self kept); there and back before Save gives the original back. Fixed while testing: the switch control lost its own style (`classes` replaced `enumSlider`), and a switched-to ability opened the Advanced editor's template picker (`_tmp_isNewAbility`, now cleared). Known limits: undo starts over after a switch; a trigger not yet in a table cannot get a card; after a Save to an ability, switching back does not bring the old event and condition back (as rows 5 and D4 say); a converted record gains empty `domains` / `modifiers` / `strain` tables (harmless). Cards, tested live the same day on the Insidious Mist feat (in memory, not uploaded, then restored): switching to a triggered ability with the card on and saving adds a triggerdisplay card right after the trigger, with its name, type and the feature's source; the reopened editor finds it; switching back and saving removes it. A maneuver gets no card by default, as 4q says, so the card was turned on by hand. | Owner asked to test it, 2026-11-30. |
| 2026-11-30 | **Built: the safety items.** (1) A kind-changing Save inside the dialog uploads the stored entry at once (`decl.upload` after the card is written, MainPanel.lua); where it cannot (a monster), the editor around still uploads it later and a BLOCKEDITOR:: line says so. (2) Caches by guid: none in the codex goes stale on a switch; the one stale piece, where the replaced inner ability was stored, is forgotten after Save (`g_oldInner`, MCDMTriggerBlocks.lua). The game finds it again by guid, so (3) is what stops a write. (3) `_uploadOwner` refuses to write a record over a stored one of another type (same guid, other kind) and says to open it again. Tested live on the Insidious Mist feat with the write step stopped just before the upload, so nothing reached the cloud: Save tried the upload with the switched modifier; the old ability, uploaded afterwards, was refused before the write. Seen twice and not explained: a switch followed by Save came back as the unswitched ability marked "Applied", with nothing written and no kind change. What it looked like: the visible editor was the pre-switch one (its changes are dropped at a switch, so its Save writes nothing and says "Applied"). Not reproduced in seven later tries (fresh dialogs, the same steps, right after a Lua reload); both failures came within about two minutes of a reload, so a half-finished reload is the leading guess. | Owner asked for them, 2026-11-30. |
| 2026-11-30 | **Small fixes.** (1) Switching back to the kind you started with no longer shows "Unsaved changes": a switched editor counts only its own edits, not the switch. (2) A triggered ability's name row shows the ability's own name (what players see and its card is linked by), not the modifier's; a rename changes the other name only when it matched. (3) **Each kind keeps its own action** (section 6), which the conversion did not do: switching to a trigger now starts on the action it had as a trigger, else no action (608 of 694 triggers in content have none), instead of carrying an ability's maneuver, which has no triggered card type; switching back restores the ability's action. (4) The ask-first words for the engine's other settings are signed off as drafted ("happens automatically, on this machine only"; "asks a player on another machine first, and happens automatically here"; "follows the Automated Heroic Resource Gains setting"). Checked live on copies (nothing saved): the action, the unsaved mark, the name row on One With the Shadows. Then fixed: a trigger with its card toggle off no longer previews as an ability card ("Ability", "Free"); the side panel shows the card it would get, marked "No card", as 4q says, and no "click any text" hint. A fade was tried and dropped: a panel's opacity fades only its own background, not its children. | Owner, 2026-11-30. |
| 2026-11-30 | **Owner's layout calls.** "Start from" is now **"Quick start"** in both editors (and its undo step reads "Quick start: {name}"), with no description under it (the line and its style are gone). The card toggle "It [shows a triggered ability card / has no card (works in the background)]" moved from What it is to the side panel, **right above the card** (a host's new `cardRows`, drawn with the page's own rows); with it there, the "No card" strip is dropped, as the toggle says it. Checked live on copies: the toggle above the card turns the card on (its edit hint and "+ trigger text" lines appear), and a blank ability shows Quick start with no hint. | Owner, 2026-11-30. |
| 2026-11-30 | **Owner's calls, continued.** The card toggle's off choice reads **"has no display card"** ("works in the background" dropped). **Automation level in both editors:** a last row in What it is, "In the app it is [fully automated / mostly automated / partly automated / not automated / narrative only (no automation)]", over the ability's `implementation` (unset reads as not automated, as the card does); in the trigger editor it shows for triggered abilities only, since a power roll trigger has no such field. **"takes a no action"** now reads "takes no action": the sentence drops "a" before a value starting "no ", as it turns "a" into "an" before a vowel. Checked: the round trip is 4,765 of 4,765 identical, plain and forced; in the app (copies) the automation row changes the card's automation chip. | Owner, 2026-11-30. |
| 2026-11-30 | **A card per section (owner's pick, from a mock-up).** As the character sheet does, each part of the Simple editor sits on its own plate (`bePlate`: the theme background, 86% opaque while UI blur is on and high contrast off, solid otherwise; corner 10, 1px solid border, 16 by 12 inside), with the backdrop (the radial gradient, now on the whole column area) showing between them: each page section with its header inside and no rule, the "This is" switch, Quick start, the block shelf (in a padded holder), and on the right the card toggle, the card and the checks. `BEStyles.SectionHeader{rule = false}` makes no rule. The side column is 420 wide (was 380) so the ability card keeps about 354 with room for the strip it draws on its left. Also fixed: the formula box crashed opening on an existing test (its starting text fired its check before the box was assigned). Checked in the app on copies: both editors, UI blur on and off (plate 8,8,9 against solid 10,10,11), no new warnings. | Owner, 2026-11-30. |
| 2026-12-01 | **Owner's calls.** The automation row moved beside the card (a host's `cardRows`) as "This ability is [mostly automated]", in both editors. The effect slot of "Apply an effect" and "End an effect" opens the searchable picker, as the character panel's Add Condition menu: the search box takes typing at once, status effects first under a heading, then the rest (`Block.TableOptions` takes groups); low on the screen it opens upward. **See-through window:** while the Simple tab shows, the floating ability dialog frosts its backdrop as the character sheet's window (blur 18, 35% tint; nearly solid with UI blur off), the ability editor's frame and the column backdrop are clear, and the section strip takes the plates' fill. The Advanced tab keeps its solid frame (the dialog switches back on a tab change). | Owner, 2026-12-01. |
| 2026-12-02 | **One "Deal damage".** The shelf showed two (`ability.damage` for steps, `tier.damage` inside a power roll). A block can now name the block it is the same as, for other lists (`BlockDecl.variantOf`): the shelf lists only that block, and adding it by click, cursor or drag puts in whichever fits the list (`Block.ForKind`, `Block.AllFits`). `tier.damage` is `ability.damage`'s variant; moving a placed block keeps its own kind. Checked: unit tests (197), the shelf's Common and Harm show one "Deal damage" in both editors. Not tried by hand: a drag into a tier. | Owner, 2026-12-02. |
