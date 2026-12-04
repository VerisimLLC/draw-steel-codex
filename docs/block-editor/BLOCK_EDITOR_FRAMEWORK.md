# Block editors across the codex: framework design brief

Status: **DRAFT.** D1-D10 and Q1 decided (see the ledger). States decided too. Still open: copy, accessibility, performance and regression surface (section 6). This is the single source of truth for taking the block
design (the ability editor and class builder prototypes in `ui-mockup/`) to every content
editor, and for how a block is registered. Decisions are recorded in the ledger at the end as
they are made.

Visual proposal (design canvas):
https://claude.ai/artifact/EVBBnZeXhqhkUtQ63guRYr. It has 10 artboards:
- which editors get blocks
- the registration anatomy
- mockups of the Subclass, Title, Perk, Complication, Ancestry, Kit, Ongoing effect and
  Treasure editors

> **Revised 2026-11-24** after the coding review in [`BLOCK_EDITOR_CODING_PLAN.md`](BLOCK_EDITOR_CODING_PLAN.md).
> D1 (where a modifier's block lives), Q2 (claims replace first match), Q1 (author-chosen combining),
> the choice registry, the feature layer and the roll-option storage changed; see the last rows of the
> decision ledger. Where a section below disagrees with the ledger, the ledger wins.

## 1. Frame

- **Problem:** content is authored through hand-built forms, one per behaviour and modifier,
  so authors have to know the engine. The block prototypes fix that, but only for abilities
  and classes, and only as one-off code.
- **Who it's for:**
  - The **set-and-forget author**, a designer making a title or perk, wants to read and write
    plain sentences.
  - The **power author**, a developer porting a class, still needs every engine field. "More
    settings" and the old form keep that path.
- **Done means:**
  - Every feature-bearing editor uses the same blocks, from one registry.
  - A new behaviour or modifier gets a block by declaring it on its own registration. No
    editor changes.
  - The old form stays reachable as the fallback.
- **Standing decisions carried in from earlier work:**
  - Logic is the early-exit wrapper.
  - Roll options say "Offered when" (`displayCondition`) and "Automatically selected"
    (`activationCondition`, `1` when always).
  - Test pickers lead with Combine and are then ordered by use.
  - Hover text says what a block does, with no counts and no notes.
  - One-off blocks go in a Unique group.
  - The old Modify Power Roll editor stays as a backup.
  - Prototypes only: no engine edits until a design is signed off.

## 2. Evidence (anchors in the codex)

### Where blocks plug in
Almost every content editor ends in four shared pieces:

| Piece | Code | Used by |
|---|---|---|
| A. Feature list | `ClassLevel:CreateEditor`, `Draw Steel UI/DSClassEditor.lua:906` | classes, subclasses, and every one-list record: titles (`Titles.lua:238`), perks (`Feat.lua:279`), complications, creature templates, ancestries (`RaceEditor.lua:352`), careers, kits, culture aspects, global rules, feature prefabs |
| B. One feature | `CharacterFeature:EditorPanel`, `DMHub Game Rules/CharacterFeature.lua:432` | ongoing effects, condition riders, conditions, environmental keywords, monster traits; item features via `ListEditor` (`:1332`) |
| C. Modifier forms | `CharacterModifier.TypeInfo[id].createEditor`, dispatched at `CharacterFeature.lua:562-594` | everything in A and B; 62 types |
| D. Ability behaviours | `ActivatedAbilityBehavior:EditorItems`, 96 overrides | abilities everywhere: kits, items, monsters, malice, standard abilities |

How much each editor would gain:

| Benefit | Editors |
|---|---|
| High | subclasses (45 records, 791 modifiers), ongoing effects (1,057 / 1,502), condition riders (103 / 118), complications (100 / 208), creature templates (36 / 277), titles (63 / 168), ancestries (12 / 138), perks (55 / 42), the importer ability tables (207 abilities) |
| Medium | careers (mostly choices), global rules, kits (a stat form plus a list), culture aspects, conditions, treasures (a form plus features and an ability), monsters (a stat block plus features and abilities), monster traits |
| Stay as forms | cultures, deities and domains, downtime activities, reference tables (skills, languages, resources...). Montage tests and negotiators are already retired. |

### What registration provides today
- **Behaviours.** `ActivatedAbility.RegisterType{...}` stores its args table as given
  (`ActivatedAbility.lua:672-698`), so **extra keys survive**. 99 types are registered. Each
  behaviour's editor is imperative `EditorItems` on its class, with no field schema. `canHaveDC`
  is declared but never read.
- **Modifiers.** `CharacterModifier.RegisterType(id, text)` stores only `{id, text}`
  (`CharacterModifier.lua:108`). Behaviour lives in the untyped table `TypeInfo[id]`
  (`:433`), which takes about 60 hook keys and is open to more.
- **Metadata is split across four places and three keys:**
  - the registration (by id);
  - `BEHAVIOR_METADATA` and `MODIFIER_METADATA`, local tables in the new ability editor's
    pickers (by id; `AbilityEditorBehaviorPicker.lua:45`, `AbilityEditorModifierPicker.lua:71`);
  - `GoblinScriptProse.behaviourProse` (by **typeName**: 41 templates,
    `DMHub Utils/GoblinScriptProse.lua:2174`);
  - `TypeInfo.autoDescribe` (8 modifier types).
- **Formula slot docs already have a shape:** `gui.GoblinScriptInput{documentation={help,
  output, subject, symbols, examples}}`, with 147 call sites.
- **Field schema precedent:** `PuzzleField` (`DocumentSystem/PuzzleFramework.lua:12-22`) with
  `FieldControl` (`RichPuzzle.lua:859`). Its types are text, multiline, number, toggle,
  choice, image and custom, with `visible()` predicates. MapScript `params` is a second
  example.
- **No compile or read-back layer exists:** today's editors write straight into the record.
- **Cards never use generated prose:** Draw Steel cards show only authored text.

### The prototypes
- **Ability editor:** a block's parts are spread over four `switch` statements (render,
  compile, prose, import) plus a one-off importer.
- **Class builder:** keeps each block in one object (`SENT`: label, desc, group, make,
  render, prose, compile), but has no read-back.
- Both prove the user-facing design. Neither is the registry.

## 3. Decision map

