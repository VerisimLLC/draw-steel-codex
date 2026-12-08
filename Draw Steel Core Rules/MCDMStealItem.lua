local mod = dmhub.GetModLoading()

--Steal Item: moves one item from each target to the caster. The caster's controller
--picks which item from those matching the behavior's category and echelon limit
--("Stickyhands" Plibs' Sticky Hands: a 1st-echelon consumable, a 1st-echelon
--trinket, or a leveled item). Equipped items count; they are unequipped first.
--The item lands in the caster's inventory, so it can be looted back from them.

--- @class ActivatedAbilityStealItemBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityStealItemBehavior
--- @field summary string Short label shown in behavior lists.
--- @field itemCategory string Which items can be stolen: "any", "consumable", "trinket" or "leveled".
--- @field maxEchelon number Highest item echelon that can be stolen; 0 means no limit. Items with no echelon count as 1st echelon.
ActivatedAbilityStealItemBehavior = RegisterGameType("ActivatedAbilityStealItemBehavior", "ActivatedAbilityBehavior")

ActivatedAbility.RegisterType
{
    id = 'steal_item',
    text = 'Steal Item',
    createBehavior = function()
        return ActivatedAbilityStealItemBehavior.new{
        }
    end
}

ActivatedAbilityStealItemBehavior.summary = 'Steal Item'
ActivatedAbilityStealItemBehavior.itemCategory = 'any'
ActivatedAbilityStealItemBehavior.maxEchelon = 0

ActivatedAbilityStealItemBehavior.categoryOptions = {
    { id = "any", text = "Any Item" },
    { id = "consumable", text = "Consumable" },
    { id = "trinket", text = "Trinket" },
    { id = "leveled", text = "Leveled Treasure" },
}

--- @param item table a tbl_Gear entry
--- @return boolean
function ActivatedAbilityStealItemBehavior:ItemMatches(item)
    if item == nil then
        return false
    end

    local category = self.itemCategory
    if category == "consumable" and not EquipmentCategory.IsConsumable(item) then
        return false
    elseif category == "trinket" and not EquipmentCategory.IsTrinket(item) then
        return false
    elseif category == "leveled" and not EquipmentCategory.IsLeveledTreasure(item) then
        return false
    end

    local maxEchelon = tonumber(self.maxEchelon) or 0
    if maxEchelon > 0 then
        local echelon = tonumber(item:try_get("echelon", 1)) or 1
        if echelon > maxEchelon then
            return false
        end
    end

    return true
end

--- The items on targetCreature this behavior can steal.
--- @param targetCreature Creature
--- @return {itemid: string, slotid: nil|string, item: table}[]
function ActivatedAbilityStealItemBehavior:GetStealable(targetCreature)
    local result = {}
    local gearTable = dmhub.GetTable('tbl_Gear')
    local seen = {}

    for itemid, info in pairs(targetCreature:try_get("inventory", {})) do
        local quantity = type(info) == "table" and (info.quantity or 0) or 0
        if quantity > 0 and self:ItemMatches(gearTable[itemid]) then
            result[#result+1] = { itemid = itemid, item = gearTable[itemid] }
            seen[itemid] = true
        end
    end

    --Equipped items. A shared slot leaves the item in the inventory as well, and it
    --is already listed; otherwise the item is only here and is unequipped to steal it.
    --try_get: Equipment() would write an empty table onto the target outside ModifyProperties.
    for slotid, itemid in pairs(targetCreature:try_get("equipment", {})) do
        if type(itemid) == "string" and not seen[itemid] and self:ItemMatches(gearTable[itemid]) then
            result[#result+1] = { itemid = itemid, slotid = slotid, item = gearTable[itemid] }
            seen[itemid] = true
        end
    end

    table.sort(result, function(a, b) return a.item.name < b.item.name end)

    return result
end

function ActivatedAbilityStealItemBehavior:Cast(ability, casterToken, targets, options)
    for _, target in ipairs(targets) do
        local targetToken = target.token
        if targetToken ~= nil and targetToken.properties ~= nil and targetToken.charid ~= casterToken.charid then
            local stealable = self:GetStealable(targetToken.properties)
            --- @type nil|{itemid: string, slotid: nil|string, item: table}
            local chosen = stealable[1]

            --The caster's controller picks when there is a choice. The Monster AI
            --takes the first.
            if #stealable > 1 and not casterToken.properties:IsAIControlled() then
                local dialogOptions = {}
                for i, entry in ipairs(stealable) do
                    dialogOptions[#dialogOptions+1] = {
                        id = i,
                        iconid = entry.item.iconid,
                        text = entry.item.name,
                        selected = (i == 1),
                    }
                end

                local result = self:ShowOptionsDialog{
                    title = "Steal Item",
                    multiselect = false,
                    options = dialogOptions,
                }

                if not result then
                    return
                end

                chosen = nil
                for i, option in ipairs(dialogOptions) do
                    if option.selected then
                        chosen = stealable[i]
                        break
                    end
                end
            end

            if chosen ~= nil then
                ability:CommitToPaying(casterToken, options)

                local itemid = chosen.itemid
                local slotid = chosen.slotid
                targetToken:ModifyProperties{
                    description = "Item stolen",
                    execute = function()
                        if slotid ~= nil and targetToken.properties:Equipment()[slotid] == itemid then
                            --Unequip returns the item to the inventory when the slot held
                            --the only copy, so it is removed from there below.
                            targetToken.properties:Unequip(slotid)
                        end
                        targetToken.properties:GiveItem(itemid, -1)
                    end,
                }

                casterToken:ModifyProperties{
                    description = "Steal item",
                    execute = function()
                        casterToken.properties:GiveItem(itemid, 1)
                    end,
                }

                local itemName = chosen.item.name
                chat.Send(string.format("%s steals %s from %s.", creature.GetTokenDescription(casterToken), itemName, creature.GetTokenDescription(targetToken)))
            end
        end
    end
end

function ActivatedAbilityStealItemBehavior:EditorItems(parentPanel)
    local result = {}
    self:ApplyToEditor(parentPanel, result)
    self:FilterEditor(parentPanel, result)

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Item Type:",
        },

        gui.Dropdown{
            idChosen = self.itemCategory,
            options = ActivatedAbilityStealItemBehavior.categoryOptions,
            change = function(element)
                ---@cast element Dropdown
                self.itemCategory = element.idChosen --[[@as string]]
            end,
        },
    }

    result[#result+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Max Echelon:",
        },

        gui.Input{
            classes = "formInput",
            text = tostring(self.maxEchelon),
            change = function(element)
                self.maxEchelon = tonumber(element.text) or 0
            end,
        },
    }

    return result
end
