--[[
    Imbuement management
]]

--- @class DSImbuement: GameType
--- @field new fun(o?: table): DSImbuement
--- @field imbueTargetType string The equipment type this imbuement applies to: "armor", "implement", or "weapon".
--- @field imbueLevel number Imbuement tier level (1, 5, or 9 correspond to kit tiers).
--- @field imbuePrereq nil|string Id of a prerequisite imbuement that must already be applied.
--- @field imbueReplacesPrereq boolean If true, applying this imbuement removes the prerequisite's features from the target item.
--- @field features table[] Features/modifiers applied to the target item when imbued.
--- Represents an imbuement: a magical enhancement that can be applied to a mundane item.
DSImbuement = RegisterGameType("DSImbuement")

DSImbuement.ArmorGuids = {
    [1] = "8670dc44-3c60-4c40-9e23-ebbbe378fea2",
    [5] = "5e404a72-9492-4d84-b5d0-bf4e4653e94c",
    [9] = "f27d7287-7ce2-49e8-a5f4-0c35c8899199",
}
DSImbuement.ImplementGuids = {
    [1] = "d05c3df7-756e-40af-bd63-d69b4bfac4b8",
    [5] = "c070e277-c31b-45b1-8c8c-d2338a953195",
    [9] = "0937e1d1-094e-4576-95d7-d987f16b6943",
}
DSImbuement.WeaponGuids = {
    [1] = "ceb20ee5-1a3f-4c9f-8f17-648554caceeb",
    [5] = "afed5ebd-ac56-47fe-9707-3628d4cfa442",
    [9] = "60cdc48d-3ffc-4922-b3f9-a9afbbc2d1db",
}

DSImbuement.imbueReplacesPrereq = false