| # | Decision | Options | Recommendation |
|---|---|---|---|
| D1 | **Where a block is declared** | (a) a `block = {...}` key on the type's existing registration; (b) a separate block table keyed by id, like today's picker metadata; (c) data files (JSON/YAML) read by Lua and the prototypes | **(a)**. One place per type, found where the behaviour is written, and it survives re-registration. (b) repeats today's split. (c) cannot hold prose and read-back functions. |
| D2 | **How slots bind to the record** | (a) declarative: each slot names a `field`, so saving and reading back come free; (b) each block writes `compile`/`parse` functions; (c) (a) by default, with `read`/`write` overrides | **(c)**. Most types map field-for-field. The rest (power modifier's activation, nested choices) need code, and only there. |
| D3 | **Prose** | (a) the sentence template is the prose, with slot words filled in; (b) a `prose(record, words)` function per block; (c) (a) by default, (b) when the template can't say it | **(c)**. Formula slots use the existing GoblinScript-to-English renderer. Verb agreement comes from `{take|takes}` in the template, so one sentence works for "you" and "the target". The 41 `behaviourProse` templates move onto their blocks. |
| D4 | **Fields no slot claims** | (a) drop them; (b) keep them untouched and show "Advanced editor (N)", which opens today's form; (c) refuse to show the block | **(b)**. Round-trip safety, plus the old editor as the backup you asked for. |
| D5 | **Types with no block yet** | (a) hide them; (b) a grey generic block named from the registration that opens its form | **(b)**. This is what the ability editor does now. Adding `block` later upgrades the type everywhere. |
| D6 | **Editors as hosts** | (a) each editor builds its own page around a shared stack widget; (b) `BlockEditor.RegisterHost{record, header, stacks}` declares fixed rows and stacks, and the framework builds the page | **(b)** for the feature-list editors (A, B). Bespoke editors (items, monsters) mount the shared stack widget inside their own form. |
| D7 | **Point of view** | per block; or per host ("you" for features, "the creature" for effects, "the target" in abilities) | **Per host.** The same block reads right in every editor. |
| D8 | **Block families** | modifier, choice (`CharacterChoice.RegisterChoice`), step (behaviours), logic wrappers, recipes | Hosts list the families they accept. The shelf, search and Unique group are built from the registry. |
| D9 | **The prototypes during the transition** | hand-kept copies; or a generator that exports the Lua registry to JSON for the HTML prototypes | **Generator**, so the prototypes test the real registrations. |
| D10 | **Phasing** | see section 5 | |

The remaining categories (states, copy, accessibility, performance, regression surface) are
listed in section 6 and will be worked one at a time after D1-D3.

## 4. Proposed registration API (follows the D1-D5 recommendations)

> **Superseded in part (ledger, 2026-11-26):** registries live on `Block` in `DMHub Utils/Block.lua`,
> declared beside the game types, and a modifier's block goes inside its `TypeInfo` table (D1
> corrected). See the implementation plan, sections 2 and 6, for the current API.

```lua
-- Modifiers: RegisterType gains an optional third argument; the same table is merged into TypeInfo.
CharacterModifier.RegisterType("attribute", "Modify Attribute", {
    block = {
        label    = "Change a stat",                     -- shelf tile and search
        group    = "stats",                             -- shelf group
        desc     = "Raise, lower or set one of the hero's numbers.",  -- hover text
        sentence = "Your {attribute} {operation} {value}",
        slots = {
            attribute = Block.Choice{ field = "attribute", from = "attributes" },
            operation = Block.Choice{ field = "operation", options = {
                { "add", "increases by" }, { "set", "becomes" },
                { "max", "is at least" },  { "min", "is at most" } } },
            value     = Block.Formula{ field = "value", output = "number",
                docs = { help = "How much to change it by.",
                         examples = { { "Level", "Your level." } } } },
        },
        -- optional: prose(record, words), read(record) -> slot values, write(values, record),
        --           check(record, report), children = { field = "...", families = {...} }
    },
})

-- Behaviours: the same `block` key on the existing registration table.
ActivatedAbility.RegisterType{
    id = "fall", text = "Fall",
    createBehavior = function() return ActivatedAbilityFallBehavior.new{} end,
    block = {
        label = "Fall", group = "move",
        desc  = "Makes the targets fall if nothing is holding them up.",
        sentence = "{applyto} {fall|falls}{stopFlying}",
        slots = {
            applyto    = Block.Who{ field = "applyto" },
            stopFlying = Block.Toggle{ field = "stopFlying", on = ", stopping flight first", off = "" },
        },
    },
}

-- Editors: declare a host; the framework builds header rows, stacks, shelf, status and preview.
BlockEditor.RegisterHost{
    id = "title", record = "Title",
    header = { "echelon", "prerequisite" },
    stacks = { { field = "modifierInfo", families = { "modifier", "choice" } } },
    pointOfView = "you",
}
```

**Slot types** reuse the `PuzzleField` vocabulary and add the block-specific ones:

| Slot type | What it is |
|---|---|
| Text | free text |
| Number | a plain number |
| Toggle | on or off |
| Choice | one of a list, either `options` or `from` a table |
| Many | several of a list |
| Formula | a number or formula, with docs (the GoblinScriptInput shape) |
| Test | a Logic test chip, with a context that sets which tests it offers |
| Ref | a compendium search: effect, ability, item or condition |
| Who | a creature role |
| Blocks | a list of child blocks, for wrappers and choice options |

**Read-back is free for declared fields.** Opening a saved record fills each slot from its
`field`. Anything unclaimed is shown as "Advanced editor (N)" and saved back unchanged (D4).

**Worked examples from the Block Copy sheet** (each kind of row as a declaration, using the real
field names): `ui-mockup/block-copy/REGISTRY_EXAMPLES.md`.

## 4a. Slot mapping, worked through (D2)

A slot is one underlined word or chip in a block. **Mapping** says where its value lives in
the saved record. There are three levels. Most types only need the first.

### Level 1: a slot names a field

```lua
value = Block.Formula{ field = "value" }
```

- **Reading:** opening a saved record puts `record.value` in the slot.
- **Saving:** writes the slot back to `record.value`.

That is all. The attribute modifier, and most behaviours (`applyto`, `stopFlying`,
`damageType`...), need nothing else. A `field` can be a path into a nested table, such as
`field = "momentaryEffect.name"`.

### Level 2: a slot converts its value

The record stores the value in a different shape from the one the slot shows. A slot can name
a built-in **form**, or give `get`/`set`:

```lua
-- Keywords are stored as a set ({ Weapon = true }); the slot shows a list ("Weapon").
keywords = Block.Many{ field = "keywords", from = "abilityKeywords", form = "set" },

-- A small custom conversion: the slot shows a whole number, the record stores text.
radius = Block.Number{ field = "radius",
    get = function(stored) return tonumber(stored) or 1 end,
    set = function(value) return tostring(value) end },
```

- **Built-in forms:**
  - `set`: a table of `true` values.
  - `list`: an array.
  - `csv`: comma-separated text.
  - `bool01`: `1`/`0`.
- **When to use get/set:** when one slot maps to one field, but needs converting.

### Level 3: the block reads and writes the record itself

Some blocks don't map slot-for-field: one slot sets several fields, or several fields make one
slot. For these the block gives `read(record)`, which returns the slot values, and
`write(values, record)`. The roll modifier's **Automatically selected** line is the real
example:

```lua
-- "Automatically selected" is one slot, but the engine stores it across three fields.
read = function(rec)
    local v = { offer = rec.displayCondition }
    if rec.resourceCostType and rec.resourceCostType ~= "none" then
        v.selected = "cost"; v.costN = rec.resourceCostAmount; v.costRes = rec.resourceCostType
    elseif rec.activationCondition == true or rec.activationCondition == "1" then
        v.selected = "always"
    elseif rec.activationCondition == false or rec.activationCondition == "" then
        v.selected = "never"
    elseif rec.activationCondition == rec.displayCondition then
        v.selected = "always"          -- the same test written twice: offered already decides it
    else
        v.selected = "when"; v.tick = rec.activationCondition
    end
    if type(rec.activationAfterRoll) == "string" then
        return nil                     -- after-the-roll options: the block can't show these
    end
    return v
end,
write = function(v, rec)
    rec.displayCondition    = v.offer or ""
    rec.activationCondition = (v.selected == "when" and v.tick)
                           or (v.selected == "never" and false) or "1"
    if v.selected == "cost" then rec.resourceCostType = v.costRes; rec.resourceCostAmount = v.costN end
end,
```

