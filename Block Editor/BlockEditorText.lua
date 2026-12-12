local mod = dmhub.GetModLoading()

--The words of the Block Editor (the "Simple" editors).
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

--The window's heading when the kind of record has no title of its own.
text("blockeditor.title_default", [[Edit]])
--The two editor tabs. "Advanced editor" is the name of today's form editor
--everywhere; do not reword it in one place only.
text("blockeditor.tab.simple", [[Simple]])
text("blockeditor.tab.simple_tooltip", [[Edit this ability as blocks.]])
--The Simple tab's name while it has changes not yet saved.
text("blockeditor.tab.simple_unsaved", [[Simple (unsaved)]])
--The Save button, and the mark beside it.
text("blockeditor.save", [[Save]])
text("blockeditor.save.unsaved", [[Unsaved changes]])
text("blockeditor.save.saved", [[Saved]])
text("blockeditor.save.tooltip", [[Save your changes (Ctrl+S).]])
--A minimized window's title while it has unsaved changes.
text("blockeditor.title_unsaved", [[{name} (unsaved)]])
--Asked when closing, or switching to the Advanced editor, with unsaved changes.
text("blockeditor.ask.title", [[Save your changes?]])
text("blockeditor.ask.body", [[You have changes you haven't saved.]])
text("blockeditor.ask.save", [[Save]])
text("blockeditor.ask.discard", [[Discard Simple editor changes]])
text("blockeditor.ask.keep", [[Keep editing]])
--The Block Editor's setting (Settings > General, shown in developer mode).
text("blockeditor.setting.dev", [[Block Editor (in development)]])
text("blockeditor.setting.dev_help", [[Adds a Simple tab to Edit Ability, where an ability is edited as blocks, makes the Edit Ability window movable, resizable and minimizable, and turns on /blockeditor and /blockroundtrip. Needs developer mode.]])
--The words joining the parts of a test ("this and that"). Short: they sit between the parts.
text("blockeditor.join.and", [[and]])
text("blockeditor.join.or", [[or]])
text("blockeditor.join.not", [[not]])
--The Undo button. Short: a button.
text("blockeditor.undo", [[Undo]])
text("blockeditor.minimize", [[Minimize]])
text("blockeditor.search.placeholder", [[Search...]])
text("blockeditor.shelf.common", [[Common]])
text("blockeditor.paste.pill", [[Paste ability text...]])
text("blockeditor.card.edit", [[Click to change the {what}.]])
--the box for a card heading of the author's own, after "Other..." on the heading menu.
text("blockeditor.card.heading_placeholder", [[Your own heading, e.g. Malice]])
text("blockeditor.card.hint_edit", [[Click any text to override it]])
text("blockeditor.paste.title", [[Paste ability text]])
--The paste box's help line and the faint example in it, used only when the game
--system gives none of its own (its own words name its rules).
text("blockeditor.paste.help", [[Copy an ability's text from a book or PDF. The parts the editor can read become blocks.]])
text("blockeditor.paste.placeholder", [[Paste the text here...]])
text("blockeditor.paste.build", [[Build blocks]])
text("blockeditor.paste.close", [[Close]])
text("blockeditor.paste.failed", [[Could not read the text: {reason}]])
text("blockeditor.change.paste", [[Paste ability text]])
text("blockeditor.change.start", [[Quick start: {name}]])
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
--The editor's menus, when a search finds nothing.
text("blockeditor.menu.no_matches", [[No matches.]])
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

text("blockeditor.notice.updated", [[Someone else changed {name}; this is their version now.]])
text("blockeditor.notice.conflict", [[Someone else changed {name} while you were editing it. Your changes are not saved yet.]])
text("blockeditor.notice.close_conflict", [[Before closing, choose whose version of {name} to keep: someone else changed it while you were editing it.]])
text("blockeditor.notice.reload_theirs", [[Use theirs]])
text("blockeditor.notice.keep_mine", [[Keep mine]])
--Short notices for what would otherwise happen without a sign (each goes by itself).
text("blockeditor.notice.failed", [[That change couldn't be made, so nothing was changed.]])
text("blockeditor.notice.undo_reset", [[Undo starts again from here. To go back, switch it back.]])
text("blockeditor.notice.deleted", [[Deleted {name}.]])
text("blockeditor.notice.undo", [[Undo]])
--The title bar's dropdown (a host's toolbar) before the record has a value for it.
text("blockeditor.toolbar.unset", [[Not set]])
--How many steps a section holds, beside its name. {count} is a number.
text("blockeditor.count.steps.one", [[{count} block]])
text("blockeditor.count.steps.other", [[{count} blocks]])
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
--"Move to" a list elsewhere on the page, without dragging: a section, one part
--of a block ("{block}: {part}"), or the inside of a block ("inside Only if").
text("blockeditor.menu.move_to", [[Move to {list}]])
text("blockeditor.menu.move_inside", [[inside {block}]])
text("blockeditor.menu.move_part", [[{block}: {part}]])
text("blockeditor.menu.duplicate", [[Duplicate]])
--A copy at the end of another list, leaving the block where it is (the same places as "Move to").
text("blockeditor.menu.duplicate_to", [[Duplicate to {list}]])
--typed tier words the reader understands become real blocks; words it can't read stay as text.
text("blockeditor.menu.convert", [[Turn into blocks]])
--a block with its author's name, so two of a kind read apart: Option "Fire".
text("blockeditor.menu.named_block", [[{block} "{name}"]])
--two places that read the same, numbered in page order: Option (2).
text("blockeditor.menu.numbered", [[{label} ({number})]])
text("blockeditor.advanced_button", [[Edit in the Advanced editor]])
text("blockeditor.menu.wrap", [[Wrap in {block}]])
text("blockeditor.menu.unwrap", [[Unwrap (keep the blocks inside)]])
text("blockeditor.change.duplicate", [[Duplicate {block}]])
text("blockeditor.change.convert", [[Turn {block} into blocks]])
text("blockeditor.change.wrap", [[Wrap in {block}]])
text("blockeditor.change.unwrap", [[Unwrap {block}]])
--Menu entries on a word that opens a box to type in.
text("blockeditor.menu.edit_text", [[Edit the text...]])
text("blockeditor.menu.formula", [[Formula...]])
--An option that shows as nothing on the block (a condition with no duration).
text("blockeditor.menu.none", [[none]])
text("blockeditor.menu.build_test", [[Build a requirement...]])
--The word after a list of keyword chips, which adds one.
text("blockeditor.add_keyword", [[+ keyword]])
text("blockeditor.add_here", [[add]])
--What undo steps are called. {block} is a block's name; {what} is the changed
--word's new value.
text("blockeditor.change.set", [[Change to {what}]])
text("blockeditor.change.delete", [[Delete {block}]])
text("blockeditor.change.move", [[Move {block}]])
text("blockeditor.change.remove_chip", [[Remove {what}]])
--{what} names a free-text field typed into ("automation notes").
text("blockeditor.change.edit", [[Edit {what}]])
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
--The test picker's search box, when the game system gives no examples of its own.
text("blockeditor.test.search", [[Search requirements...]])
text("blockeditor.test.combine", [[Combine requirements]])
text("blockeditor.test.all", [[All of these are true (and)]])
text("blockeditor.test.any", [[Any of these is true (or)]])
text("blockeditor.test.not", [[Not: the opposite of this requirement]])
text("blockeditor.test.switch_and", [[Change to "and": all must be true]])
text("blockeditor.test.switch_or", [[Change to "or": any can be true]])
text("blockeditor.test.drop_second", [[Take out the part after]])
text("blockeditor.test.drop_first", [[Take out the part before]])
text("blockeditor.test.drop_not", [[Take away "not"]])
text("blockeditor.test.change", [[Change requirement...]])
text("blockeditor.test.remove", [[Remove this requirement]])
--after an "all of" / "any of" list of requirements: adds one more.
text("blockeditor.test.add", [[+ add]])
text("blockeditor.test.bad_formula", [[Block Editor: "{text}" is not a formula the game can read; the requirement was not changed.]])
text("blockeditor.amount.fx_tooltip", [[Change what this amount is based on: a stat, more as you level, a requirement, a dice roll...]])
text("blockeditor.choice.fx_tooltip", [[Pick one of the listed choices instead of a number.]])
text("blockeditor.amount.now", [[<b>Now:</b> {value}]])
--The amount picker's search box, when the game system gives no examples of its own.
text("blockeditor.amount.search", [[What should it be based on? e.g. level]])
text("blockeditor.amount.number", [[A number]])
text("blockeditor.amount.number_example", [[3]])
text("blockeditor.amount.stat", [[A stat]])
--{stat} is the game's first stat (Level when it has none).
text("blockeditor.amount.stat_example", [[your {stat} (or any other stat)]])
text("blockeditor.amount.stat_found", [[your {stat}]])
text("blockeditor.amount.math", [[A stat with math]])
text("blockeditor.amount.math_example", [[your Level + 4, your {stat} * 2]])
text("blockeditor.amount.math_found", [[your {stat} + 4, your {stat} * 2]])
text("blockeditor.amount.level", [[More as you level]])
text("blockeditor.amount.level_example", [[1, then 2 from 5th level]])
text("blockeditor.amount.test", [[Depends on a requirement]])
--Used when the game system gives no example of its own.
text("blockeditor.amount.test_example", [[2 if a requirement is true, otherwise 1]])
text("blockeditor.amount.dice", [[A dice roll]])
text("blockeditor.amount.dice_example", [[1d6]])
--Words between the parts of "2 if <requirement> otherwise 1" on a block.
text("blockeditor.amount.if", [[if]])
text("blockeditor.amount.otherwise", [[otherwise]])
--The sign menu on a block's amount, and the way back to the kinds.
text("blockeditor.amount.sign_plus", [[+ plus]])
text("blockeditor.amount.sign_minus", [[- minus]])
text("blockeditor.amount.sign_times", [[* times]])
text("blockeditor.amount.sign_divide", [[/ divided by]])
text("blockeditor.amount.change", [[Change what it is based on...]])
text("blockeditor.check.ready", [[Ready to save]])
--Why Save failed for a kind of record the floating window has no way to upload.
text("blockeditor.save.not_supported", [[records of this kind cannot be saved from the Block Editor yet]])
--More reasons Save refuses, so no change is lost. {block} is a block's name.
text("blockeditor.save.block_failed", [[the block '{block}' could not be written; fix it or undo the change]])
text("blockeditor.save.option_failed", [[the steps in an option of '{block}' could not be written]])
text("blockeditor.save.options_failed", [[the options of '{block}' could not be written]])
text("blockeditor.save.no_steps_place", [[this record has no place to keep its blocks yet]])
--Shown in place of a saved block this editor has no block for; it is saved back untouched.
text("blockeditor.block.unknown", [[Unknown block (kept as saved)]])
--Logged when the editor is asked to open a record no game system describes.
text("blockeditor.no_host", [[The Block Editor has no host for this record yet.]])
--The /blockeditor command's replies. {name} is what was typed after it.
text("blockeditor.command.disabled", [[The Block Editor is in development: turn on developer mode and the Block Editor setting (Settings > General) to open it.]])
text("blockeditor.command.usage", [[Usage: /blockeditor followed by the name of an ability.]])
text("blockeditor.command.not_found", [[Nothing the Block Editor opens is called '{name}'.]])
--The /blockeditor command's entry in the command list: a one-line summary, then its help.
text("blockeditor.command.summary", [[open a record in the Block Editor (developers)]])
text("blockeditor.command.doc", [[Usage: /blockeditor [name]
With a name, opens the record of that name as blocks; blocks the Simple editor cannot read yet open as Advanced blocks. Nothing is written until you press Save. Developer mode only.]])
text("blockeditor.check.to_fix.one", [[{count} thing to fix before saving.]])
text("blockeditor.check.to_fix.other", [[{count} things to fix before saving.]])
text("blockeditor.check.cannot_save", [[Changes here cannot be saved: {reason}]])
text("blockeditor.check.unsaveable.one", [[{count} added block cannot be saved yet and will be left out: remove it, or use the Advanced editor.]])
text("blockeditor.check.unsaveable.other", [[{count} added blocks cannot be saved yet and will be left out: remove them, or use the Advanced editor.]])
--Under the card in the side column.
text("blockeditor.card_hint", [[How the ability reads in the book. Change it with the blocks on the left.]])
--The shelf's one section when a host names none.
text("blockeditor.shelf.blocks", [[Blocks]])
text("blockeditor.shelf.hint_after", [[Click a block to add it after {block}. Click {block} again to stop.]])
text("blockeditor.shelf.hint_end", [[Click a block to add it at the end of {list}. Click the label again to stop.]])
text("blockeditor.shelf.hint", [[Drag a block onto the page, or click it to add it at the end of the first list it fits.]])
