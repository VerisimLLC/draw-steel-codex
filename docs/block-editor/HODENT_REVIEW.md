# Block Editor: Gamer's Brain UX review (2026-12-03)

A review of the built Simple editors (abilities and triggered abilities) against Celia Hodent's
*The Gamer's Brain* pillars, as they run in DMHub today on branch `New-Block-UI`. It covers every
part the author touches: the window and title bar, the page and its sections, sentence rows and
editable words, menus and pickers, the shelf, the side panel (card, rows, checks), Quick start,
the "This is" switch, and the save model.

**Proposals, not decisions.** Each finding names the pillar it touches and gives a recommendation;
the owner decides. The earlier design-stage critique is in `ABILITY_BLOCKS_DESIGN.md` section 4i
(2026-11-21); section 3 below says where each of its ten problems stands now.

**Method.** Live use in DMHub over the MCP bridge (screenshots in `hodent-review/`), a read of the
editor code for keyboard, drag, colour, feedback, state and responsiveness facts (anchored below),
and the fixes made in this session as evidence of what users trip over.

**Who it is for.**
- **The author / director** (power user): writes homebrew, converts book abilities, wants speed,
  density and control, and will learn a vocabulary.
- **The set-and-forget author**: a player or new director adding one custom ability; reads every
  word, never opens the Advanced editor, and should never meet a formula.

## 1. Scorecard

| Pillar | Rating | In one line |
|---|---|---|
| Signs and feedback | Good, with gaps | Live card, named undo, save mark, flash on add; but a failed change is only logged, and "Not Automated" raises a red alarm on every new ability |
| Clarity | Mixed | Sentences read like the book; defaults contradict themselves and developer text sits in the Checks panel |
| Form follows function | Mixed | Four looks for "you can change this"; every header row is the same gold as a block category |
| Consistency | Weak | Several concepts have two or three names (Advanced/Advanced editor, step/block, card/Display Tooltip, four "only if" phrasings) |
| Minimum workload | Good | Quick start and starters make a strike in two clicks; insertion cursor; searchable menus |
| Error prevention and recovery | Good, with gaps | 100-step named undo, ask-before-close, conflict handling; the trigger kind cannot be changed after creation, and a kind switch resets undo |
| Flexibility and accessibility | Weak | No keyboard navigation; moving a block between lists is drag-only; fixed pixel fonts ignore the Font Size setting; check severity is a coloured dot |
| Motivation | Good | GoblinScript is mostly hidden; the page answers the author's own questions (what it is, what sets it off, who it affects) |
| Emotion | Good | Plates, frosted window, live card and new menus feel polished; a few false alarms and stubs break the spell |
| Flow | Mixed | Prep surface, so flow is about not leaving the editor: still needed for the trigger kind, formula tables, and anything an Advanced block holds |

## 2. What works (keep)

- **The sentence is the editor.** "Riposte is a triggered action which costs nothing" reads as the
  book does; only the words you can change are marked. This is the strongest idea in the editor
  (Motivation, Clarity).
- **The live card.** Every change shows on the card at once, and the card itself is editable
  ("Click any text to override it") (Signs and feedback).
- **Quick start and starters.** A blank ability offers Paste, Melee strike, Ranged strike, Area
  attack; a strike arrives with its three tiers (Minimum workload). This fixed the earlier
  critique's "the most common shape costs the most work".
- **Named undo and redo**, 100 steps, with "Undo: {change}" tooltips (`MainPanel.lua:361`).
- **The insertion cursor**: click a block or tier label, the shelf hint says where the next block
  goes, non-fitting rows fade, and the new block rings for 1.6 s (`Shelf.lua:338`,
  `BlockPanel.lua:412`). This fixed the earlier "invisible selected list".
- **Colour plus glyph** on every block category (`Block.lua:1048`): not colour alone.
- **The new menus**: beside the word, capped height, search when long, groups by use.
- **Checks with one sentence each**, and "Ready to save" / "N things to fix before saving".
- **Conflicts are handled**, not overwritten: "Someone else changed {name} while you were
  editing it" with Use theirs / Keep mine (`MainPanel.lua:601`).

## 3. The 2026-11-21 critique, now