--- Returns a shared key for an imbued weapon/implement core damage bonus, or nil
--- for any other modifier. Every imbuement makes its own copy of the core bonus,
--- so roll dialogs use this key to show it once (treasure damage bonuses don't stack).
--- @param modifier CharacterModifier
--- @return nil|string
function DSImbuement.CoreDamageBonusKey(modifier)
    local sourceGuid = modifier:try_get("sourceguid")
    if sourceGuid == nil then
        return nil
    end
    for _, guid in pairs(DSImbuement.WeaponGuids) do
        if guid == sourceGuid then
            return "imbued-weapon-core"
        end
    end
    for _, guid in pairs(DSImbuement.ImplementGuids) do
        if guid == sourceGuid then
            return "imbued-implement-core"
        end
    end
    return nil
end

--- Shared check: true if modContext came from an imbued weapon marked only Melee
--- (or only Ranged) and the ability in use lacks that keyword. A weapon with both
--- or neither keyword never mismatches.
--- @param modContext any The active-modifier entry; sourceItemId is set for equipped items.
--- @param hasKeyword fun(keyword: string): boolean|nil Tests the ability being used; nil means it can't tell.
--- @return boolean
local function WeaponItemRangeMismatch(modContext, hasKeyword)
    if type(modContext) ~= "table" then
        return false
    end

    --modContext is usually a plain entry table, but some callers pass a game
    --type, which raises on unknown fields.
    local itemId = nil
    pcall(function() itemId = modContext.sourceItemId end)
    if itemId == nil then
        return false
    end

    local item = GetTableCached(equipment.tableName)[itemId]
    if item == nil or item:try_get("imbueTarget") ~= "weapon" then
        return false
    end

    local keywords = item:try_get("keywords", {})
    local isMelee = keywords.Melee == true
    local isRanged = keywords.Ranged == true
    if isMelee == isRanged then
        return false
    end

    --Only a definite "no" counts; when the check can't tell, the bonus still applies.
    return hasKeyword(cond(isMelee, "Melee", "Ranged")) == false
end

--- True if this power-roll modifier comes from an imbued weapon whose Melee or
--- Ranged keyword the ability lacks (e.g. Chilling I or the Imbued Weapon +1 on a
--- melee weapon, used with a bow ability).
--- @param modContext any The active-modifier entry.
--- @param options nil|table Power roll options; options.ability is the ability being rolled.
--- @return boolean
function DSImbuement.IsWeaponRangeMismatch(modContext, options)
    local ability = options and options.ability
    if ability == nil then
        return false
    end
    return WeaponItemRangeMismatch(modContext, function(keyword) return ability:HasKeyword(keyword) end)
end

--- True if this triggered enhancement (e.g. Wingbane) is on an imbued weapon whose
--- Melee or Ranged keyword the triggering ability lacks. Only triggers whose
--- condition checks the Weapon keyword count as "using this weapon"; others
--- (e.g. Vengeance, which fires when an enemy hits you) are never gated.
--- @param trigger TriggeredAbility
--- @param symbols nil|table The event's symbols; keywords and ability describe the ability used.
--- @param modContext any The active-modifier entry.
--- @return boolean
function DSImbuement.IsTriggerWeaponRangeMismatch(trigger, symbols, modContext)
    --A condition can be a level-keyed GoblinScriptTable (Flowering Bed): string.lower
    --on it threw and killed End Turn (XSDSMXVD). Search its text instead.
    local formula = trigger:try_get("conditionFormula", "")
    if type(formula) ~= "string" then
        local text = nil
        pcall(function() text = GoblinScriptTable.tostring(formula) end)
        formula = type(text) == "string" and text or ""
    end
    if symbols == nil or not string.find(string.lower(formula), "weapon", 1, true) then
        return false
    end

    if symbols.keywords == nil and symbols.ability == nil then
        return false
    end

    --Damage events carry the ability's keywords as a StringSet; some carry the ability
    --instead. Other events may shape these differently, so an error means "can't tell".
    local hasKeyword = function(keyword)
        local ok, found = pcall(function()
            if symbols.keywords ~= nil then
                return symbols.keywords:Has(keyword)
            end
            return symbols.ability:HasKeyword(keyword)
        end)
        if ok then
            return found
        end
        return nil
    end
    return WeaponItemRangeMismatch(modContext, hasKeyword)
end

--Skips weapon triggers like Wingbane when the ability doesn't match the weapon's Melee/Ranged keyword.
local g_baseTriggerUnguarded = TriggeredAbility.TriggerUnguarded
--- @param characterModifier CharacterModifier
--- @param creature Creature
--- @param symbols table
--- @param auraControllerToken nil|CharacterToken
--- @param modContext table
--- @param argOptions TriggeredAbilityTriggerOptions
--- @return nil
function TriggeredAbility:TriggerUnguarded(characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)
    --Remote execution was already gated on the dispatching machine.
    local remote = argOptions ~= nil and argOptions.remoteExecution ~= nil
    if (not remote) and DSImbuement.IsTriggerWeaponRangeMismatch(self, symbols, modContext) then
        if argOptions ~= nil and argOptions.debugLog then
            argOptions.debugLog[#argOptions.debugLog+1] = {
                name = self.name,
                success = false,
                reason = "Weapon does not match the ability's Melee/Ranged keyword",
            }
        end
        return
    end
    return g_baseTriggerUnguarded(self, characterModifier, creature, symbols, auraControllerToken, modContext, argOptions)
end

--- True if roll-dialog entry `candidate` should replace `existing` for the same
--- core bonus: an active entry beats an inactive one, then the bigger bonus wins.
--- @param existing table {modifier, hint}
--- @param candidate table {modifier, hint}
--- @return boolean
function DSImbuement.CoreDamageBonusIsBetter(existing, candidate)
    local existingActive = existing.hint ~= nil and existing.hint.result == true
    local candidateActive = candidate.hint ~= nil and candidate.hint.result == true
    if existingActive ~= candidateActive then
        return candidateActive
    end
    return (candidate.modifier:try_get("damageModifier", 0) or 0) > (existing.modifier:try_get("damageModifier", 0) or 0)
end

--- Create a unique mundane item to be imbued
--- @param itemType "armor"|"implement"|"weapon"
--- @return equipment|nil
function DSImbuement.CreateMundaneItem(itemType)

    local iconIds = {
        armor = "02302b4b-d942-41b8-a4d5-8a39b6426824",
        implement = "cc913329-17fb-46c0-9a66-25e9bafbd445",
        weapon = "925b4c62-0173-4853-af63-d5936c04985b"
    }
    if iconIds[itemType] == nil then return nil end

    local item = equipment.new{
        id = dmhub.GenerateGuid(),
        unique = true,
        imbueTarget = itemType,
        name = "Mundane " .. itemType,
        type = "Gear",
        category = "Gear",
        equipmentCategory = EquipmentCategory.LeveledTreasureId,
        description = "A mundane " .. itemType .. " suitable for imbuing.",
        weight = 1,
        iconid = iconIds[itemType],
        implementation = 0,
        hidden = true,
    }

    dmhub.SetAndUploadTableItem(equipment.tableName, item)

    return item
end

--- Remove features contributed by a specific imbuement from targetItem,
--- and clean up the imbuements tracking table entry.
--- @param targetItem equipment
--- @param imbueId string
--- @param imbuements table
local function _removeImbuementFromItem(targetItem, imbueId, imbuements)
    local imbueObj = dmhub.GetTable(equipment.tableName)[imbueId]
    if imbueObj then
        for _,oldFeature in ipairs(imbueObj:try_get("features", {})) do
            for i,itemFeature in ipairs(targetItem:try_get("features", {})) do
                if itemFeature.guid == oldFeature.guid then
                    table.remove(targetItem.features, i)
                    break
                end
            end
        end
    end
    imbuements[imbueId] = nil
    local byLevel = imbuements.byLevel or {}
    for level, id in pairs(byLevel) do
        if id == imbueId then
            byLevel[level] = nil
            break
        end
    end
end

--- Determine whether the imbuement can be applied to the target
--- @param imbueItem equipment
--- @param targetItem equipment
--- @return boolean
function DSImbuement.CanImbue(imbueItem, targetItem)
    if imbueItem == nil or targetItem == nil then
        return false
    end
    if targetItem:try_get("imbueTarget", "absent-target") ~= imbueItem:try_get("imbueTargetType", "absent-imbue") then
        return false
    end
    local prereq = imbueItem:try_get("imbuePrereq")
    if prereq == nil then return true end
    local imbuements = targetItem:get_or_add("imbuements", {})
    return imbuements[prereq] == true
end

--- Add the core damage bonus by level to a weapon imbuement
--- @param imbueItem equipment
--- @return nil
function DSImbuement.AddDamageToWeapon(imbueItem)
    local itemLevel = imbueItem:try_get("imbueLevel", 1)
    local damageByLevel = { [1] = 1, [5] = 2, [9] = 3 }
    local damage = damageByLevel[itemLevel] or damageByLevel[1]
    local sourceGuid = DSImbuement.WeaponGuids[itemLevel]
    if sourceGuid == nil then return end
    for _,existing in ipairs(imbueItem:try_get("features", {})) do
        if existing.guid == sourceGuid then
            return
        end
    end
    local f = CharacterFeature.new{
        addText = "Add Magical Property",
        description = "",
        guid = sourceGuid,
        source = "Item",
        itemAttached = true,
        modifiers = {},
        name = "Imbued Weapon",
    }
    f.modifiers[#f.modifiers+1] = CharacterModifier.new{
        activationAfterRoll = false,
        activationCondition = "1",
        displayCondition = "Ability.Has Rolled Damage",
        behavior = "power",
        damageModifier = damage,
        description = "A weapon imbued with an enhancement grants you special benefits while it is wielded. Additionally, when a weapon receives its 1st-level enhancement, it grants your weapon abilities that deal rolled damage a +1 damage bonus. A 5th-level enhancement increases the damage bonus to +2, and a 9th-level enhancement increases it to +3.",
        guid = dmhub.GenerateGuid(),
        keywords = {
            Weapon = true,
        },
        modtype = "none",
        name = "Imbued Weapon",
        rollType = "ability_power_roll",
        source = "Item",
        sourceguid = sourceGuid,
    }
    imbueItem.features[#imbueItem.features+1] = f
end

--- Add the core damage bonus by level to an implement imbuement
--- @param imbueItem equipment
--- @return nil
function DSImbuement.AddDamageToImplement(imbueItem)
    local itemLevel = imbueItem:try_get("imbueLevel", 1)
    local damageByLevel = { [1] = 1, [5] = 2, [9] = 3 }
    local damage = damageByLevel[itemLevel] or damageByLevel[1]
    local sourceGuid = DSImbuement.ImplementGuids[itemLevel]
    if sourceGuid == nil then return end
    for _,existing in ipairs(imbueItem:try_get("features", {})) do
        if existing.guid == sourceGuid then
            return
        end
    end
    local f = CharacterFeature.new{
        addText = "Add Magical Property",
        description = "",
        guid = sourceGuid,
        source = "Item",
        itemAttached = true,
        modifiers = {},
        name = "Imbued Implement",
    }
    f.modifiers[#f.modifiers+1] = CharacterModifier.new{
        activationAfterRoll = false,
        activationCondition = "1",
        displayCondition = "Ability.Has Rolled Damage",
        behavior = "power",
        damageModifier = damage,
        description = "An implement imbued with an enhancement grants you special benefits while it is wielded. Additionally, when an implement receives its 1st-level enhancement, it grants your magic or psionic abilities that deal rolled damage a +1 damage bonus. A 5th-level enhancement increases the bonus to +2, and a 9th-level enhancement increases it to +3. Censors, conduits, elementalists, nulls, talents, and troubadours benefit from using implements more than the other classes in this book.",
        filterCondition = '',
        guid = dmhub.GenerateGuid(),
        keywords = {Magic = true, Psionic = true},
        matchAnyKeywords = true,
        modtype = "none",
        name = "Imbued Implement",
        rollType = "ability_power_roll",
        source = "Item",
        sourceguid = sourceGuid,
    }
    imbueItem.features[#imbueItem.features+1] = f
end

--- Add the core stamina bonus by level to an armor imbuement
--- @param imbueItem equipment
--- @return nil
function DSImbuement.AddStaminaToArmor(imbueItem)
    local itemLevel = imbueItem:try_get("imbueLevel", 1)
    local staminaByLevel = { [1] = 6, [5] = 12, [9] = 21 }
    local stamina = staminaByLevel[itemLevel] or staminaByLevel[1]
    local sourceGuid = DSImbuement.ArmorGuids[itemLevel]
    if sourceGuid == nil then return end
    for _,existing in ipairs(imbueItem:try_get("features", {})) do
        if existing.guid == sourceGuid then
            return
        end
    end
    local f = CharacterFeature.new{
        addText = "Add Magical Property",
        itemAttached = true,
        description = "",
        name = "Imbued Armor",
        guid = sourceGuid,
        source = "Item",
        modifiers = {},
    }
    f.modifiers[#f.modifiers+1] = CharacterModifier.new{
        value = stamina,
        sourceguid = sourceGuid,
        source = "Item",
        name = "Imbued Armor",
        description = "",
        behavior = "attribute",
        guid = dmhub.GenerateGuid(),
        attribute = "hitpoints"
    }
    imbueItem.features[#imbueItem.features+1] = f
end

--- Imbue an item
--- @param imbueItem equipment
--- @param targetItem equipment
--- @return equipment|nil
--- @return string message
function DSImbuement.ImbueItem(imbueItem, targetItem)
    if imbueItem == nil or targetItem == nil then
        return nil, "Imbuement and item are required."
    end
    if targetItem:try_get("unique", false) ~= true then
        return nil, "Target item for imbuement must be a unique item."
    end
    if targetItem:try_get("imbueTarget", "absent-target") ~= imbueItem:try_get("imbueTargetType", "absent-imbue") then
        return nil, "Imbuement type does not match item type."
    end

    local imbuements = targetItem:get_or_add("imbuements", {})
    imbuements.byLevel = imbuements.byLevel or {}

    -- If the imbuement has a prereq, validate its presence
    local prereq = imbueItem:try_get("imbuePrereq")
    if prereq and prereq ~= "none" then
        if imbuements[prereq] == nil then
            return nil, "Target item does not meet imbuement's prerequisites."
        end
    end

    -- Determine if we're overwriting an imbuement (one per level 1, 5, 9)
    -- and remove its features if we are
    local imbueLevel = imbueItem:try_get("imbueLevel", 1)
    local imbuedAtLevel = imbuements.byLevel[imbueLevel]
    if imbuedAtLevel ~= nil then
        imbuements[imbuedAtLevel] = nil
        -- TODO: Remove if we decide we're not merging features
        local oldImbue = dmhub.GetTable(equipment.tableName)[imbuedAtLevel]
        if oldImbue then
            for _,oldFeature in ipairs(oldImbue.features) do
                for i,itemFeature in ipairs(targetItem.features) do
                    if itemFeature.guid == oldFeature.guid then
                        table.remove(targetItem.features, i)
                        break
                    end
                end
            end
        end
    end

    -- If this imbuement replaces its prereq, recursively remove
    -- the prereq and any imbuements it also replaced.
    if imbueItem:try_get("imbueReplacesPrereq", false) and prereq and prereq ~= "none" then
        local function removeChain(chainId)
            if chainId == nil or chainId == "none" then return end
            if imbuements[chainId] ~= true then return end
            local chainObj = dmhub.GetTable(equipment.tableName)[chainId]
            if chainObj and chainObj:try_get("imbueReplacesPrereq", false) then
                removeChain(chainObj:try_get("imbuePrereq"))
            end
            _removeImbuementFromItem(targetItem, chainId, imbuements)
        end
        removeChain(prereq)
    end

    -- Strip any lower-tier core feature (identified by the target-type guid
    -- table) from the target, then add the tier-appropriate core feature to
    -- the imbueItem so it gets copied over in the features loop below.
    local targetType = imbueItem:try_get("imbueTargetType")
    local coreGuidTable = ({
        armor = DSImbuement.ArmorGuids,
        implement = DSImbuement.ImplementGuids,
        weapon = DSImbuement.WeaponGuids,
    })[targetType]
    if coreGuidTable then
        local targetFeatures = targetItem:try_get("features", {})
        for lowerLevel, lowerGuid in pairs(coreGuidTable) do
            if lowerLevel < imbueLevel then
                for i = #targetFeatures, 1, -1 do
                    if targetFeatures[i].guid == lowerGuid then
                        table.remove(targetFeatures, i)
                    end
                end
            end
        end
    end

    if targetType == "armor" then
        DSImbuement.AddStaminaToArmor(imbueItem)
    elseif targetType == "implement" then
        DSImbuement.AddDamageToImplement(imbueItem)
    elseif targetType == "weapon" then
        DSImbuement.AddDamageToWeapon(imbueItem)
    end

    -- Apply the imbuement's features
    -- TODO: Remove if we decide we're not merging features
    local targetFeatures = targetItem:try_get("features", {})
    for _,feature in ipairs(imbueItem:try_get("features", {})) do
        targetFeatures[#targetFeatures+1] = feature
    end
    targetItem.features = targetFeatures

    if targetItem.name:sub(1, 6) ~= "Imbued" then
        targetItem.name = "Imbued " .. targetItem.name
    end

    imbuements.byLevel[imbueLevel] = imbueItem.id
    imbuements[imbueItem.id] = true
    targetItem.imbuements = imbuements

    return targetItem, "Success"
end