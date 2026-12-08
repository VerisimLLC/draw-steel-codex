--[[
 Block Editor: the "Simple" editors. A record (an ability, a triggered
 ability) is shown as a stack of coloured blocks, each one sentence with words
 the author can change, instead of a form. Today's form editor is called the
 Advanced editor everywhere.

 HOW IT FITS TOGETHER

 One controller panel (MainPanel.lua) holds the editing state (State.lua) and
 a host. Panels below it never change data themselves: they fire an event on
 the controller with FireControllerEvent, the controller changes the state,
 and one refresh event (BlockEditor.REFRESH_EVENT) goes back down the tree.
 On a refresh, redraw only the block that changed, never a whole stack.

 What blocks exist is not decided here. Blocks, hosts, colour groups and the
 rest are registered on the Block global (DMHub Utils/Block.lua), beside the
 game rules they describe. This folder only reads them, so it must never name
 a behaviour or modifier type id (tools/block_editor/check_ui.py checks).

 SAVING

 Nothing is written while the author edits. Save (or Ctrl+S) writes every
 changed record through the host's upload. A record whose save fails stays
 unsaved. Undo and redo work on the editor's own model, not on the record.

 FILES (BlockEditor.lua must load first)

 BlockEditor.lua      this file: constants, helpers, RegisterSlotWidget
 State.lua            BEState: the editing model, undo and redo, saving
 BlockEditorText.lua  every string the UI shows
 Styles.lua           BEStyles: sizes, styles, block colours and glyphs
 RecordCache.lua      BERecordCache: a record opened into blocks and saved back
 Slots.lua            BESlots: a block's sentence, one word panel per word
 BlockPanel.lua       BEBlockPanel: one placed block and the lists inside it
 Stack.lua            BEStack: a list of blocks, drop slots, dragging
 Shelf.lua            BEShelf: the column of blocks to add
 Page.lua             BEPage: the host's sections
 SidePanel.lua        BESidePanel: the checks and the book-style card
 MainPanel.lua        the controller and window, /blockeditor
 RoundTrip.lua        /blockroundtrip: every listed record saves back unchanged
 Main.lua             empty placeholder in the mod's file list
]]

local mod = dmhub.GetModLoading()

--- What the editor needs from where a record lives. The editor never writes
--- data itself: every save goes through upload.
--- @class BlockEditorHost
--- @field id string the Block host id, or "demo" for the developer window
--- @field canWrite fun(): boolean whether this user may change the record
--- @field upload fun(record: table|nil, model: BERecordModel): boolean|nil saves one model; record is the private copy it was opened from. False (or an error) leaves it unsaved
--- @field decl nil|BlockHost the Block.RegisterHost declaration the page is built from
--- @field track? fun(model: BERecordModel, record: table) names the live record a model saves into
--- @field changedElsewhere? fun(id: string): table|nil the record's newer version when someone else changed it since this editor last saw or wrote it
--- @field changedInPlace? fun(id: string): table|nil the live record when another editor changed it in place since this one last saw or wrote it (checked on Save)
--- @field adopt? fun(id: string, current: table) takes a newer version as the record this editor saves into

--- A game system's own examples for the amount and test pickers, given on its
--- host (pickerWords), so these generic pickers never name its rules. Each one
--- left out falls back to generic words that use only stats and Level.
--- @class BlockPickerWords
--- @field testValue? string the formula "Depends on a requirement" puts in ("2 when Level >= 3 else 1")
--- @field testExample? string how that formula reads, under the row ("2 from 3rd level, otherwise 1")
--- @field levelSearch? string more words that find "More as you level" in the amount search
--- @field amountSearch? string the amount picker's search box placeholder
--- @field testSearch? string the test picker's search box placeholder

--Host fields that only the Block Editor reads, added to the declarations in DMHub Utils/Block.lua.

--- @class BlockHost
--- @field pickerWords? BlockPickerWords the game system's examples in the amount and test pickers

--- @class BlockTemplates
--- @field pasteHelp? string the paste box's help line, naming what the game system reads from pasted text
--- @field pastePlaceholder? string the faint example text in the empty paste box