| # | Then | Now |
|---|---|---|
| 1 | Click-to-add goes to an invisible list | **Fixed**: insertion cursor with ring, hint and fading |
| 2 | Potency has four names and two colours | Not rechecked in this pass |
| 3 | Potency test 6-7 dropdowns long | Not rechecked in this pass |
| 4 | Trigger timing switches silently | **Changed, still open**: the kind is fixed when the modifier is added; the editor now says where changing the roll lives, but cannot convert (finding P4) |
| 5 | No undo, no delete confirmation | **Fixed** (undo); block delete still has no confirmation, by design (undo instead) |
| 6 | Actions and tests read alike | Partly: tests read "The target is/has ..."; actions are verbs ("Apply", "Deal") |
| 7 | Picker off-screen, never flips | **Fixed** by the new menus |
| 8 | Narrow width and keyboard | **Fixed** (finding P7) |
| 9 | Too many hues, too much chrome | Partly; a new form of it: gold header rows everywhere (P6) |
| 10 | Strike tiers cost the most work | **Fixed**: tier table and the Melee strike starter |

## 4. Ranked findings

### P1. Developer text in the author's view (Clarity, Motivation)
The Checks panel on every record says "Ready to save. The Advanced editor can open it too." and
"Saves back unchanged." Both are round-trip test results meant for us, not authors. Others:
"Saving would change this trigger: report it as a Block Editor bug.", the Simple tab tooltip
"(in development)", the stub tooltips "Not connected yet." (`Page.lua:179`), and "No block reads
N of the steps yet: they open as Advanced blocks and save back unchanged."
- **Recommendation:** show the round-trip lines only with the developer setting on. Keep "Ready
  to save" alone (or nothing) when all is well. Reword the Advanced-block check in the author's
  terms: "2 steps can only be changed in the Advanced editor."

### P2. Defaults that contradict each other and false alarms (Clarity, Signs and feedback, Emotion)
A new ability reads "Gouge is a **skill** that takes **no action**", "Distance: **Self 1**",
"Target: **1 creature**", while the card says "Free" and "None/self". "Is a skill" is a category
most authors never want. Every new ability also shows **"Not Automated" in red with a diamond**:
an alarm colour for a normal starting state.
(`hodent-review/blank-ability.png`)
- **Recommendation:** start a blank ability as "is an ability that takes a main action",
  "Distance: Self" with no target count until a distance needs one. Show "Not automated" in the
  muted colour, keeping red for real problems.

### P3. One concept, several names (Consistency)
| Concept | Names in use |
|---|---|
| The other tab | "Advanced" (toggle), "Advanced editor" (tab, checks), "Advanced" block group |
| A unit on the page | "step" (counts, "+ add step") and "block" (shelf, search, hints) |
| A condition | "Only if" (block), "Can only be used when" (section), "Only triggers if" (trigger row), "Only affects a creature if" (targets row), "Only if..." (picker title) |
| The player-facing summary | "card" (ability), "Display Tooltip" (trigger), "How the ability reads in the book" (card hint) |
| The two trigger kinds | "Triggered Ability" and "Power Roll Trigger" appear only in the timing line and the Advanced editor |
- **Recommendation:** one word each, recorded in the ledger: "Advanced editor" everywhere; "step"
  for what is on the page and "block" only for the shelf (or one word throughout); keep the
  "only if" phrasings but make them all start "Only if"/"Only when" the same way.

