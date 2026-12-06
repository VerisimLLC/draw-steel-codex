# Block Editor: handover (started 2026-11-27, last updated 2026-12-04: see section 26)

For the next Claude Code session, running on the owner's computer in the local draw-steel-codex
clone. Sections are in date order; the newest (at the end) is the current state. Sections 1-7
were written from a cloud session before anything ran in DMHub; from section 9 on, work was run
in the app unless a section says otherwise.

## 1. What this is

A Scratch-like **block editor** for Draw Steel content in the codex: an ability editor, a
triggered ability editor, then a class and subclass editor. Content is shown as coloured sentence
blocks dragged from a shelf. Blocks are a **view over the engine's existing records**: nothing
new is stored, an unchanged record saves back byte-identical, and an edited block writes only the
fields it claims. Today's editors stay, renamed the **Advanced editor**.

## 2. Where things are

| What | Where |
|---|---|
| Phase 0 code | this branch, `New-Block-UI` (commit `173af947`) |
| **Decision ledger (authoritative)** | `docs/block-editor/BLOCK_EDITOR_FRAMEWORK.md`, the table at the end: newest row wins |
| Build plan | `docs/block-editor/BLOCK_EDITOR_IMPLEMENTATION_PLAN.md`: section 2 (where things live), 2a (files), 4-6 (host, state, host declaration), **7 (build order)**, 10 (prototype features to carry over), 11 (adding a gain event), **12 (undo, redo and saving)**, **13 (colours and glyphs)** |
| Review findings | `docs/block-editor/BLOCK_EDITOR_REVIEW.md` (section 0: fixed; section 2 "Lua UI": engine facts the build relies on) |
| Ability editor design | `docs/block-editor/ABILITY_BLOCKS_DESIGN.md` (dated sections 4a-4ae; its section 7 ledger) |
| "Only if" support per modifier type | `docs/block-editor/MODIFIER_FILTER_AUDIT.md` |
| Engine and content issues (flagged, not fixed) | `docs/block-editor/FOLLOW_UP_ITEMS.md` |
| Lua look and feel mockups | `docs/block-editor/lua-preview/index.html` (class builder) and `ability.html`; every element has a `data-lua` attribute naming the `gui` call that draws it. Published: https://claude.ai/artifact/98P1ebeAkfFzfPMtjq4h8r |
| Working HTML prototypes (the reference behaviour) and their tests | branch `claude/vibrant-mayer-tzljkn`: `ui-mockup/class-builder/`, `ui-mockup/ability-blocks-stack.html`, `ui-mockup/tests/` (`node ui-mockup/tests/run.js`, needs Playwright). Published: https://claude.ai/artifact/JSUrSiutk6DnavtMof2hU5. The class proposal (`CLASS_AND_MODIFIER_EDITOR_PROPOSAL.md`, needed for phase 4) is there too. |

The copied documents still link to `ui-mockup/...` paths; those files are on the design branch
(`git show claude/vibrant-mayer-tzljkn:ui-mockup/...` or check that branch out in a worktree).

## 3. Phase 0: what was built

| File | Holds |
|---|---|
| `DMHub Utils/Block.lua` | The `Block` global: every registry as data (groups, hosts, gain events, stats, tests, triggers, wrappers, recipes, blocks), keyed by id, re-registering replaces, gathered lazily (`Block.All`, `Block.Get`); `Block.RegisterSource` hook for blocks declared beside types (phase 2); the 24 colour groups with fixed colours and Phosphor glyphs |
| `DMHub Utils/BlockStubs.lua` | 9 stub blocks, 5 stats, 2 tests (`stub = true`) for the phase 1 UI |
| `Block Editor/BlockEditor.lua` | Design notes, constants, helpers, `RegisterSlotWidget` |
| `Block Editor/State.lua` | `BEState`: per-record models, `state:Change(description, fn, recordIds?)`, one undo/redo stack across records (100), dirty set, uploads 2 s after the last change through `host.upload` |
| `Block Editor/BlockEditorText.lua` | All strings (UIText) |
| `Block Editor/Styles.lua` | Chrome from theme tokens; one fixed-colour rule plus hover rule per group, selected ring; glyph helper |
| `Block Editor/MainPanel.lua` | `BlockEditor.Open(record)`: the empty editor; `/blockeditor` |
| `Block Editor/Proofs.lua` | `/blockproofs`: the in-app proofs |
| `tests/block_editor_test.lua` | Plain-Lua test of registries, state, colour rules (153 checks pass) |
| `tests/uitext_check.lua` | The new strings added to its lists |

Type check (`tools/typing/check.py`, LuaLS 3.19.2 as CI): zero problems. **Not registered with
any CodeMod and never run in the app.**

## 4. Next steps, in order

### Step 1: register the files (DMHub running; CLAUDE.md "New top-level Lua files")
Use `mcp__dmhub__register_lua_file` and confirm Firebase persistence after each:
1. Mod **DMHub Utils**: `DMHub Utils/Block.lua`, then `DMHub Utils/BlockStubs.lua`, both after
   `UIText.lua` and `Utils.lua` (DMHub Utils already loads before DMHub Game Rules).
2. A new mod **Block Editor**, depending on (loaded after) **Draw Steel UI** and **Draw Steel
   Ability Editor**, files in this order: `BlockEditor.lua`, `State.lua`, `BlockEditorText.lua`,
   `Styles.lua`, `MainPanel.lua`, `Proofs.lua`. Phase 1 files go between `Styles.lua` and
   `MainPanel.lua`.

If the MCP bridge cannot create the new mod, ask the owner. Do not hand-edit `main.lua`.
Then reload (F4) or deploy (`deploy.ps1`, see CLAUDE.md), and check `Player.log` for the
`MOD:: READ CONTENTS FOR MOD` lines.

### Step 2: run the proofs (developer mode on, a game open)
`/blockeditor`: the empty editor. Click shelf blocks: they appear in the middle column; Undo/Redo
(buttons and Ctrl+Z / Ctrl+Y) step through them; "Saves sent" in the side panel ticks up about
2 s after the last click (the demo host only logs).

