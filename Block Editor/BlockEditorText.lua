local mod = dmhub.GetModLoading()

--The words of the Block Editor (the "Simple" editors) and its developer proofs.
--
--HOW TO EDIT THIS FILE (for writers)
--
--  Each entry is:   text("an.id", [[the words]])
--
--  * Change only the words between [[ and ]]. Never change the id in quotes:
--    it is how the editor finds the words.
--  * {name} is filled in by the editor (a record's name, a number, ...). Keep
--    every one, spelled exactly as it is; you may move it in the sentence.
--  * <b>...</b> and <i>...</i> are formatting. Keep them, in pairs.
--  * Use plain keyboard characters only: straight quotes ' and ", three dots
--    ..., a hyphen or a colon for a dash. Curly quotes, em dashes and other
--    special characters break the file.
--  * Lines starting with -- are notes for you; the editor ignores them.
--
--The words ON the blocks (a block's name, its sentence, its hover text) are
--not here: they are declared with each block, beside the game rules.
--
--Code: UIText (DMHub Utils/UIText.lua). Checked by tests/uitext_check.lua.

local text = UIText.Define("BlockEditorText")

----------------------------------------------------------------------------
-- THE EDITOR WINDOW: the title bar
-- (Block Editor/MainPanel.lua)
----------------------------------------------------------------------------

--The window's heading. {name} is the record being edited.
text("blockeditor.title", [[Edit {name}]])
--The two editor tabs. "Advanced editor" is the name of today's form editor
--everywhere; do not reword it in one place only.
text("blockeditor.tab.simple", [[Simple]])
text("blockeditor.tab.simple_tooltip", [[Edit this ability as blocks (in development).]])
--The Simple tab's name while it has changes not yet saved.
text("blockeditor.tab.simple_unsaved", [[Simple (unsaved)]])
--The Save button, and the mark beside it. "Applied" is used where Save writes into
--the record and the editor around it uploads (inside the Edit Ability dialog).
text("blockeditor.save", [[Save]])
text("blockeditor.save.unsaved", [[Unsaved changes]])
text("blockeditor.save.saved", [[Saved]])
text("blockeditor.save.applied", [[Applied]])
text("blockeditor.save.tooltip", [[Save your changes (Ctrl+S).]])
text("blockeditor.save.tooltip_applied", [[Apply your changes to this ability (Ctrl+S). The editor around this one saves it.]])
--A minimized window's title while it has unsaved changes.
text("blockeditor.title_unsaved", [[{name} (unsaved)]])
--Asked when closing, or switching to the Advanced editor, with unsaved changes.
text("blockeditor.ask.title", [[Save your changes?]])
text("blockeditor.ask.body", [[You have changes you haven't saved.]])
text("blockeditor.ask.save", [[Save]])
text("blockeditor.ask.discard", [[Discard Simple editor changes]])
text("blockeditor.ask.keep", [[Keep editing]])
text("blockeditor.tab.advanced", [[Advanced editor]])
--Its tooltip while the tab is not connected yet.
text("blockeditor.tab.advanced_tooltip", [[Opens today's editor on the same record. Not connected yet.]])
--The two settings: the developer one (Settings > Developer) and the player one (Settings > General).
text("blockeditor.setting.dev", [[Block Editor (in development)]])
text("blockeditor.setting.dev_help", [[Turns on the Block Editor's developer commands: /blockeditor, /blockroundtrip and /blockproofs. Needs developer mode.]])
text("blockeditor.setting.simple", [[Simple ability editor (preview)]])
text("blockeditor.setting.simple_help", [[Adds a Simple tab to Edit Ability, where an ability is edited as blocks, and makes the Edit Ability window movable, resizable and minimizable.]])
--The words joining the parts of a test ("prone and winded"). Short: they sit between the parts.
text("blockeditor.join.and", [[and]])
text("blockeditor.join.or", [[or]])
text("blockeditor.join.not", [[not]])
--The button in a power roll trigger's form that opens it in the Simple editor.
text("blockeditor.edit_as_blocks", [[Edit as blocks]])
--Its tooltip.
text("blockeditor.edit_as_blocks_tooltip", [[Opens this trigger in the Simple editor. Save there writes your changes into this form, which saves them as usual.]])
--The Undo button. Short: a button.
text("blockeditor.undo", [[Undo]])
text("blockeditor.minimize", [[Minimize]])
text("blockeditor.search.placeholder", [[Search...]])
text("blockeditor.shelf.common", [[Common]])
text("blockeditor.paste.pill", [[Paste ability text...]])
text("blockeditor.card.edit", [[Click to change the {what}.]])
text("blockeditor.card.hint_edit", [[Click any text on the card to change it.]])
text("blockeditor.start.hint", [[A quick way to begin: fill in a common shape, or build the ability from its text.]])
text("blockeditor.paste.title", [[Paste ability text]])
text("blockeditor.paste.help", [[Copy an ability from a book, PDF or statblock. Its name, cost, keywords, distance, target and power roll become blocks; its effect text goes on the card.]])
text("blockeditor.paste.placeholder", [[Raise Hell 5 Insight
You rush through your enemies, leaving a blazing trail behind.
Magic, Melee, Weapon Main action
Self Self
Effect: ...]])
text("blockeditor.paste.build", [[Build blocks]])
text("blockeditor.paste.tooltip", [[Build this ability from its text, copied from a book, PDF or statblock. It replaces the ability's header and steps (Undo takes it back).]])
text("blockeditor.paste.close", [[Close]])
text("blockeditor.paste.failed", [[Could not read the text: {reason}]])
text("blockeditor.change.paste", [[Paste ability text]])
text("blockeditor.change.start", [[Start from {name}]])
text("blockeditor.shelf.adding", [[Adding to {list}]])
text("blockeditor.shelf.categories", [[All blocks by category]])
text("blockeditor.shelf.elsewhere", [[+ Only inside other lists ({count})]])
text("blockeditor.shelf.elsewhere_open", [[- Only inside other lists ({count})]])
text("blockeditor.shelf.only_in", [[+ Only inside {list} ({count})]])
text("blockeditor.shelf.only_in_open", [[- Only inside {list} ({count})]])
text("blockeditor.shelf.results", [[Results]])
text("blockeditor.shelf.no_results", [[No block matches]])
text("blockeditor.shelf.other", [[Other]])
text("blockeditor.search.more", [[{count} more: type to narrow the list]])
text("blockeditor.restore", [[Restore]])
--Its tooltips. {change} is what the step did, e.g. "Add Deal damage".
text("blockeditor.undo_tooltip", [[Undo: {change}]])
text("blockeditor.undo_nothing", [[Nothing to undo.]])
text("blockeditor.redo", [[Redo]])
text("blockeditor.redo_tooltip", [[Redo: {change}]])
text("blockeditor.redo_nothing", [[Nothing to redo.]])

--What an undo step is called when a block is added. {block} is the block's name.
text("blockeditor.change.add", [[Add {block}]])

----------------------------------------------------------------------------
-- THE EDITOR WINDOW: the page, blocks, shelf and side column
-- (Page.lua, BlockPanel.lua, Slots.lua, Stack.lua, Shelf.lua, SidePanel.lua)
----------------------------------------------------------------------------

--The title bar's button that builds blocks from pasted ability text, and its
--tooltip while it is not connected yet.
text("blockeditor.paste", [[Paste text]])
text("blockeditor.not_yet", [[Not connected yet.]])
text("blockeditor.notice.updated", [[Someone else changed {name}; this is their version now.]])
text("blockeditor.notice.conflict", [[Someone else changed {name} while you were editing it. Your changes are not saved yet.]])
text("blockeditor.notice.close_conflict", [[Before closing, choose whose version of {name} to keep: someone else changed it while you were editing it.]])
text("blockeditor.notice.reload_theirs", [[Use theirs]])
text("blockeditor.notice.keep_mine", [[Keep mine]])
--How many steps a section holds, beside its name. {count} is a number.
text("blockeditor.count.steps", [[{count} steps]])
text("blockeditor.count.one_step", [[1 step]])
--Beside a section the author may leave empty.
text("blockeditor.optional", [[optional]])
--The shelf's search box.
text("blockeditor.search", [[Search blocks]])
--A drop slot that opens under the pointer while a block is dragged.
text("blockeditor.drop_here", [[Drop here]])
--The menu on a block's "..." button.
text("blockeditor.menu.delete", [[Delete]])
text("blockeditor.menu.move_up", [[Move up]])
text("blockeditor.menu.move_down", [[Move down]])
text("blockeditor.menu.duplicate", [[Duplicate]])
text("blockeditor.advanced_button", [[Edit in the Advanced editor]])
text("blockeditor.menu.wrap", [[Wrap in {block}]])
text("blockeditor.menu.unwrap", [[Unwrap (keep the steps inside)]])
text("blockeditor.change.duplicate", [[Duplicate {block}]])
text("blockeditor.change.wrap", [[Wrap in {block}]])
text("blockeditor.change.unwrap", [[Unwrap {block}]])
--Menu entries on a word that opens a box to type in.
text("blockeditor.menu.edit_text", [[Edit the text...]])
text("blockeditor.menu.formula", [[Formula...]])
text("blockeditor.menu.build_test", [[Build a test...]])
--The word after a list of keyword chips, which adds one.
text("blockeditor.add_keyword", [[+ keyword]])
text("blockeditor.add_here", [[add]])
--What undo steps are called. {block} is a block's name; {what} is the changed
--word's new value.
text("blockeditor.change.set", [[Change to {what}]])
text("blockeditor.change.delete", [[Delete {block}]])
text("blockeditor.change.move", [[Move {block}]])
text("blockeditor.change.remove_chip", [[Remove {what}]])
--The heading over the checks in the side column.
text("blockeditor.side.checks", [[Checks]])

--The amount picker: one row per kind of amount, each with an example. {stat}
--is the stat the author searched for ("Agility").
text("blockeditor.amount.title", [[Amount]])
text("blockeditor.amount.badge", [[number]])
text("blockeditor.amount.badge_dice", [[number or dice]])
text("blockeditor.amount.note", [[You change the stat, sign and numbers on the block after picking.]])
text("blockeditor.amount.nothing", [[Nothing matches. You can type a formula below.]])
text("blockeditor.formula.instead", [[Type a formula instead]])
text("blockeditor.formula.use", [[Use this formula]])
text("blockeditor.formula.ok", [[Understood.]])
text("blockeditor.formula.bad", [[This doesn't read as a formula yet.]])
text("blockeditor.test.badge", [[true / false]])
text("blockeditor.picker.who", [[<b>Who:</b> {who}]])
text("blockeditor.test.combine_help", [[Need several things at once, or any one of them.]])
text("blockeditor.test.title", [[Only if...]])
text("blockeditor.test.search", [[Search tests (prone, enemy, level...)]])
text("blockeditor.test.combine", [[Combine tests]])
text("blockeditor.test.all", [[All of these are true (and)]])
text("blockeditor.test.any", [[Any of these is true (or)]])
text("blockeditor.test.not", [[Not: the opposite of this test]])
text("blockeditor.test.switch_and", [[Change to "and": all must be true]])
text("blockeditor.test.switch_or", [[Change to "or": any can be true]])
text("blockeditor.test.drop_second", [[Take out the part after]])
text("blockeditor.test.drop_first", [[Take out the part before]])
text("blockeditor.test.drop_not", [[Take away "not"]])
text("blockeditor.test.bad_formula", [[Block Editor: "{text}" is not a formula the game can read; the test was not changed.]])
text("blockeditor.amount.fx_tooltip", [[Change what this amount is based on: a stat, more as you level, a test, a dice roll...]])
text("blockeditor.amount.now", [[<b>Now:</b> {value}]])
text("blockeditor.amount.search", [[What should it be based on? e.g. level, might]])
text("blockeditor.amount.number", [[A number]])
text("blockeditor.amount.number_example", [[3]])
text("blockeditor.amount.stat", [[A stat]])
text("blockeditor.amount.stat_example", [[your Might (any characteristic, Level...)]])
text("blockeditor.amount.stat_found", [[your {stat}]])
text("blockeditor.amount.math", [[A stat with math]])
text("blockeditor.amount.math_example", [[your Level + 4, your Might * 2]])
text("blockeditor.amount.math_found", [[your {stat} + 4, your {stat} * 2]])
text("blockeditor.amount.level", [[More as you level]])
text("blockeditor.amount.level_example", [[1, then 2 from 5th level]])
text("blockeditor.amount.test", [[Depends on a test]])
text("blockeditor.amount.test_example", [[2 if the target is winded, otherwise 1]])
text("blockeditor.amount.dice", [[A dice roll]])
text("blockeditor.amount.dice_example", [[1d6]])
--Words between the parts of "2 if Target.Winded otherwise 1" on a block.
text("blockeditor.amount.if", [[if]])
text("blockeditor.amount.otherwise", [[otherwise]])
--The sign menu on a block's amount, and the way back to the kinds.
text("blockeditor.amount.sign_plus", [[+ plus]])
text("blockeditor.amount.sign_minus", [[- minus]])
text("blockeditor.amount.sign_times", [[* times]])
text("blockeditor.amount.sign_divide", [[/ divided by]])
text("blockeditor.amount.change", [[Change what it is based on...]])
text("blockeditor.check.ready", [[Ready to save. The Advanced editor can open it too.]])
text("blockeditor.check.to_fix_one", [[1 thing to fix before saving.]])
text("blockeditor.check.to_fix", [[{count} things to fix before saving.]])
text("blockeditor.check.cannot_save", [[Changes here cannot be saved: {reason}]])
text("blockeditor.check.unsaveable", [[{count} added blocks cannot be saved yet and will be left out: remove them, or use the Advanced editor.]])
--Under the card in the side column.
text("blockeditor.card_hint", [[How the ability reads in the book. Change it with the blocks on the left.]])
--The shelf's one section when a host names none.
text("blockeditor.shelf.blocks", [[Blocks]])
text("blockeditor.shelf.hint_after", [[Click a block to add it after {block}. Click {block} again to stop.]])
text("blockeditor.shelf.hint_end", [[Click a block to add it at the end of {list}. Click the label again to stop.]])
text("blockeditor.shelf.hint", [[Drag a block onto the page, or click it to add it at the end of the first list it fits.]])

--The developer window's sample record and its sections.

----------------------------------------------------------------------------
-- THE PROOFS: a developer-only window (Block Editor/Proofs.lua)
-- Each "check" says what the developer should look for.
----------------------------------------------------------------------------

text("blockeditor.proofs.title", [[Block Editor proofs]])
text("blockeditor.proofs.tab.drag", [[1. Drag]])
text("blockeditor.proofs.tab.sentence", [[2. Sentence]])
text("blockeditor.proofs.tab.blocks", [[3. Blocks]])
text("blockeditor.proofs.tab.card", [[4. Card]])
text("blockeditor.proofs.tab.count", [[5. Count]])
text("blockeditor.proofs.yes", [[yes]])
text("blockeditor.proofs.no", [[no]])

--1. Drag
text("blockeditor.proofs.drag.check", [[Check: drag a block from the shelf. A small copy should follow the pointer at once. Every gap in the stack turns into a dashed slot, and the one the block would land in opens to "Drop here" without flickering as you move. Hold the pointer near the stack's top or bottom edge: it should scroll. Let go to insert the block; let go outside the stack and nothing changes.]])
text("blockeditor.proofs.drag.stack", [[Stack]])
text("blockeditor.proofs.drag.shelf", [[Shelf]])
text("blockeditor.proofs.drag.drop_here", [[Drop here]])
--The readout under the stack. {count} is how many blocks the stack holds.
text("blockeditor.proofs.drag.status_idle", [[{count} blocks. Drag one from the shelf.]])
--{slot} is the slot's number (0 is above the first block), {engine} is yes or
--no, {y} is the pointer's height in the stack.
text("blockeditor.proofs.drag.status", [[Slot: {slot}   Pointer: {y}   The engine sees the stack under the copy: {engine}]])

--2. Sentence
text("blockeditor.proofs.sentence.check", [[Check: this is one label. Each underlined word should light up under the pointer without the text moving, and a click on it should open a menu at the pointer; picking an entry changes the word. Try every text size and width: words should wrap cleanly and stay clickable on every line.]])
--{percent} is the text size, 80 to 140.
text("blockeditor.proofs.sentence.size", [[Text size: {percent}%]])
--A button. {width} is a width in pixels, or 100%.
text("blockeditor.proofs.sentence.width", [[Width {width}]])
--The one menu entry of a word that is typed, not picked.
text("blockeditor.proofs.sentence.no_choices", [[(typed in a small box here)]])

--3. Blocks
text("blockeditor.proofs.blocks.check", [[Check: one block per colour group, each with white text and its glyph. Hover should brighten a block and a click should ring it (click again to clear). Pick each colour scheme: the window changes and the blocks must not. The schemes here change your own setting; it is put back when this window closes.]])
--A button: shows the outline of a block that cannot go in the chosen list.
text("blockeditor.proofs.blocks.no_fit", [[Show "does not fit here"]])

--4. Card
text("blockeditor.proofs.card.check", [[Check: the card should look like the printed book on any colour scheme: cream paper, black ink, the Book font, a tier mark in front of each of the three results, and the characteristic as a shaded chip.]])
--The sample ability on the card (the Fury's, from the rules).
text("blockeditor.proofs.card.name", [[Out of the Way! (3 Ferocity)]])
text("blockeditor.proofs.card.flavor", [[Your enemies will clear your path, whether they want to or not.]])
text("blockeditor.proofs.card.keywords", [[Melee, Strike, Weapon]])
text("blockeditor.proofs.card.action", [[Main action]])
text("blockeditor.proofs.card.distance", [[Melee 1]])
text("blockeditor.proofs.card.target", [[One creature]])
text("blockeditor.proofs.card.roll", [[Power Roll + Might:]])
--The letter in the characteristic chip.
text("blockeditor.proofs.card.chip", [[M]])
--The three results. {chip} is the characteristic chip.
text("blockeditor.proofs.card.tier1", [[3 + {chip} damage; slide 2]])
text("blockeditor.proofs.card.tier2", [[5 + {chip} damage; slide 3]])
text("blockeditor.proofs.card.tier3", [[8 + {chip} damage; slide 5]])
text("blockeditor.proofs.card.effect", [[<b>Effect:</b> When you slide the target, you can move into any square they leave. If you take damage from an opportunity attack by moving this way, the target takes the same damage.]])

--5. Count
text("blockeditor.proofs.count.check", [[Check: build each size and scroll the list. Scrolling should stay smooth at 300 blocks, and the build time shows what opening a large record costs (it does not include the first layout).]])
--A button. {count} is how many blocks it builds.
text("blockeditor.proofs.count.build", [[Build {count} blocks]])
text("blockeditor.proofs.count.idle", [[Nothing built yet.]])
--{blocks} blocks were built from {panels} panels in {ms} milliseconds.
text("blockeditor.proofs.count.result", [[{blocks} blocks, {panels} panels, built in {ms} ms.]])
