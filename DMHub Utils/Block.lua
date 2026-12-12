local mod = dmhub.GetModLoading()

--[[
 Block: the data behind the block editors (the "Simple" editors for abilities,
 triggered abilities, classes, ...).

 This file holds registries only. It has no gui and loads before the game
 rules, so a rules file can declare a block beside the game type it describes:

     Block.RegisterGroup{ id = "harm", text = "Harm", color = "#a8343f", glyph = "sword" }
     Block.RegisterBlock{ id = "damage", family = "step", group = "harm", label = "Deal damage",
                          sentence = { "Deal ", { slot = "amount" }, " damage." },
                          slots = { amount = { kind = "number", default = 2 } } }

 The editor UI (the Block Editor mod) only reads these. Registering an id
 again replaces the entry, lists are built when asked for (so later mods are
 included), and a bad registration is logged and skipped, never thrown.
]]

--- One part of a block's sentence: plain text, a slot the author can change, or
--- text with a look: {text = "Then", bold = true}, {text = "Flavor:", style = "aside"}.
--- @alias BlockSentencePart string|{slot: string}|{text: string, bold?: boolean, style?: string}

--- A value in a block's sentence that the author can change.
--- @class BlockSlot
--- @field kind string which control edits it: "number", "choice", "stat", "test", "text", "formula", "many" (a list of chips), ...
--- @field default any the value a new block starts with; a list of option ids for "many"
--- @field options? {id: string, text: string, group?: integer|string, disabled?: string}[]|fun(value?: any, values?: table): {id: string, text: string, group?: integer|string, disabled?: string}[] the choices of a "choice" or "many" slot, or the suggestions of a "formula" (disabled: why a choice can't be picked now, shown faded under it); a function is asked each time with the slot's value and the row's other values, for lists read from data tables or choices that build on the value or depend on another slot. A change of group draws a line in the menu, or a heading in a searchable picker when the group is words
--- @field style? string how its word looks: "formula" draws it in the mono font
--- @field typed? {text: string, start: string, accept: fun(text: string): any} a "choice" slot that also takes a typed value: the menu entry's words ("Number..."), what the box starts with, and accept, which returns the value to keep or nil when the text is not one
--- @field search? boolean a "choice" slot with too many options for a menu: it opens a picker with a search box
--- @field long? boolean a "text" slot that holds sentences (card text): it is typed in a wide box that wraps, whatever its length
--- @field title? string what the amount picker calls this box ("Damage"); "Amount" when absent
--- @field help? string one line in the amount picker on what this box is for
--- @field who? string the picker's "Who:" line: whose numbers a plain name in this box reads ("your stats are yours")
--- @field empty? string shown faintly when the value reads as nothing (an optional part: "+ duration")
--- @field amount? boolean a "formula" slot that holds an amount: its picker lists the kinds of amount (a number, a stat, a stat with math, more as you level, depends on a test), and each number, stat and sign is changed on the block
--- @field dice? boolean an amount that may be a dice roll: the picker adds "A dice roll"
--- @field names? string[] extra names an amount can be based on, beside the stats and Level (a game system's own values)
--- @field scope? fun(values: table): BlockTestScope|nil a "testFormula" slot whose names read differently from an ability's (a trigger's condition, where a bare name is yours): given the row's values, the scope its test picker and words use
--- @field kinds? {name: string, example: string, value: string}[] the kinds a "formula" slot's picker lists when they are not the GoblinScript amounts (a tier's "3 + M"): one entry per kind, never one per value

--- A colour group: what kind of block this is. Colours are fixed (never theme tokens).
--- @class BlockGroup
--- @field id string
--- @field text string the group's name on the shelf
--- @field color string literal hex, at least 5:1 under white text
--- @field glyph? string a Phosphor icon name ("sword" draws phosphor/sword.png); none for header lines
--- @field order? number position on the shelf, low first
--- @field desc? string what the group is used for
--- @field stub? boolean

