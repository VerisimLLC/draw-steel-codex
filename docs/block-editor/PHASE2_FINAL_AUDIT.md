# Block Editor: end of phase 2 audit (2026-11-28)

An audit of branch `New-Block-UI` at `362c0114` ("Rolls and Custom Triggers"), before moving to
phase 3 (the triggered ability editor). It follows up [`PHASE2_AUDIT.md`](PHASE2_AUDIT.md) and
reviews the nine commits since it. Four reviewers ran in parallel:
1. the status of every earlier finding;
2. the interface against the prototype;
3. saving and the risk to existing editors;
4. phase 2's exit criteria, phase 3 readiness and code rules.

The most serious claims were checked against the code. DMHub could not run in the review
session, so the Lua side was traced from the code and the prototype was driven with Playwright.
Prototype screenshots are in [`phase2-audit/`](phase2-audit/).

**Checks run:**
- all six plain-Lua tests pass (`tests/block_*_test.lua`);
- the LuaLS type check has zero problems across every file changed since phase 0;
- `tools/block_editor/check_ui.py` passes;
- the Lua is ASCII;
- the two placeholder files are gone from git.

## Verdict: go to phase 3, with conditions

- **Phase 2's main test passes.** Every ability in the compendium saves back unchanged, 2,819 of
  2,819 both plain and forced (HANDOVER section 23). 2,534 (about 90%) open with every step as a
  block.
- **There is one parser for tests and formulas,** and real declarations sit beside each behaviour.
- **Most of the earlier audit is fixed.** All four owner decisions are built.
- **What blocks the move** is two problems that reach real data or every user, and a short list of
  records and design notes phase 3 needs first.

### Fix before phase 3 starts

1. **An upload can overwrite a different ability.**
   - **Where:** `_uploadOwner` (`Draw Steel Core Rules/MCDMAbilityBlocks.lua:1869-1888`) writes
     the ability back with `SetObjectAtPath` at the path recorded when the list was built, array
     positions included. It never checks that the object there still has this ability's guid.
     `_locate` does check, but on a mismatch it only returns nil.
   - **Failure:** while a `/blockeditor` window is open (it is no longer modal), a feature is
     inserted earlier in that class level. The next edit uploads over whichever ability now sits
     at the old position, and that ability is lost.
   - **Fix:** do what the Advanced editor's `ResolveAbilitySource` does
     (`DMHub Compendium/ActivatedAbilityEditor.lua:4417`): check the guid at the path; if it
     differs, look the guid up again; if it is not found, refuse.
2. **The Edit Ability window changed for every user** (`ActivatedAbilityEditor.lua:3982-4012`,
   `:4194-4396`).
   - **Why:** `themed = abilityEditor ~= nil` is always true, so this is not behind developer mode
     or `blockeditor:enabled`.
   - **What changed for everyone:**
     - the full-screen dialog is now a 1600x1000 window that moves, resizes (down to 900x560) and
       minimizes;
     - things behind it are clickable;
     - nested ability dialogs open stacked on one remembered spot.
   - **What did not change:** save and upload code.
   - **Decide:** if it is meant for everyone, record it in the ledger. If not, gate it behind the
     setting until it has been tested more widely.
3. **A record that can never save repeats its error every 2 seconds.**
   - **Why:** `/blockeditor <name>` now opens monster abilities. Their upload raises, and
     `UploadDirty` marks the record dirty again (`Block Editor/State.lua:320-328`), so
     `dmhub.Error` fires every 2 s while the window is open, and the edit is lost on close.
   - **Fix:** stop retrying on an error that cannot change (no owner row), and show it once as a
     check.