### Rules every level follows

1. **Unclaimed fields are kept.** Any field no slot (or `read`) claims is copied through
   unchanged on save and counted in "Advanced editor (N)", which opens today's form.
2. **`read` may refuse.** If `read` returns `nil` (as above, for after-the-roll options), the
   record opens as the grey generic block with today's form. Nothing is lost or guessed.
3. **Round trip is tested, not trusted.** Saving a block you didn't touch must give back the
   same record. A registry check runs every compendium record of each type through
   `read`→`write` and lists any that change, the same way the prototype polls did (45/45,
   60/60, 1,148/1,148).
   - This is how a type earns its block.
   - It also caught a real case: Berserker's *Primordial Strength* stores the same test in
     both `displayCondition` and `activationCondition`. That reads as "Offered when [the
     target is an object] / Automatically selected always". Saving it unchanged must keep
     both fields as they were, so the check compares field by field, not by meaning.

## 4b. Writing prose (D3)

Prose is the book wording, shown on the card and in the preview. There are three levels, and
again most types only need the first.

### Level 1: the sentence is the prose

The block's `sentence` is filled in with each slot's words:
- a Choice uses its option label;
- a Formula is turned into English by the existing GoblinScript renderer, so `Might*2` reads
  "twice your Might";
- a Ref uses the compendium name;
- a Test uses its book wording;
- a Who uses the host's point of view.

`{take|takes}` picks the verb that agrees with the subject: "you take", "the target takes".

```lua
sentence = "{applyto} {take|takes} {amount} {damageType} damage",
-- ability host:  "The target takes 2d6 + Might fire damage."
-- effect host:   "The creature takes 5 fire damage."
```

### Level 2: separate book wording

When the block's words are fine for editing but the book says it differently, give a `prose`
template next to the `sentence`:

```lua
sentence = "Your {attribute} {operation} {value}",                  -- in the editor
prose    = "Your {attribute} maximum {operation} {value}",          -- on the card, for Stamina
```

### Level 3: a prose function

For wording that depends on the values (a sign, a count, a list), the block gives
`prose(record, w)`. `w` is a small helper so the function never builds English by hand:

| Helper | Gives |
|---|---|
| `w.slot("amount")` | the slot's words, the same as the template would use |
| `w.subject()` / `w.verb("gain", "gains")` | "you" / "the creature"; the agreeing verb |
| `w.formula(text)` | a formula in English ("twice your Might") |
| `w.count(n, "square", "squares")` | "1 square", "3 squares" |
| `w.list({...}, "and")` | "acid, cold and fire" |
| `w.test(node)` | a test's book wording ("the target is winded") |

Return a string, or `nil` to fall back to the template.

Real example, the resistance modifier: one record can hold a list of entries, and each entry is
immunity, or weakness when its number is negative.

```lua
prose = function(rec, w)
    local immune, weak = {}, {}
    for _, e in ipairs(rec.resistances or {}) do
        local n = tonumber(e.dr)
        if n and n < 0 then weak[#weak+1] = { e.damageType, w.formula(-n) }
        else immune[#immune+1] = { e.damageType, w.formula(e.dr) } end
    end
    local parts = {}
    -- Entries with the same amount share one phrase: "acid, cold and fire immunity equal to twice your Might".
    for amount, types in pairs(w.groupBy(immune, 2, 1)) do
        parts[#parts+1] = w.list(types, "and") .. " immunity " .. amount
    end
    for amount, types in pairs(w.groupBy(weak, 2, 1)) do
        parts[#parts+1] = w.list(types, "and") .. " weakness " .. amount
    end
    return w.subject() .. " " .. w.verb("have", "has") .. " " .. w.list(parts, "and") .. "."
end,
```

A record with acid and fire entries at `Might*2` reads: "You have acid and fire immunity equal to
twice your Might."

Berserker's *Chaos Incarnate* is stored differently: 7 separate resistance modifiers, one damage
type each, all `Might*2`. Each one alone reads "You have acid immunity equal to twice your
Might." They are not merged (Q1, decided): for the book's single sentence, the author writes it in the
feature's text.

### Where today's prose goes

- **`GoblinScriptProse.behaviourProse`:** the 41 templates (keyed by typeName) move onto their
  behaviours' `block.prose`. `RenderBehaviour` keeps its fallback chain, so anything not yet
  moved still reads the same.
- **`autoDescribe`:** the 8 modifier types that have it become `block.prose`. The old hook
  calls the new one until it is removed.

## 5. Phasing (proposal)

> **Superseded (ledger, 2026-11-26):** the build order is the ability editor (UI, then blocks), then the
> triggered editor, then classes and subclasses. See the implementation plan, section 7.

1. **Registry and host framework, plus the modifier blocks the class builder already has.**
   Hosts: the A editors (titles, perks, complications, ancestries, careers, creature
   templates, global rules), then subclasses and classes.
2. **One-feature hosts (B):** ongoing effects, condition riders, conditions, monster traits.
3. **Ability behaviour blocks (D):** the 22 built blocks first, then the long tail. The
   `behaviourProse` templates move onto their blocks.
4. **Shared stack inside bespoke editors:** kits, treasures, monsters.

## 6. Still to decide (after D1-D3)

- ~~**Q1:** should a feature's prose merge neighbouring blocks that read alike?~~ **Decided:
  no** (see the ledger). Each block reads as its own sentence. An author who wants the book's
  combined sentence writes it in the feature's text, which replaces the generated wording.

- ~~**States**~~: decided (see the ledger and section 6a).
- **Copy:** in review. The manifest is the "Block Copy" sheet,
  https://claude.ai/artifact/UAaxnYmKrca6f8Rh3BezgR (source CSV and scripts in
  `ui-mockup/block-copy/`). It has 184 rows:
  - 99 ability behaviours;
  - 61 modifier types;
  - 5 choice and Logic blocks;
  - 10 ability-editor blocks that have no engine type of their own.

  Columns: label, hover text, block sentence, book prose, group, status, engine name, the new
  editor's own description, and notes. 28 engine types already have blocks (15 behaviours, 13
  modifiers); 125 still need wording (78 behaviours, 47 modifiers).
- ~~**Q2: one type, several blocks**~~ **Decided** (see the ledger). Some types already appear as more than one block:
  - `attribute` is Change a stat, Movement type, You ignore / can't... and Raise a
    characteristic;
  - `power` is Edge or bane on rolls, Rolls against you, Extra damage, Change the outcome and
    Change potency.

  So a type's `block` needs to allow a list of blocks, each with a `match(record)` that says
  which block reads a given saved record.
- **Accessibility:**
  - every drag needs a click path;
  - colour is never the only signal, since groups also have names;
  - keyboard order.