--- Where a shelf click adds: after a block (afterUid), or at the end of a list.
--- @class BECursor
--- @field ref BEListRef the list
--- @field kind string the kind of list ("step", "tier"), for what fits
--- @field afterUid? string the block it follows; the end of the list when nil
--- @field label? string the block's or list's name, for the shelf's hint

--- A control that edits one kind of slot.
--- @class BESlotWidget
--- @field kind string the BlockSlot kind it edits
--- @field create fun(args: table): Panel|nil builds the control (opened as a popup at the word)

--- @class BlockEditor
BlockEditor = {}

--- A hover handler that shows a tooltip above what it explains, so the pointer
--- does not cover it (the engine's default puts it right under the pointer). The
--- engine flips it below when there is no room above (the title bar's buttons).
--- Use it as `linger = function(element) BlockEditor.Tooltip(text)(element) end`.
--- @param text string
--- @return function
function BlockEditor.Tooltip(text)
    --gui.Tooltip returns nil only for nil args; these are never nil.
    local handler = gui.Tooltip{ text = text, valign = "top" }
    return handler --[[@as function]]
end

--The class on the controller panel; GetController looks for it.
BlockEditor.CONTROLLER_CLASS = "beController"

--The event the controller fires down its tree after any change.
BlockEditor.REFRESH_EVENT = "refreshEditorState"

--How many undo steps are kept.
BlockEditor.UNDO_LIMIT = 100

--The one switch for the whole editor (the Simple tab, the floating Edit Ability
--window, the commands). It only works in developer mode while the editor is a preview.
--The setting itself is declared in MainPanel.lua, after the text file its words are in.
BlockEditor.SETTING_ID = "blockeditor:enabled"

--Seconds the "updated by someone else" note stays under the title bar.
BlockEditor.NOTICE_SECONDS = 6

--[[
    Slot widgets: the module's one registration point
]]

--- @type table<string, BESlotWidget>
local g_slotWidgets = {}

--- Registers the control for a kind of slot. Registering a kind again
--- replaces it.
--- @param widget BESlotWidget
function BlockEditor.RegisterSlotWidget(widget)
    if type(widget) ~= "table" or type(widget.kind) ~= "string" or type(widget.create) ~= "function" then
        dmhub.Error("BlockEditor: RegisterSlotWidget needs { kind = <string>, create = <function> }")
        return
    end
    g_slotWidgets[widget.kind] = widget
end

--- The control registered for a kind of slot, or nil.
--- @param kind string
--- @return BESlotWidget|nil
function BlockEditor.GetSlotWidget(kind)
    return g_slotWidgets[kind]
end

--[[
    Helpers
]]

--- The controller panel above a panel, or the panel itself if it is one.
--- @param element Panel
--- @return Panel|nil
function BlockEditor.GetController(element)
    if element == nil or not element.valid then
        return nil
    end
    if element:HasClass(BlockEditor.CONTROLLER_CLASS) then
        return element
    end
    return element:FindParentWithClass(BlockEditor.CONTROLLER_CLASS)
end

--- Fires an event on the controller above a panel.
--- @param element Panel
--- @param eventName string
--- @param ... any
function BlockEditor.FireControllerEvent(element, eventName, ...)
    local controller = BlockEditor.GetController(element)
    if controller ~= nil then
        controller:FireEvent(eventName, ...)
    end
end

--- The editing state of the controller above a panel.
--- @param element Panel
--- @return BEState|nil
function BlockEditor.GetState(element)
    local controller = BlockEditor.GetController(element)
    if controller == nil then
        return nil
    end
    return controller.data.state
end

--- The host of the controller above a panel.
--- @param element Panel
--- @return BlockEditorHost|nil
function BlockEditor.GetHost(element)
    local controller = BlockEditor.GetController(element)
    if controller == nil then
        return nil
    end
    return controller.data.host
end

--- Whether the Simple editor is on: only in developer mode, with the Block
--- Editor's developer setting, while it is a preview.
--- @return boolean
function BlockEditor.SimpleEnabled()
    return devmode() == true and dmhub.GetSettingValue(BlockEditor.SETTING_ID) == true
end