4. **Ledger rows the code has outrun:**
   - **The side panel shows the game's tooltip** (`CreateAbilityTooltip`,
     `Block Editor/SidePanel.lua:292-300`), with the book card only as the demo's fallback
     (HANDOVER 23). The ledger row of 2026-11-25 still says the opposite ("the printed book's
     layout ... not the game's tooltip").
   - **Windows** move, resize and minimize, and `/blockeditor` is no longer modal.
   - **Rollout:** does the developer gate on the Simple tab come off now that every ability saves
     back unchanged, or stay until phase 3?
   - **Monsters** are check-only and never saved.
5. **A short phase 3 design note before UI work** (see section 4).

## 1. Earlier findings: status

The full table is in the review notes. In short:

**Fixed (with file:line evidence)**
- **Saving:**
  - the "Use theirs / Keep mine" hold survives edits, undo, redo and close;
  - a Choose one gather failure no longer clears modes;
  - stale mode numbers are renumbered;
  - an option's extra cost keeps the rest of its condition and only touches its own Spend step;
  - saves go to the row the ability was opened from (but see "Fix" 1 above);
  - a requirement saved as a formula table is kept;
  - the placeholder files are removed from git.
- **Interface:**
  - add rows in every list and an insertion cursor the shelf follows;
  - a real test picker (grouped tests, Combine first, and/or/not) with tests read as words;
  - the "fx" button that opens the amount picker;
  - the block menu has greyed moves at the ends, Duplicate, Wrap and Unwrap;
  - "Edit in the Advanced editor" on grey blocks;
  - the tab is named "Advanced editor" and registered from the Draw Steel side;
  - lighter section headers, with "optional" only while empty;
  - the checks open with a status line, with singular wording;
  - the card: book distance and target wording, effect paragraphs, the potency box.
- **Code:**
  - a reload ends an open in-place edit first;
  - nil conflict ids are guarded;
  - each record has its own notice;
  - the duplicate `SameFormula` is gone;
  - `Routes` is removed.

**Decided by ledger rows of 2026-11-28 (all four owner decisions)**
1. The "fx" button.
2. Option text on the card only when there is no description.
3. Closing during a conflict shows a notice.
4. Keep the section strip and lighten the headers.

**Still open**
- **Saving:**
  - our own save's echo can look like someone else's change (`known` keeps `_tmp_` fields; an
    older echo arriving after a newer upload reloads the older version and wipes undo);
  - the usage limit is stored in two places;
  - clearing leaves empty values (`reasonedFilters = {}`, `targetFilter = ""`, a "none" limit
    with `charges "0"`);
  - "victory:N" drops N;
  - a number slot accepts "abc".
- **Interface:** see section 2.
- **Code:**
  - `_splitDecls` scans the registry on every open and save;
  - `Stack.lua` reads `_content` twice per tick;
  - no test loads `MCDMAbilityBlocks.lua`.

**New since the fixes**
- **The side panel does a full save on every redraw** (`BERecordCache.Save` plus
  `CreateAbilityTooltip`, `SidePanel.lua:294`).
- **A stale insertion cursor leaves an empty undo step,** then the fallback append adds a second
  one (`Stack.lua:151-170`).
- **"Use theirs" can leave unsaved edits on screen.** When their copy already equals what we last
  saw, the record is only marked clean (`MainPanel.lua:892-894`), so the page keeps showing edits
  that will never save.
- **Two `/blockeditor` windows can open on the same record** (no longer modal). Each would treat
  the other's saves as conflicts. Unverified.

## 2. Interface against the prototype

Ranked by how much an author notices. Compare with
[`prototype-page-gouge.png`](phase2-audit/prototype-page-gouge.png) and
[`prototype-insertion-cursor.png`](phase2-audit/prototype-insertion-cursor.png).

1. **The side column shows the game's tooltip, not the book card** (`SidePanel.lua:292-295`).
   - The card work (book wording, effect paragraphs, the potency box, option paragraphs) is unseen
     on real abilities.
   - The status line sits under the tooltip, below "CHECKS N"; the prototype puts it first.
   - Needs a ledger decision (see "Fix" 4).
2. **The real page still lacks four prototype parts.** The ability host
   (`MCDMAbilityBlocks.lua:1918-1996`) declares no `kindChoice`, `toolbar`, Who `summary` or
   `templates`. So there is no "This is [an ability | a triggered ability]", no "Belongs to", no
   "A creature within 1 square of you." and no "Start from:". `Page.lua` supports all four; only
   the stub host uses them. Phase 3 needs the "This is" switch.
3. **The Simple tab has stacked chrome where the prototype has one bar.**
   - From the top: the dialog title bar (28px, Minimize), the ability name with
     "Simple | Advanced editor" (`AbilityEditor.lua:5497-5507`), a divider, an embedded bar with
     Paste text (does nothing), Undo and Redo (`MainPanel.lua:399-412`), then the section strip
     (kept by ledger).
   - The dialog still opens on the Advanced editor (`AbilityEditor.lua:5352`).
4. **The shelf does not guide enough.**
   - "Common" is every step block, about 29, in registry order. There is no curated list,
     category grid or "/" shortcut.
   - With the cursor in a tier, every Common row fades to 0.45 (`Shelf.lua:83-95`), while the
     blocks that fit stay in the folded "Inside a power roll tier". The author sees a faded shelf
     and the useful rows hidden.
   - The prototype swaps Common for "Adding to <place>" with only the blocks that fit.
5. **Words and formulas look like the Lua preview mockup, not the prototype.**
   - Editable words are plain weight in the theme's serif (`Styles.lua:1167-1199`).
   - Every formula piece is Courier 14 with its own dotted line (`Slots.lua:1091-1096`,
     `:1166-1173`), so "2 + M" reads as code; the prototype shows it in bold sans.
   - Neutral values ("untyped", "nothing") are not faded; design ledger 2026-11-21 asks for it.
   - Tier blocks drop "Deal", and the roll reads "Power roll + Might" with no 2d10.
6. **The test picker reuses the amount picker's frame** (its scope is decided: ledger
   2026-11-28, phase 1).
   - **Title:** "Only if..." on every test slot, including requirements and the target filter
     (`Slots.lua:788`).
   - **Missing:** the help line, the Who: box, group descriptions, chip-shaped rows and the "Type
     a formula instead" footer.
   - **Literal brackets:** some labels show them ("The target's [Level] is at least [ ]").
   - **New blocks:** a new Only if starts as `Target.Winded` (`MCDMAbilityBlocks.lua:1199`)
     instead of opening the picker.
   - **Clickability:** a test's words have no underline (`Styles.lua:1208`).