- **Performance:** a stack with 30+ blocks (Chaos Incarnate has 7 resistances), and
  rebuild-on-change.
- **Regression surface:** list every capability of today's forms and where it lands. "More
  settings" is the catch-all.

## 6b. Power roll modifiers: what the blocks cover (Q3, decided)

The `power` modifier ("Modify Power Rolls", `Draw Steel Core Rules/MCDModifyPowerRolls.lua`)
can do far more than the five roll blocks show. The compendium has 1,394 power modifiers.
**727 (52%) can be shown fully by today's five blocks.** The rest would open in the advanced
editor.

| What the modifier does | Records | A block today? |
|---|---:|---|
| edge, bane, double edge, double bane | 623 | yes: Edge or bane on rolls; Rolls against you |
| extra damage, with a damage type | 200 | yes: Extra damage |
| fires a trigger when chosen ("Edit Trigger") | 136 | **no** |
| halve, double or remove the damage (multiplier) | 87 | **no** |
| add text to a tier | 77 | **no** |
| a characteristic, for tests ("tests using Might") | 73 | **no** |
| change the damage type | 62 | **no** |
| change potency | 58 | yes: Change potency |
| fixed outcome (tier 3, not tier 1, tier up or down...) | 67 | yes: Change the outcome |
| change the target | 41 | **no** |
| remove or ignore edges and banes, edge to bane | 48 | **no** (the modtypes exist; the block doesn't offer them) |
| replace text in a tier | 37 | **no** |
| only when the roll has an edge or bane, or has surges (`rollRequirement`) | 32 | **no** |
| characteristic adjustments | 32 | **no** |
| gain surges (can be kept; surge damage type) | 29 | **no** |
| a trigger that runs before the ability | 28 | **no** |
| also applies to free strikes | 27 | **no** |
| +1 / +2 / +3 / -1... to the roll | 18 | **no** |
| append to or replace the roll | 26 | **no** |
| other rolls: all rolls, project, opposed, resistance, fishing | 97 | **no** (only ability rolls, tests and rolls against you) |
| arm an effect; roll twice; suppress effects; shields; after-the-roll | about 40 | **no** |

Decided: add these to the `power` type's block list (rows marked Proposed in the Block Copy sheet).
1. **Gain surges:** "You gain [2] surges [that can be kept]".
2. **Change the damage:** "The damage is [halved / doubled / removed]", and "[fire] damage
   becomes [cold]".
3. **Change a tier's text:** "Tier [3] also [adds: ...] / [replaces '...' with '...']".
4. **Also trigger:** "When chosen, also [a triggered ability]", using the Ability slot.
5. **Wider existing blocks:**
   - Edge or bane adds remove, ignore and conversion options, and +1/+2/+3 to the roll.
   - Its roll choice adds all rolls, opposed tests, resistance rolls and project rolls.
   - Tests can name a characteristic.
6. **Two more Offered when tests and a toggle:** "The roll has an edge / a bane / surges", which
   is `rollRequirement`; and "also on free strikes".

With these, **about 1,215 (87%)** are shown fully. These stay in the advanced editor:
- change target (41);
- adjustments (32);
- trigger-before (28);
- arm effect (20);
- the after-roll and other rare fields.

## 6a. States (decided)

| State | What the author sees | Copy |
|---|---|---|
| Empty stack | Only the add button; no instructions or hint text | "+ add a feature" (block stacks inside a feature: "+ add a block") |
| A record that can't be read back | A grey block holding the record, with a button to the old form; no reason given | "Make changes in the advanced editor" |
| Two people saved the same record | Last save wins, as today; the second saver is told and chooses | "Someone else saved this while you were editing." Buttons "Reload theirs" / "Keep mine" |
| A block whose type no longer exists | A grey block that keeps its saved data; flagged in Status | "Unknown block ([id])" |

The empty stack still counts in Status as "doesn't do anything yet", as the class builder does
today. "Advanced editor" is the name for today's form everywhere (it replaces "More settings
(N)" from D4, which now reads "Advanced editor (N)").

## Decision ledger

| Date | Decision | Why |
|---|---|---|
| 2026-11-23 | **D1: a block is declared with a `block = {...}` key on the type's existing registration** (`ActivatedAbility.RegisterType`, `CharacterModifier.RegisterType`/`TypeInfo`, `CharacterChoice.RegisterChoice`) | Use what already exists: one place per type, beside the code that runs it. Separate tables would repeat today's split metadata. |
| 2026-11-23 | **D2: slots name the field they save to.** A slot can convert with a `form` or `get`/`set`; a block writes `read`/`write` only when slots and fields don't line up. | Most types map field-for-field and get saving and read-back for free. Code is needed only for the hard cases (roll options). |
| 2026-11-23 | **D3: the sentence is the prose.** An optional `prose` template covers different book wording; a `prose(record, w)` function covers value-dependent wording. | One declaration gives both the block and the card. The `behaviourProse` templates and `autoDescribe` move onto their blocks. |
| 2026-11-23 | **D4: unclaimed fields are kept unchanged** and shown as "Advanced editor (N)", which opens today's form. `read` may refuse a record it can't show. | Round-trip safety. The old editor stays as the backup. |
| 2026-11-23 | **D5: a type with no block appears as a grey generic block** named from its registration, opening its current form. | Nothing disappears. Adding `block` later upgrades it everywhere. |
| 2026-11-23 | **D6: editors register a host** (`BlockEditor.RegisterHost{record, header, stacks}`). Bespoke editors (items, monsters) embed the shared stack in their own form. | One framework builds the feature-list editors; no per-editor block code. |
| 2026-11-23 | **D7: point of view is set per host** ("you" in features, "the creature" in effects, "the target" in abilities). | The same block reads correctly in every editor. |
| 2026-11-23 | **D8: block families** are modifier, choice, step, logic and recipe. Each host lists the families it accepts; the shelf, search and Unique group are built from the registry. | One shelf system, filtered per editor. |
| 2026-11-23 | **D9: a script exports the Lua registry to JSON for the HTML prototypes.** | The prototypes test the real registrations, not hand copies. |
| 2026-11-23 | **D10: phasing.** (1) Registry plus the one-list editors, then subclasses and classes; (2) one-feature editors; (3) ability steps; (4) the shared stack in kits, treasures and monsters. | Biggest reach first, through the shared pieces A and B. |
| 2026-11-23 | **Q1: similar statements are not merged.** Each block is its own sentence; an author writes a combined sentence in the feature text. | Keeps prose predictable, with no hidden rewriting. The author stays in control. |
| 2026-11-23 | **States** (section 6a): an empty stack shows only "+ add a feature"; a record blocks can't show says "Make changes in the advanced editor"; on a conflicting save, last save wins with "Reload theirs / Keep mine"; a removed type shows "Unknown block (id)" and keeps its data. | No directions or justifications in the UI. The author gets the action, not an explanation. Nothing is silently changed or lost. |
| 2026-11-23 | **Q2: one type, several blocks.** A registration may give `blocks = { ... }`, a list; each block has a `match(record)`, and the first that matches opens a saved record (specific blocks first, a catch-all last). A record no block matches opens in the advanced editor. | `attribute` is 4 blocks and `power` is 5 today. Shared lines (Offered when / Automatically selected) are one included group. See `ui-mockup/block-copy/REGISTRY_EXAMPLES.md` sections 4-5. |
| 2026-11-23 | **Q3: power roll blocks widened.** New blocks: Gain surges, Change the damage, Change a tier's text, Also trigger. Edge or bane on rolls gains remove, ignore and convert options, +1/+2/+3, more roll types and tests by characteristic. The shared lines gain "the roll has an edge / a bane / surges" and "also on free strikes". | Raises fully shown power modifiers from 727 to about 1,215 of 1,394. Change target, adjustments, trigger-before and arm effect stay in the advanced editor for now. |
| 2026-11-24 | **Performance:** the framework redraws only the block that changed, and is tested against the largest real features. | Agreed. |
| 2026-11-24 | **Defaults adopted to cut review load** (the reviewer can reopen any of them): change target stays in the advanced editor; accessibility rules for every editor (every drag has a click path, colour is never the only signal, keyboard order runs left to right through the slots); "what we might lose" is checked per editor when its phase starts. Wording for the remaining types is drafted by Claude, and the reviewer checks it rather than writing it. | The reviewer asked for fewer separate things to review. |
| 2026-11-24 | **D1 corrected: a modifier's block goes inside its `TypeInfo` table**, not as a third argument to `CharacterModifier.RegisterType`. Ability behaviours keep `block` on `ActivatedAbility.RegisterType` as decided. | Every modifier type calls `RegisterType(id, text)` and then assigns a whole new `TypeInfo.<id> = {...}` table (e.g. `power`: `MCDModifyPowerRolls.lua:179`, `:481`), which would wipe anything added at registration. `RegisterType` needs no change. (`BLOCK_EDITOR_CODING_PLAN.md` section 2.2.) |
| 2026-11-24 | **Q2 replaced: blocks claim fields.** Each block lists the record fields it claims. A saved record opens as the block that claims its fields; when several blocks of one type match (e.g. a `power` record with an edge, extra damage and surges), it opens as one combined block. Fields no block claims still go to "Advanced editor (N)". | "First match wins" would open a combined power record as just "Edge" and push the rest to the advanced editor. Agreed by the owner. |
| 2026-11-24 | **Q1 refined: combining is the author's choice, declared on the type.** Nothing merges on its own, but a type may declare `combine = { shared, key, conflict }` and its blocks `part = {...}`, so the author can press Combine (class builder, section 27 of the proposal). The editor knows no type by name. | The prototype's combined roll change was editor code in nine places; it becomes a registration hook. |
| 2026-11-24 | **The choice registry moves to the rules layer.** `CharacterChoice.RegisterChoice` moves from `Draw Steel UI/DSClassEditor.lua:3-7` to `DMHub Game Rules/Class.lua`, with a public accessor and a `create(ctx)` per choice. The seven built-in choices (including perks) are registered through it. | Today the registry is file-local to the class editor and the built-ins are hard-coded, so no other editor can read it. Agreed by the owner; it is the one change that touches today's class editor. |
| 2026-11-24 | **Hosts have a feature layer.** A class level holds features; modifiers live in `feature.modifiers`, and choices sit beside the feature. Hosts declare that layer explicitly. | The decided API assumed one level of stacks. |
| 2026-11-24 | **"Automatically selected" is stored as the engine stores it:** always = `true`, never = `false`, when = a formula. Read with `try_get`, since imported records may lack the field. | The earlier sketch saved "never" as always and "always" as `"1"` (`MCDModifyPowerRolls.lua:721`, `:1921`). |
| 2026-11-24 | **Saved modifiers with the exact same "Only if" condition reopen as one Logic block**; any difference in the condition text keeps them separate. | Agreed by the owner. |
| 2026-11-24 | **"Only if" is offered only on types that honour it.** Each modifier block declares `supportsFilter`; types that don't honour `filterCondition` either gain support or don't allow Logic around them, decided per type from `MODIFIER_FILTER_AUDIT.md`. | Some types skip the central filter (`Creature.lua:6593`, `CharacterModifier.lua:4311`). |
| 2026-11-24 | **The editor UI lives in a new `Block Editor` mod**, loaded after Draw Steel Core Rules. `Block.lua` (declarations, no `gui`) sits in `DMHub Utils`, so it loads before `CharacterModifier.lua`. The UI files may not name any modifier, behaviour or choice id; a CI grep checks it. | Keeps the "no type names in the editor" rule easy to police. The new mod must be created and ordered in the cloud. |
| 2026-11-24 | **Round trip by construction:** only slots the author changed are written; an unchanged block writes nothing. | A record opened and saved without edits stays identical, as well as passing the round-trip test. |
| 2026-11-25 | **Block colours are fixed**, not theme tokens: a block's colour says what kind of block it is, so a theme recolours the ground, cards, menus and shelf but never the blocks. Shelf blocks show their full colour. | Owner. |
| 2026-11-25 | **Shelf on the right** of the blocks at every width but a phone's, where it moves below. **Drop slots** are hidden at rest, dashed during a drag, and the one under the pointer opens to a block-sized "Drop here". | Owner: it minimises scrolling; drop targets must be apparent. |
| 2026-11-25 | **The ability card keeps the printed book's layout** (ruled header, diamond marks, tier marks, characteristic chip), with fixed paper and ink colours, as a new card panel rather than the game's tooltip. | Owner preferred the book-correct card. Superseded 2026-11-29 (the game's tooltip). |
| 2026-11-25 | **Gain lines:** the event menu lists the 9 events core classes use most, then "Build the trigger yourself...", which opens the triggered ability editor seeded from the line. **Spending surges** saves as the Use Resource trigger with `Resource = "Surges"` joined to the line's test. | Owner; engine commit ff10c001. |
| 2026-11-26 | **Every registry is data on `Block` (`DMHub Utils/Block.lua`), declared beside the game types**; the UI module only reads them (its one registration is `BlockEditor.RegisterSlotWidget`). Registries are keyed by id, re-registering replaces, and the editor gathers them when it opens. Hosts are declared beside their record types; there are no host-specific UI files. Supersedes D6's `BlockEditor.RegisterHost` and the Areas/Hosts files of the earlier plans. | Owner (decision 1 of the review). Adding a block, gain event, stat, test, group or host never edits the editor. |
| 2026-11-26 | **This ledger is authoritative.** The implementation plan follows it; `BLOCK_EDITOR_CODING_PLAN.md` is historical where it differs. | Owner (decision 2). Three documents had drifted apart. |
| 2026-11-26 | **One colour table, keyed by meaning, for both editors** (`BEStyles.BlockColors`, listed in the implementation plan section 13): every colour at least 5:1 under white text, and **every block and shelf row also shows its group's glyph** (a Phosphor mask the codex already ships), so colour is never the only cue. Same meaning, same colour in both editors. | Owner (decision 3), within what Lua can draw. Fixes the pink roll change (3.4:1) and the two prototypes' differing palettes. |
| 2026-11-26 | **Today's editor is called the Advanced editor** everywhere. | Owner (decision 4). |
| 2026-11-26 | **Undo and redo** work on the editor's model, one step per action and one stack across a class and its subclasses; dirty records upload whole records shortly after a change, on tab switch and on close; deletes are soft; other people's changes reload or offer "Reload theirs / Keep mine". Full plan: implementation plan section 12. | Owner (decision 5). |
| 2026-11-26 | **Keyboard:** mouse-first, with a focusable list of each block's words as the keyboard path, and an engine ask for focus on link words. | Owner (decision 6). The engine has no per-word focus. |
| 2026-11-26 | **Pickers: one entry per kind, never one per value.** The amount picker lists the kinds of amount with real examples (A number, A stat, A stat with math, More as you level, Depends on a test, A dice roll); the examples follow a searched stat; the stat, sign and numbers are changed on the block. | Owner. |
| 2026-11-26 | **Class page:** one tab per level, Slow start as one tab listing its four encounters; the class is the large tab and its subclasses are smaller pills in a labelled group; the combine button shows a chain icon. | Owner. |
| 2026-11-26 | **The `Block Editor` mod loads after Draw Steel UI and Draw Steel Ability Editor** (it embeds the triggered ability editor). Supersedes "after Draw Steel Core Rules" above. **Phasing (D10) is open** until the owner's phasing discussion. | Consistency fix. |
| 2026-11-26 | **Build order (replaces D10):** (0) skeleton, `Block.lua` with stub registrations and the in-app proofs; (1) the **ability editor UI**, with blocks from stub registrations; (2) **ability blocks** working, every core ability round-tripping; (3) the **triggered editor**, UI then logic; (4) **class and subclass**, embedding both; later titles, perks, kits, items, monsters. **Rollout:** each editor sits behind a developer setting until its records round-trip in the app, then becomes the Simple tab beside the Advanced editor. Details: implementation plan section 7. | Owner. The class builder embeds the ability and triggered editors, so they come first, and the shared pieces are built once. |
| 2026-11-26 | **Picking targets one at a time:** abilities with more than one target get a "Targets are: all together / one at a time, moving between them" row under Who it targets, saved as `sequentialTargeting` (ability design 4ae). Moving before or after an attack stays a Choose one when used block (4n). | Owner. |
| 2026-11-27 | **A block's sentence is one panel per word**, not one label with links: the engine shows a pointing-hand cursor over every label link and cannot light one word without moving the text, so each word (and each word of a slot) is its own small label in a wrapping row (`Block Editor/Slots.lua`). | Phase 2 audit: recorded as built. |
| 2026-11-27 | **Behaviour blocks are declared with `Block.RegisterBehaviorBlock{...}` right under the behaviour type** (in the type's own file), instead of a `block` key on `ActivatedAbility.RegisterType`. Blocks still live beside their types and the UI only reads the registry; `Block.RegisterSource` stays for types that want to hand blocks over later. | Phase 2 audit: recorded as built. |
| 2026-11-27 | **The UI names no game type or block id**, checked in CI (`tools/block_editor/check_ui.py`, workflow `block-editor.yml`). A host lists its own records (`records`) and names its own Advanced steps (`stepName`); the developer window opens the first host with a `demo`. | Phase 2 audit fix. |
| 2026-11-27 | **The editor sits behind the developer setting `blockeditor:enabled`** (developer settings, needs developer mode) until a record type round-trips. | Phase 2 audit fix. |
| 2026-11-27 | **Unsaved fields read as the game reads them**: the type's own default (`Block.FieldValue`), so an unsaved damage type is force, not untyped. A block's own `default` is only what a new block starts with. | Phase 2 audit fix. |
| 2026-11-27 | **Nothing an author adds is dropped silently**: stub blocks are off a real host's shelf, a part of a tier that saves as one segment takes one block (`BlockBody.max`), and a red check counts any added block that cannot be saved. | Phase 2 audit fix. |
| 2026-11-27 | **Clicking a text or number word edits it in place**: the word itself becomes editable where it sits, with no pop-up editor to go through. Words that pick from a list (choices) still need a menu; settle how those look when this is built. Planned for a later pass, not built yet. | Owner, after trying the editor in DMHub: opening a pop-up to change a word is harder than typing over it. |
| 2026-11-27 | **Choose one when used is a split block** (`BlockDecl.split`): a block whose options each hold steps. The options are Option blocks in its `options` body; their steps save flat into the list around it, tagged through the mode wrapper (`modesSelected`), and the options save as record fields (`modeList`, `multipleModes`, `chooseModeAfterTargeting`) through `ctx.result`. Opening gathers the first run of single-mode steps into their options; a step in every mode or in several ends the run, and those steps stay as "Only when used as" blocks. Steps saved before go back in the saved order when each option's own order is unchanged (only one option runs). | Owner asked for plain modes and variations together. |
| 2026-11-27 | **An option targets differently when it holds a "Targets differently" block** (its `targets` body, at most one), not through a switch on the option: the block carries the distance, range, count and target, and the option saves as an Ability Variation (`hasAbility`, `variation` with those fields and the option's steps, `resourceCost = "none"`). The saved `multipleModes` kind is kept (the game swaps a variation in under either kind); it becomes "variations" only when an option newly targets differently. | Design 4n, built. |
| 2026-11-27 | **Requirements are the ability's reasoned filters**: "Can only be used when" holds Requirement blocks, "Only if [test], otherwise the player is told: [reason]", saved as `reasonedFilters` ({formula, reason}). The game checks each one per target (a bare name is the target's, `Caster.X` is yours), so the block's help says so. A new requirement with no test is not saved. Built on host lists (`BlockHost.lists`): a list of blocks the host reads from and writes to one record field, written only when the author changed it. | Owner asked for add a requirement next. The target filter ("Only affects creatures who", `targetFilter`, 78 class abilities) is not built yet. |
| 2026-11-27 | **The target filter is a header row** under Who it targets: "Only affects a creature if [test]" (the design's card wording, 4y), saved as `targetFilter`. A filter that reads the same keeps its saved spelling; one saved as a formula table is shown and locked. | Owner asked for it after requirements; 79 class abilities use it. |
| 2026-11-27 | **In-place editing, built.** Clicking a text word, a number, a formula with no suggestions (tests, ranges), an amount that is a lone number, a tier amount that has a value, or the number or formula part of an amount turns that slot's words into a text box where they sit (`BESlots` `_editInPlace`), its text selected. Enter or clicking away saves it as one undo step; Escape restores the words (the box takes Escape above the editor window). Long text gets a full-width wrapping box. Choices, stats, keywords and an empty amount's kinds still open menus. This replaces plan 10.1's "small popup at the word". | Owner feedback after trying the editor. |
| 2026-11-27 | **Drop slots follow the pointer by halves.** While dragging, the innermost list under the pointer that the block fits takes the drop, and the gap is chosen by which half of a block the pointer is over (top half: before it; bottom half: after it), as plan section 10.1 asked ("pointer against block midpoints"). The pointer is read from the window (`mousePoint`), not the ghost. The page is held still while slots open and close (the scroll position is a fraction, so a taller page moved everything under the pointer); auto-scroll runs in a thin band at the column's edges at a fixed speed; a release re-checks the pointer, so letting go outside every list drops nothing. | Drop-slot precision, measured with virtual mouse drags in DMHub. |
| 2026-11-28 | **A lone number is typed in place, with a small "fx" button beside it** that opens the amount picker (the kinds of amount). | Owner, from the phase 2 audit (decision 1). |
| 2026-11-28 | **Saved option text shows on the card only when the ability has no description** (imported abilities already print their options there), as the prototype does. | Owner, audit decision 2. |
| 2026-11-28 | **Closing the window while someone else's change is waiting on "Use theirs / Keep mine" gives notice** and does not close or save until the author chooses. | Owner, audit decision 3. |
| 2026-11-28 | **Keep the section strip, make its selected mark follow scrolling, and lighten the section headers toward the prototype.** To revisit later. | Owner, audit decision 4. |
| 2026-11-28 | **Every list inside a block ends with an add row** ("+ add step", "+ add result", "+ add option", "+ targets differently"), hidden when the list is full. It offers the shelf blocks that fit that list, or adds the one that fits. The words come from the host (`BlockHost.addTexts`, by kind of list), so the UI names no game types. This is the click path into a chosen list (ledger 2026-11-24, "every drag has a click path"); a shelf-wide insertion cursor is still to come. | Audit item 11. |
| 2026-11-28 | **The card's distance and target follow the book**: the saved wording (`rangeTextOverride`, `targetTextOverride`) while those slots are as opened; otherwise "Self", "Melee 1", "Ranged 10", "3 burst"; "One creature", "Three enemies", "Each enemy in the area". | Audit item 20, design 4p. |
| 2026-11-28 | **The round trip covers every table and all monsters**, reported per group. The ability host lists the class tables first, then every other table (`dmhub.GetTableTypes`), then each monster asset's `innateActivatedAbilities`. Monsters are checked only: the window cannot save one yet (no table row is found, so the change stays waiting). | Wider round trip; plan section 7's phase 2 test, beyond the class content. |
| 2026-11-28 | **Test picker, phase 1.** Only if, requirements and the target filter are `testFormula` slots: the value stays the formula text, shown as words. Each part a registered test reads (`Block.ReadTest`; tests declared beside the ability host) shows as its words, its own words open the picker to replace it, its values change one at a time; "and" / "or" / "not" join parts (a menu switches or removes them); a part no test reads stays as its formula, typed in place. The picker: Combine tests first (keeping the test that is there), then groups by use, a search, and "Formula..." (design 4z). A change rewrites only that part, in the spelling it was written in. Phase 2 (remembered values, From <parent>, trigger events, the GoblinScript reference) is later. | Owner asked for the test picker; design 4c/4z/4ab. |
| 2026-11-29 | **The side panel shows the game's own ability tooltip** (`CreateAbilityTooltip`), drawn from the copy the editor would save, above the checks. The book-style card is kept only as the fallback when no record can be drawn (the demo). Replaces the 2026-11-25 row. | Owner, 2026-11-28: the preview should be what players see, not a second rendering. |
| 2026-11-29 | **Changeable words use Body Banks' dotted underline**: no fill and no text underline; a light outlined fill under the pointer or while a menu is open; a slot of several words is outlined as one piece. The in-place box is a dark inset with white text, as wide as the words it replaces. | Owner, 2026-11-28. |
| 2026-11-29 | **The Edit Ability window (both tabs) and the `/blockeditor` window move by the title bar, resize from any edge and minimize to a bar named after the ability.** `/blockeditor` is no longer modal. Shared helpers in `DMHub Core UI/DialogResize.lua`. **A "Simple ability editor (preview)" setting** (General, off by default, `blockeditor:simple`) turns on both the Simple tab and the movable Edit Ability window, with no developer mode needed; the developer setting still turns them on too, and still alone opens `/blockeditor`, `/blockroundtrip` and `/blockproofs`. With the setting off, Edit Ability stays the full-screen dialog with no Simple tab. | Owner, 2026-11-28 ("Whole window"); gating and an opt-in setting for the whole Simple editor, owner 2026-11-29. |
| 2026-11-29 | **Melee or ranged is read from the Melee / Ranged keyword first**, as the game's card does; switching the distance swaps the keyword. **The power roll's characteristic** offers Highest Characteristic (the default), each characteristic, "Might or Agility" lists, or a typed bonus ("2d10 + 2"). | Owner, 2026-11-28. |
| 2026-11-29 | **An upload checks the ability is still where it was in its entry** (by guid) before writing, looks it up again in that entry if it moved, and refuses if it is gone. **A save that fails the same way twice stops retrying** and shows as a red check ("Changes here cannot be saved..."), e.g. a monster ability, which stays check-only. | End of phase 2 audit, fixes 1 and 3. |
| 2026-11-29 | **The shelf follows the condensed design (ledger 2026-11-21) and the hover text is the prototype's (design 4x).** A host lists `shelfCommon` (the most-used blocks) and `shelfCategories` (every block by category, categories and blocks by compendium use: Power roll, Harm, Hinder, Abilities, Effects, Logic, Help, Create, Resources, Move, Display). The shelf shows a search, then Common (blocks that only go in other lists behind "+ Only inside other lists"), or "Adding to <list>" with only what fits while the cursor is in another kind of list, then every category as a compact row opening in place. Custom trigger moved to Abilities, Wait and Choose more targets to Logic, Surges to Help. Blocks with no prototype counterpart keep their own text. **Names follow the prototype's designed blocks** (Apply condition, Forced movement, Add to a condition, Use another ability, While this ability resolves, Remember a value, End conditions or effects, Gain surges, Create aura, Move a creature, Card text only, Deal damage in tiers); "Only if" keeps its name (the prototype's "Logic" is also the category), Potency drops the "(M < average)" example, and engine behaviours the prototype only showed by internal name keep ours (Wait, Summon, Fire a custom trigger, Choose more targets). | Owner, 2026-11-29: the shelf order, hover text and names should be the prototype's. |
| 2026-11-29 | **"Start from:" sits above What it is while the ability has no steps** (the prototype's starters): "Paste ability text..." (also the title bar's Paste text) reads book or statblock text into the name and cost, flavor, keywords and action, distance and target, a power roll with its tiers, and Effect paragraphs for the card; Strike, Ranged strike and Area attack fill the usual shape. Each is one undo step. **The usage limit reads as prose**: "has the keywords ...", then "and has no limit" or "and can only be used once per encounter". **Section headers are readable again**: bold 14px capitals in the text colour over a clear rule, as the Lua mockup draws them (replaces the lighter headers of 2026-11-28). | Owner, 2026-11-29. |
| 2026-11-29 | **The flavor and effect text are typed over on the side panel's tooltip** (the prototype's "click any line on the card"), so What it is drops its Flavor row. The host's `cardLines` names the lines (the slot each changes, how the tooltip draws it); the side panel finds them in the drawn tooltip, lights them under the pointer and swaps one for a text box on click (one undo step, Escape cancels). Empty ones read "+ flavor" on the card and "+ effect text" under it. **Any line of the card can be typed over** (same day): the name, kind of ability, keywords, action, distance and target wording (saved in the game's `rangeTextOverride` / `targetTextOverride`; emptied, the generated words come back), the power roll's characteristic, each tier's text (rebuilding that tier's blocks), the flavor and the effect text. **Start from is a section like the others** (header, hint, ordinary buttons), and the shelf's Common and All blocks sections fold. | Owner, 2026-11-29. |
| 2026-11-29 | **The amount and test pickers follow the prototype's picker**: a header (the box's name, a NUMBER / NUMBER OR DICE / TRUE / FALSE badge, a help line from the slot's `help`, "Now:", the search), a boxed "Who:" line from the slot's `who` (whose numbers a plain name reads: yours for amounts, the target's for target filters, requirements and Only if), rows of a coloured chip with its example beside it, group titles each with a line under it (a test's `groupHelp`, the prototype's words), a closing note, and "Type a formula instead" folded at the foot, checked as it is typed ("Use this formula" takes only one that reads). **Formula words are bold sans at 15** (were Courier 14), tier labels 14/12 and their column 100 wide. | Owner, 2026-11-29: the rules text was too small; mimic the prototype's formula dropdown. |
| 2026-11-30 | **Phase 3 design adopted** ([`PHASE3_DESIGN.md`](PHASE3_DESIGN.md), steps 1-7 built). **The trigger host claims the CharacterModifier** (`trigger` or `powertabletrigger`), not the `TriggeredAbility` inside it: a power roll trigger has no inner ability and the card sits beside the modifier. Both kinds open into one model; the triggered ability's Advanced editor reaches it through `options.owner`. Aura-embedded triggers keep their embedded editor. | A power roll trigger has no inner ability, so claiming the inner record could not cover both kinds. |
| 2026-11-30 | **Trigger events come from the engine** (`ds.triggers` source over `TriggeredAbility.triggers`, symbols copied), with Draw Steel words beside them; an event no word list knows still shows with the engine's text. | Events added by any mod appear without a Block Editor change. |
| 2026-11-30 | **Trigger conditions use scoped tests.** `Triggerer` and `Self` are **you**, the trigger's owner (`PowerTableTriggers.lua:450-470`); the triggering creature is `Subject.` in a triggered ability, and `Caster.` or `Target.` (by event) in a power roll trigger. A power roll trigger's condition sees only Caster, Target, Triggerer, Ability and Cast, so its picker offers no event values. "Only triggers if" is `conditionFormula` / `targetFilter`. | Checked in the engine: the prototype's `Triggerer.` for the triggering creature was wrong, and it borrowed event values a power roll trigger never gets. |
| 2026-11-30 | **"Change the roll" is its own section and list** (`rollChanges`), shown only on a power roll trigger, not steps in the top list. Its blocks stand for the roll modifier's fields; taking one away clears its fields. On a triggered ability the section is hidden, with the reason, and a roll change placed anyway is flagged and not saved. | They are fields of the roll modifier, not behaviours; a host list (like requirements) reads and writes them and keeps the steps honest. Differs from the prototype, which put them in the step list. |
| 2026-11-30 | **The author's choice of trigger kind, for now:** an opened trigger keeps its kind, and a new trigger's kind is the modifier type chosen in "+ Add Modifier" (Triggered Ability or Power Roll Trigger). The Simple editor does not switch between the two. **This sets aside, for phase 3, the 2026-11-21 rule** (`ABILITY_BLOCKS_DESIGN.md` section 7) that the author never picks and storage follows a "Change the roll" step; converting between the two kinds is step 9, later. | Switching a modifier's type under the feature editor showing it leaves that editor on the wrong form, and a power roll trigger cannot hold a triggered ability's steps without losing some. |
| 2026-11-30 | **A trigger's usage limit is written in all three places** the game and the Advanced editor read: the inner ability's `usageLimitOptions`, and the modifier's `resourceRefreshType` and `numCharges`. | The game reads the inner ability's; the Advanced editor shows and copies the modifier's. |
| 2026-11-30 | **Step 8, "This is an ability / a triggered ability", is decided** (designed and locked, **not built yet**) as in [`STEP8_KIND_SWITCH.md`](STEP8_KIND_SWITCH.md) (replaces the design note's "drop step 8"): two kinds only (a power roll trigger is not a third choice); any record can switch; in a feature's modifier list the modifier's type changes in place (`activated` <-> `trigger`), keeping both guids; a monster's ability list does not switch yet (shown, turned off, saying why). **R1:** a switch to a trigger keeps every ability field; a switch to an ability drops only the trigger's own parts (event, who and its range, condition, ask first), and trigger-only target types become "creatures you target", said before Save; usage limits move explicitly both ways. **R2:** a converted ability starts on "asks the player first" (`mandatory`). **R3:** a same-named card is reused; switching to an ability never removes a card another modifier still matches. **R4:** phase 1 switches ability <-> triggered ability only. Before Save the editor says what will change, and warns when other abilities use it by name or it has a category other pages pick from (a Signature or Heroic Ability stops being one: a triggered ability's category is always "Triggered Ability"; switching back starts as a plain "Ability"). Copy: `STEP8_KIND_SWITCH.md` section 7 (all rows signed off). | Heroes' abilities and triggers share feature modifier lists, so switching is a type change, not a move (draw-steel-data counts in the brief). |
| 2026-11-30 | **The Simple editor will save on Save, not as it goes** (decided, **not built yet**: today it writes as it goes, and the floating window uploads 2 seconds after the last change) (every Simple surface: the Simple tab, "Edit as blocks", the floating window). Save is highlighted with "Unsaved changes" while anything is pending ("Applied" inside the Edit Ability dialog: the dialog itself uploads nothing, the editor around it does, since the "Edit Ability" buttons pass it no save function, `CharacterModifier.lua:2125`); Ctrl+S saves. X, Escape, Close and the Advanced tab ask "Save your changes?" (Save / Discard Simple editor changes / Keep editing; Escape = Keep editing, Enter = Save). A close that cannot ask (the outer editor closing, a reload) keeps the edits (Delete removes the record, so there is nothing to keep): written into the record in the dialog, uploaded by the floating window. Undo works step by step until Save; a kind switch is applied on Save. On Save the live record is compared with what this editor last saw, and the conflict flow runs if someone else changed it. The Advanced tab is unchanged. **Replaces the 2-second upload of 2026-11-26** for the Simple editor; plan section 12 is updated. | Owner, 2026-11-30: a kind switch needs one moment to apply, and authors need a way to discard; matches the prototype's Done / Cancel. |
| 2026-11-30 | **Open, for the owner:** a Simple tab inside the power roll trigger's own modifier editor (today: the floating "Edit as blocks" window), and whether aura-embedded triggers are phase 3 or later. | `PHASE3_DESIGN.md` "Open questions". |
| 2026-12-03 | **No "Applied" wording: the mark after a Save always says "Saved"**, and the Save tooltip is the same everywhere. Replaces the "Applied" mark inside the Edit Ability dialog (2026-11-30 row above). Each Save in that dialog now fires `saved` to its opener; the hero sheet uploads at once, while the compendium and class editors still upload when their window closes. | Owner, 2026-12-03: users do not know the difference between applied and saved. |