--- A block: one sentence with slots, shown on the shelf and in a stack.
--- @class BlockDecl
--- @field id string
--- @field family string what kind of thing it is ("step", "modifier", "choice", "gain", "logic", ...)
--- @field group string a BlockGroup id
--- @field label string its name on the shelf
--- @field desc? string hover text on the shelf
--- @field search? string other words a search finds it by ("stamina recover" for Heal)
--- @field sentence BlockSentencePart[]
--- @field slots? table<string, BlockSlot> by the slot ids the sentence names
--- @field fits? string[] the kinds of list it may go in ("step", "tier"); any list when absent
--- @field variantOf? string the block this is the same thing as, for other lists (a power roll tier's "Deal damage"): the shelf shows only that block, and adding it puts in whichever fits the list
--- @field order? number position within its group, low first
--- @field bodies? BlockBody[] lists of blocks it holds (a power roll's tiers, a wrapper's steps)
--- @field tag? string a small label drawn before the sentence ("Text" for card text the game does not apply)
--- @field italic? boolean draws the sentence in italics
--- @field capitalize? boolean capitalises the sentence's first letter (one that starts with a slot)
--- @field shelf? boolean false keeps it off the shelf (it only arrives by reading a record)
--- @field claims? string[] the behaviour typeNames this block may read (others are never offered to it)
--- @field read? fun(behavior: table, ctx: BlockContext): table|nil, table<string, BlockInstance[]>|nil the block's slot values for a saved behaviour, and the lists in its bodies; nil when it cannot show this one (it then opens as an Advanced block)
--- @field write? fun(values: table, saved: table|nil, ctx: BlockContext, bodies: table<string, BlockInstance[]>): table a behaviour for the values and bodies; saved is a copy of the behaviour it was read from (keep every field the block does not claim), nil for a new block
--- @field tier? table set on a block that shows one part of a text its game system saves whole (a power roll tier); the host reads and writes it, not the block. The game system that reads it defines its shape
--- @field stub? boolean a placeholder with no record reading or writing yet
--- @field unread? boolean holds saved words or data no block reads yet, kept as written (counted by /blockroundtrip as not read)
--- @field split? BlockSplit a block whose options hold steps and save as record fields
--- @field initial? fun(instance: BlockInstance) fills a new block's bodies (a choice starts with two options)
--- @field changed? fun(instance: BlockInstance, slotId: string, previous: any) called when the author changes a slot, to adjust other slots or bodies in the same undo step
--- @field convert? fun(instance: BlockInstance): BlockInstance[]|nil the blocks this one's words can be read as (typed tier text); nil when reading them gains nothing. Offered on the block's menu as "Turn into blocks"

--- A list of blocks inside a block. A power roll has one per tier; a wrapper has one.
--- @class BlockBody
--- @field id string
--- @field fits string the kind of list it is ("step", "tier"): only blocks that fit it go in
--- @field max? integer the most blocks it holds (1 for a part of a tier that saves as one segment); no limit when absent
--- @field label? string drawn beside the list ("11 or lower"); a body with no label is drawn as an inset list
--- @field sublabel? string a smaller second line under the label ("tier 1")

--- A fixed row on a host's page: a sentence like a block's, whose values live
--- in the record's own fields (model.values), not in a block.
--- @class BlockHeaderRow
--- @field id string
--- @field sentence? BlockSentencePart[] the row's words and slots (a row with `input` has none)
--- @field input? {field: string, what?: string, placeholder?: string} a typing box in place of a sentence, for a free-text field (what names it in undo)
--- @field slots? table<string, BlockSlot>
--- @field when? fun(values: table): boolean shows the row only while this is true (a count only once there is a limit)
--- @field hint? string what the row means, behind an "i" at its end

--- One section of a host's page.
--- @class BlockHostSection
--- @field id string
--- @field title string
--- @field optional? boolean marked "optional" in its header
--- @field rows? BlockHeaderRow[] fixed rows, drawn as one coloured group
--- @field summary? fun(model: table): string|nil a line under the rows that says what they add up to
--- @field stack? string the model field holding this section's list of blocks ("blocks")
--- @field fits? string the kind of list the stack is ("step")
--- @field stackAddText? string the "add" row under the stack
--- @field when? fun(values: table): boolean shows the section only while this is true (a power roll trigger's "Change the roll")

--- A book-style card, as a host describes it from a model.
--- @class BlockCard
--- @field title string
--- @field flavor? string
--- @field rows? {left: string, right: string, leftIcon?: string, rightIcon?: string, bold?: boolean}[] two-column lines under the title
--- @field roll? string the power roll line ("Power Roll + Might:")
--- @field tiers? {parts: (string|{chip?: string, box?: string})[]}[] one per tier; a chip is a shaded characteristic letter, a box an outlined phrase (a potency, "M<WEAK")
--- @field tierMarks? string[] the mark drawn beside each tier, in order; the tier's number when absent
--- @field tierMarkFont? string the font tierMarks are drawn in (a glyph font); the card's own font when absent
--- @field effect? {label: string, text: string} one paragraph (paragraphs wins when both are given)
--- @field paragraphs? {label?: string, text: string}[] the effect as the book prints it: each its own paragraph, the label bold ("Effect:", "Strained:")

--- One of the record's own fields as a header slot: how it reads and writes.
--- @class BlockField
--- @field read fun(record: table): any the slot value
--- @field write fun(record: table, value: any, original: any) sets the record's fields for a value; original is the value read when opened, so a writer can keep the saved spelling
--- @field touches string[] the record fields it reads and writes
--- @field changed? fun(values: table, previous: any) called when the author changes this slot, to adjust the slots that depend on it in the same undo step (a ranged distance needs a range above 1)
--- @field reshapes? boolean writing it rebuilds the record as another kind (a trigger's timing): it is written before every other field, and those are then written afresh

--- One line in a host's checks.
--- @class BlockCheck
--- @field severity string "success", "warning" or "danger"
--- @field text string

--- A card line's heading the author picks from a slot's choices ("Effect:" before the effect text).
--- @class BlockCardHeading
--- @field match string the heading as the card draws it ("<b>Effect: </b>")
--- @field slotId string the header slot the pick is saved to
--- @field slot BlockSlot that slot, for its choices and its typed entry
--- @field value any the slot's current value, as the card shows it
--- @field what string what the heading is called, for the undo step ("heading")
--- @field tip? string what the hover tip calls it, when that needs more words than what

--- An editor for one kind of record.
--- @class BlockHost
--- @field id string
--- @field tableName? string the data table its records are rows of, when they are rows (an ability lives inside its class instead)
--- @field claims fun(record: table): boolean whether this host edits the record
--- @field title? string the window's title ("Edit Ability")
--- @field header? string[] the fixed "what it is" rows
--- @field sections? BlockHostSection[] the page's sections, in order
--- @field toolbar? {label: string, field: string, options: {id: string, text: string}[]} a dropdown in the title bar ("Belongs to")
--- @field shelfSections? {title: string, fits: string, folded?: boolean}[] the shelf's sections when it has no categories: each lists the blocks that fit one kind of list; folded ones start closed
--- @field shelfCommon? string[] block ids shown first on the shelf, most-used first by category ("Common")
--- @field listNames? table<string, string> what a kind of list is called, by kind ("tier" -> "a power roll"), for the shelf's "Only inside ..." toggle
--- @field shelfCategories? {title: string, group: string, blocks?: string[], claimedOnly?: boolean}[] the shelf's categories, in order. Each holds the blocks registered with its group, sorted by their order; blocks puts other groups' blocks in it instead; claimedOnly holds only those, leaving its group to the next category with it
--- @field addTexts? table<string, string> the "+ add" row's words at the end of each inner list, by the kind of list ("step" -> "add step"); "add" when absent
--- @field templates? BlockTemplates "Quick start" above the page while the record is blank
--- @field preview? fun(saved: table, options: table, model: table): Panel|nil the game's own card for the saved copy, drawn in the side panel; the ability tooltip when absent
--- @field card? fun(model: table, record?: table): BlockCard the book-style card for the side panel; record is the one opened, when there is one
--- @field cardLines? fun(saved: table, model?: table): {slot?: string, apply?: fun(model: table, text: string), value: string, what: string, match?: string[], prefix?: string, empty?: string, multiline?: boolean, heading?: BlockCardHeading}[] the side panel tooltip's text lines the author types over in place: what each changes (a header slot, or apply), its value, how the tooltip draws it (match: exact label texts; prefix: how the label starts), and the "+ add" words when it is empty
--- @field checks? fun(model: table, record?: table): BlockCheck[] problems and notes about the record
--- @field demo? table a ready-made model, used by the tests' sample host
--- @field fields? table<string, BlockField> the record's own fields, by the header slot that shows them
--- @field stepsField? string the record field holding its list of steps ("behaviors")
--- @field partner? BlockPartner a second record edited with this one (a trigger's card)
--- @field cardRows? BlockHeaderRow[] rows drawn in the side panel right above its card (a trigger's card toggle, the automation level)
--- @field stepsOwner? fun(record: table): table|nil the table inside the record that holds stepsField and whose fields the steps read (a trigger's inner ability); the record itself when absent, nil when the record has none yet
--- @field stepsCreate? fun(result: table): table|nil makes the steps' table in the copy being saved when stepsOwner finds none and the author added blocks (a power roll trigger's follow-up)
--- @field stepLists? BlockStepList[] more lists of blocks kept in other inner abilities (a power roll trigger's before-the-roll blocks), read and saved like the main steps
--- @field lists? table<string, BlockList> more lists of blocks than the steps, by the model field a section's stack names ("requirements")
--- @field advancedBlock? string the block a step opens as when no block reads it
--- @field related? {tableName: string, field: string, label: string} records shown as pills beside this one
--- @field upload? fun(record: table): boolean|nil uploads a record the editor has just written into (an ability: the class or subclass that holds it); false or an error keeps the change waiting to retry. Without it the window cannot save
--- @field locate? fun(record: table): table|nil the record's current version in the game's tables, which an upload from elsewhere replaces; lets an open editor notice other people's changes
--- @field records? fun(): {record: table, where: string, group?: string}[] every record this host edits, for /blockroundtrip (reported by group) and for /blockeditor by name (developers)
--- @field stepName? fun(step: table): string how a step no block reads is named on its Advanced block; its typeName split into words when absent
--- @field order? number
--- @field stub? boolean

--- One more list of blocks a host keeps in an inner ability of its record,
--- beside its main steps: the model holds it under `field`, and a host
--- section shows it with `stack = field`.
--- @class BlockStepList
--- @field field string the model field holding the list ("beforeBlocks")
--- @field owner fun(record: table): table|nil the inner ability holding the host's stepsField; nil when the record has none yet
--- @field create? fun(result: table): table|nil makes that inner ability in the copy being saved, when the author adds the first block

--- A second record a host edits with its own, kept beside it rather than
--- inside it (a trigger's card, the Display Tooltip modifier). Its slots join
--- the model's values; saving writes them into the partner.
--- @class BlockPartner
--- @field find fun(record: table): table|nil the partner of a live record (not a copy: it is found beside it), nil when it has none
--- @field fields table<string, BlockField> the slots it holds, by slot id; a slot the host's own fields also hold is read from the record and written to both
--- @field toggle? string a slot whose value "off" means the record should have no partner: saving removes it, and "on" adds one
--- @field create? fun(record: table): table|nil adds a new partner beside the live record and returns it
--- @field canCreate? fun(record: table): string|nil why create would fail for this live record, or nil when it can add one; Save checks it before changing anything
--- @field remove? fun(record: table, partner: table) takes the partner away from beside the live record

--- "Quick start" above a blank record's page: common shapes to begin from.
--- @class BlockTemplates
--- @field label string the section's title
--- @field items {text: string, apply?: fun(model: table), when?: fun(values: table): boolean}[] each fills the model; when limits it to some records (a power roll trigger's starters)
--- @field paste? fun(model: table, text: string): string reads text the author pastes and says what it read
--- @field blank? fun(model: table): boolean whether the record is still blank, so the starters show; "has no steps" when absent

--- A switch between two kinds of record a game system stores in the same
--- place ("This is an ability / a triggered ability"). The editor shows the
--- other kind's host on a converted copy, and Save writes it over the live
--- record (BlockEditor's MainPanel). One per game system.
--- @class BlockKindSwitch
--- @field label string the words before the choice ("This is")
--- @field hint? string a line under it
--- @field kinds {id: string, text: string, host: string}[] the kinds, each with the host that edits it
--- @field kindOf fun(container: table): string|nil which kind a container record is, or nil
--- @field ownerOf fun(record: table, owner: table|nil): table|nil the container a record belongs to (an ability's modifier), or nil when it cannot switch
--- @field disabledReason? fun(record: table): string|nil why the switch is off for a record with no container (shown, turned off)
--- @field recordFor fun(container: table, kind: string): table the record that kind's host edits inside the container
--- @field wrap fun(container: table, saved: table, kind: string): table the container with a saved record put back in
--- @field convert fun(container: table, toKind: string, stash: table, live: table): table a copy of the container as the other kind; stash keeps what each kind dropped, for switching back
--- @field afterOpen? fun(model: table, kind: string) adjusts a switched record's model when it opens (a new trigger's card)
--- @field afterSave? fun(live: table, fromKind: string, toKind: string, stash: table, start: table) tidies up after a kind-changing Save (a card no longer used)

--- A list of blocks a host keeps in one record field, besides its steps (an
--- ability's requirements). The editor writes it only when the author changed it.
--- @class BlockList
--- @field read fun(record: table): BlockInstance[] the list as blocks; set instance.saved to keep what each was read from
--- @field write fun(result: table, instances: BlockInstance[], record: table) writes the list into result (the copy being saved); record is the one opened

--- A stat offered in every stat menu and formula.
--- @class BlockStat
--- @field id string
--- @field words string how it reads in a sentence ("Might")
--- @field kind string "characteristic", "number", ...
--- @field order? number
--- @field stub? boolean

--- One creature (or other thing) a test formula can name, and how it is worded.
--- @class BlockTestRole
--- @field id string
--- @field prefixes string[] the names that mean it, compared as Block.NormName ("subject"); "" for a bare name
--- @field write string the prefix a new test writes ("Subject"); "" writes a bare name
--- @field name string "the attacker", "you"
--- @field whose string "the attacker's", "your"
--- @field plural? boolean worded as "you": "are" / "have" instead of "is" / "has"
--- @field ability? boolean names an ability, not a creature (the ability used)

--- What a test formula's names mean, and the tests made for it alone. With no
--- scope a formula reads as the host's tests expect (an ability's).
--- @class BlockTestScope
--- @field id string the kind of formula ("trigger"); a test that lists scopes is offered only in those
--- @field roles BlockTestRole[] whose names it reads; the first is the one a new test is about
--- @field tests? BlockTest[] tests for this formula only (an event's values): read first, and listed first
--- @field testsTitle? string the picker's heading for those tests
--- @field testsHelp? string the line under that heading
--- @field labelWords? {from: string, to: string}[] words swapped in the picker's test labels, in order ("The target" -> "The triggering creature"), so the labels name this formula's creatures

--- A test offered in the test picker.
--- A test (a true/false formula) the test picker offers and reads back as
--- words. Its saved form stays the formula text: a test is only how one part
--- of a parsed formula is shown and changed (Slots.lua, kind "testFormula").
--- @class BlockTest
--- @field id string
--- @field group? string the picker group it is listed under ("Check a condition")
--- @field label? string its picker entry, one per kind ("The target has a condition")
--- @field example? string a line under the entry
--- @field search? string extra words the picker's search finds it by ("prone slowed grabbed")
--- @field make? fun(scope?: BlockTestScope): BlockFormulaNode a new test's formula, as the picker adds it
--- @field read? fun(node: BlockFormulaNode, scope?: BlockTestScope): table|nil this test's values when the formula part is this test, else nil
--- @field words? fun(values: table, scope?: BlockTestScope): ((string|{slot: string})[]) how it reads: plain words, and the slots that can be changed
--- @field slots? table<string, BlockSlot> those slots, by id (a choice, a number, a name)
--- @field write? fun(values: table, node: BlockFormulaNode|nil, scope?: BlockTestScope): BlockFormulaNode the formula for changed values; node is the one it was read from
--- @field scopes? string[] the scopes it is offered and read in ("default" is a formula with no scope); every scope when absent
--- @field order? number the picker lists groups by their first test's order, and tests within a group by order
--- @field groupHelp? string one line under the group's title in the picker; the first test of a group that has one gives it
--- @field prose? string a stub's words ("you are winded")
--- @field toScript? fun(values: table): string a stub's GoblinScript
--- @field stub? boolean

--- Wording for an engine trigger.
--- One event a trigger can be set off by, as the trigger editor lists it.
--- A game system that saves events under more than one record kind adds a
--- field per kind naming the event id it saves as.
--- @class BlockTrigger
--- @field id string the editor's own id for the event ("damaged"); saved data never holds it
--- @field you string the event after "When you" ("take damage")
--- @field other string the event after "When an ally" ("takes damage")
--- @field common? boolean in the first group of the event menu (the most used)
--- @field group? string the heading it is listed under in the event menu ("Most used", "Movement")
--- @field symbols? table<string, {name: string, type: string, desc?: string, prose?: string, options?: string}> what the event provides to formulas, by symbol id
--- @field order? number

--- What a block's read and write are given (BERecordCache builds it).
--- @class BlockContext
--- @field host BlockHost
--- @field record table the record whose steps these are (a nested ability for its own steps)
--- @field forced? boolean every piece is being saved as if edited (the round-trip test)
--- @field result? table while saving: the copy of the record being written, for a split block's record fields
--- @field remap? table<string, any> while saving: what a split block's prepare left for the wrappers (renumbered options)
--- @field OpenSteps fun(behaviors: table[]|nil, record: table): BlockInstance[] reads a nested list of steps (an ability inside a step) as blocks
--- @field SaveSteps fun(instances: BlockInstance[], saved: table[]|nil, record: table): table[], boolean writes them back; true when the list is untouched (keep the saved one)

--- A block whose options each hold steps ("Choose one when used"): the steps
--- save flat into the list around it, each tagged with its option through a
--- wrapper's field, and the options themselves save as fields of the record.
--- @class BlockSplit
--- @field body string the body holding the option blocks
--- @field steps string the body of an option block holding its steps
--- @field wrapper string the wrapper whose key tags an option's steps
--- @field gather fun(list: BlockInstance[], behaviors: table[]|nil, ctx: BlockContext): BlockInstance[] after a list is opened: builds the block from the record and moves the steps it holds into it
--- @field key fun(option: BlockInstance, index: integer, ctx: BlockContext): string|false the wrapper key for an option's steps; false when the option saves its steps itself (in saveRecord)
--- @field prepare? fun(instance: BlockInstance, ctx: BlockContext) before the list is saved (sets ctx.remap)
--- @field saveRecord fun(instance: BlockInstance|nil, ctx: BlockContext) writes the record's fields into ctx.result; nil when the list has no such block

--- A grouping the editor shows as a block holding steps (Only if, Strained,
--- a mode), read from a field every behaviour has. Neighbouring steps with the
--- same key share one wrapper block; outer wrappers have a lower order.
--- @class BlockWrapper
--- @field id string
--- @field order? number
--- @field block string the BlockDecl drawn for it, with one body
--- @field body? string that body's id ("steps")
--- @field key fun(behavior: table, ctx: BlockContext): string|nil what a saved behaviour groups by, nil when it is not wrapped
--- @field values fun(key: string, ctx: BlockContext): table the wrapper block's values for a key
--- @field keyOf fun(values: table, ctx: BlockContext): string|nil the key a wrapper block's values stand for
--- @field apply fun(behavior: table, key: string|nil, ctx: BlockContext) sets the behaviour's field so key() gives this key (nil: not wrapped)
--- @field rekey? fun(behavior: table, ctx: BlockContext): boolean updates the field on a saved step outside this wrapper (an Advanced block, never wrapped) after ctx.remap; true when it changed it

--- A ready-made feature: several blocks added together.
--- @class BlockRecipe
--- @field id string
--- @field order? number

--- One run of a rendered sentence: its text, and the slot it shows (nil for plain text).
--- @class BlockSentenceRun
--- @field text string
--- @field slot? string
--- @field bold? boolean
--- @field style? string "formula" (a slot's style) or "aside" (a text part's)

--- A block placed in a record's model: which block it is and its slot values.
--- @class BlockInstance
--- @field block string a BlockDecl id
--- @field values table<string, any> by slot id
--- @field bodies? table<string, BlockInstance[]> by BlockBody id, for a block that holds others
--- @field uid? string the editor's id for this placed block, unique within its record
--- @field src? integer the position of the saved behaviour it was read from (BERecordCache)
--- @field openSignature? string its values and bodies as opened (Block.InstanceSignature), so an unchanged block writes back what it was read from
--- @field openContext? table<string, string> the wrapper keys it was opened inside, by wrapper id
--- @field saved? table what a block's read keeps to write an unchanged piece back as it was (a tier segment)
--- @field marks? table<string, boolean> notes a host keeps on a placed block, outside its values (so they never count as an edit): the Spend step an option's cost made

--- @class Block
Block = {}

--- The registries, in the order Block.Kinds lists them.
local KINDS = { "group", "host", "stat", "test", "trigger", "wrapper", "recipe", "block" }

--kind -> id -> entry.
--- @type table<string, table<string, table>>
local g_entries = {}
--kind -> id -> when it was first registered, so re-registering keeps its place.
--- @type table<string, table<string, number>>
local g_sequence = {}
--kind -> the ordered list Block.All returned last; cleared by any registration.
--- @type table<string, table[]>
local g_lists = {}
--sources that declare entries elsewhere (see Block.RegisterSource), by id.
--- @type table<string, {id: string, kind: string, gather: fun(): table[]}>
local g_sources = {}
local g_nextSequence = 1
--Rewordings waiting for their entry: kind -> id -> changes (see Block.Reword).
--- @type table<string, table<string, table>>
local g_rewords = {}

for _, kind in ipairs(KINDS) do
    g_entries[kind] = {}
    g_sequence[kind] = {}
end

--- Reports a bad registration in the log, without throwing.
--- @param message string
local function Report(message)
    dmhub.Error("Block: " .. message)
end

--- Checks an entry has its required fields of the right type.
--- @param kind string
--- @param entry any
--- @param required table<string, string> field name -> Lua type name
--- @return boolean
local function Validate(kind, entry, required)
    if type(entry) ~= "table" then
        Report(string.format("Register %s was given a %s, not a table", kind, type(entry)))
        return false
    end
    if type(entry.id) ~= "string" or entry.id == "" then
        Report(string.format("a %s registration has no id", kind))
        return false
    end
    for field, typeName in pairs(required) do
        if type(entry[field]) ~= typeName then
            Report(string.format("%s '%s' needs %s (a %s); got %s", kind, entry.id, field, typeName, type(entry[field])))
            return false
        end
    end
    return true
end

--- Copies changes onto an entry: top-level fields, and each slot's fields.
--- @param entry table
--- @param changes table
local function ApplyReword(entry, changes)
    for key, value in pairs(changes) do
        if key == "slots" and type(entry.slots) == "table" then
            for slotId, slotChanges in pairs(value) do
                local slot = entry.slots[slotId]
                if type(slot) == "table" then
                    for field, fieldValue in pairs(slotChanges) do
                        slot[field] = fieldValue
                    end
                end
            end
        else
            entry[key] = value
        end
    end
end

--- Stores an entry, replacing any entry with the same id.
--- @param kind string
--- @param entry table
local function Store(kind, entry)
    if g_sequence[kind][entry.id] == nil then
        g_sequence[kind][entry.id] = g_nextSequence
        g_nextSequence = g_nextSequence + 1
    end
    local reword = g_rewords[kind] ~= nil and g_rewords[kind][entry.id] or nil
    if reword ~= nil then
        ApplyReword(entry, reword)
    end
    g_entries[kind][entry.id] = entry
    g_lists = {}
end

--- The names of the registries, for tools and tests.
--- @return string[]
function Block.Kinds()
    return DeepCopy(KINDS)
end

--- @param entry BlockGroup
function Block.RegisterGroup(entry)
    if Validate("group", entry, { text = "string", color = "string" }) then
        Store("group", entry)
    end
end

--- Changes the words of a registered entry, for a game system whose terms the
--- shared registration avoids (a block's desc, search, a slot's help or names).
--- It is kept, so an entry registered later (or again) gets it too.
--- @param kind string one of Block.Kinds()
--- @param id string
--- @param changes table fields to set; slots = { slotId = { field = value } } changes slots
function Block.Reword(kind, id, changes)
    if g_entries[kind] == nil then
        Report(string.format("Reword: no registry named '%s'", tostring(kind)))
        return
    end
    g_rewords[kind] = g_rewords[kind] or {}
    g_rewords[kind][id] = changes
    local entry = g_entries[kind][id]
    if entry ~= nil then
        ApplyReword(entry, changes)
        g_lists = {}
    end
end

--- @param entry BlockHost
function Block.RegisterHost(entry)
    if Validate("host", entry, { claims = "function" }) then
        Store("host", entry)
    end
end

--- @param entry BlockStat
function Block.RegisterStat(entry)
    if Validate("stat", entry, { words = "string", kind = "string" }) then
        Store("stat", entry)
    end
end

--- @param entry BlockTest
function Block.RegisterTest(entry)
    --a stub only has words and a script; a real test reads and writes formulas.
    local required = { prose = "string", toScript = "function" }
    if type(entry) == "table" and not entry.stub then
        required = { group = "string", label = "string", make = "function", read = "function", words = "function", write = "function" }
    end
    if Validate("test", entry, required) then
        Store("test", entry)
    end
end

--- Whether a test is offered in a scope (nil: a formula with no scope).
--- @param test BlockTest
--- @param scope BlockTestScope|nil
--- @return boolean
function Block.TestFitsScope(test, scope)
    if test.scopes == nil then
        return true
    end
    local id = scope ~= nil and scope.id or "default"
    for _, scopeId in ipairs(test.scopes) do
        if scopeId == id then
            return true
        end
    end
    return false
end

--- The tests a scope offers, its own first, then the registered ones that fit it.
--- @param scope BlockTestScope|nil
--- @return BlockTest[]
function Block.TestsFor(scope)
    local result = {}
    for _, test in ipairs(scope ~= nil and scope.tests or {}) do
        result[#result + 1] = test
    end
    for _, test in ipairs(Block.All("test")) do
        --- @cast test BlockTest
        if not test.stub and Block.TestFitsScope(test, scope) then
            result[#result + 1] = test
        end
    end
    return result
end

--- The test a formula part is, with its values; nil when no test reads it.
--- A scope's own tests are tried first. Stubs never match.
--- @param node BlockFormulaNode
--- @param scope? BlockTestScope
--- @return BlockTest|nil, table|nil
function Block.ReadTest(node, scope)
    for _, test in ipairs(Block.TestsFor(scope)) do
        if test.read ~= nil then
            local ok, values = pcall(test.read, node, scope)
            if ok and type(values) == "table" then
                return test, values
            end
        end
    end
    return nil, nil
end

--- A name as the formula reader compares it: lower case, no spaces
--- ("Heroic Resources Available to Spend" and "HeroicResourcesAvailabletoSpend" match).
--- @param name any
--- @return string
function Block.NormName(name)
    return (string.gsub(string.lower(tostring(name or "")), "%s", ""))
end

--- @param entry BlockTrigger
function Block.RegisterTrigger(entry)
    if Validate("trigger", entry, { you = "string", other = "string" }) then
        Store("trigger", entry)
    end
end

--- @param entry BlockWrapper
function Block.RegisterWrapper(entry)
    if Validate("wrapper", entry, { block = "string", key = "function", values = "function", keyOf = "function", apply = "function" }) then
        Store("wrapper", entry)
    end
end

--- @param entry BlockRecipe
function Block.RegisterRecipe(entry)
    if Validate("recipe", entry, {}) then
        Store("recipe", entry)
    end
end

--- Checks a block's sentence only names slots the block declares.
--- @param entry BlockDecl
--- @return boolean
local function ValidateSentence(entry)
    for i, part in ipairs(entry.sentence) do
        if type(part) == "table" and part.slot == nil and type(part.text) == "string" then
            --styled text: nothing to check.
        elseif type(part) == "table" then
            local slot = part.slot
            if type(slot) ~= "string" or entry.slots == nil or type(entry.slots[slot]) ~= "table" then
                Report(string.format("block '%s': sentence part %d names a slot it does not declare", entry.id, i))
                return false
            end
            if type(entry.slots[slot].kind) ~= "string" then
                Report(string.format("block '%s': slot '%s' has no kind", entry.id, slot))
                return false
            end
        elseif type(part) ~= "string" then
            Report(string.format("block '%s': sentence part %d is a %s, not text or a slot", entry.id, i, type(part)))
            return false
        end
    end
    return true
end

--- Registers a block that is not tied to one modifier or behaviour type.
--- @param entry BlockDecl
function Block.RegisterBlock(entry)
    if Validate("block", entry, { family = "string", group = "string", label = "string", sentence = "table" }) and ValidateSentence(entry) then
        Store("block", entry)
    end
end

--- Registers a place other than this file's registries that declares entries,
--- read each time the lists are gathered: for entries that come from game data
--- known only once the rules have loaded (the Draw Steel characteristics, from
--- creature.attributeIds, are the stat source in MCDMAbilityBlocks.lua).
--- @param source {id: string, kind: string, gather: fun(): table[]}
function Block.RegisterSource(source)
    if not Validate("source", source, { kind = "string", gather = "function" }) then
        return
    end
    if g_entries[source.kind] == nil then
        Report(string.format("source '%s' is for an unknown registry '%s'", source.id, tostring(source.kind)))
        return
    end
    g_sources[source.id] = source
    g_lists = {}
end

--- @type BlockKindSwitch|nil
local g_kindSwitch = nil

--- Registers the game system's kind switch (BlockKindSwitch). A later one replaces it.
--- @param entry BlockKindSwitch
function Block.RegisterKindSwitch(entry)
    g_kindSwitch = entry
end

--- The game system's kind switch, if it has one.
--- @return BlockKindSwitch|nil
function Block.KindSwitch()
    return g_kindSwitch
end

--- Forgets the gathered lists, so the next Block.All reads every source again.
--- The editor calls this when it opens.
function Block.Gather()
    g_lists = {}
end

--- The entries of a registry plus what its sources declare, by id. A source's
--- entry never replaces a direct registration with the same id, unless that
--- registration is a stub (the stubs stand in until the real ones are declared).
--- @param kind string
--- @return table<string, table>
local function Collect(kind)
    local result = {}
    for _, source in pairs(g_sources) do
        if source.kind == kind then
            local ok, declared = pcall(source.gather)
            if not ok then
                Report(string.format("source '%s' failed: %s", source.id, tostring(declared)))
            elseif type(declared) == "table" then
                for _, entry in ipairs(declared) do
                    if type(entry) == "table" and type(entry.id) == "string" then
                        result[entry.id] = entry
                    end
                end
            end
        end
    end
    for id, entry in pairs(g_entries[kind]) do
        local declared = result[id]
        if not (entry.stub and declared ~= nil and not declared.stub) then
            result[id] = entry
        end
    end
    return result
end

--Registries whose entries are alternatives in one list (a stat menu): once a
--real entry is declared, the stub entries leave the list (Block.Get still
--finds them by id).
local STUBS_GIVE_WAY = { stat = true, test = true }

--- Every entry of a registry, ordered by `order` (absent = 1000) and then by
--- when it was first registered. Do not change the list returned: it is kept.
--- @param kind string one of Block.Kinds()
--- @return table[]
function Block.All(kind)
    local list = g_lists[kind]
    if list ~= nil then
        return list
    end
    list = {}
    if g_entries[kind] == nil then
        Report(string.format("no registry named '%s'", tostring(kind)))
        return list
    end
    local collected = Collect(kind)
    local hasReal = false
    if STUBS_GIVE_WAY[kind] then
        for _, entry in pairs(collected) do
            if not entry.stub then
                hasReal = true
                break
            end
        end
    end
    for _, entry in pairs(collected) do
        if not (hasReal and entry.stub) then
            list[#list + 1] = entry
        end
    end
    local sequence = g_sequence[kind]
    table.sort(list, function(first, second)
        local firstOrder, secondOrder = first.order or 1000, second.order or 1000
        if firstOrder ~= secondOrder then
            return firstOrder < secondOrder
        end
        local firstSequence, secondSequence = sequence[first.id] or math.huge, sequence[second.id] or math.huge
        if firstSequence ~= secondSequence then
            return firstSequence < secondSequence
        end
        return first.id < second.id
    end)
    g_lists[kind] = list
    return list
end

--- One entry of a registry, or nil.
--- @param kind string one of Block.Kinds()
--- @param id string
--- @return table|nil
function Block.Get(kind, id)
    local entries = g_entries[kind]
    if entries == nil then
        Report(string.format("no registry named '%s'", tostring(kind)))
        return nil
    end
    local entry = entries[id]
    if entry ~= nil and not entry.stub then
        return entry
    end
    --a stub, or not registered directly: a source may declare the real one.
    for _, candidate in ipairs(Block.All(kind)) do
        if candidate.id == id then
            return candidate
        end
    end
    return entry
end

--- @param id string
--- @return BlockGroup|nil
function Block.GetGroup(id)
    return Block.Get("group", id) --[[@as BlockGroup|nil]]
end

--- @param id string
--- @return BlockDecl|nil
function Block.GetBlock(id)
    return Block.Get("block", id) --[[@as BlockDecl|nil]]
end

--- The wrapper a block stands for (such as "Only if"), or nil for an ordinary block.
--- @param blockId string
--- @return BlockWrapper|nil
function Block.WrapperFor(blockId)
    for _, wrapper in ipairs(Block.All("wrapper")) do
        --- @cast wrapper BlockWrapper
        if wrapper.block == blockId then
            return wrapper
        end
    end
    return nil
end

--- Whether a block's own fits take a kind of list (none listed takes any).
--- @param decl BlockDecl
--- @param kind string
--- @return boolean
local function OwnFit(decl, kind)
    local fits = decl.fits or {}
    return #fits == 0 or table.contains(fits, kind)
end

--- Every kind of list a block goes in, its variants' (BlockDecl.variantOf) included.
--- @param decl BlockDecl
--- @return string[]
function Block.AllFits(decl)
    local result = {}
    local seen = {}
    local function Add(fits)
        for _, fit in ipairs(fits or {}) do
            if not seen[fit] then
                seen[fit] = true
                result[#result + 1] = fit
            end
        end
    end
    Add(decl.fits)
    for _, other in ipairs(Block.All("block")) do
        --- @cast other BlockDecl
        if other.variantOf == decl.id then
            Add(other.fits)
        end
    end
    return result
end

--- Whether a block can go in a list of a kind: by its own fits, or through one of
--- its variants. A block that lists no fits goes in any list.
--- @param decl BlockDecl
--- @param kind string
--- @return boolean
function Block.Fits(decl, kind)
    if OwnFit(decl, kind) then
        return true
    end
    for _, other in ipairs(Block.All("block")) do
        --- @cast other BlockDecl
        if other.variantOf == decl.id and OwnFit(other, kind) then
            return true
        end
    end
    return false
end

--- Whether a list of fits (a block's own, or what a drag carries) takes a kind;
--- an empty list takes any.
--- @param fits string[]
--- @param kind string
--- @return boolean
function Block.FitsList(fits, kind)
    return #fits == 0 or table.contains(fits, kind)
end

--- The body lists of a placed block in a fixed order: its declaration's bodies
--- first, then any others by id, so a walk visits them the same way every time.
--- @param instance BlockInstance
--- @return BlockInstance[][]
function Block.BodiesInOrder(instance)
    local result = {}
    local bodies = instance.bodies
    if bodies == nil then
        return result
    end
    local seen = {}
    local decl = Block.GetBlock(instance.block)
    for _, body in ipairs(decl ~= nil and decl.bodies or {}) do
        if bodies[body.id] ~= nil then
            seen[body.id] = true
            result[#result + 1] = bodies[body.id]
        end
    end
    local rest = {}
    for bodyId in pairs(bodies) do
        if not seen[bodyId] then
            rest[#rest + 1] = bodyId
        end
    end
    table.sort(rest)
    for _, bodyId in ipairs(rest) do
        result[#result + 1] = bodies[bodyId]
    end
    return result
end

--- Visits every placed block in a list and in the blocks inside it, depth first.
--- Stops as soon as visit returns something other than nil, and returns that.
--- @param list BlockInstance[]|nil
--- @param visit fun(instance: BlockInstance, list: BlockInstance[], index: integer): any
--- @return any
function Block.EachInstance(list, visit)
    local items = list or {}
    for index, instance in ipairs(items) do
        local result = visit(instance, items, index)
        if result ~= nil then
            return result
        end
        for _, body in ipairs(Block.BodiesInOrder(instance)) do
            result = Block.EachInstance(body, visit)
            if result ~= nil then
                return result
            end
        end
    end
    return nil
end

--- The block to put in a list of a kind when the author adds blockId: the block
--- itself when it fits, else its variant for that kind, else blockId unchanged.
--- @param blockId string
--- @param kind string|nil
--- @return string
function Block.ForKind(blockId, kind)
    local decl = Block.GetBlock(blockId)
    if decl == nil or kind == nil or OwnFit(decl, kind) then
        return blockId
    end
    for _, other in ipairs(Block.All("block")) do
        --- @cast other BlockDecl
        if other.variantOf == blockId and OwnFit(other, kind) then
            return other.id
        end
    end
    return blockId
end

--- The other blocks a placed block could turn into when moved to a list it does
--- not fit: its family (the block it is a variant of, and that block's variants).
--- Only one that keeps every value the author set: a value only the old block
--- has must still be its default, or the move would lose it. Blocks holding
--- others never convert.
--- @param instance BlockInstance
--- @return BlockDecl[]
local function ConvertibleTo(instance)
    local decl = Block.GetBlock(instance.block)
    if decl == nil or decl.bodies ~= nil then
        return {}
    end
    local rootId = decl.variantOf or decl.id
    local result = {}
    for _, other in ipairs(Block.All("block")) do
        --- @cast other BlockDecl
        if other.id ~= decl.id and other.bodies == nil and (other.id == rootId or other.variantOf == rootId) then
            local keepsAll = true
            for slotId, slot in pairs(decl.slots or {}) do
                local value = (instance.values or {})[slotId]
                if (other.slots or {})[slotId] == nil and value ~= nil and not Block.SameValue(value, slot.default) then
                    keepsAll = false
                end
            end
            if keepsAll then
                result[#result + 1] = other
            end
        end
    end
    return result
end

--- Every kind of list a placed block can be moved into: its own fits, and those
--- of the blocks it can turn into on the way (a step's damage into a power roll
--- tier). An empty list means any list.
--- @param instance BlockInstance
--- @return string[]
function Block.MoveFits(instance)
    local decl = Block.GetBlock(instance.block)
    if decl == nil or decl.fits == nil or #decl.fits == 0 then
        return {}
    end
    local result = {}
    local seen = {}
    local function Add(fits)
        for _, fit in ipairs(fits or {}) do
            if not seen[fit] then
                seen[fit] = true
                result[#result + 1] = fit
            end
        end
    end
    Add(decl.fits)
    for _, other in ipairs(ConvertibleTo(instance)) do
        Add(other.fits)
    end
    return result
end

--- A placed block as it should be in a list of a kind: itself when it fits,
--- else a new block of its family that fits, carrying the values they share.
--- Nil when nothing fits without losing a value (Block.MoveFits offers no such list).
--- @param instance BlockInstance
--- @param kind string
--- @return BlockInstance|nil
function Block.ConvertForKind(instance, kind)
    local decl = Block.GetBlock(instance.block)
    if decl == nil or OwnFit(decl, kind) then
        return instance
    end
    for _, other in ipairs(ConvertibleTo(instance)) do
        if OwnFit(other, kind) then
            local converted = Block.Instantiate(other.id)
            if converted == nil then
                return nil
            end
            for slotId, value in pairs(instance.values or {}) do
                if (other.slots or {})[slotId] ~= nil then
                    converted.values[slotId] = DeepCopy(value)
                end
            end
            return converted
        end
    end
    return nil
end

--- The host that edits a record, or nil when no registered host claims it.
--- @param record table
--- @return BlockHost|nil
function Block.FindHost(record)
    for _, host in ipairs(Block.All("host")) do
        --- @cast host BlockHost
        local ok, claimed = pcall(host.claims, record)
        if not ok then
            Report(string.format("host '%s' claims failed: %s", host.id, tostring(claimed)))
        elseif claimed then
            return host
        end
    end
    return nil
end

--- A new instance of a block with every slot at its default.
--- @param blockId string
--- @return BlockInstance|nil
function Block.Instantiate(blockId)
    local decl = Block.GetBlock(blockId)
    if decl == nil then
        Report(string.format("no block '%s' to instantiate", tostring(blockId)))
        return nil
    end
    local values = {}
    for slotId, slot in pairs(decl.slots or {}) do
        --a table default is copied, so two blocks never share one table.
        if type(slot.default) == "table" then
            values[slotId] = DeepCopy(slot.default)
        else
            values[slotId] = slot.default
        end
    end
    local instance = { block = blockId, values = values }
    if decl.bodies ~= nil then
        instance.bodies = {}
        for _, body in ipairs(decl.bodies) do
            instance.bodies[body.id] = {}
        end
    end
    if decl.initial ~= nil then
        local ok, err = pcall(decl.initial, instance)
        if not ok then
            Report(string.format("block '%s' failed to fill a new block: %s", blockId, tostring(err)))
        end
    end
    return instance
end

--- A stable string for a plain value: tables by sorted keys, so two equal
--- values always give the same string. Strings are quoted, so a string that
--- contains "," or "=" can never read as two entries.
--- @param value any
--- @param special? fun(value: table): string|nil gives its own string for a table it recognises (nil: the usual one), at any depth
--- @return string
local function Signature(value, special)
    if type(value) == "string" then
        return string.format("%q", value)
    end
    if type(value) ~= "table" then
        return type(value) .. ":" .. tostring(value)
    end
    if special ~= nil then
        local own = special(value)
        if own ~= nil then
            return own
        end
    end
    --- @type table<string, any> each key's own signature -> its value
    local byKey = {}
    local keys = {}
    for key, item in pairs(value) do
        local keySignature = Signature(key, special)
        byKey[keySignature] = item
        keys[#keys + 1] = keySignature
    end
    table.sort(keys)
    local parts = {}
    for i, keySignature in ipairs(keys) do
        parts[i] = keySignature .. "=" .. Signature(byKey[keySignature], special)
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

--- How an ongoing effect duration reads in a block's sentence, by duration id
--- ("eoe" -> "until the end of the encounter"). A game system fills it beside
--- its durations; a duration with no words shows its option's name.
--- @type table<string, string>
Block.DurationWords = {}

--- A record's value for a field as the game reads it: the saved value, or the
--- type's own default when nothing is saved (ActivatedAbilityBehavior.damageType
--- is "force", so an unsaved damage type is force, not untyped). Nil when neither.
--- @param record table
--- @param fieldName string|nil
--- @return any
function Block.FieldValue(record, fieldName)
    if fieldName == nil then
        return nil
    end
    local value = rawget(record, fieldName)
    if value == nil then
        --a game-typed record raises on a field its type does not declare.
        pcall(function() value = record[fieldName] end)
    end
    return value
end

--- Whether two plain values are equal: tables compared deeply
--- (dmhub.DeepEqual), anything else by ==.
--- @param first any
--- @param second any
--- @return boolean
function Block.SameValue(first, second)
    if type(first) == "table" and type(second) == "table" then
        return dmhub.DeepEqual(first, second)
    end
    return first == second
end

--- A stable string for a plain value (tables by sorted keys).
--- @param value any
--- @param special? fun(value: table): string|nil gives its own string for a table it recognises (nil: the usual one), at any depth
--- @return string
function Block.ValueSignature(value, special)
    return Signature(value, special)
end

--- What a placed block shows: its block, values and (in order) the blocks in
--- its bodies. Editor bookkeeping (uid, src, saved, ...) is left out, so two
--- signatures differ only when the author changed something.
--- @param instance BlockInstance
--- @return string
function Block.InstanceSignature(instance)
    local bodies = {}
    for bodyId, list in pairs(instance.bodies or {}) do
        local items = {}
        for i, inner in ipairs(list) do
            items[i] = Block.InstanceSignature(inner)
        end
        bodies[bodyId] = "[" .. table.concat(items, ";") .. "]"
    end
    return tostring(instance.block) .. "|" .. Signature(instance.values or {}) .. "|" .. Signature(bodies)
end

--- Whether a placed block (and everything inside it) is as it was opened.
--- @param instance BlockInstance
--- @return boolean
function Block.InstanceUnchanged(instance)
    return instance.openSignature ~= nil and instance.openSignature == Block.InstanceSignature(instance)
end

--- A slot's options, asking for them when they are a function.
--- @param slot BlockSlot
--- @param value? any the slot's value, for options that build on it
--- @param values? table the other values in the row, for options that depend on them (who a trigger affects depends on its event)
--- @return {id: string, text: string, group?: integer|string, disabled?: string}[]
function Block.SlotOptions(slot, value, values)
    local options = slot.options
    if type(options) == "function" then
        local ok, result = pcall(options, value, values)
        if ok and type(result) == "table" then
            return result
        end
        Report("a slot's options failed: " .. tostring(result))
        return {}
    end
    return options or {}
end

--- How a slot's value reads in the sentence: a choice's text, a stat's or a
--- test's words, otherwise the value itself.
--- @param decl BlockDecl
--- @param slotId string
--- @param value any
--- @param values? table<string, any> the row's other values. Some slots list different options depending on them, e.g. End conditions lists effects instead of conditions when its mode says so; without them the sentence shows an id.
--- @return string
function Block.SlotText(decl, slotId, value, values)
    local slot = decl.slots ~= nil and decl.slots[slotId] or nil
    if slot == nil then
        return tostring(value)
    end
    if slot.kind == "many" and type(value) == "table" then
        local texts = {}
        for i, item in ipairs(value) do
            texts[i] = Block.SlotText(decl, slotId, item, values)
        end
        return table.concat(texts, ", ")
    end
    if slot.kind == "choice" or slot.kind == "many" or slot.kind == "formula" then
        for _, option in ipairs(Block.SlotOptions(slot, value, values)) do
            if option.id == value then
                return option.text
            end
        end
    elseif slot.kind == "stat" then
        local stat = Block.Get("stat", tostring(value)) --[[@as BlockStat|nil]]
        if stat ~= nil then
            return stat.words
        end
    elseif slot.kind == "test" then
        local test = Block.Get("test", tostring(value)) --[[@as BlockTest|nil]]
        if test ~= nil then
            return test.prose
        end
    end
    if value == nil then
        return "..."
    end
    return tostring(value)
end

--- A block's sentence as runs of text, each marked with the slot it shows, for
--- the UI to turn into clickable words (and for plain prose: join the texts).
--- Works for a host's header rows too: it only reads `sentence` and `slots`.
--- @param decl BlockDecl|BlockHeaderRow
--- @param values? table<string, any> slot values; a slot's default when absent
--- @return BlockSentenceRun[]
function Block.Sentence(decl, values)
    --- @cast decl BlockDecl
    local runs = {}
    for _, part in ipairs(decl.sentence) do
        if type(part) == "table" and part.slot ~= nil then
            local slotId = part.slot
            local value = values ~= nil and values[slotId] or nil
            local slot = decl.slots ~= nil and decl.slots[slotId] or nil
            if value == nil and slot ~= nil then
                value = slot.default
            end
            runs[#runs + 1] = { text = Block.SlotText(decl, slotId, value, values), slot = slotId, style = slot ~= nil and slot.style or nil }
        elseif type(part) == "table" then
            runs[#runs + 1] = { text = tostring(part.text), bold = part.bold, style = part.style }
        else
            runs[#runs + 1] = { text = part }
        end
    end
    --"a" before a value starting with a vowel reads "an" ("is an ability"), and goes before
    --"no ..." ("takes no action"), since the sentence's own words cannot know the value.
    for i = 2, #runs do
        local before = runs[i - 1]
        if before.slot == nil then
            if string.find(runs[i].text, "^[Nn]o ") ~= nil then
                before.text = string.gsub(before.text, "%f[%a]a +$", "")
            elseif string.find(runs[i].text, "^[AEIOUaeiou]") ~= nil then
                before.text = string.gsub(before.text, "(%f[%a]a)( +)$", "%1n%2")
            end
        end
    end
    if decl.capitalize and runs[1] ~= nil then
        runs[1].text = string.upper(string.sub(runs[1].text, 1, 1)) .. string.sub(runs[1].text, 2)
    end
    return runs
end

--- A block's sentence as plain text.
--- @param decl BlockDecl
--- @param values? table<string, any>
--- @return string
function Block.SentenceText(decl, values)
    local texts = {}
    for i, run in ipairs(Block.Sentence(decl, values)) do
        texts[i] = run.text
    end
    return table.concat(texts)
end

----------------------------------------------------------------------------
-- The shared colour groups: literal hex, each at least 5:1
-- under white text, with a Phosphor glyph the codex ships (phosphor/<glyph>.png).
----------------------------------------------------------------------------

Block.RegisterGroup{ id = "movement", text = "Movement", color = "#3c5fa8", glyph = "footprints-fill", order = 20, desc = "Move a creature." }
Block.RegisterGroup{ id = "rolls", text = "Rolls and roll changes", color = "#7d4aa3", glyph = "dice-six", order = 30, desc = "Rolls, and changes to a roll." }
Block.RegisterGroup{ id = "abilities", text = "Abilities", color = "#8b5434", glyph = "lightning", order = 50, desc = "Gain an ability, use a new ability." }
Block.RegisterGroup{ id = "areas", text = "Areas", color = "#8b5434", glyph = "polygon", order = 60, desc = "Auras, summons." }
Block.RegisterGroup{ id = "resources", text = "Class and resources", color = "#8a6a20", glyph = "coin", order = 80, desc = "Resources, gains, reminders." }
Block.RegisterGroup{ id = "logic", text = "Logic", color = "#a8501d", glyph = "arrow-elbow-right-down-bold", order = 90, desc = "Only if, choose one when used, remember." }
Block.RegisterGroup{ id = "harm", text = "Harm", color = "#a8343f", glyph = "sword", order = 110, desc = "Damage." }
Block.RegisterGroup{ id = "conditions", text = "Conditions", color = "#8e3f86", glyph = "lock-simple", order = 120, desc = "Apply a condition, forced movement." }
Block.RegisterGroup{ id = "effects", text = "Effects", color = "#2b6f86", glyph = "sparkle", order = 130, desc = "Ongoing effects." }
Block.RegisterGroup{ id = "help", text = "Help", color = "#277057", glyph = "heart", order = 140, desc = "Heal, end effects." }
Block.RegisterGroup{ id = "tests", text = "Requirements", color = "#4d6a8a", glyph = "check-square", order = 160, desc = "Requirement blocks: yes/no checks such as \"the target is prone\"." }
Block.RegisterGroup{ id = "numbers", text = "Numbers", color = "#357a4d", glyph = "plus-minus", order = 170, desc = "Value pieces." }
Block.RegisterGroup{ id = "display", text = "Display", color = "#6b6258", glyph = "eye", order = 200, desc = "Card text the game does not apply." }
Block.RegisterGroup{ id = "advanced", text = "Advanced", color = "#5b564e", glyph = "gear-six-fill", order = 230, desc = "Records no block shows." }
--Header lines never move and have no glyph.
Block.RegisterGroup{ id = "header", text = "Header lines", color = "#3b4757", order = 240, desc = "Fixed \"what it is\" lines." }