7. **Resize and minimize.**
   - The shelf (330) and side column (380) are fixed widths. Shrinking Edit Ability to its 900
     minimum leaves the page about 150px wide.
   - Every minimized window goes to the same bottom-left spot (`DialogResize.lua:628-631`), so
     several stack on top of each other.
8. **Add rows and the cursor are flat.**
   - Inner add rows are 22px at 0.7 opacity with no dashed box (`Styles.lua:656-684`).
   - The cursor is a white ring or an accent outline; the prototype shows it as a gold add row.
   - After adding a wrapper, the cursor moves past it, not inside it.
9. **Potency cannot be wrapped or unwrapped from the menu.** It is a block, not a wrapper
   (`MCDMAbilityRollBehavior.lua:5050-5073`).
10. **The checks never block saving.**
    - Every content check is a warning: an unnamed option, fewer than two options, a requirement
      with no test.
    - Missing: "does nothing yet", "no results yet", "nothing inside this Logic block" and "needs
      a test".
    - Checks are dots, not callouts.
    - "Saves back unchanged." reads like a developer message, and there is no "Saved data".
11. **The page's distance row still reads "Self 1"** (`MCDMAbilityBlocks.lua:1968`); the card
    was fixed, the row was not.
12. **Keyboard (promised in ledger 2026-11-26):** only Ctrl+Z/Y and Escape. There is no word
    list for Tab and Enter, and no "/" search.
13. **Drag:** the ghost is a small name-only block, the open slot is a fixed 34px, and the shelf
    does not narrow to what fits.
14. **The amount picker** still has the generic title "What should this be?", the "Now:" line
    shows the raw formula, and "Formula..." doesn't check what is typed.
15. **Smaller points:**
    - no notes under the card for the target filter and requirements;
    - the `/blockeditor` window's Advanced tab does nothing and its tooltip says "Not connected
      yet";
    - no hover showing a word's GoblinScript.

## 3. Saving and the shared editors (verified correct)

- **New behaviour blocks read and write fields as the engine does:** Aura, Summon, Relocate, Add
  New Targets, Custom Trigger, Delay, End effect, Destroy, and the roll.
  - Defaults come through `Block.FieldValue`; numbers and strings keep their types.
  - Each `accept` sends shapes it cannot show to an Advanced block.
  - Unclaimed fields are left as saved.
  - File-scope code is registration only.
- **`DialogResize.lua`** only adds functions; `gui.WindowResizePanel` is unchanged, so other
  dialogs are unaffected.
- **The Simple tab** shows only when `BlockEditor.CanOpen` passes (developer mode plus the
  setting). A failing view is caught.
- **The test picker:**
  - a formula that does not parse stays as typed;
  - a part no test reads stays as its formula;
  - the written forms (`~=`, `has not`, `Cast.PassesPotency`, `Distance`) are valid GoblinScript.
- **The power roll:** "Highest Characteristic", `mgt|agl` lists and typed bonuses read back the
  same.
- **Minor:**
  - a bonus typed as "Might + 2" saves fine but reopens as Advanced;
  - Relocate writes a `false` it never saved;
  - editing one part of a test reprints the whole formula. 22 samples kept their meaning.

**Untested real code:**
- the `ds.*` tests (`MCDMAbilityBlocks.lua:1524-1735`);
- the power-roll stat parser and writer;
- the new behaviour codecs;
- `_uploadOwner`, `_locate` and `g_sources`;
- the window's conflict flow;
- the requirement formula-table path;
- `DialogResize`.

## 4. Phase 3 readiness