`/blockproofs`, five tabs (each says on screen what to check):
1. **Drag**: a ghost follows the pointer at once, gaps become dashed slots, one opens to "Drop
   here" without flicker, holding near an edge scrolls.
2. **Sentence**: hover lights a word without moving text; a click opens a menu at the pointer;
   80-140% text and three widths.
3. **Blocks**: one block per colour group with glyph, hover, selected ring; scheme buttons
   recolour the window, never the blocks.
4. **Card**: book-style card: cream paper, black ink, `Book` font, tier marks, the "M" chip.
5. **Count**: build 20 / 100 / 300 blocks; note the panel count and time.

Screenshot each (the `ui-harness` skill helps) and show the owner.

### Step 3: likely adjustments (guesses made without the app)
- **Colours look off against the web palette**: `Block Editor/Styles.lua:21`, set
  `BEStyles.COLOR_PREFIX = ""` (it is `"srgb:"`, copied from the character builder's styles).
- **Ghost offset from the pointer** (modal layer scaled): `Block Editor/Proofs.lua` `BeginDrag`
  (~315) and `Tick` assume screen position, rendered size and a floating child's x/y share units.
- **The stack never highlights during a drag**: remove `dragInPlace = true` on the ghost
  (`Proofs.lua` ~351) and give the ghost its own `styles`.
- **Drop does nothing**: the code assumes `drag` fires on the ghost when released with no target.
- **Undo keys** use `inputEvents = {"undo", "redo"}` (`MainPanel.lua` ~424), the initiative
  bar's route; check the editor wins while open in combat.
- `<mark>` fills draw over text, so word highlights and the "M" chip are translucent; a solid
  chip is not possible that way.
- The scheme toggle changes the user's real colour scheme and restores it on close.

## 5. Then: phase 1 (the ability editor's UI)

From plan section 7 (decided build order): **(0)** skeleton and proofs, **(1) ability editor UI**
with blocks from the stub registrations, (2) ability blocks working (all 1,019 core abilities
round-trip), (3) triggered editor, UI then logic, (4) class and subclass, embedding both; later
titles, perks, kits, items, monsters. Each editor sits behind a developer setting until its
records round-trip, then becomes the **Simple** tab beside the **Advanced editor**.

Phase 1 builds, to look like `docs/block-editor/lua-preview/ability.html`: the sections (What it
is, Who it targets, Can only be used when, When it's used), the block stack with drop slots, the
shelf on the right, the amount and test pickers, the book-style card, the checks, the Advanced
editor link, and undo/redo with uploads (plan section 12). Blocks come from the stub
registrations: **never write block knowledge into the UI** (no modifier, behaviour or choice ids in
`Block Editor/*.lua`; real declarations replace the stubs in phase 2 with no UI change).

## 6. The owner's decisions and preferences (all in the ledger)

- Blocks have **fixed colours** (one table keyed by meaning, at least 5:1 under white text) and a
  **group glyph**; the theme never recolours them. Shelf blocks show full colour; ones that don't
  fit keep their colour with a dashed outline.
- The **shelf stays on the right** at every width but a phone's. **Drop slots** are hidden at rest,
  dashed during a drag, block-sized "Drop here" under the pointer.
- The **ability card keeps the printed book's layout**, not the game's tooltip.
- **Pickers: one entry per kind, never one per value.** The amount picker lists the kinds of amount
  with real examples (A number, A stat, A stat with math, More as you level, Depends on a test, A
  dice roll); examples follow a searched stat; the stat, sign and numbers change on the block.
- Moving before or after an attack is a **Choose one when used** block; picking targets one at a
  time is a "Targets are:" row (`sequentialTargeting`).
- Class page (phase 4): one tab per level, **Slow start** as one tab; subclasses as smaller pills
  set apart from the class; the **chain icon** combines roll changes.
- **Registries on `Block`, declared beside the game types**; the UI only reads them.
- **Engine and content problems are flagged in `FOLLOW_UP_ITEMS.md`, not fixed**, unless asked.
- Keyboard: mouse-first, with a per-block word list as the keyboard path.
- Write user-facing text and replies in plain language.

## 7. Still open

- Who builds which part in parallel.
- Where recipes (saved features) are stored: a per-user setting or a compendium table.
- Engine asks: focus on link words for keyboard use; a surge-spend purpose (F14/F15).

## 8. Phase 2 audit fixes (2026-11-27, commits after `563f0146`)

An audit of phase 2 against the decisions found gaps; these are fixed on this branch. Every
plain-Lua test passes (`tests/block_*_test.lua`), the type check is clean, and
`python tools/block_editor/check_ui.py` passes. **None of it has run in DMHub yet.**

**Do this first in the app (CodeMod registration changed):**
1. **DMHub Utils**: remove `DMHub Utils/BlockTiers.lua` from the file list (the file moved). The
   list should hold `Block.lua`, `BlockFormula.lua`, `BlockBehaviors.lua`, `BlockStubs.lua`, in
   that order, after `UIText.lua` and `Utils.lua`.
2. **Draw Steel Core Rules**: register `Draw Steel Core Rules/BlockTiers.lua` **before**
   `MCDMAbilityBehavior.lua` and `MCDMAbilityRollBehavior.lua` (they declare tier blocks at load).
   `MCDMAbilityBlocks.lua` must be registered too, anywhere after it.
3. **Block Editor**: `BlockEditor.lua` first; then `State.lua`, `BlockEditorText.lua`,
   `Styles.lua`, `RecordCache.lua`, `Slots.lua`, `BlockPanel.lua`, `Stack.lua`, `Shelf.lua`,
   `Page.lua`, `SidePanel.lua`, `MainPanel.lua`, `RoundTrip.lua`, `Proofs.lua`.
4. Turn on **developer mode** and the new **Block Editor (in development)** developer setting
   (`blockeditor:enabled`); the commands refuse to run without it.
5. Run `/blockroundtrip` and `/blockroundtrip forced`. The forced run now really writes every
   slot, so it may report differences the old one could not see: those are writers that do not
   reproduce the saved form, worth a look one by one.

**What changed:**
- **Saving:** stub blocks are off a real ability's shelf; a tier part that saves as one segment
  takes one block (`BlockBody.max`); a red check counts added blocks that cannot be saved; a
  failed upload stays dirty and retries; a failing block writer keeps the saved step.
- **Defaults:** an unsaved field reads as the game reads it (`Block.FieldValue`): damage type
  force, roll 1d6, category Skill, cost 1. Melee to ranged now sets a range of 10.
- **The UI names no game types** (CI: `.github/workflows/block-editor.yml`). The ability host
  lists its records (`records`) and names its Advanced steps (`stepName`).
- **Formulas** go through the parser: the roll's characteristic, the card's roll line, Only if
  grouping, and formula slots compared by meaning. The Draw Steel characteristics are a stat
  source and replace the stubs.
- **Amount picker:** one row per kind (A number, A stat, A stat with math, More as you level,
  Depends on a test, A dice roll), a "Now:" line, a search that adapts the examples; on the
  block each number, stat and sign is its own word. Number slots open a box.
- **Redo** button; the tier code moved to Draw Steel Core Rules; durations and damage types come
  from the game's lists; ledger rows for per-word sentence panels and `RegisterBehaviorBlock`.

**Look at in the app:** the amount picker (`Slots.lua`, `_openAmountPicker`) is new UI drawn
without seeing it: its width, the search box and row hover (`Styles.lua`, `beAmount*`).

**Still open (planned, not built):** saving through the class or subclass row (milestone 2c:
the ability host has no `upload`, and `tableName = "abilities"` is not a real table); usage
limits, Choose one when used (variations) and the "Targets are:" row; plan 12.5-12.6 (soft
deletes, other people's changes); the Advanced editor tab and its states; the per-block word
list; redrawing only the changed block; the dashed "doesn't fit" shelf rows; a card for a roll
like "2d10 + Might + 1" shows the raw roll.

## 9. Milestone 2c, first part (2026-11-27, run in DMHub)

- **Saving:** the editor opens a private copy of the record and, on each save, writes a fresh copy
  into the live record (so undo after a save works). The window then uploads through the host's
  `upload`: the ability host uploads the class or subclass that holds the ability
  (`FindCompendiumItemOwningGuid`, as the Advanced editor's dialog does). `tableName` is now
  optional; the ability host has none.
- **Simple tab:** `AbilityEditor.RegisterView` (Draw Steel Ability Editor) offers other views of an
  ability as tabs beside the Advanced editor; the Block Editor registers "Simple" there
  (`BlockEditor.CreatePanel(record, {embedded = true})`). It writes into the ability on every
  change and the dialog uploads it on close, as before. Shown only with developer mode and the
  `blockeditor:enabled` setting.
- **Writers keep saved forms:** a writer is skipped when what is saved already reads as the value
  (header slots in `RecordCache.Save`, step slots in `BlockBehaviors._writeField`). This fixed the
  12 forced differences (`anyspace` respelled `emptyspace`, `2d10 +Agility` respelled, an unset
  `durationUntilEndOfTurn` written as false), and it protects real edits: editing a tier rewrites
  every slot of its power roll. Side effect: the forced run no longer exercises a writer whose
  value already reads the same.
- **Measured in DMHub:** 748/748 untouched, 748/748 forced, 557 open fully as blocks (514 with every
  tier word read). DMHub Utils still lists the old `BlockTiers.lua` (it loads empty); remove it
  in the Codex's mod tools.
- **Still open:** other people's changes to an open record (plan 12.6) now matter, since the window
  saves for real; usage limits, Choose one when used, the "Targets are:" row; add a requirement;
  drop-slot precision.


## 10. Milestone 2c, second part (2026-11-27, written on the Mac, NOT yet run in DMHub)

DMHub was closed before any of this could be tested. First job on the next computer: reload the
Codex, check the console is clean, then run the tests below.

**Other people's changes (plan 12.6)** (`Block Editor/MainPanel.lua`, `State.lua`):
- The host keeps a copy of each record as the editor last saw or wrote it (`known`). The window
  (not the embedded Simple tab, whose dialog owns the record) sets `monitorAssets = true`; on
  `refreshAssets` it asks the host declaration's new `locate(record)` for the current version
  (the ability host: `ActivatedAbility:FindCompendiumSource` then the path) and compares.
- Same as `known`: our own echo, ignored. Different and nothing of ours pending: the record is
  re-opened from the new version (`BEState:ReplaceRecord` drops its pending change and its undo and
  redo parts) and a note shows for `BlockEditor.NOTICE_SECONDS`. Different with our change pending:
  the upload is held (`dirty = math.huge`) and a bar offers **Use theirs** / **Keep mine** (Keep
  mine saves over theirs: last save wins). Closing without choosing saves ours.

**Header rows** (`Draw Steel Core Rules/MCDMAbilityBlocks.lua`):
- **Usage limit** (What it is): the menu is `CharacterResource.usageLimitOptions` (Draw Steel's
  periods); saved into `usageLimitOptions`, the field the game enforces. Once limited, a
  "Uses before it refreshes" row (`charges`) appears. A new limit starts at 1 and gets a counter id
  (the ability's guid) unless it already has one. "victory:N" reads as the victory period.
  Known gap: a class feature's modifier keeps its own copy of the limit and the class editor copies
  it over the ability's when the feature is edited.
- **Targets are** (Who it targets): together / one at a time, saved as `sequentialTargeting`
  (unset for together); shown when the target count is not 1 or it is already one at a time.
- Rows can now hide: `BlockHeaderRow.when(values)` (`Block Editor/Page.lua`).

**Tests to run in DMHub** (stub the editor host's `upload`, never `dmhub.*`, which cannot be
replaced from Lua and then really uploads):
1. `/blockroundtrip` and `/blockroundtrip forced`: expect 748/748 both (new header writers must
   not change untouched records).
2. Open `/blockeditor Out of the Way!`, set `controller.data.host.upload` to a stub, change the
   live ability's name in memory, fire `refreshAssets` on the controller: expect the model renamed
   and the note shown. Then make an edit, change the live name again, fire again: expect the
   choice bar; try both buttons. Put the live name back afterwards.
3. On an ability with several targets, check the Targets are row shows; set a usage limit and see
   the count row appear; save (stubbed) and read `usageLimitOptions` / `sequentialTargeting`.
4. Plain-Lua tests in CI: `tests/block_editor_test.lua` (new ReplaceRecord case) and
   `tests/block_recordcache_test.lua` (writers keep saved forms); the type check.

**Still open:** the full "Choose one when used" block (option names, extra costs, options that
target differently / variations, design 4n); add a requirement; drop-slot precision.

## 11. Tested in DMHub on the owner's Windows computer (2026-11-27)

- Section 10's tests pass: both round trips 748/748; the "someone else changed it" note, the Use
  theirs / Keep mine bar, the Targets are row and the Usage limit with its use count all work.
- Fixed in `MCDMAbilityBlocks.lua`: setting the limit back to "none" on an ability that never had
  one now saves no limit (the limit's `changed` resets the use count to "0"), and an ability with
  no resource reads "which costs nothing" (separate `free` row) instead of "costs 1 nothing".
- Loading on this computer: a reload (F4 or the bridge's `/reload`) does not re-read Draw Steel
  Core Rules or Block Editor files, so edits there need a DMHub restart. The app's file lists still
  name `DMHub Utils/BlockTiers.lua` and `DMHub Game Rules/GetTableTypes().lua`; it recreates them
  as empty files on start. Keep them out of commits, or remove them from the lists in mod tools.
- **Owner feedback, later pass:** clicking a word should make it editable in place, not open a
  pop-up editor (ledger row 2026-11-27, "Clicking a text or number word edits it in place").

## 12. Choose one when used, plain modes and variations (2026-11-27, run in DMHub)

- **Blocks** (`Draw Steel Core Rules/MCDMAbilityBlocks.lua`): **Choose one when used** (shelf: Common;
  "before picking targets / after picking the target"; starts with two options), **Option** (name,
  extra cost 0-5, card text, its steps; shelf section "Inside Choose one when used"), and **Targets
  differently** (distance, range, count, target; shelf section "Inside an option"). Picking an extra
  cost adds, updates or removes a "Spend N Heroic Resource" step in the option (the option's
  `changed`), and sets the mode's condition "Heroic Resources Available to Spend >= N".
- **Framework** (generic, no Draw Steel names): `BlockDecl.split` (gather on open, key per option,
  prepare, saveRecord), `BlockDecl.initial` (a new block's bodies), `BlockDecl.changed` (called by
  `BlockPanel` after a slot edit), `ctx.result` (the copy being written) and `ctx.remap`.
  `BERecordCache.SaveSteps` flattens split blocks; `CountUnsaveable` flags a second one in a list or
  one inside another's options.
- **Measured in DMHub:** both round trips 748/748; 75 abilities open a Choose one block (223
  options, 16 Targets differently). Steps left outside as "Only when used as": only those in "no
  mode" (-1) or several modes (Hurl Element, Inertial Step, Elements Unleashed, Burning Lash, There
  Is No Space Between). Tested with saving stubbed: adding options, a cost, a variation; removing
  the block (modes off, option list kept, as the Advanced editor does); deleting an option renumbers
  the steps left outside; editing a variation's range changes only that field.
- Plain-Lua tests run on Windows with the VS Code Lua extension's runtime:
  `lua-language-server.exe tests/block_recordcache_test.lua` (Lua 5.5; CI uses 5.4).
- **Known gaps:** Advanced blocks are never wrapped, so a renumbered option does not renumber an
  Advanced step's saved modes; a non-cost mode condition is replaced when the extra cost changes;
  empty option lists draw as thin dark bars; "after picking the target" is not hidden once an
  option targets differently (it saves as before, since the game needs plain modes for it).

## 13. Add a requirement (2026-11-27, run in DMHub)

- **Block:** Requirement (Logic), "Only if [test], otherwise the player is told: [reason]", in the
  "Can only be used when" section (a stack of `requirements`); shelf section of the same name. The
  "add a requirement" row adds one at once (an add row with one fitting block skips its menu).
- **Saves as** `reasonedFilters`. The game checks each per target (`TargetPassesFilter`): bare
  names are the target's, `Caster.X` the user's. Only 5 requirements in 4 class abilities today
  (Impaled!, Healing Grace, Faith's Sword - Give Resource to Ally, Omnomnom). A test that means the
  same keeps its saved spelling; a new one with no test is not saved (a check says so).
- **Framework:** `BlockHost.lists` (read/write per record field), `model.lists` and
  `model.listCounts`; `BEState.AssignUids` and `FindInstance` walk those lists too.
- **Measured in DMHub:** both round trips 748/748; opening, editing a reason (only that field
  changes), removing, adding, and the empty-test check all checked with saving stubbed.
- **Not built:** the target filter row ("Only affects creatures who", `targetFilter`, 78 class
  abilities); the section count says "steps" for requirements.

## 14. Target filter row (2026-11-27, run in DMHub)

- **Row** under Who it targets: "Only affects a creature if [test]" (`filter` slot, saved as
  `targetFilter`; the game skips any creature that fails it, bare names being the target's).
- 79 class abilities use one (`Enemy` 33, `not Enemy` 25, then one-offs). I'm No Threat's is a
  GoblinScript table: it shows as "(a formula table: edit it in the Advanced editor)" and is locked.
- **Measured in DMHub:** both round trips 748/748 (one locked slot, that table). Changing, clearing
  and adding a filter write only `targetFilter`.

## 15. In-place editing (2026-11-27, run in DMHub)

- `Block Editor/Slots.lua`: `_editInPlace` hides a slot's words (they stay in the row) and puts an
  `Input` (`beWordInput`, styled as the hot word, `@label` font) where the first one was. Ends on
  submit, change or focus loss; unchanged text puts the words back. The box captures Escape at
  `EscapePriority.DMHUB_DROPDOWN` (the window's is `EXIT_MODAL_DIALOG`, and the modal layer otherwise
  closes the window first). `BESlots.CancelEdit()` is also called from the window's Escape.
- Goes straight to the box: text, number, formulas with no options, lone-number amounts, tier
  amounts with a value; amount pieces and the amount picker's "A number" / "Formula..." rows too.
- **Measured in DMHub:** flavor, name, cost, tier damage typed in place; one undo step each; undo
  restores; Escape cancels, a second Escape closes the window; Ctrl+Z while typing stays in the box.
- **Known:** redrawing the page while a box is open logs engine "Cannot change the sibling
  position" warnings (only reachable from code; the Undo button and Ctrl+Z end or keep the edit).
- Also fixed: `BlockEditorHost` now declares `changedElsewhere` and `adopt` (type check problems
  from the "Shared Edits" commit).

## 16. Drop-slot precision (2026-11-27, run in DMHub with virtual mouse drags)

- `Block Editor/Stack.lua`. Found by driving the bridge's `/mouse` (`down`, `move`, `up`, virtual):
  the pointer was read from the ghost (about 50 units off sideways); a slot opened only within 28
  units of a gap, so most of a tall block took nothing; opening a slot made the page taller and
  the fractional scroll moved everything under the pointer (the target jumped to the list's end);
  the edge auto-scroll band reached 36 units into the column at 1.5% of the page per tick; and a
  release between ticks dropped into the last open slot even outside every list.
- Now: `_pointer` (the window's `mousePoint`), `_gapUnder` (innermost fitting list, block halves),
  `_holdStill` (scrolls back by how far the content's top moved), `EDGE_IN` 16 / `EDGE_OUT` 60 at
  `SCROLL_SPEED` 8 units per tick, and the drop runs `_tick` first. The nearest-gap rule is kept for
  a pointer over no list.
- **Measured:** on Explosive Parade at mid-scroll, both halves of two steps open the right gaps
  with no jumps; a shelf drop lands after the step under the pointer; a grip move lands where shown
  (adjusted for the gap it leaves); a release outside every list adds nothing. On Banshee Howl, the
  option steps and the gap after the power roll.
- Testing note: set `vscrollPosition` a second or more after the window opens; earlier it is ignored.

## 17. Phase 2 audit: saving fixes (2026-11-28, run in DMHub)

`PHASE2_AUDIT.md` was reviewed against the code; its saving and code-rule findings held up. Fixed:
- **Conflict hold:** `BEState:Hold` / `Release` / `AnyHeld` (`state.held`); held records never
  upload, even forced. Closing with a record held shows a notice ("closing") instead of closing;
  a window destroyed otherwise keeps theirs. One bar, but an "updated" note no longer hides a
  conflict, and the next held record shows after a choice. Reloads cancel an open word box.
- **Gather failure:** the opened list keeps `splitFailed`; saving then skips `saveRecord(nil)`.
- **Saving to the opened row:** `_classAbilities` records table, row key and path per ability
  (`g_sources`, weak keys); `_uploadOwner` and `_locate` use it (`_sourceOf`, id lookup as the
  fallback). 36 class or subclass ability guids are shared between rows (Censor and Conduit both
  hold Hands of the Maker, Grave Speech, Revitalizing Ritual).
- **Requirements:** a formula table reads as the table marker and is kept unless retyped.
- **Modes:** wrapper `rekey` renumbers steps outside the wrapper (Advanced steps); re-adding Choose
  one after modes were off drops stale tags (`remap` false). Extra cost keeps the rest of a
  condition (joined with "and"); only the Spend step the cost made, or matched on open
  (`instance.marks.costStep`), is changed or removed.
- Code: `Slots` checks an old box is valid before finishing it; conflict buttons ignore a nil id;
  `Block.SameFormula` replaces the copy in the target filter; dead `BlockEditor.Routes` removed.
- `git rm` of `DMHub Utils/BlockTiers.lua` and `DMHub Game Rules/GetTableTypes().lua`; also remove
  them from those mods' file lists in the Codex's mod tools, or the app recreates them.
- **Measured in DMHub:** round trips 748/748 both; conflict held through edit, undo, redo and a
  forced upload; close blocked with notice; Keep mine uploads once; Censor's Hands of the Maker
  resolves to Censor's row; Banshee Howl's cost step updates and removes only itself.
- **Still from the audit:** tab name "Advanced editor", add rows in every list, card book wording,
  the "fx" button (decision 1), the Simple tab registered from the Draw Steel side, and the
  look-and-feel items. Owner decisions are in the ledger (2026-11-28).

## 18. Audit's cheap batch (2026-11-28, run in DMHub)

- **Tab name:** "Advanced editor" (`Draw Steel Ability Editor/AbilityEditor.lua`, `_viewTabs`);
  needs a DMHub restart to see.
- **Add rows** (`Block Editor/Stack.lua`): a stack inside a block (`ref.owner` set) ends with an
  add row (`_addRow`, `BEStack.AppendTo`); words from `BlockHost.addTexts`, noted by any list that
  reaches the host (`g_addTexts`), since a new block's lists are built before they join the page.
  Ability host: step "add step", tier "add result", option "add option", optiontargets "targets
  differently". Checked: tier 1 and option 2 take a block at their end, one undo step each.
- **Card:** `_cardDistance` / `_cardTarget` (`MCDMAbilityBlocks.lua`); Banshee Howl "3 burst /
  Each enemy in the area" from its saved wording, "5 burst" once the range changes; Bifurcated
  Incineration "Ranged 10 / Two creatures". Option text shows only with no description (decision 2).
- **fx:** an amount slot with a value gets a small "fx" word after it (`beWordFx`) that opens the
  amount picker; the number itself is typed in place (decision 1). Styles take no `italic`
  property (it raised an engine error popup); the italic is `<i>` in the label text.
- Still from the audit: the Simple tab registered from the Draw Steel side, shelf guidance and an
  insertion cursor, the test picker, the block menu, and the look-and-feel items.

## 19. Wider round trip (2026-11-28, run in DMHub)

- The plan's "1,019 core abilities" was the prototype's count of every class and subclass ability
  at any depth (nested follow-ups and variations included); our 748 are the same abilities counted
  at the top level, so the class content was already covered.
- `_tableAbilities` (`MCDMAbilityBlocks.lua`) now walks every table (classes and subclasses first,
  then `dmhub.GetTableTypes()` sorted) and every monster (`assets.monsters`, each
  `info.properties.innateActivatedAbilities`); entries carry `group`. `/blockroundtrip` prints one
  line per group. Monsters are check-only: `_uploadOwner` finds no row for them, so a save stays
  waiting instead of writing anywhere.
- **Result:** 2,819 of 2,819 identical, plain and forced; 1,411 open with every step as a block.
  Monsters 1,460 (458 fully as blocks), classes 451 (340), subclasses 297 (214),
  characterOngoingEffects 138 (123), tbl_Gear 120 (95), creatureTemplates 99 (29), MonsterGroup 45
  (30), complications 32, kits 28 (5), titles 27, globalRuleMods 24, races 19, and 11 small tables.
- Fixed on the way: an unsaved field whose type has no default (`ongoingEffect`) was written as
  the block's default `""` in a forced save; `_writeField` now compares with what an unsaved field
  reads as (`_readField`). It took a restart to apply: registered step blocks capture it at load.
- **Next for phase 2 coverage:** half of all abilities still have a step that opens as Advanced
  (kits 5 of 28, creature templates 29 of 99, monsters 458 of 1,460 fully as blocks).
- **To revisit (owner, 2026-11-28):** "round trip" does not describe what `/blockroundtrip` does
  for someone new to it (open every ability, save it back untouched, and check nothing changed).
  Rename the command, its report wording (`Block Editor/RoundTrip.lua`) and the term in these docs
  later. Candidates: "save check", "no-change check", `/blocksavecheck`. No name chosen yet.

## 20. More audit items (2026-11-28, run in DMHub)

- **Simple tab** registered from `Draw Steel Ability Editor/AbilityEditor.lua` (after
  `AbilityEditor.RegisterView`), looking `BlockEditor` up lazily; removed from `MainPanel.lua`.
- **Block menu** (`BlockPanel.lua`, `_openBlockMenu`): Move up / down greyed at the ends;
  Duplicate (a fresh copy after the original, `_freshCopy`; greyed for Advanced and split blocks);
  "Wrap in X" for every shelf wrapper block that shares a list kind; "Unwrap (keep the steps
  inside)" on a wrapper; Delete. Checked on Explosive Parade: each is one undo step, and a wrap
  saves the Only if test on the step.
- **Checks** (`SidePanel.lua`): a status sentence first ("Ready to save..." or "N things to fix
  before saving.", red), boxed (`beStatusLine`; a border needs `bgimage`). Singular wording for
  the option, requirement, Advanced and tier-word checks.
- **Shelf** (`Shelf.lua`): each section's caret folds it; `shelfSections[].folded` starts one
  closed (Inside a power roll tier); a hint line under the search.
- Still from the audit: the test picker, an insertion cursor the shelf follows, curated Common and
  faded blocks that don't fit, drag visuals, fonts and header weight (decision 4), "Edit in the
  Advanced editor" on grey blocks, keyboard paths, the card's effect paragraphs and potency box.

## 21. Open audit items, second batch (2026-11-28, run in DMHub)

- **Card:** `BlockCard.paragraphs` (each {label?, text}); `_effectParagraphs` splits the
  description by line, a leading "**Label:**" or short "Label:" is the bold label, `**x**` is
  bold, "Effect:" labels the first unlabelled paragraph. Potency is one outlined box
  (`{box = "M<WEAK"}`, `beCardBox`). The title shows a cost only with a resource ("1 nothing" gone).
- **Edit in the Advanced editor:** the ability editor passes `showAdvanced` to its views
  (`_viewRoot`); the Simple tab passes it to `BlockEditor.CreatePanel`; the grey Advanced block's
  `beAdvancedButton` shows only where the controller has it. Checked in the real dialog on Optic
  Blast: pressing it switches to the Advanced editor tab; hidden in the window.
- **Insertion cursor (`BECursor`, controller `editorCursor`):** a click on a block's background
  (after it) or a tier's label (its end) sets it, a second click clears it; shelf clicks add there
  and move it past the new block (`BEStack.AppendAtCursor`); the shelf hint names it; shelf rows
  that cannot go there fade (`beNoFit`); the chosen block keeps its ring, a chosen list is
  outlined (`beCursorList`). Not an edit: undo does not touch it.
- **Headers (decision 4):** smaller, dimmer titles, a faint rule; "optional" only while empty
  (`emptyFn`); the section strip's mark follows scrolling (`think` on the strip). (The strip was removed 2026-12-04: HODENT_REVIEW.md P10.)
- **Drag:** the moved block fades (`beDragSource`); hint slots use the accent. The open slot keeps
  its fixed size (an inline height cannot be cleared reliably afterwards).
- Still open: the test picker, keyboard paths, the open slot sized to the block, curated Common.

## 22. Test picker, phase 1 (2026-11-28, run in DMHub)

- **Framework:** `BlockTest` gains group, label, example, search, make, read, words, slots, write
  (stubs keep prose/toScript); `Block.ReadTest(node)`, `Block.NormName`. `Slots.lua`:
  `_testPieces` (test / slot / join / formula pieces with their formula paths), `_openTestPicker`,
  `_openJoinMenu`, `_editTestSlot`; slot kind `testFormula`. Test: `tests/block_test_picker_test.lua`.
- **Draw Steel tests** (`MCDMAbilityBlocks.lua`, before the Advanced block): enemy / ally (Enemy,
  Friends(...), Target is Enemy), minion / hero / object / leader / solo, keyword, compare a number,
  condition, potency (number or word), winded / dying / dead, ongoing effect, distance, Strained.
  They keep the prefix as written (`_subject`), "has not" vs "not ... has", "is not".
- **Measured:** of 1,150 saved tests, 918 read fully as words and 67 partly; misses are one-offs
  and engine functions (ConditionCaster, IncludesConditionRider, Cast.SpacesMoved, "0"). Both save
  checks 2,819 / 2,819. Checked on It Is Justice You Fear: the picker's groups; picking a test
  replaces one part only; "and" to "or" and undo.
- **Later (phase 2):** remembered values, From <parent> in follow-ups, trigger-event tests, the
  GoblinScript reference link, nicer undo wording than the raw formula.

## 23. Visuals, windows and block coverage (2026-11-28, run in DMHub)

- **Look:** changeable words use Body Banks' dotted underline (`beWord`; a multi-word slot is
  outlined as one piece under the pointer); the in-place box is a dark inset with white text; it
  keeps the words' width when they sit on one line. A tier with steps adds from "+ add result"
  under its label (an empty one keeps its add row). Shelf 330 wide, side column 380.
- **Side panel:** the Codex's own `CreateAbilityTooltip`, drawn from `BERecordCache.Save`'s copy,
  above the checks; the book card is only the fallback (the demo).
- **Windows:** the Edit Ability dialog and the `/blockeditor` window move by their title bar,
  resize from any edge and minimize to a bar named after the ability. Shared helpers in
  `DMHub Core UI/DialogResize.lua`: `gui.WindowSize`, `gui.WindowMoveEvents`,
  `gui.WindowMinimizer`. `/blockeditor` is no longer modal.
- **Distance** reads the Melee / Ranged keyword first (the game's card does); switching melee and
  ranged swaps the keyword.
- **Power roll:** Highest Characteristic (default), "Might or Agility" lists (`mgt|agl`; slot
  options can now depend on the value, `Block.SlotOptions(slot, value)`, with `group` dividers),
  and any typed bonus ("2d10 + 2"). Only 2d6 rolls still open as Advanced.
- **New blocks:** Move to the chosen space (relocate), Create an aura (name, who, duration; its
  insides kept as saved), Destroy, End an effect, Wait.
- **Summon:** "Summon {count} {creature}", the creature from a searchable picker (slot field
  `search = true`, `_openSearchPicker` in `Slots.lua`: a search box and a scrolling list of up to
  60 rows). The bestiary filter, placement, squads and initiative are kept as saved; summons that
  replace the caster or duplicate a creature stay Advanced.
- **Measured:** 2,483 of 2,819 open fully as blocks (was 2,135 at the start of this pass); both
  save checks 2,819 / 2,819.
- **Still Advanced, largest first:** Modify Power Roll (100) and Augmented Ability (41) hold a
  whole modifier (needs the modifier blocks planned for the class editor); Summon that replaces
  the caster or duplicates (11); relocates that target the creatures they pass (25); Custom Trigger
  (19), Add New Targets (18), Delay with a wait condition, 2d6 power rolls (16), Script (13).
- **Smaller wins (same day):** the relocate block gains an optional ending, "and target each
  creature you pass" / "and target creatures near your path" (`targetPassedSquares`,
  `targetMoveVicinity`; how near and which creatures kept as saved). New blocks: **Fire a custom
  trigger** (name, who, value, wait for it) and **Choose more targets** (also / instead, shape,
  count, distance, from whom; fields of the targeting ability inside). 2,534 of 2,819 open fully
  as blocks; both save checks 2,819 / 2,819.
- **Content fix, not editor work:** 15 monster abilities roll `2d6 + ...` where Draw Steel rolls
  2d10 (Fire Giant Chief x3, Scyza, Harpy x2, Hobgoblin Incendiarist, Shieldscale Dragonlin,
  Uraxxinoth x4, Angulotl Seer, Kobold Venator x2). They stay Advanced so the mistake stays visible.

## 24. Phase 2 done; phase 3 design note (2026-11-29)

Phase 2 is closed. Before any phase 3 (triggered ability editor) code, read
[`PHASE3_DESIGN.md`](PHASE3_DESIGN.md). It covers the records the trigger host claims (Triggered
Abilities and Power Roll Triggers in one model), trigger symbols read from
`TriggeredAbility.triggers`, scoping the test picker to an event, the "This is" switch, the Simple
tab hook for `TriggeredAbility:GenerateEditor`, round-trip targets and a seven-step build order.
It ends with three open questions for the owner.

## 25. Phase 3 started: steps 1-3 (2026-11-30, run in DMHub)

Following [`PHASE3_DESIGN.md`](PHASE3_DESIGN.md) section 9. Details are in its "Step 1 findings"
and "Steps 2 and 3 done" sections.
- Step 1, engine facts: in a power roll trigger's formulas `Triggerer` and `Self` are **you**; the
  creature that set it off is `Caster` or `Target` by event. The prototype had this backwards.
  A power roll trigger has three conditions (`targetFilter`, `abilityFilter`, `filterCondition`).
- Steps 2-3: `MCDMTriggerBlocks.lua` (new, registered in Draw Steel Core Rules after
  `MCDMAbilityBlocks`) holds the event list and a read-only trigger host. All 1,772 triggers save
  back identical, plain and forced; 1,477 open with every step as a block.
- Step 4 (same day): the Simple tab inside the triggered ability dialog (`AbilityEditor.WrapWithViews`,
  given the trigger modifier as `owner`), "Edit as blocks" for power roll triggers (a floating window
  with `inPlace`), and the header rows. See "Step 4 done" in the design note.
- Step 5 (same day): test scopes. "Only triggers if" reads the event's own values and creatures
  ("there is an attacker", "the triggering creature is within 1 square of you"); 664 of 936 trigger
  conditions read entirely as blocks. See "Step 5 done" in the design note.
- Step 6 (same day): a trigger's card (its Triggered Ability Display) is edited on the side-panel
  card and turned on or off from What it is, through a new generic `BlockHost.partner`. All 1,772
  triggers and their 309 cards save back identical. See "Step 6 done" in the design note.
- Requirement wording: checked, not a bug (requirements are checked per target in the engine).
- Step 7 (same day): "Change the roll" on power roll triggers, six blocks over the power modifier's
  fields; 136 of 152 open with them. See "Step 7 done" in the design note.
- New triggers (same day): a trigger is created by "+ Add Modifier" in a feature, whose type
  picks its kind; a blank one now gets "Start from" starters of its kind in the Simple editor.
- Step 8 designed (same day): [`STEP8_KIND_SWITCH.md`](STEP8_KIND_SWITCH.md) is the locked brief for
  the "This is an ability / a triggered ability" switch and the Simple editor's new Save model
  (edits held until Save). All its copy is signed off. **Built so far:** the Save model and the
  ask-first row, then the kind switch itself, tested live 2026-11-30, including making and
  removing the card, its safety items (upload at once, the stale-kind guard) and the small fixes; power roll
  triggers now open in the same Edit Ability dialog (see PHASE3_DESIGN.md "Owner's answers" and the brief's ledger for what was checked and the known limits). Block Editor's CodeMod now depends on DMHub Utils, DMHub
  Core UI, Draw Steel Core Rules and Draw Steel Ability Editor, so it loads after them.

## 26. Hodent review, step 8 done, step 9 nearly done (2026-12-03 to 2026-12-04, run in DMHub)

**Read first for current work:** [`STEP9_TIMING_SWITCH.md`](STEP9_TIMING_SWITCH.md) (locked
brief; its ledger at the end is the latest state). Step 8's brief and ledger:
[`STEP8_KIND_SWITCH.md`](STEP8_KIND_SWITCH.md).

- **Hodent review** ([`HODENT_REVIEW.md`](HODENT_REVIEW.md), owner's decisions in its section 7).
  Done and committed: one look for editable values (underlined words), menus that add a piece look
  like blocks, slate base-detail rows, keyboard in every menu, "Move to ...", check severity icons,
  Font Size zoom in rail mode, section tab strip removed, "block" and "requirement" wording.
  Since done (2026-12-05): P8 notices for silent failures (committed in 0bea05af; checked live);
  the dock-mode (rail off) font path, where the shelf and side columns now widen with Font Size
  (`BEStyles.ColumnWidth`; checked in both modes, the owner checked dock mode 2026-12-05).
  P1 developer text done 2026-12-05: the round-trip bug check shows only with the developer
  setting on, and the author-facing wording is plain.
- **Step 8** (the "This is an ability / a triggered ability" switch and the Save model): built,
  tested live and committed. Known limits are in its ledger.
- **Step 9** (switching an opened trigger between "after the event" and "during the roll"):
  done and committed (757b6564), checked in play 2026-12-05 (see its ledger), plus a Checks
  warning when a switch leaves the trigger with nothing to do. What it changed:
  - `Draw Steel Core Rules/MCDMTriggerBlocks.lua`: "Before the roll" section; the timing row
    "It happens [after the event | during the roll, so it can change it]" (`SLOTS.kind`, the
    other choice dimmed with its reason); the converter `FIELDS.kind` (`reshapes = true`,
    `TriggerBlocks.ConvertTiming`, `SwitchTimingValues` with a stash so switching back before
    Save restores exactly, `_rewriteRequirement` which rewrites readable requirements and drops
    the rest); `TriggerBlocks.TimingWarnings` for the Checks rows ("Saving drops: ...", "Its
    action becomes a triggered action.", "Who sets it off changes from ... to ...").
  - `DMHub Utils/Block.lua`: `BlockField.reshapes`; slot options take `disabled` (the reason).
  - `Block Editor/RecordCache.lua`: Save writes reshaping fields first, then every other field
    afresh; a stepList create hook returning nil is a refusal, not an error.
  - `Block Editor/MainPanel.lua` / `State.lua`: `model.savedValues`; `kindChanged` fires on a
    reshaping Save too.
  - `Block Editor/Slots.lua`: dimmed menu choices show their reason.
  - `Draw Steel Core Rules/PowerTableTriggers.lua` and `DMHub Compendium/ActivatedAbilityEditor.lua`:
    a power roll trigger's dialog reopens on its new type after a switching Save
    (`_powerRollTriggerItem`, `TypeInfo.powertabletrigger.dialogItem`).
  - Verified: all 1,785 triggers save back unchanged (plain and forced); all 548 that can switch
    convert both ways and restore exactly; a scratch trigger in the real Edit Ability dialog
    (in memory, nothing uploaded) switched and saved each way with the guid kept and the dialog
    reopening on the new type. Type check and `tools/block_editor/check_ui.py` clean.
- **Card override highlight (2026-12-05, owner picked option 2 of three mock-ups):** when the
  distance or target wording is typed over, the card in the side column marks the words that
  differ from what the game would generate (`BESidePanel.MarkChangedWords`, a word-by-word
  match ignoring case; colour `BEStyles.FIXED.CARD_CHANGED`; the ability host passes
  `generated` on those two card lines). Checked live on an in-memory copy.
- **Card text is display only (owner, 2026-12-05):** "All text should be editable in the tooltip
  and have no game play interaction." Typing over the kind of ability, keywords, action, power
  roll line or a tier on the editor's card no longer changes the ability or its blocks: the words
  go to a new display-only field `cardText` (keys category, keywords, action, roll, tier1-3),
  which the card reads through `ActivatedAbility:CardTextOverride` (the roll keeps the real
  tiers). Changed words are highlighted like distance and target; typing nothing (or the generated
  words) goes back to them. Name, flavor and effect text stay the ability's own text. Checked on a
  copy of Dance of Blows (in memory): the saved tier and keywords were unchanged.
- **Automation notes (owner, 2026-12-05):** under "This ability is ..." in the side column, a
  multiline box for what does and doesn't work yet, shown for every level but "not automated"
  (abilities and triggered abilities). It writes `implementationDetails`, the field the Advanced
  editor's Implementation Notes and the card's automation tooltip use. Built as a new header row
  kind, `BlockHeaderRow.input` (`BEPage` `_inputRow`). Checked live on an in-memory copy.
- **Window (owner, 2026-12-05):** the title bar is 36 tall with the Simple / Advanced toggle right
  after the name; the Simple tab's window is solid (no frosted see-through) and its columns fill
  the window up to the header.
- **Owner decisions (2026-12-05):** renaming from the card stays (it renames the ability); the
  Advanced tab keeps its frame. A new trigger made with "+ Add Modifier" may not get the card
  toggle's default by action (4q; only the "This is" switch sets it): not checked in the app.
- **Next:** the PR for this branch, then phase 4 (feature, class and modifier editors).
- **Working rules this session kept:** don't drive the mouse in DMHub while the owner uses it
  (probe with `execute_lua` and `FireEvent`); test on scratch or in-memory records, never upload
  real content without asking; a bulk test over every trigger in one frame logs HANG warnings,
  which are the test's, not the editor's.