### P4. The trigger kind is a hidden, one-way fork (Error prevention, Flow, Minimum workload)
Whether a trigger can change the roll is decided by the modifier type picked in "+ Add Modifier",
before the editor opens. After that it cannot be changed here; the editor can only say "To change
the roll instead, use a Power Roll Trigger." An author who picked wrong must delete and rebuild.
- **Options:** (a) build step 9 (convert an opened trigger between the two kinds, keeping its
  guid), the earlier design's option C "explicit timing" as a switch on the page; (b) keep it
  fixed but put the choice at creation in words ("Reacts after the event" / "Changes the roll
  as it happens"). **Recommendation:** (a); it is already planned and it removes a dead end.

### P5. Four looks for "you can change this" (Form follows function, Consistency)
Underlined words (most choices), boxed chips (keywords), blue pill buttons (test picker), green
pill buttons (amount picker kinds), and dashed "+ add" rows.
(`hodent-review/melee-strike.png`, `hodent-review/test-picker.png`)
- **Recommendation:** underline-with-wash for every changeable value, chips only for
  removable lists (keywords), and the new menu rows inside the test and amount pickers instead
  of pill buttons.

### P6. Gold everywhere (Clarity, Form follows function)
Every fixed row of every section is the same gold as the "Gain or spend a resource" category, so
"What it is", "Who it targets" and "What sets it off" look like one giant resource block, and a
real resource step does not stand out.
- **Recommendation:** draw section rows on a neutral plate (the page's own surface) and keep
  category colours for steps only.

### P7. Keyboard and scaling (Flexibility and accessibility)
- No Tab order, no arrow keys or Enter in menus, no shortcuts for move/delete; only Ctrl+Z/Y/S
  and Escape (`MainPanel.lua:1041-1053`).
- Moving a step into another list or tier is drag-only (the "..." menu moves within a list).
- Font sizes are fixed pixels; only glyphs and the drop slot follow the Font Size setting
  (`Styles.lua:36-52`). Shelf 330 and side 420 are fixed; only the middle column flexes.
- Check severity is a coloured dot with no glyph or word (`SidePanel.lua:271`).
- **Recommendation, in order of value:** arrow/Enter/Escape in the shared menu (one place now);
  a "Move to..." entry in the "..." menu; a glyph per check severity; then a Font Size pass with
  the responsive-panel checklist.

### P8. Silent failures and resets (Signs and feedback, Error recovery)
- A change that throws is rolled back and only logged (`State.lua:226`): the author sees nothing
  happen.
- Switching "This is" resets the undo history without saying so (`MainPanel.lua:1153`).
- Block delete has no visible "Deleted X" with an undo button; undo works, but only if the
  author knows to look.
- **Recommendation:** a short notice in the existing notice bar for each ("That change couldn't
  be made", "Undo history starts here", "Deleted Deal damage. Undo"), reusing `NOTICE_SECONDS`.

### P9. "Saved" means different things by opener (Signs and feedback)
Since 2026-12-03, Save uploads at once from the hero sheet, but the compendium, class editor and
monster bands still upload only when the window closes. The mark says "Saved" in every case.
- **Recommendation:** give those openers a `saved` handler (the hero sheet's pattern) so "Saved"
  is always true, rather than changing the word.

### P10. Chrome density (Minimum workload, Clarity)
One window carries: window title, "Ability Editor" subtitle, Simple/Advanced toggle, Undo, Redo,
save mark, Save, Delete, window buttons, a section tab strip, then each section's own header with
a step count, and a fold caret. The tab strip and the headers say the same thing twice.
- **Recommendation:** drop the section tab strip (the page scrolls and the headers fold), or keep
  it only when the page is taller than the window.

### Smaller findings
- Shelf hint "click it to add it at the end of the first list it fits" is engine wording; prefer
  "click it to add it to the steps".
- Non-fitting shelf rows only fade; the code comment promises a dashed outline (`Shelf.lua:96`).
- Test picker: "The target's [Level] is at least []" shows empty brackets; it opens on
  "Combine tests", a power-user feature, before the common tests.
- Formula wording in author-facing help: "a plain name (Winded, Size) is that target's,
  Caster.Might is yours", "Subject is the creature that set it off", "Triggerer is you"
  (`MCDMAbilityBlocks.lua:252`, `MCDMTriggerBlocks.lua:1148`). Say it in roles: "the target",
  "you", "the creature that set it off".
- Amount menu examples show raw formulas ("1 + (1 when Level >= 5 else 0)"); show the result in
  words ("1, then 2 from 5th level") as the row label already does.
- The event menu has no description line for events whose words are close ("are attacked" /
  "are targeted by a strike"); a one-line description would separate them.

## 5. Suggested order

| Now (small, high value) | Next | Later |
|---|---|---|
| P1 developer text behind the developer setting | P5 one affordance style | P4 convert trigger kinds (step 9) |
| P2 blank-ability defaults and the red "Not Automated" | P6 neutral section rows | P7 Font Size and narrow-window pass |
| P8 notices for silent failures | P7 keyboard in menus, "Move to..." | P10 drop or gate the tab strip |
| P3 one name per concept (copy pass, ledger) | P9 `saved` for the other openers | |

## 6. Evidence

Screenshots: `hodent-review/blank-ability.png` (new ability, defaults and checks),
`hodent-review/melee-strike.png` (starter, tiers, chips, gold rows),
`hodent-review/test-picker.png` (pill buttons, formula help),
`hodent-review/trigger-event-menu.png` (grouped event menu).

Code anchors: keyboard `MainPanel.lua:1041-1053`, `:766-801`; insertion cursor
`BlockPanel.lua:315-373`, `Shelf.lua:277, 338-345`; flash `BlockPanel.lua:412-419`; undo limit
`BlockEditor.lua:162`; failed change rollback `State.lua:226`; kind switch reset
`MainPanel.lua:1153-1200`; conflicts `MainPanel.lua:601-619, 1126-1137`; fixed widths
`Styles.lua:61-62`, `MainPanel.lua:290`; scaled units `Styles.lua:36-52`; check dot
`SidePanel.lua:271`, `Styles.lua:1308-1317`; category glyphs `Block.lua:1048-1070`.

## 7. Owner's decisions (2026-12-04)

| Finding | Decision | Why |
|---|---|---|
| P1 developer text | **Done 2026-12-05** (before the PR): "Saving would change this ability/trigger: report it as a Block Editor bug." shows only with the developer setting (Block Editor, in development) on; the Advanced-block check reads "N steps can only be changed in the Advanced editor."; the Simple tab's hover is "Edit this ability as blocks." The "Not connected yet." hovers are left: they are only on the demo record and the developer window. | Owner: lock it behind a setting, then PR. |
| P2 defaults | **Rejected** | Defaults are starting points the author changes; not a real problem. |
| P3 one name per concept | **Decided 2026-12-04:** "block" everywhere (counts, add rows, menus; "Who its steps affect" becomes "Who it affects"); "requirement" for every yes/no check ("+ requirement", "Search requirements", "Combine requirements"), since "test" and "condition" are Draw Steel terms; the ability's "Can only be used when" section becomes "Only usable if"; add rows use the short form ("+ add block", "+ add result", "+ add requirement", "+ add roll change"). | Consistency |
| P4 convert trigger kinds | **Later**: a planned future step (step 9) | |
| P5 one look for editable things | **Done**: two looks only. Values on the page are underlined words (keywords included: "Melee, Strike, Weapon", a click opens "Remove Melee", replacing the hover-only x). Choices in popups are menu rows (the test and amount pickers' pill buttons became menu rows with the example as a grey second line; their group titles match menu headings). The dashed "+ add step" rows stay: adding a step is a different action. | Form follows function; the remove menu also serves P7 (no hover-only control) |
| P6 gold everywhere | **Do: slate `#3b4757`** for the base-detail rows (chosen over charcoal and deep teal, mocked up live) | The old gold was nearly the resource blocks' colour; slate reads as settings and lets step colours stand out |
| P7 accessibility | **Done 2026-12-04:** Up/Down/Enter in every editor menu and picker (`_menuKeys`, which watches the keys since the engine has no arrow-key events; Enter picks the first match while searching); "Move to ..." in a block's menu for every other list it fits (no drag needed); a tick / warning sign / cross icon per check severity, not colour alone; in rail mode the floating ability window zooms with Font Size as rail document windows do (`PanelDocument.WindowUIScale`), sized in zoomed units, and is never narrower than its three columns need. **Dock mode (rail off), 2026-12-05:** text alone grows there, so the shelf, side column, shelf search and side card tooltips now widen by the Font Size percentage (`BEStyles.ColumnWidth`), never below their rail-mode size; the middle column and the window's minimum width follow. Rail mode checked unchanged (330 / 420); the owner checked dock mode, 2026-12-05. | |
| P8 silent failures | **Done** (committed in 0bea05af, checked live on copies 2026-12-05): a change that fails shows "That change couldn't be made, so nothing was changed."; switching "This is" after an edit shows "Undo starts again from here. To go back, switch it back." (only when there was undo history); deleting a block shows "Deleted {name}." with an Undo button that restores it. All three use the notice bar and `NOTICE_SECONDS`. | |
| P9 "Saved" across openers | **Not applicable yet**: the compendium and class editors are not worked on yet | |
| P8 detail | Notices for a failed change, the undo reset after "This is", and a deleted step (with Undo) | Owner, 2026-12-04 |
| P10 chrome density | **Do: remove the section tab strip** | It only jumps to sections, which scrolling does as well |
| P5 revisited (2026-12-04) | **Values keep the underlined-word look (A).** Inset sockets (C) and bordered slots (B) were mocked up on the same ability; C was nearly indistinguishable from A, B too busy. **Menu entries that add or build a piece may look like blocks** (the "+ add step" menu, test picker, amount picker: coloured rows with the block's glyph, as on the shelf); menus that only pick a value stay plain rows. | Owner: "It's okay if those have a more block and color appearance." |
| Menus (2026-12-04) | **Value-only menus stay plain rows** (word choices, events, who, the block's "..." actions). Only menus that add or build a piece show block colours (built: test picker, amount picker, "+ add step"). | Colour there would carry no meaning and blur "adds a block" with "sets a word". |