| Need | Today |
|---|---|
| A triggered-ability host | **None.** The ability host claims only `typeName == "ActivatedAbility"` (`MCDMAbilityBlocks.lua:1926`), and the round trip uses the same filter, so no triggered ability is opened or checked. Design 4h: one model that loads from a Triggered Ability or a Power Roll Trigger and saves as whichever its steps need. |
| Triggers (`Block.RegisterTrigger`) | **Shell only:** id, words, order, and no callers. It needs `symbols` and a `Block.RegisterSource` reading the engine's `TriggeredAbility.triggers` (39 registrations). |
| The test picker for a trigger's values | It lists every test for every record (`Slots.lua:722`) and cannot be told which event's values (Subject, Attacker, Damage) it is choosing from. |
| "This is an ability / a triggered ability" | Drawn by `Page.lua`, declared only by the stub host, and only sets a field: nothing switches host or converts the record. |
| A Simple tab in the triggered editor | `NewTriggeredAbilityEditor.lua` has no `RegisterView` hook. |
| Custom Trigger | The firing step is built and generic; the listening side is phase 3 work. |
| Gain events | The registry exists with nothing registered; needed in phase 4. |

**Kept generic?** `check_ui.py` is clean. A few older Draw Steel leaks remain in the generic UI,
cheap to move:
- `local stat = named or "Might"` (`Slots.lua:388`);
- the fallback test `Enemy` (`Slots.lua:716`);
- the amount examples (`BlockEditorText.lua:122-129`);
- the "potency" colour group (`Block.lua:859`).

**Write a short phase 3 design note covering:**
- the records a triggered host claims;
- trigger `symbols` read from the engine;
- how the test picker learns an event's values;
- what the "This is" switch does;
- the `RegisterView` hook.

## 5. Code rules and docs

**Code**
- **Text outside UIText:** "Simple" and its tooltip in `AbilityEditor.lua` (the key
  `blockeditor.tab.simple` exists); the "and", "or" and "not" joins in `Slots.lua` (~690-695).
- **Stale comments:**
  - `Routes` is still named in comments (`BlockEditor.lua:96`, `MainPanel.lua:4`);
  - "as a modal window" (`MainPanel.lua:938`);
  - "every class ability", where it now reads every table.
- **Performance:**
  - `BlockEditor.CanOpen` calls `Block.Gather()`, dropping every registry cache each time the
    dialog asks (`MainPanel.lua:575`);
  - the section strip's `think` runs every 0.25 s with no `mod.unloaded` check (`:509`);
  - the side panel saves the whole record on every redraw.
- **CI:** `block-editor.yml`'s paths miss `DMHub Game Rules/Ability*.lua` and
  `Draw Steel Ability Behaviors/`, where blocks are now declared.
- **G6** ("a second developer adds a block by editing only that type's file") is not recorded as
  run. This batch also needed framework UI additions.

**Docs that would mislead a phase 3 session**
- **HANDOVER:**
  - the header ("nothing below has been run in DMHub yet") and sections 3-4 are phase 0 text;
  - section 10 still says "NOT yet run" and "Closing without choosing saves ours";
  - section 5 and plan section 7 still say "1,019" (748 top-level class abilities; 2,819 across
    every table).
- **HANDOVER 23's "still Advanced" list** predates the last batch of blocks. Refresh it with
  `/blockroundtrip`, and record class and subclass coverage and unread tier words.
- **FOLLOW_UP_ITEMS** is missing the 2d6 monster-roll content problem.
- **`main.lua:176`** still lists `GetTableTypes()`. It is informational only, but stale. The
  app's cloud file lists need the two placeholders removed in the mod tools.

## 6. What matches the prototype now

- The shelf on the right with full-colour rows; blocks with fixed colours and glyphs.
- Each word is its own panel, with a dotted underline; a multi-word slot is outlined as one
  piece; editing in place is one undo step.
- Amount pieces: the stat, sign and numbers are changed on the block; the six kinds with adaptive
  search; the "fx" button.
- Add rows in every list, an insertion cursor the shelf follows, a hint naming the place, and
  folding shelf sections.
- The block menu: greyed moves, Duplicate, Wrap, Unwrap; "Edit in the Advanced editor".
- A grouped test picker, with tests read as words.
- Drops: the innermost list wins, the gap is chosen by block halves, "Drop here", the moved block
  fades, and the page holds still and auto-scrolls.
- The checks' status line, red when something must be fixed.
- Choose one when used, requirements, the target filter, the usage limit and "Targets are".
- The tab is named "Advanced editor"; windows move by the title bar, resize from any edge and
  minimize to a named bar.
