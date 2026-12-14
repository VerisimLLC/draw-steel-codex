local mod = dmhub.GetModLoading()

local g_animateTiers = setting{
    id = "animate_tiers",
    description = "Animate Power Table During Rolls",
    default = true,
    editor = "check",
    section = "General",
    storage = "preference",
}

-- When true, ability power roll resolution pauses after the roll completes
-- but BEFORE per-target tier is read, so a test harness can write
-- rollProperties.overrideTier deterministically. The harness clears this
-- flag to release the cast. Storage is transient so it never persists.
setting{
    id = "test:aiholdroll",
    description = "Test: Hold Power Roll for Override",
    default = false,
    storage = "transient",
}

-- Forces every ability power roll resolved on this client to the given tier
-- (1-3; 0 = off), as if that tier row had been clicked after the roll. Set and
-- cleared by "/testai <ability> tier2" -- see the testai macro in MonsterAI.lua.
-- Storage is transient so a crashed/aborted run cannot leave it set across a
-- restart.
setting{
    id = "test:aiforcetier",
    description = "Test: Force Power Roll Tier",
    default = 0,
    storage = "transient",
}

--register the ability to modify power roll damage during spell casting.
ActivatedAbilityModifyCastBehavior.RegisterParam{
    id = "ability_damage",
    text = "Ability Damage",
}

ActivatedAbilityModifyCastBehavior.RegisterParam{
    id = "ability_boon",
    text = "Number of Edges",
}

ActivatedAbilityModifyCastBehavior.RegisterParam{
    id = "ability_bane",
    text = "Number of Banes",
}

ActivatedAbilityModifyCastBehavior.RegisterParam{
    id = "ability_surges",
    text = "Number of Surges",
}

ActivatedAbilityModifyCastBehavior.RegisterParam{
    id = "ability_ignore_immunity",
    text = "Ignore Damage Immunity",
}


--- @class ActivatedAbilityPowerRollBehavior : ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityPowerRollBehavior
--- @field tiers string[] The three power table tier texts (tier 1, 2, 3), set when the behavior is created.
--- @field bakedRollCharacteristic? number Characteristic value written into the roll of a stolen ability that uses its original owner's bonus (Steal Ability).
--- @field callback? fun(token: CharacterToken, tier: number) Transient per-target result hook set by ActivatedAbilityPowerRollBehavior.CustomRoll.
--- @field ExecuteCommand fun(self: ActivatedAbilityPowerRollBehavior, ability: ActivatedAbility, casterToken: CharacterToken|nil, targetToken: CharacterToken|nil, options: table, rule: string) Borrowed from ActivatedAbilityDrawSteelCommandBehavior (assigned below).
ActivatedAbilityPowerRollBehavior = RegisterGameType("ActivatedAbilityPowerRollBehavior", "ActivatedAbilityBehavior")

--Regex for the optional damage type between a tier's amount and "damage":
--one type ("5 fire damage") or a choice of types ("23 cold, fire, or sonic
--damage", an "or" choice group; see ParseOrGroups). One capture group,
--including its trailing whitespace.
local g_tierDamageTypes = "([a-zA-Z]+(?:(?:,\\s*[a-zA-Z]+)*,?\\s+or\\s+[a-zA-Z]+)?\\s+)?"

--Any number of extra dice terms ("+ 2d6 + 9d6 "), each with its trailing space.
local g_tierDiceTerms = "(?:\\+\\s*\\d+d\\d+\\s+)*"

--The rest of a tier's damage after its first term: any further dice terms
--("+ 9d6"), the optional damage type, then "damage".
local g_tierDamageTail = "\\s+" .. g_tierDiceTerms .. g_tierDamageTypes .. "damage"

--A flat number, in the named group "damage". The lookbehind stops a die size (the
--6 of 9d6) being read as the number.
local g_tierFlatNumber = "(?<![\\dd])(?<damage>\\d+)"

--A tier's flat damage number: 20 in "20 + 9d6 fire damage".
--Other files use it through RollPropertiesPowerTable.MatchFlatDamage.
local g_tierFlatDamage = g_tierFlatNumber .. g_tierDamageTail

--The first dice term of a tier, in the named group "dice": 9d6 in "9d6 damage".
--Other files use it through RollPropertiesPowerTable.MatchDiceOnlyDamage.
local g_tierDiceDamage = "(?<![\\dd])(?<dice>\\d+d\\d+)" .. g_tierDamageTail

ActivatedAbilityPowerRollBehavior.summary = 'Roll on Power Table'
ActivatedAbilityPowerRollBehavior.rule = ''


function ActivatedAbilityPowerRollBehavior.GetRollModFromEdgesAndBanes(edges, banes)
    edges = edges or 0
    banes = banes or 0

    local bonus = 0
    if banes == 0 then
        if edges == 1 then
            bonus = 2
        end
    elseif edges == 0 then
        if banes == 1 then
            bonus = -2
        end
    elseif edges > banes then
        bonus = 2
    elseif edges < banes then
        bonus = -2
    else
        bonus = 2*math.max(-1, math.min(1, edges - banes))
    end

    return bonus
end

local g_tierTextCacheNoValidation = {}
local g_tierTextCache = {}

dmhub.RegisterEventHandler("refreshTables", function(keys)
    g_tierTextCache = {}
    g_tierTextCacheNoValidation = {}
end)

local function FormatTierText(text, skipValidation)
    local cache = g_tierTextCache
    if skipValidation then
        cache = g_tierTextCacheNoValidation
    end

    if cache[text] ~= nil then
        return cache[text]
    end

    if not skipValidation then
        text = ActivatedAbilityDrawSteelCommandBehavior.FormatRuleValidation(text)
    end
    local damageGroups = regex.MatchGroups(text, "^(?<damage>[0-9]+).*?damage")
    if damageGroups ~= nil then
        text = string.format("<b>%s</b>%s", damageGroups.damage, string.sub(text, string.len(damageGroups.damage)+1))
    end

    text = MarkdownDocument.FormatRichText(text, {player = not dmhub.isDM})

    cache[text] = text

    return text
end

--- The "or" choices that apply to one target of a power roll, as a table of
--- "tier:group" keys to 1-based alternative indexes (nil when none were made).
--- rollProperties.orChoices holds choices for every target;
--- rollProperties.orChoicesByTarget[charid] holds one target's own picks
--- (multi-target rolls), which win key by key. targetid nil reads the shared
--- choices only.
--- @param rollProperties nil|table
--- @param targetid nil|string
--- @return nil|table<string, number>
function ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(rollProperties, targetid)
    if rollProperties == nil then
        return nil
    end
    local shared = rollProperties:try_get("orChoices")
    local byTarget = rollProperties:try_get("orChoicesByTarget")
    local own = (targetid ~= nil and byTarget ~= nil) and byTarget[targetid] or nil
    if own == nil then
        return shared
    end
    local result = {}
    for k,v in pairs(shared or {}) do
        result[k] = v
    end
    for k,v in pairs(own) do
        result[k] = v
    end
    return result
end

--Render tier text that may contain "or" choice groups (see ParseOrGroups
--in MCDMAbilityBehavior.lua). Alternatives are wrapped in
--<link=or:tier:group:alt> regions: the chosen alternative is underlined,
--unchosen ones are dimmed. A label showing this text with links = true
--can read element.linkHovered in its press handler to react to clicks.
--Text without choice groups renders exactly as FormatTierText would.
--targetid picks whose choices to show (see GetOrChoicesForTarget).
local function FormatTierTextWithOrChoices(rawText, caster, skipValidation, tierIndex, rollProperties, targetid)
    local groups = ActivatedAbilityDrawSteelCommandBehavior.ParseOrGroups(rawText)
    if groups == nil then
        local tierText = rawText
        if caster ~= nil then
            tierText = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(caster, tierText, nil, skipValidation)
        end
        return FormatTierText(tierText, skipValidation)
    end

    local choices = ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(rollProperties, targetid)

    --Run the display pipeline piece by piece so byte spans from the raw
    --text stay aligned with what we emit. Alternatives skip the
    --unparseable-text dimming (they validated as rules to form a group);
    --the surrounding text keeps it.
    local Transform = function(piece, skipPieceValidation)
        if piece == "" then
            return piece
        end
        if caster ~= nil then
            piece = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(caster, piece, nil, skipPieceValidation)
        elseif not skipPieceValidation then
            piece = ActivatedAbilityDrawSteelCommandBehavior.FormatRuleValidation(piece)
        end
        return piece
    end

    local out = {}
    local pos = 1
    for gi,g in ipairs(groups) do
        local key = string.format("%d:%d", tierIndex, gi)
        local chosen = 1
        if choices ~= nil and type(choices[key]) == "number" and choices[key] >= 1 and choices[key] <= #g.alts then
            chosen = choices[key]
        end

        if g.headS ~= nil and g.headS >= pos then
            --a damage-type group: the amount ahead of the list ("23 ") is
            --only half a clause, so it must not be dimmed as unparseable.
            out[#out+1] = Transform(string.sub(rawText, pos, g.headS - 1), skipValidation)
            out[#out+1] = Transform(string.sub(rawText, g.headS, g.alts[1].s - 1), true)
        else
            out[#out+1] = Transform(string.sub(rawText, pos, g.alts[1].s - 1), skipValidation)
        end

        for ai,alt in ipairs(g.alts) do
            if ai > 1 then
                --separator text between alternatives (" or ", ",")
                out[#out+1] = string.sub(rawText, g.alts[ai-1].e + 1, alt.s - 1)
            end
            local altText = Transform(string.sub(rawText, alt.s, alt.e), true)
            local linkid = string.format("or:%d:%d:%d", tierIndex, gi, ai)
            if ai == chosen then
                out[#out+1] = string.format("<link=%s><u>%s</u></link>", linkid, altText)
            else
                --#AA (~67%) rather than a heavier fade: unchosen options must
                --stay comfortably readable on the accent-filled result row.
                out[#out+1] = string.format("<link=%s><alpha=#AA>%s<alpha=#FF></link>", linkid, altText)
            end
        end

        --the distributed duration suffix (and any gap) after the last
        --alternative still displays at full strength.
        if g.suffixE > g.alts[#g.alts].e then
            out[#out+1] = Transform(string.sub(rawText, g.alts[#g.alts].e + 1, g.suffixE), true)
        end

        pos = math.max(g.suffixE, g.alts[#g.alts].e) + 1
    end
    out[#out+1] = Transform(string.sub(rawText, pos), skipValidation)

    local text = table.concat(out)

    --the tail of FormatTierText: bold leading damage, then the rich text
    --pass. Validation dimming already happened per piece above.
    local damageGroups = regex.MatchGroups(text, "^(?<damage>[0-9]+).*?damage")
    if damageGroups ~= nil then
        text = string.format("<b>%s</b>%s", damageGroups.damage, string.sub(text, string.len(damageGroups.damage)+1))
    end
    text = MarkdownDocument.FormatRichText(text, {player = not dmhub.isDM})
    return text
end

--Tier text styled the way the power roll table shows it, for surfaces outside
--the roll dialog (the shared group roll board in DSRequestRollsDialog.lua).
--caster may be nil; "or" choices show their default alternative.
--- @param rawText string
--- @param caster nil|creature
--- @param tierIndex number
--- @return string
function ActivatedAbilityPowerRollBehavior.FormatTierTextForDisplay(rawText, caster, tierIndex)
    return FormatTierTextWithOrChoices(rawText or "", caster, false, tierIndex, nil, nil)
end

--Record an "or" choice on rollProperties. The same choice usually appears
--on every tier row with only its duration differing ("slowed or weakened
--(save ends)" vs "(EoT)"), and the user cannot know which tier will land
--before rolling, so a click also selects the matching alternative in the
--other tiers' groups (matched on duration-stripped alternative text).
--targetid nil records the choice for every target (and drops any
--per-target picks for those groups); a charid records it for that target
--only, in rollProperties.orChoicesByTarget.
local function SetOrChoice(rollProperties, tierIndex, groupIndex, altIndex, targetid)
    local keys = {string.format("%d:%d", tierIndex, groupIndex)}

    local sourceText = rollProperties.tiers[tierIndex]
    local sourceGroups = type(sourceText) == "string" and ActivatedAbilityDrawSteelCommandBehavior.ParseOrGroups(sourceText) or nil
    local sourceGroup = sourceGroups ~= nil and sourceGroups[groupIndex] or nil
    if sourceGroup ~= nil then
        local sourceKeys = {}
        for ai,alt in ipairs(sourceGroup.alts) do
            sourceKeys[ai] = ActivatedAbilityDrawSteelCommandBehavior.OrAltComparisonKey(string.sub(sourceText, alt.s, alt.e))
        end

        for ti,tierText in ipairs(rollProperties.tiers) do
            if ti ~= tierIndex and type(tierText) == "string" then
                for gi,g in ipairs(ActivatedAbilityDrawSteelCommandBehavior.ParseOrGroups(tierText) or {}) do
                    if #g.alts == #sourceKeys then
                        local same = true
                        for ai,alt in ipairs(g.alts) do
                            if ActivatedAbilityDrawSteelCommandBehavior.OrAltComparisonKey(string.sub(tierText, alt.s, alt.e)) ~= sourceKeys[ai] then
                                same = false
                                break
                            end
                        end
                        if same then
                            keys[#keys+1] = string.format("%d:%d", ti, gi)
                        end
                    end
                end
            end
        end
    end

    if targetid ~= nil then
        local byTarget = rollProperties:get_or_add("orChoicesByTarget", {})
        local own = byTarget[targetid]
        if own == nil then
            own = {}
            byTarget[targetid] = own
        end
        for _,key in ipairs(keys) do
            own[key] = altIndex
        end
    else
        local orChoices = rollProperties:get_or_add("orChoices", {})
        local byTarget = rollProperties:try_get("orChoicesByTarget")
        for _,key in ipairs(keys) do
            orChoices[key] = altIndex
            for _,own in pairs(byTarget or {}) do
                own[key] = nil
            end
        end
    end
end

local function BoonsAndBanesToMod(boons, banes)
    if boons >= 2 and banes == 0 then
        return 0
    elseif banes >= 2 and boons == 0 then
        return 0
    end

    if boons > 0 and banes > 0 then
        if boons > banes then
            return 2
        elseif boons < banes then
            return -2
        else
            return 0
        end
    end

    return (min(2, boons) - min(2, banes))*2
end

-- Utility namespace for power roll helpers shared across files.
RollUtils = {}

--- The dice that counted, highest first. Dropped dice are excluded.
--- @param rollInfo table A completed roll
--- @return number[] faces The die results, descending
function RollUtils.SortedDice(rollInfo)
    local faces = {}

    for _, roll in ipairs(rollInfo.rolls or {}) do
        if roll.dropped ~= true then
            faces[#faces + 1] = roll.result
        end
    end

    table.sort(faces, function(a, b) return a > b end)

    return faces
end

--- Whether a roll is a critical: the two highest dice reading max and max-1 or
--- better. On the usual two d10s that is exactly a natural 19 or 20; expressed
--- per-die it stays correct when an effect adds a third die.
--- @param rollInfo table A completed roll
--- @return boolean isCrit True when the roll is a critical
function RollUtils.IsCrit(rollInfo)
    local faces = RollUtils.SortedDice(rollInfo)
    if #faces < 2 then
        return false
    end

    local maxFace = 10
    for _, roll in ipairs(rollInfo.rolls or {}) do
        if roll.numFaces ~= nil then
            maxFace = roll.numFaces
            break
        end
    end

    return faces[1] == maxFace and faces[2] >= maxFace - 1
end

--result has {total = number, naturalRoll = nil|number, boons = nil|number, banes = nil|number, autosuccess = bool?, autofailure = bool?, nottierone = bool?, nottierthree = bool?, tiers = nil|number}
function RollUtils.DiceResultToTier(result)
    -- A game system may define absolute natural-roll outcomes without
    -- replacing this shared helper (important because several files cache the
    -- function itself during load). Returning nil keeps the standard rules.
    local naturalTierFn = GameSystem:try_get("PowerRollNaturalTierOverride")
    if naturalTierFn ~= nil and type(naturalTierFn) == "function" then
        local naturalTier = naturalTierFn(result)
        if naturalTier ~= nil then return naturalTier end
    end

    if result.autosuccess then
        return 3
    end

    if result.autofailure then
        return 1
    end

    local tier = 1
    if result.total >= 17 then
        tier = 3
    elseif result.total >= 12 then
        tier = 2
    end

    if (result.boons or 0) >= 2 and (result.banes or 0) == 0 then
        tier = tier + 1
    elseif (result.banes or 0) >= 2 and (result.boons or 0) == 0 then
        tier = tier - 1
    end

    tier = tier + (result.tiers or 0)
    if tier > 3 then
        tier = 3
    elseif tier < 1 then
        tier = 1
    end

    --A natural 19 or 20 is always a tier 3 result, whatever the modifiers say.
    --Without this a double bane could drag a crit down to tier 2.
    if tier < 3 and (result.naturalRoll or 0) >= 19 then
        tier = 3
    end

    if tier == 3 and result.nottierthree then
        tier = 2
    end

    if tier == 1 and result.nottierone then
        tier = 2
    end

    return tier
end

local function NotifyTestedUnguarded(props, testName, rollInfo, details, characteristic, causeCastId)
    local value = nil
    for id, info in pairs(creature.attributesInfo) do
        if characteristic ~= nil and info.description == characteristic then
            local attr = props:GetAttribute(id)
            value = attr ~= nil and attr:Modifier() or nil
        end
    end
    local dice = {}
    for _, roll in ipairs(rollInfo.rolls or {}) do
        if roll.dropped ~= true then
            dice[#dice + 1] = roll.result
        end
    end
    local overrideTier = rollInfo.properties ~= nil and rollInfo.properties:try_get("overrideTier") or nil
    GameSystem.NotifyPlayObservers("tested", props, {
        name = testName,
        total = rollInfo.total,
        tier = overrideTier or RollUtils.DiceResultToTier(rollInfo),
        dice = dice,
        natural = rollInfo.naturalRoll,
        edges = rollInfo.boons,
        banes = rollInfo.banes,
        characteristic = value ~= nil and {name = characteristic, value = value} or nil,
        sources = details ~= nil and details.edgeSources or nil,
        privacy = RollUtils.RollPrivacy(rollInfo, details),
        cause = causeCastId,
        --a tier someone chose after the dice landed: who, and what the dice gave.
        overridden = overrideTier ~= nil and {
            by = rollInfo.properties:try_get("overrideBy"),
            dicetier = RollUtils.DiceResultToTier(rollInfo),
        } or nil,
    })
end

--- Tells a record of play (History) that a test outside an ability finished, with what it
--- needs to show the roll's numbers: the dice, the characteristic, edges, banes and what gave them.
--- Called just ahead of the code that settles a roll, so a failure is logged, never raised.
--- @param props creature The creature that rolled.
--- @param testName string What the test is called, e.g. "Might test".
--- @param rollInfo table The finished roll.
--- @param details nil|{edgeSources: nil|table[], dicetower: nil|boolean} The roll dialog's second completeRoll argument.
--- @param characteristic nil|string The characteristic's name, e.g. "Might", for its value.
--- @param causeCastId nil|string The cast id of the ability that asked for the roll (an opposed power roll), so the record goes under that ability.
function RollUtils.NotifyTested(props, testName, rollInfo, details, characteristic, causeCastId)
    local ok, err = xpcall(NotifyTestedUnguarded, debug.traceback, props, testName, rollInfo, details, characteristic, causeCastId)
    if not ok then
        print("NotifyTested:: failed:", err)
    end
end

--- Who may see a finished roll, for a record of play (History): nil when everyone may.
--- A GM-only roll reaches only its roller and the Director; a Dice Tower roll is seen
--- by everyone but its result only by the Director.
--- @param rollInfo table The finished roll (a chat roll message).
--- @param details nil|{dicetower: nil|boolean} The roll dialog's second completeRoll argument.
--- @return nil|{hidden: boolean, tower: nil|boolean, userid: nil|string, cause: nil|string} cause is filled in by History.
function RollUtils.RollPrivacy(rollInfo, details)
    local gmonly, userid = false, nil
    pcall(function()
        gmonly = rollInfo.gmonly == true
        userid = rollInfo.userid
    end)
    local tower = details ~= nil and details.dicetower == true
    if not gmonly and not tower then
        return nil
    end
    return {hidden = true, tower = tower or nil, userid = userid}
end

--- One target's effective roll: the roll as rolled, plus that target's post-roll
--- edge/bane/tier deltas (a multitarget row from the roll dialog, whose boons,
--- banes and tiersDelta are relative to the roll). A single net edge/bane moves
--- the total by 2; a double one shifts the tier instead (DiceResultToTier).
--- The target's tier-forcing flags (autosuccess etc.) are absolute and add to
--- the roll's own: a Tier 1/2/3 trigger used after the dice land sets only these.
--- Resolution, the action log and the roll dialog all read tiers through this.
--- @param rollResult table {total, naturalRoll, boons, banes, tiers, autosuccess, autofailure, nottierone, nottierthree}
--- @param target nil|{boons: nil|number, banes: nil|number, tiersDelta: nil|number, autosuccess: nil|boolean, autofailure: nil|boolean, nottierone: nil|boolean, nottierthree: nil|boolean}
--- @return table rollInfo A new table, ready for DiceResultToTier
function RollUtils.EffectiveRollForTarget(rollResult, target)
    local rollInfo = {
        total = rollResult.total,
        naturalRoll = rollResult.naturalRoll,
        boons = rollResult.boons,
        banes = rollResult.banes,
        autosuccess = rollResult.autosuccess,
        autofailure = rollResult.autofailure,
        nottierone = rollResult.nottierone,
        nottierthree = rollResult.nottierthree,
        tiers = rollResult.tiers,
    }

    if target == nil then
        return rollInfo
    end

    if (target.boons or 0) ~= 0 or (target.banes or 0) ~= 0 then
        local baseBonus = ActivatedAbilityPowerRollBehavior.GetRollModFromEdgesAndBanes(rollInfo.boons, rollInfo.banes)

        rollInfo.boons = math.min((rollInfo.boons or 0) + (target.boons or 0), 2)
        rollInfo.banes = math.min((rollInfo.banes or 0) + (target.banes or 0), 2)

        local targetBonus = ActivatedAbilityPowerRollBehavior.GetRollModFromEdgesAndBanes(rollInfo.boons, rollInfo.banes)

        rollInfo.total = (rollInfo.total or 0) + (targetBonus - baseBonus)
    end

    if (target.tiersDelta or 0) ~= 0 then
        rollInfo.tiers = (rollInfo.tiers or 0) + target.tiersDelta
    end

    rollInfo.autosuccess = rollInfo.autosuccess or target.autosuccess or nil
    rollInfo.autofailure = rollInfo.autofailure or target.autofailure or nil
    rollInfo.nottierone = rollInfo.nottierone or target.nottierone or nil
    rollInfo.nottierthree = rollInfo.nottierthree or target.nottierthree or nil

    return rollInfo
end

--- Copy each target's live surge count into the roll's own target rows
--- (rollProperties.multitargets), adding a row for a target that has none yet.
--- The "surges" roll requirement (CharacterModifier:CheckRollRequirement) reads
--- those rows, but the roll dialogs rewrite them only once every target has been
--- recalculated. Call this before that check, or a surge click is judged on the old count.
--- @param rollProperties RollProperties
--- @param multitargets table[] the roll dialog's target rows ({token, surges, ...})
function RollUtils.SyncMultitargetSurges(rollProperties, multitargets)
    local rows = rollProperties:try_get("multitargets", {})
    rollProperties.multitargets = rows

    --a creature targeted twice has two rows; both get the higher of its two surge counts.
    local surgesByTokenId = {}
    for _, target in ipairs(multitargets) do
        local tokenid = target.token.charid
        surgesByTokenId[tokenid] = math.max(surgesByTokenId[tokenid] or 0, target.surges or 0)
    end
    local hasRow = {}
    for _, row in ipairs(rows) do
        if row.tokenid ~= nil then
            --a creature no longer targeted (a trigger redirected the strike) keeps its row
            --until the dialog next rebuilds every target's row, but its surges no longer count.
            row.surges = surgesByTokenId[row.tokenid] or 0
            hasRow[row.tokenid] = true
        end
    end
    for tokenid, surges in pairs(surgesByTokenId) do
        if not hasRow[tokenid] then
            rows[#rows + 1] = { tokenid = tokenid, surges = surges }
        end
    end
end

--Conditional cost discounts: roll modifiers that lower the cost only when the
--roll meets a requirement, such as the Shadow's "1 less Insight with an edge".

--Steps that may run before the power roll without committing the cast to paying.
local g_stepsThatDoNotCommit = {
    ActivatedAbilityRememberBehavior = true,
}

--- True when nothing that commits the cast to paying runs before this ability's own
--- power roll, so the roll card can still cancel the cast for free.
--- A roll whose filterTarget starts with "0" is display-only and never rolls.
--- @return boolean
function ActivatedAbility:PowerRollPrecedesPayment()
    for _,behavior in ipairs(self.behaviors or {}) do
        local typeName = behavior.typeName
        if typeName == "ActivatedAbilityPowerRollBehavior" then
            local filter = trim(tostring(behavior:try_get("filterTarget", "")))
            if filter ~= "0" and string.find(filter, "^0[%s{]") == nil then
                return true
            end
        elseif not g_stepsThatDoNotCommit[typeName] then
            return false
        end
    end
    return false
end

--- The discounts the caster's roll modifiers could give this ability once its roll
--- meets their requirement (e.g. an edge). Target-dependent conditions are left out:
--- there is no target yet when the action bar asks.
--- @param casterToken CharacterToken
--- @return nil|{cost: number, names: string[], requirements: string[], guids: string[]} the cheapest heroic cost, and the names, rollRequirement ids and guids of the modifiers giving it
function ActivatedAbility:ConditionalRollDiscount(casterToken)
    local creature = casterToken ~= nil and casterToken.properties or nil
    if creature == nil or self.resourceCost ~= CharacterResource.heroicResourceId or not self:PowerRollPrecedesPayment() then
        return nil
    end

    local best = nil
    local nullTarget = {lookupSymbols = {}}
    for _,context in ipairs(creature:GetActiveModifiers()) do
        local modifier = context.mod
        if modifier ~= nil and modifier:try_get("behavior") == "power" and modifier:try_get("overrideCost", false)
                and modifier:try_get("rollRequirement", "none") ~= "none" then
            local condition = modifier:try_get("activationCondition", false)
            if not (type(condition) == "string" and string.find(condition:lower(), "target") ~= nil) then
                local rollOptions = { ability = self, caster = creature, target = nullTarget }
                local hint = nil
                if modifier:ShouldShowInPowerRollDialog(context, creature, "ability_power_roll", rollOptions) then
                    hint = modifier:HintModifyPowerRolls(context, creature, "ability_power_roll", rollOptions)
                end
                if hint ~= nil and hint.result then
                    --Same symbols as when the cast pays, so the bar and the payment agree on the cost.
                    modifier:InstallSymbolsFromContext(context)
                    local symbols = { ability = self, mode = 1, charges = 1 }
                    modifier:AppendSymbols(symbols)
                    local cost = tonumber(ExecuteGoblinScript(modifier:try_get("resourceCostAmount", "1"), creature:LookupSymbol(symbols), 0, "Conditional cost discount"))
                    if cost ~= nil then
                        local requirement = modifier:try_get("rollRequirement", "none")
                        local guid = modifier:try_get("guid", "")
                        if best == nil or cost < best.cost then
                            best = { cost = cost, names = { modifier.name }, requirements = { requirement }, guids = { guid } }
                        elseif cost == best.cost then
                            best.names[#best.names+1] = modifier.name
                            best.requirements[#best.requirements+1] = requirement
                            best.guids[#best.guids+1] = guid
                        end
                    end
                end
            end
        end
    end
    return best
end

--A heroic cost the creature can't pay counts as affordable when a roll discount
--(e.g. an edge) would cover it. If the roll earns the discount, the discounted cost
--replaces this line when the cast pays; if it doesn't, the full cost is charged
--(RollUtils.ChargeFullCostIfDiscountUnused).
local g_getCostBeforeConditionalDiscount = ActivatedAbility.GetCost
function ActivatedAbility:GetCost(casterToken, options)
    local result = g_getCostBeforeConditionalDiscount(self, casterToken, options)
    if result.canAfford or result.cannotMove or result.outOfAmmo or casterToken == nil or casterToken.properties == nil then
        return result
    end

    local heroicEntry = nil
    for _,entry in ipairs(result.details or {}) do
        if entry.cost == CharacterResource.heroicResourceId and not entry.canAfford then
            heroicEntry = entry
        elseif not entry.canAfford then
            --something else (an action, a use limit) is unaffordable too.
            return result
        end
    end
    if heroicEntry == nil then
        return result
    end

    local discount = self:ConditionalRollDiscount(casterToken)
    if discount == nil or discount.cost >= (tonumber(heroicEntry.quantity) or 0) then
        return result
    end

    local discounted = DeepCopy(self)
    discounted.resourceNumber = discount.cost
    local discountedCost = g_getCostBeforeConditionalDiscount(discounted, casterToken, options)
    if not discountedCost.canAfford then
        return result
    end

    heroicEntry.canAfford = true
    heroicEntry.conditionalQuantity = discount.cost
    --What the full cost would pay. Charged only if the roll never earns the discount.
    heroicEntry.conditionalFullPayment = DeepCopy(heroicEntry.expendedOptions or {})
    result.canAfford = true
    result.conditionalDiscount = {
        cost = tonumber(heroicEntry.quantity) or 0,
        discountedCost = discount.cost,
        names = discount.names,
        requirements = discount.requirements,
        guids = discount.guids,
    }
    return result
end

--- Call just before a cast pays. A heroic line still marked conditionalFullPayment means
--- nothing re-priced it: the roll never earned the discount that let the cast start, so
--- the full cost is charged after all. Paying more than the creature has stops at 0
--- (CharacterResource:ClampQuantity). Returns the cost to pay instead, or nil when
--- there is no such line.
--- @param cost table a GetCost result
--- @return nil|table
function RollUtils.ChargeFullCostIfDiscountUnused(cost)
    local marked = false
    for _,entry in ipairs(cost.details or {}) do
        if entry.conditionalFullPayment ~= nil then
            marked = true
            break
        end
    end
    if not marked then
        return nil
    end

    local result = table.shallow_copy(cost)
    result.details = {}
    for _,entry in ipairs(cost.details or {}) do
        if entry.conditionalFullPayment ~= nil then
            local full = table.shallow_copy(entry)
            full.paymentOptions = DeepCopy(entry.conditionalFullPayment)
            full.conditionalFullPayment = nil
            entry = full
        end
        result.details[#result.details+1] = entry
    end
    result.conditionalDiscount = nil
    return result
end

--- CommitToPaying for a power roll cast. The cost is paid when the cast finishes, from
--- options.costOverride, so this swaps in the full cost when the roll never earned the
--- discount that let the cast start (RollUtils.ChargeFullCostIfDiscountUnused).
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param options table the cast's options
local function CommitToPayingPowerRoll(ability, casterToken, options)
    if not options.alreadyPaid then
        local cost = options.costOverride or ability:GetCost(casterToken, ActivatedAbility.PaymentCostOptions(options))
        local full = RollUtils.ChargeFullCostIfDiscountUnused(cost)
        if full ~= nil then
            options.costOverride = full
        end
    end
    ability:CommitToPaying(casterToken, options)
end

--How each roll requirement reads after "or 4 ..." in the roll card's explanation.
local g_rollRequirementPhrases = {
    edge = "with an edge",
    doubleedge = "with a double edge",
    bane = "with a bane",
    doublebane = "with a double bane",
    nobane = "without a bane",
    noedge = "without an edge",
    surges = "with a surge",
    skilled = "when skilled",
    unskilled = "when unskilled",
}

--- The roll card's explanation for a cast held until its conditional discount applies,
--- e.g. "You have 4 Insight. Coup de Grace costs 5, or 4 with an edge."
--- @param ability ActivatedAbility
--- @param caster creature
--- @param conditional {cost: number, discountedCost: number, names: string[], requirements: string[]}
--- @return string
function RollUtils.ConditionalDiscountExplanation(ability, caster, conditional)
    local phrases = {}
    local seen = {}
    for i,requirement in ipairs(conditional.requirements or {}) do
        local phrase = g_rollRequirementPhrases[requirement] or string.format("with %s", conditional.names[i] or "a discount")
        if not seen[phrase] then
            seen[phrase] = true
            phrases[#phrases+1] = phrase
        end
    end
    local resourceName = caster:GetHeroicResourceName()
    local available = tonumber(caster:GetHeroicOrMaliceResourcesAvailableToSpend()) or 0
    return string.format("You have %d %s. %s costs %d, or %d %s.", available, resourceName, ability.name,
        conditional.cost, conditional.discountedCost, table.concat(phrases, " or "))
end

--What each edge requirement reads as in the action bar's "Needs ..." line.
local g_rollRequirementNeeds = {
    edge = "an edge",
    doubleedge = "a double edge",
}

--- The action bar's line, in place of the keywords, for an ability the caster can only
--- afford once its roll earns a conditional discount, e.g. "Needs an edge" for a Shadow
--- short of Insight. Kept short so the line fits the chip at full size. A requirement other
--- than an edge falls back to the discount modifier's name.
--- @param conditional {names: string[], requirements: string[]} GetCost's conditionalDiscount
--- @return string
function RollUtils.ConditionalDiscountNeedText(conditional)
    local needs = {}
    local seen = {}
    for i,requirement in ipairs(conditional.requirements or {}) do
        local need = g_rollRequirementNeeds[requirement] or (conditional.names or {})[i] or "a discount"
        if not seen[need] then
            seen[need] = true
            needs[#needs+1] = need
        end
    end
    if #needs == 0 then
        needs[1] = "a discount"
    end
    return string.format("Needs %s", table.concat(needs, " or "))
end

--Discount requirements a trigger's edge can meet, with the most banes the roll may have for
--that edge to count: two or more banes rule out an edge, and any bane a double edge.
local g_edgeRequirements = { edge = 1, doubleedge = 0 }
local g_edgeModTypes = { edge = true, double_edge = true, bane_edge = true, bane_double_edge = true }
--Trigger effects that turn a bane into an edge, so the roll's banes don't stop them.
local g_baneTurningModTypes = { bane_edge = true, bane_double_edge = true }

--- True when the discount waits for an edge and a friendly power roll trigger offered on
--- this roll could give one (e.g. the Conduit's Word of Guidance). Those triggers are only
--- offered once the dice are thrown, so a roll held before the throw could never get it.
--- The second value is the most banes a target's roll can have for that edge to still
--- count (see CharacterModifier:CheckRollRequirement): 1 for "an edge", 0 for "a double
--- edge". It is nil when a trigger turns banes into edges, as banes don't stop that one.
--- The third value lists who could give the edge and with which trigger, so the roll card
--- can say why the dice may be thrown.
--- @param multitargets table[] the roll's target rows, with the triggers TriggerModsPowerRoll found
--- @param conditional {requirements: string[], guids: string[]} GetCost's conditionalDiscount
--- @return boolean couldHelp
--- @return integer|nil maxBanes
--- @return {name: string, trigger: string}[] helpers the trigger owners' names and the triggers' names, one entry per owner and trigger
function RollUtils.TriggerCouldGiveDiscountEdge(multitargets, conditional)
    local maxBanes = nil
    for _,requirement in ipairs(conditional.requirements or {}) do
        local allowed = g_edgeRequirements[requirement]
        if allowed ~= nil and (maxBanes == nil or allowed > maxBanes) then
            maxBanes = allowed
        end
    end
    local helpers = {}
    --A trigger can only help a discount that needs an edge, and the hold ends only once one
    --of the discount's own modifiers (guids) is on the roll. With none listed, waiting for a
    --trigger can't help.
    if maxBanes == nil or #(conditional.guids or {}) == 0 then
        return false, nil, helpers
    end
    --A trigger offered on several targets (one row per target) is listed once.
    local listed = {}
    local turnsBanes = false
    for _,target in ipairs(multitargets or {}) do
        for _,row in ipairs(target.triggers or {}) do
            local effect = row.modifier ~= nil and row.modifier:try_get("powerRollModifier") or nil
            --A trigger that needs something on the roll first (Turnabout is Fair Play needs a
            --bane) can't be judged before the throw, so it doesn't count.
            if not row.hostile and effect ~= nil and effect:try_get("rollRequirement", "none") == "none" then
                --The trigger's own effect, and the options its owner can pay for now. The roll
                --card hides an option the owner can't afford (Focus Fire!'s edge costs 1 Essence).
                local powerMods = { effect }
                local owner = dmhub.GetTokenById(row.charid)
                if owner ~= nil and owner.valid and owner.properties ~= nil then
                    for _,option in ipairs(owner.properties:GetAdditionalCostModifiersForPowerTableTrigger(row.modifier)) do
                        local _, affordable = owner.properties:GetTriggerOptionCost(option)
                        if affordable then
                            powerMods[#powerMods+1] = option
                        end
                    end
                end
                for _,powerMod in ipairs(powerMods) do
                    local modtype = powerMod:try_get("modtype", "none")
                    if g_edgeModTypes[modtype] then
                        local key = tostring(row.charid) .. row.modifier:try_get("guid", "")
                        if not listed[key] then
                            listed[key] = true
                            helpers[#helpers+1] = { name = creature.GetTokenDescription(owner), trigger = row.modifier.name }
                        end
                        if g_baneTurningModTypes[modtype] then
                            turnsBanes = true
                        end
                    end
                end
            end
        end
    end
    if #helpers == 0 then
        return false, nil, helpers
    end
    return true, (not turnsBanes) and maxBanes or nil, helpers
end

--- @class creature
--- @field keptPowerRollDice? {turnid: string, dice: {numFaces: integer, result: integer}[]} Dice this creature threw and then cancelled under "Strictly Enforce Rolls"; its next power roll this turn lands on them. See RollUtils.KeepThrownDice.

--The turn kept dice belong to: the turn in progress, whoever is taking it. Between turns
--they belong to that gap, which ends when the next turn starts. Out of combat this is nil
--and no dice are kept: a cancelled roll there can simply be made again.
--- @return string|nil
local function KeptDiceTurn()
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return nil
    end
    local turnid = queue:GetTurnId()
    if turnid ~= nil then
        return turnid
    end
    --turnNumber counts the turns started this combat, so each gap between turns differs.
    return string.format("%s-%s-%s-between", tostring(queue.guid), tostring(queue.round), tostring(queue.turnNumber))
end

--- Keeps the dice of a roll that was thrown and then cancelled (a roll held for its cost
--- discount), so the caster's next power roll this turn lands on them. Under "Strictly
--- Enforce Rolls" a roll's result stands: cancelling must not buy a fresh roll. Stored on
--- the creature, so it is synced and survives a reload.
--- @param casterToken CharacterToken
--- @param rollInfo ChatMessageDiceRollInfoLua the thrown roll
--- @param turnid string|nil KeptDiceTurn when the dice were thrown, so a card left open into the next turn doesn't carry them there. Nil (out of combat) keeps nothing.
function RollUtils.KeepThrownDice(casterToken, rollInfo, turnid)
    if turnid == nil then
        return
    end
    local dice = {}
    for _,die in ipairs(rollInfo.rolls or {}) do
        if die.numFaces ~= nil and die.result ~= nil then
            dice[#dice+1] = {numFaces = die.numFaces, result = die.result}
        end
    end
    if #dice == 0 then
        return
    end
    casterToken:ModifyProperties{
        description = "Keep cancelled dice",
        --Not undoable: undoing it would hand back the fresh roll it exists to prevent.
        undoable = false,
        execute = function()
            casterToken.properties.keptPowerRollDice = {turnid = turnid, dice = dice}
        end,
    }
end

--- The dice the caster's next power roll must land on (see RollUtils.KeepThrownDice), or
--- nil when none were kept this turn.
--- @param casterToken CharacterToken
--- @return nil|{numFaces: integer, result: integer}[]
function RollUtils.KeptDice(casterToken)
    local kept = casterToken.properties:try_get("keptPowerRollDice")
    if kept == nil or kept.turnid ~= KeptDiceTurn() then
        return nil
    end
    return DeepCopy(kept.dice)
end

--- Forgets the kept dice, if any: the caster's next throw uses them up.
--- @param casterToken CharacterToken
function RollUtils.ClearKeptDice(casterToken)
    if casterToken.properties:try_get("keptPowerRollDice") == nil then
        return
    end
    casterToken:ModifyProperties{
        description = "Use kept dice",
        undoable = false,
        execute = function()
            casterToken.properties.keptPowerRollDice = nil
        end,
    }
end

-- Local alias so existing call sites in this file keep working.
local DiceResultToTier = RollUtils.DiceResultToTier

--- Pick an alternative of an "or" choice group for an AI-driven cast that
--- nobody chose by hand. Monster AI code may replace this function (keep a
--- reference to the old one and call it for groups it does not care about).
--- The default: for damage types, the type the target resists least
--- (immunity lowest, weakness highest); for anything else, the first
--- alternative naming a condition the target neither has nor is immune to.
--- Ties and anything unrecognized go to the first alternative.
--- @param args {caster: creature, target: CharacterToken, ability: ActivatedAbility|nil, tier: number, tierText: string, groupIndex: number, group: table, alternatives: string[]}
--- @return number altIndex
function ActivatedAbilityPowerRollBehavior.ChooseOrAlternativeForAI(args)
    local target = args.target
    if target == nil or not target.valid or target.properties == nil then
        return 1
    end
    local targetCreature = target.properties

    if args.group.damageTypes then
        local bestIndex = 1
        local bestDr = nil
        local keywords = args.ability ~= nil and args.ability.keywords or nil
        for ai,alt in ipairs(args.alternatives) do
            local resistance = targetCreature:DamageResistance(string.lower(trim(alt)), keywords)
            local dr = (resistance ~= nil and resistance.dr) or 0
            if bestDr == nil or dr < bestDr then
                bestIndex = ai
                bestDr = dr
            end
        end
        return bestIndex
    end

    local immunities = targetCreature:GetConditionImmunities() or {}
    for ai,alt in ipairs(args.alternatives) do
        local word = string.match(string.lower(regex.ReplaceAll(alt, "<[^<>]*?>", "")), "(%a+)")
        local condition = word ~= nil and CharacterCondition.conditionsByName[word] or nil
        if condition ~= nil and (not targetCreature:HasCondition(condition.id)) and not immunities[condition.id] then
            return ai
        end
    end
    return 1
end

--Resolve the "or" choice groups in a tier command to the alternatives
--picked in the roll dialog for this target (see GetOrChoicesForTarget;
--written by the power table's tier labels, synced across clients via
--UploadProperties). Choices are read from the PRIMARY rollProperties, the
--one the dialog writes: a per-target clone is a snapshot taken whenever the
--dialog last recalculated, so a click after that left it with a stale pick.
--A clone is only consulted when the primary has no choices at all. For an
--AI-driven caster, groups nobody chose go to ChooseOrAlternativeForAI and the
--pick is recorded for this target; otherwise they resolve to option 1.
local function ResolveTierOrChoices(primaryProperties, targetProperties, tier, command, targetToken, casterToken, ability)
    if type(command) ~= "string" then
        return command
    end
    local targetid = targetToken ~= nil and targetToken.charid or nil

    local source = primaryProperties
    if source == nil or (source:try_get("orChoices") == nil and source:try_get("orChoicesByTarget") == nil) then
        source = targetProperties or primaryProperties
    end
    local choices = ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(source, targetid)

    local groups = ActivatedAbilityDrawSteelCommandBehavior.ParseOrGroups(command)
    if groups ~= nil and targetid ~= nil and primaryProperties ~= nil and casterToken ~= nil
            and creature.IsTokenAIControlled(casterToken.charid) then
        local picks = nil
        for gi,g in ipairs(groups) do
            local key = string.format("%d:%d", tier, gi)
            if choices == nil or choices[key] == nil then
                local alternatives = {}
                for ai,alt in ipairs(g.alts) do
                    alternatives[ai] = string.sub(command, alt.s, alt.e)
                end
                local ok, pick = pcall(ActivatedAbilityPowerRollBehavior.ChooseOrAlternativeForAI, {
                    caster = casterToken.properties,
                    target = targetToken,
                    ability = ability,
                    tier = tier,
                    tierText = command,
                    groupIndex = gi,
                    group = g,
                    alternatives = alternatives,
                })
                if not ok then
                    print("OrChoice:: AI choice failed:", pick)
                    pick = 1
                end
                if type(pick) == "number" and pick >= 1 and pick <= #g.alts then
                    picks = picks or {}
                    picks[key] = math.floor(pick)
                end
            end
        end
        if picks ~= nil then
            --record them so later readers (trigger symbols) see the same pick.
            local byTarget = primaryProperties:get_or_add("orChoicesByTarget", {})
            local own = byTarget[targetid] or {}
            byTarget[targetid] = own
            local merged = {}
            for k,v in pairs(choices or {}) do
                merged[k] = v
            end
            for k,v in pairs(picks) do
                own[k] = v
                merged[k] = v
            end
            choices = merged
        end
    end

    return ActivatedAbilityDrawSteelCommandBehavior.ResolveOrGroupsForTier(command, choices, tier)
end

local g_TierNames = {"!", "@", "#"}

ActivatedAbilityPowerRollBehavior.tierNames = g_TierNames

ActivatedAbility.RegisterType
{
    id = 'power_roll',
    text = 'Ability Power Roll',
    createBehavior = function()
        return ActivatedAbilityPowerRollBehavior.new{
            tiers = {"", "", ""},
            roll = "2d10 + Highest Characteristic",
        }
    end,
}

function ActivatedAbilityPowerRollBehavior:SummarizeBehavior(ability, creatureLookup)
    return "Ability Power Roll"
end

-- Scan each tier's text for "<word> damage" patterns (e.g. "2 fire damage",
-- "6 fire damage; push 2") and add the preceding word as a damage-type
-- candidate. Entries that do not match a real damage type are harmless --
-- callers resolve against a known set (e.g. g_damageTypeIconDisplay).
function ActivatedAbilityPowerRollBehavior:AccumulateDamageTypes(ability, result)
    local tiers = self:try_get("tiers")
    if tiers == nil then
        return
    end
    for _,tierText in ipairs(tiers) do
        if type(tierText) == "string" then
            for word in string.gmatch(tierText, "(%w+)%s+damage") do
                result[#result+1] = string.lower(word)
            end
        end
    end
end

local g_tierDamagePattern = "^(?<prefix>.*?)(?<damage>\\d+)\\s+((?<type>[a-zA-Z]+)\\s+)?damage(?<suffix>.*)$"

--Rewrite a tier's first damage clause to the given type ("5 damage" -> "5 fire damage").
--- @param tierText string
--- @param damageType string
--- @return string
function ActivatedAbilityPowerRollBehavior.RetypeTierDamage(tierText, damageType)
    local m = regex.MatchGroups(tierText, g_tierDamagePattern)
    if m == nil then
        return tierText
    end
    return m.prefix .. m.damage .. " " .. damageType .. " damage" .. m.suffix
end

--Modify Ability's "Damage Type: Add" offers extra types as modes; the chosen mode's type
--retypes every tier for this cast.
--- @param ability ActivatedAbility
--- @param options nil|table
--- @return string|nil
local function ModeDamageType(ability, options)
    local mode = options ~= nil and options.symbols ~= nil and options.symbols.mode or nil
    if mode == nil or not ability.multipleModes then
        return nil
    end
    local modeInfo = ability:try_get("modeList", {})[mode]
    return modeInfo ~= nil and modeInfo.damageType or nil
end

--if we have targets, the actual tier should be equal to one of the tiers found among the targets.
--- @param tier number
--- @param multitargets nil|({token: CharacterToken, tier: number}[])
--- @return number
local function NormalizeTierBasedOnMultitargets(tier, multitargets)
    if multitargets == nil or #multitargets == 0 then
        return tier
    end

    for _,target in ipairs(multitargets) do
        if target.tier == tier then
            return tier
        end
    end

    return multitargets[1].tier
end

--- @return nil|({token: CharacterToken, tier: number}[])
local function CalculateMultitargetsFromRollProperties(rollMessage, rollResult)

    rollResult = rollResult or rollMessage

    if rollMessage == nil or (not rollMessage.properties:has_key("multitargets")) then
        return nil
    end

    local multitargets = {}
    for i,target in ipairs(rollMessage.properties.multitargets) do
        if target.tokenid then
            --the multitargets give boons relative to the base roll, so we apply any different in boons.
            local rollInfo = RollUtils.EffectiveRollForTarget(rollResult, target)

            local tier = rollMessage.properties:try_get("overrideTier") or DiceResultToTier(rollInfo)

            multitargets[#multitargets+1] = {
                token = dmhub.GetCharacterById(target.tokenid),
                tier = tier,
            }
        end
    end
    return multitargets
end

--- Note: rollProperties MAY be a typed object, or just a raw table.
ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom = function(rollProperties, caster, options)

    local m_fullyImplemented = false
    if (options ~= nil and options.ability ~= nil) then
        local implLevel = options.ability:try_get("implementation", 1)
        m_fullyImplemented = implLevel == 3 or implLevel == 4 --if silver or gold then fully implemented. Maybe this should only be gold? Not sure.
    end

    if rollProperties ~= nil and rawget(rollProperties, "fullyImplemented") then
        m_fullyImplemented = true
    end

    return function(parentPanel)
        local m_diceFaces = {}
        local m_numDice = 0
        local m_endTime = nil
        local m_mod = 0
        local m_rollInfo
        local m_rollInfoKey
        local m_finished = false
        --A change to edges or banes made while the dice are still rolling (e.g. a
        --hero's triggered bane pressed straight after the throw). Written to the
        --roll's chat message when the dice land.
        local m_pendingRollProperties = nil
        local m_tierFinished = nil
        local m_multitargetResults = nil

        --Writes roll properties to this roll's chat message, so the table and every
        --client's chat card show the result with those edges and banes.
        local function UploadToRollMessage(props)
            for _,msg in ipairs(chat.messages) do
                if msg.key == m_rollInfoKey then
                    msg:UploadProperties(props)
                    return
                end
            end
            --Not in the chat list (a re-roll can be missing from it): upload through
            --the roll itself.
            if m_rollInfo ~= nil then
                local ok, err = pcall(function() m_rollInfo:UploadProperties(props) end)
                if not ok then
                    print("ROLL:: could not upload edges and banes to the roll:", err)
                end
            end
        end

        --The roll dialog's selected target (charid), and whether the roll has
        --more than one target. With several targets an "or" click is recorded
        --for the selected target only; see the tier label's press handler.
        local m_orTargetId = nil
        local m_orMultiTarget = false
        --a secret Critical row (RollPropertiesPowerTable.IsCriticalSecret) stays
        --collapsed until the dice land on a natural 19-20.
        local m_critSecret = RollPropertiesPowerTable.IsCriticalSecret(rollProperties)
        local m_critRevealed = false
        --Does this roll land on the table's 4th "Critical" tier? Only tables that
        --define one; DiceResultToTier is shared and still caps at 3.
        local function CriticalRolled(info)
            return rollProperties.tiers[4] ~= nil and (info.naturalRoll or 0) >= 19
        end
        local tbl = gui.Table{
            width = "100%",
            height = "auto",
            flow = "vertical",
            classes = {"bg"},
            bgimage = true,
            styles = ThemeEngine.MergeStyles{
                {
                    selectors = {"row"},
                    bgcolor = "@bg",
                },
                {
                    selectors = {"row", "highlight"},
                    bgcolor = "@accent",
                },
                {
                    --Full black rather than @fgInverse: the accent-gold result
                    --row wants maximum text contrast, especially next to the
                    --alpha-dimmed unchosen "or" alternatives.
                    selectors = {"label", "highlight"},
                    color = "#000000",
                },
                {
                    selectors = {"row", "flash"},
                    brightness = 3,
                    transitionTime = 1,
                },
                {
                    --A pressable row (after the roll, to override the tier) shows
                    --hover with an accent outline only. A fill or brightness change
                    --washes out the tier text, and the Director hovers these rows
                    --constantly to pick "or" options. The selected row cannot be
                    --pressed, so it gets no hover at all.
                    selectors = {"row", "selectable", "hover", "~highlight"},
                    borderWidth = 1,
                    borderColor = "@accent",
                }
            },
            think = function(element)
                if m_rollInfo ~= nil then
                    --check if we have an update to the message.

                    local message
                    for _,msg in ipairs(chat.messages) do
                        if msg.key == m_rollInfoKey then
                            message = msg
                            break
                        end
                    end

                    if message ~= nil then
                        m_rollInfo = message

                        local tier = DiceResultToTier(m_rollInfo)

                        tier = m_rollInfo.properties:try_get("overrideTier") or tier

                        local multitargetsChanged = false
                        local multitargets = nil
                        if m_finished then
                            multitargets = CalculateMultitargetsFromRollProperties(m_rollInfo)
                            tier = NormalizeTierBasedOnMultitargets(tier, multitargets)
                            --the same Critical promotion as the dice-end path below.
                            --Without it this re-check, every think, knocked a landed
                            --Critical straight back down to tier 3.
                            if m_rollInfo.properties:try_get("overrideTier") == nil and CriticalRolled(m_rollInfo) then
                                tier = 4
                            end
                            if multitargets ~= nil and m_multitargetResults ~= nil then
                                if #multitargets ~= #m_multitargetResults then
                                    multitargetsChanged = true
                                else
                                    for i=1,#multitargets do
                                        --A multitarget entry can be token-less (e.g. an object
                                        --target, or a token removed mid-cast). Compare by charid
                                        --only when both sides still have a token; a nil/non-nil
                                        --mismatch counts as changed.
                                        local tokA = multitargets[i].token
                                        local tokB = m_multitargetResults[i].token
                                        local idA = tokA ~= nil and tokA.charid or nil
                                        local idB = tokB ~= nil and tokB.charid or nil
                                        if idA ~= idB or multitargets[i].tier ~= m_multitargetResults[i].tier then
                                            multitargetsChanged = true
                                        end
                                    end
                                end
                            elseif multitargets ~= nil then
                                multitargetsChanged = true
                            end

                            m_multitargetResults = multitargets
                        end

                        if m_tierFinished ~= nil and (tier ~= m_tierFinished or multitargetsChanged) then
                            m_tierFinished = tier
                            element:FireEventTree("tier", m_tierFinished, true, multitargets)
                        end
                    end
                end

                if m_endTime ~= nil and dmhub.Time() > m_endTime then
                    --m_endTime is only set by diceface, which follows beginRoll storing m_rollInfo.
                    ---@cast m_rollInfo -nil
                    element:FireEvent("diceend")
                    m_endTime = nil
                    m_finished = true

                    if m_pendingRollProperties ~= nil then
                        UploadToRollMessage(m_pendingRollProperties)
                        m_pendingRollProperties = nil
                    end

                    local tier = DiceResultToTier(m_rollInfo)

                    local multitargets = CalculateMultitargetsFromRollProperties(m_rollInfo, nil)
                    tier = NormalizeTierBasedOnMultitargets(tier, multitargets)

                    --Promote to the "Critical" row (tier 4) on a natural 19-20, but only for power
                    --tables that actually define a 4th "Critical" outcome. 3-tier ability rolls are
                    --untouched (DiceResultToTier is shared and intentionally still returns 1-3).
                    local critPromoted = CriticalRolled(m_rollInfo)
                    if critPromoted then
                        tier = 4
                        m_critRevealed = true
                    end

                    tier = m_rollInfo.properties:try_get("overrideTier") or tier

                    m_tierFinished = tier
                    element:FireEventTree("tier", tier, true, multitargets)


                    local critEligible = false
                    if options ~= nil and options.ability ~= nil then
                        critEligible = options.ability:CanCriticalHit()
                    end

                    local eventName = string.format("UI.PowerRoll_Tier%d", tier)
                    if tier == 4 then
                        eventName = "UI.PowerRoll_Crit"
                    elseif critEligible and m_rollInfo.naturalRoll >= caster:CalculateNamedCustomAttribute("Critical Threshold") then
                        eventName = "UI.PowerRoll_Crit"
                    end

                    audio.DispatchSoundEvent(eventName, { tokenid = caster ~= nil and dmhub.LookupTokenId(caster) or nil })
                end
            end,

            recalculatedMultiTargets = function(element, multiTargets, rollProperties)
                if not m_finished then
                    --before the throw there is no message yet: the throw itself sends these.
                    if m_rollInfoKey ~= nil then
                        m_pendingRollProperties = rollProperties
                    end
                    return
                end

                UploadToRollMessage(rollProperties)
            end,

            beginRoll = function(element, rollInfo, rollid)

                m_diceFaces = {}
                m_numDice = 0
                m_endTime = nil
                m_finished = false
                m_tierFinished = nil
                --m_pendingRollProperties is kept on purpose: an edge pressed during the last
                --throw still uploads when this one lands.
                --a re-roll hides a secret Critical again until it lands.
                m_critRevealed = false

                element.thinkTime = 0.1
                m_rollInfo = rollInfo
                m_rollInfoKey = rollid
                m_mod = rollInfo.total
                for _,roll in ipairs(rollInfo.rolls) do
                    m_mod = m_mod - roll.result
					local events = chat.DiceEvents(roll.guid)
					if events ~= nil then
						events:Listen(element)
                        m_numDice = m_numDice + 1
					end
                end

                if #rollInfo.rolls == 0 then
                    element:FireEvent("diceface", "none", 0, 0)
                end
            end,
            diceend = function(element)
            end,

            diceface = function(element, diceguid, num, timeRemaining)
                if m_finished then
                    return
                end

                local endTime = dmhub.Time() + timeRemaining
                m_diceFaces[diceguid] = num
                if m_endTime == nil or endTime > m_endTime then
                    m_endTime = endTime
                end

                local total = m_mod
                local count = 0
                for _,value in pairs(m_diceFaces) do
                    count = count + 1
                    total = total + value
                end

                if count == m_numDice then
                    local tier = DiceResultToTier{
                        total = total,
                        naturalRoll = total - m_mod,
                        boons = m_rollInfo.surges,
                        banes = m_rollInfo.shields,
                        autofailure = m_rollInfo.autofailure,
                        autosuccess = m_rollInfo.autosuccess,
                        nottierone = m_rollInfo.nottierone,
                        nottierthree = m_rollInfo.nottierthree,
                        tiers = m_rollInfo.tiers,
                    }

                    element:FireEventTree("tier", tier)
                end
            end,
        }

        local children = {}
        --math.max so power tables with an optional 4th "Critical" tier render a 4th row;
        --3-tier ability rolls still produce exactly #g_TierNames rows.
        for i=1, math.max(#g_TierNames, #rollProperties.tiers) do
            --Tier 4 = "Critical": DrawSteelGlyphs has no crit glyph, so use a plain text label.
            local tierIcon
            if i == 4 then
                tierIcon = gui.Label{ hpad = 0, textAlignment = "left", text = "Critical", width = "16%", fontSize = 14, height = 20, valign = "center", }
            else
                tierIcon = gui.Label{ hpad = 0, textAlignment = "left", fontFace = "DrawSteelGlyphs", text = cond(i == 1, '!', cond(i == 2, '@', '#')), width = "16%", fontSize = 34, height = 20, valign = "center", }
            end

            local row = gui.TableRow{
                classes = cond(i == 4 and m_critSecret, {"collapsed"}, nil),
                bgimage = true,
                width = "100%",
                height = "auto",
                press = function(element)
                    element:FireEvent("pressTierRow")
                end,
                --Named so the tier label can forward non-link clicks here; see
                --the label's press handler below.
                pressTierRow = function(element)
                    --DIAG: log every tier-row press attempt for the prompt-hang
                    --investigation, including rejected ones. Safe to keep.
                    print(string.format("ROLLDIAG:: tier row %d pressed selectable=%s highlight=%s T=%.2f",
                        i, tostring(element:HasClass("selectable")), tostring(element:HasClass("highlight")), dmhub.Time()))
                    if (not element:HasClass("selectable")) or element:HasClass("highlight") then
                        return
                    end

                    m_tierFinished = i
                    rollProperties.overrideTier = i
                    rollProperties.overrideMessage = string.format("%s overrode the result", dmhub.userDisplayName)
                    --who did it, for a record of play (History): the Director, or the player's name.
                    rollProperties.overrideBy = dmhub.isDM and "Director" or dmhub.userDisplayName
                    m_rollInfo:UploadProperties(rollProperties)

                    element.parent:FireEventTree("tier", i, true)

                    if options ~= nil and options.onTierOverride ~= nil then
                        options.onTierOverride(i)
                    end
                end,
                tier = function(element, tierNumber, finish, multitargets)
                    if (not finish) and (not g_animateTiers:Get()) then
                        return
                    end
                    if finish then
                        element:FireEventTree("finishRoll", tierNumber)
                    end
                    if i == 4 and m_critSecret then
                        element:SetClass("collapsed", not m_critRevealed)
                    end
                    element:SetClassTree("highlight", tierNumber == i)
                    if tierNumber == i and finish then
                        element:PulseClass("flash")
                    end

                    if finish then
                        --SetClassTree so the descendant labels can gate their hover
                        --recolor on "selectable" too (see the {label, selectable, hover}
                        --rule); the press guard above still reads it off the row itself.
                        --Not while the Monster AI is driving the dialog: it completes
                        --the roll itself, so the rows must offer no click-to-override
                        --affordance. "aiDriven" is put on this subtree by the embedded
                        --roll dialog's ShowDialog before the dice land.
                        --Nor under "Strictly Enforce Rolls": overriding the tier the
                        --dice produced is exactly what that setting withdraws. Only
                        --the row's tier override goes -- clicking an "or" alternative
                        --in the tier text is a legitimate choice and runs on its own
                        --path (the label's `or:` link handler), untouched.
                        element:SetClassTree("selectable",
                            (not element:HasClass("aiDriven")) and (not StrictRollsEnforced()))
                    end
                end,
                tierIcon,
                gui.Panel{
                    vpad = 2,
                    width = "54%",
                    halign = "left",
                    height = "auto",
                    valign = "center",
                    hpad = 0,
                    gui.Label{
                        text = FormatTierTextWithOrChoices(rollProperties.tiers[i] or "", caster, m_fullyImplemented, i, rollProperties, m_orTargetId),
                        fontSize = 15,
                        width = 280,
                        height = "auto",
                        vpad = 0,
                        links = true,
                        --a label's text glyphs are not a raycast surface; the
                        --press handler below never fires without a (near
                        --invisible) bgimage backing.
                        bgimage = "panels/square.png",
                        bgcolor = "#00000001",
                        --Clicking an "or" alternative selects it; any other click
                        --on the label behaves like a click on the row (tier
                        --override), which the label's own press would otherwise
                        --swallow.
                        --The roll dialog fires prepare with its options before
                        --each refreshMods; its targetCreature is the target the
                        --tier rows currently show (the selected one, last).
                        prepare = function(element, dialogOptions)
                            if type(dialogOptions) ~= "table" then
                                return
                            end
                            local targetCreature = dialogOptions.targetCreature
                            m_orTargetId = targetCreature ~= nil and dmhub.LookupTokenId(targetCreature) or nil
                            local ids = {}
                            local count = 0
                            for _,target in ipairs(dialogOptions.multitargets or {}) do
                                local id = target.token ~= nil and target.token.charid or nil
                                if id ~= nil and not ids[id] then
                                    ids[id] = true
                                    count = count + 1
                                end
                            end
                            m_orMultiTarget = count > 1
                        end,
                        press = function(element)
                            local link = element.linkHovered
                            if link ~= nil then
                                local t, g, a = string.match(link, "^or:(%d+):(%d+):(%d+)$")
                                if t ~= nil then
                                    --several targets: the click picks for the
                                    --selected target; shift+click for all of them.
                                    local targetid = nil
                                    if m_orMultiTarget and m_orTargetId ~= nil and not dmhub.modKeys["shift"] then
                                        targetid = m_orTargetId
                                    end
                                    SetOrChoice(rollProperties, tonumber(t), tonumber(g), tonumber(a), targetid)
                                    parentPanel:FireEventTree("refreshMods")
                                    if m_rollInfo ~= nil then
                                        m_rollInfo:UploadProperties(rollProperties)
                                    end
                                    if options ~= nil and options.onOrChoiceChanged ~= nil then
                                        options.onOrChoiceChanged()
                                    end
                                    return
                                end
                            end
                            element:FireEventOnParents("pressTierRow")
                        end,
                        hoverLink = function(element, link)
                            if string.starts_with(link, "or:") then
                                local targetToken = (m_orMultiTarget and m_orTargetId ~= nil) and dmhub.GetTokenById(m_orTargetId) or nil
                                if targetToken ~= nil then
                                    gui.Tooltip(string.format("Click to choose this option for %s.\nShift+click to choose it for every target.", creature.GetTokenDescription(targetToken)))(element)
                                else
                                    gui.Tooltip("Click to choose this option")(element)
                                end
                            end
                        end,
                        dehoverLink = function(element, link)
                            element.tooltip = nil
                        end,
                        refreshMods = function(element)
                            element.text = FormatTierTextWithOrChoices(rollProperties.tiers[i] or "", caster, m_fullyImplemented, i, rollProperties, m_orTargetId)
                        end,
                        finishRoll = function(element, tierNumber)
                            if i >= tierNumber then
                                rollProperties.tiers[i] = string.gsub(rollProperties.tiers[i], "{#", "{!")
                            end
                        end,
                    },
                },

                gui.Panel{
                    vpad = 0,
                    width = "24%",
                    height = "auto",
                    maxHeight = 80,
                    vscroll = true,
                    halign = "right",
                    valign = "center",
                    flow = "horizontal",
                    wrap = true,
                    tier = function(element, tierNumber, finish, multitargets)
                        if multitargets == nil then
                            element.children = {}
                        end

                        local children = {}

                        for _,target in ipairs(multitargets or {}) do
                            if target.tier == i then
                                children[#children+1] = gui.CreateTokenImage(target.token, {
                                    width = 20,
                                    height = 20,
                                    halign = "right",
                                    valign = "center",
                                    bgcolor = "white",
                                })
                            end
                        end

                        element.children = children
                    end,
                },
            }

            children[#children+1] = row
        end

        tbl.children = children

        

        parentPanel.children = {tbl}
    end
end

function ActivatedAbility:HasPotency()
    for i,behavior in ipairs(self.behaviors) do
        if behavior:HasPotency() then
            return true
        end
    end

    return false
end

function ActivatedAbilityBehavior:HasPotency()
end

function ActivatedAbilityPowerRollBehavior:HasPotency()
    local pattern = "\\b[a-zA-Z]\\s*<\\s*([0-9]+|weak|average|strong)"
    for _,tier in ipairs(self.tiers) do
        if regex.MatchGroups(tier, pattern) ~= nil then
            return true
        end
    end

    return false
end

RegisterGoblinScriptSymbol(ActivatedAbility, {
	name = "Has Potency",
	type = "boolean",
	desc = "Whether this ability includes potency.",
	examples = {"Ability has Potency"},
	calculate = function(c)
        return c:HasPotency()
	end,
})


--placed here for easy reference. Tells us if a generic melee free strike
--would have banes applied to it.
--- @param targetToken CharacterToken
--- @return boolean
function creature:HasBanesOnGenericFreeStrike(targetToken)
    local modifiersOnCaster = self:GetActiveModifiers()
    local ability = MCDMUtils.GetStandardAbility("Generic Opportunity Attack")

    local roll = "2d10"
    local targetCreature = targetToken.properties

    for _,mod in ipairs(modifiersOnCaster) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, self, "ability_power_roll", {ability = ability, caster = self, target = targetCreature, attribute = self:try_get("attrid"), skills = {self:try_get("skillid")}})

        if m ~= nil and m.modifier.name ~= "Cover" then
            m.hint = m.modifier:HintModifyPowerRolls(mod, self, "ability_power_roll", {
                ability = ability,
                target = targetCreature,
                --attribute = self:try_get("attrid"),
                --skills = {self:try_get("skillid")}
            })
            if m.hint ~= nil and m.hint.result then
                roll = m.modifier:ModifyPowerRolls(mod, self, "ability_power_roll", roll, {
                    ability = ability,
                    target = targetCreature,
                })
            end
        end

    end

    local modifiersOnTarget = targetCreature:GetActiveModifiers()
    for _,mod in ipairs(modifiersOnTarget) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, targetCreature, "enemy_ability_power_roll", {ability = ability, caster = self, target = targetCreature})

        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRolls(mod, targetCreature, "enemy_ability_power_roll", {
                ability = ability,
                caster = self,
                target = targetCreature,
                --attribute = self:try_get("attrid"),
                --skills = {self:try_get("skillid")}
            })
            if m.hint ~= nil and m.hint.result then
                roll = m.modifier:ModifyPowerRolls(mod, targetCreature, "enemy_ability_power_roll", roll, {
                    ability = ability,
                    caster = self,
                    target = targetCreature,
                })
            end
        end
    end

    return string.find(string.lower(roll), "bane") ~= nil
end

--Returns a list of modifier descriptions that would apply to an ability's
--power roll against a given target. Returns an empty list if the ability
--has no power roll behavior.
--- @param ability ActivatedAbility
--- @param targetToken CharacterToken
--- @return table
function creature:DescribeModifiersOnTarget(ability, targetToken)
    local result = {}

    --check if this ability has a power roll behavior.
    local hasPowerRoll = false
    for _,behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            hasPowerRoll = true
            break
        end
    end

    if not hasPowerRoll then
        return result
    end

    local targetCreature = targetToken.properties

    --caster's modifiers.
    local modifiersOnCaster = self:GetActiveModifiers()
    local indexByCoreKey = {}
    for _,mod in ipairs(modifiersOnCaster) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, self, "ability_power_roll", {ability = ability, caster = self, target = targetCreature, attribute = self:try_get("attrid"), skills = {self:try_get("skillid")}})
        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRolls(mod, self, "ability_power_roll", {
                ability = ability,
                target = targetCreature,
            })
            if m.hint ~= nil and m.hint.result then
                --Two imbued weapons each carry their own core bonus; list only the best one.
                local coreKey = DSImbuement.CoreDamageBonusKey(m.modifier)
                if coreKey == nil then
                    result[#result+1] = m
                elseif indexByCoreKey[coreKey] == nil then
                    result[#result+1] = m
                    indexByCoreKey[coreKey] = #result
                elseif DSImbuement.CoreDamageBonusIsBetter(result[indexByCoreKey[coreKey]], m) then
                    result[indexByCoreKey[coreKey]] = m
                end
            end
        end
    end

    --target's modifiers.
    local modifiersOnTarget = targetCreature:GetActiveModifiers()
    for _,mod in ipairs(modifiersOnTarget) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, targetCreature, "enemy_ability_power_roll", {ability = ability, caster = self, target = targetCreature})
        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRolls(mod, targetCreature, "enemy_ability_power_roll", {
                ability = ability,
                caster = self,
                target = targetCreature,
            })
            if m.hint ~= nil and m.hint.result then
                result[#result+1] = m
            end
        end
    end

    return result
end


---@type ActiveRollLua?
local g_activeRoll = nil --the active roll object of the roll we are currently doing.
local g_activeRollPanel = nil --the panel showing the roll that is currently active.

--- Applies power-table triggers set to "Apply Automatically" (autoActivate), such as
--- I Don't Know These People, before the roll card opens. For each such redirect the
--- attacker picks the new target: no picker when only one creature qualifies, and the
--- Monster AI picks for creatures it runs. With nobody in range nothing happens, and
--- the trigger's owner is never asked. An "All Effects" redirect is recorded on the
--- cast straight away; the other Retarget Effect settings (Split Damage, Forced
--- Movement, No Effects) are recorded when the roll is accepted, like a manual
--- redirect. Returns true if any target moved to a new creature, so the caller
--- rebuilds its target rows.
--- @param casterToken CharacterToken
--- @param multitargets table[] the roll's target rows, each with its .triggers
--- @param options table the cast options; options.symbols.cast records the redirect
--- @return boolean
function ActivatedAbilityPowerRollBehavior.ApplyAutoRedirects(casterToken, multitargets, options)
    local cast = options.symbols ~= nil and options.symbols.cast or nil
    if cast == nil or GameHud.instance == nil or GameHud.instance.actionBarPanel == nil then
        return false
    end

    --A strike can't be redirected onto a creature it already hits.
    local strikeTargets = {}
    for _, target in ipairs(multitargets) do
        if target.token ~= nil then
            strikeTargets[target.token.charid] = true
        end
    end

    local redirected = false
    for _, target in ipairs(multitargets) do
        for _, row in ipairs(target.triggers or {}) do
            local powerMod = row.modifier:try_get("powerRollModifier")
            local ownerToken = dmhub.GetTokenById(row.charid)
            if ownerToken == nil or powerMod == nil or target.token == nil or row.triggered
                or not row.modifier:try_get("autoActivate", false) or row.modifier:try_get("type") ~= "passive"
                or not powerMod:try_get("changeTarget", false) then
                goto continueRow
            end

            local symbols = {
                current = target.token.properties:LookupSymbol{},
                triggerer = ownerToken.properties:LookupSymbol{},
                caster = casterToken.properties:LookupSymbol{},
            }
            local candidates, reasons = RuleUtils.BuildRetargetCandidates(powerMod, symbols)
            for i = #candidates, 1, -1 do
                if strikeTargets[candidates[i].charid] then
                    table.remove(candidates, i)
                end
            end

            local sourceToken, range, rangeType = RuleUtils.RetargetRange(row.modifier, ownerToken, casterToken, row.originalAbilityRange, symbols)
            --The new target must be one the attacker could actually hit.
            if rangeType == "ability" then
                RuleUtils.AddRetargetRangeReasons(candidates, reasons, sourceToken, range)
            end

            --With no creature the attacker could legally pick, the redirect doesn't happen and the strike keeps its target.
            local anyLegal = false
            for _, tok in ipairs(candidates) do
                if reasons[tok.charid] == nil then
                    anyLegal = true
                    break
                end
            end
            if not anyLegal then
                goto continueRow
            end

            local answered = false
            local picked = nil
            --No radius ring: it is drawn around the action bar's selected token,
            --and an AI or scripted cast may have none. The greyed-out choices
            --and the prompt text show the range instead.
            GameHud.instance.actionBarPanel:FireEventTree("chooseTargetToken", {
                sourceToken = sourceToken,
                chooserToken = casterToken,
                targets = candidates,
                reasons = reasons,
                prompt = string.format("%s: %s", row.modifier.name, RuleUtils.RetargetPromptText(sourceToken, range, rangeType, false)),
                autoPickSole = true,
                choose = function(tok)
                    picked = tok
                    answered = true
                end,
                --Cancelling keeps the original target.
                cancel = function()
                    answered = true
                end,
            })
            while not answered do
                coroutine.yield(0.1)
                if mod.unloaded or not casterToken.valid or casterToken.properties == nil then
                    answered = true
                end
            end

            if picked ~= nil then
                --notakeback: the roll card's trigger chip can't undo it.
                --autoActivated: the card doesn't publish it to its owner.
                row.triggered = true
                row.retargetid = picked.charid
                row.dismissed = true
                row.notakeback = true
                row.autoActivated = true
                --An "All Effects" redirect moves the whole strike before the roll. For the other
                --settings the original target is still hit, and accepting the roll records it.
                if powerMod:try_get("changeTargetEffect", "all") == "all" then
                    cast:SyncLiveRetarget(target.token.charid, row.charid, picked.charid)
                    redirected = true
                end
                --Taken now, so a second automatic trigger on this strike can't pick the same creature.
                strikeTargets[picked.charid] = true
            end

            ::continueRow::
        end
    end
    return redirected
end

function ActivatedAbilityPowerRollBehavior:Cast(ability, casterToken, targets, options)


    if #targets == 0 then
        --don't roll if there are no targets.
        return
    end

    local rollType = cond(self:try_get("isTest"), "test_power_roll", "ability_power_roll")

    if self:try_get("resistanceRoll", false) then
        return self:CastResistance(ability, casterToken, targets, options)
    end

    local caster = casterToken.properties
    local roll = dmhub.EvalGoblinScript(self.roll, casterToken.properties:LookupSymbol(options.symbols), "Power table roll")

    --If the symbols carry a forcedroll (set by an InvokeAbility behavior with inheritRoll=true,
    --so a child ability can replicate the parent's raw d10 result), substitute the dice portion
    --of the roll formula with that natural value. The child's characteristic bonus and any
    --edges/banes/triggers the player applies in the dialog still stack on top -- the dialog
    --opens normally with the forced value as the dice base. (Visual dice replay isn't possible
    --without C# engine support; the math is correct but no animated d10s appear.)
    local forcedroll = options.symbols and options.symbols.forcedroll
    if forcedroll ~= nil then
        roll = regex.ReplaceAll(roll, "\\d+d\\d+", tostring(forcedroll))
    end

    --The free second strike of a Double Strike (see "Finish targets later" in
    --MCDMActivatedAbility.lua): the dice land on the first strike's faces, and the
    --new target's edges and banes apply to them. It is not a new power roll.
    local followUpDice = ability:try_get("followUpDice")

	local modifiersApplied = nil
    local appliedTargetCreature = nil

    --Environment rolls (hazard auras / environmental keywords): the "caster"
    --is only executing the roll on the environment's behalf, and the roll
    --counts as a roll made AGAINST them. Their own modifiers must not help
    --or hinder it, and their defensive "rolls against you" modifiers must
    --apply even though they are also the target (see CalculateMultitargets).
    local environmentRoll = ability:try_get("environmentRoll", false)

    local modifiersOnCaster = caster:GetActiveModifiers()
    if environmentRoll then
        modifiersOnCaster = {}
    end

    if rollType == "ability_power_roll" then
        local paramModifications = options.symbols.cast:GetParamModifications("ability_damage")

        for _,damageMod in ipairs(paramModifications) do
            local mod = CharacterModifier.new{
                behavior = "power",
                rollType = "ability_power_roll",
                activationCondition = true,
                keywords = {},
                modtype = "none",
                guid = dmhub.GenerateGuid(),
                name = damageMod.name,
                description = damageMod.description,
                damageModifier = damageMod.value,
            }

            modifiersOnCaster[#modifiersOnCaster+1] = {
                mod = mod,
            }
        end

        local paramSurges = options.symbols.cast:GetParamModifications("ability_surges")
        for _,surgeMod in ipairs(paramSurges) do
            local mod = CharacterModifier.new{
                behavior = "power",
                rollType = "ability_power_roll",
                activationCondition = true,
                keywords = {},
                modtype = "none",
                guid = dmhub.GenerateGuid(),
                name = surgeMod.name,
                description = surgeMod.description,
                surges = surgeMod.value,
                damageModifier = 0,
            }

            modifiersOnCaster[#modifiersOnCaster+1] = {
                mod = mod,
            }
        end

        for i,boonbane in ipairs({"ability_boon", "ability_bane"}) do
            local mult = cond(i == 1, 1, -1)

            local paramModifications = options.symbols.cast:GetParamModifications(boonbane)
            for _,boonMod in ipairs(paramModifications) do
                local modtype = "none"
                for _,option in ipairs(ActivatedAbilityPowerRollBehavior.s_modificationTypes) do
                    if option.value == boonMod.value*mult then
                        modtype = option.id
                        break
                    end
                end

                local mod = CharacterModifier.new{
                    behavior = "power",
                    rollType = "ability_power_roll",
                    activationCondition = true,
                    keywords = {},
                    modtype = modtype,
                    guid = dmhub.GenerateGuid(),
                    name = boonMod.name,
                    description = boonMod.description,
                    damageModifier = 0,
                }

                modifiersOnCaster[#modifiersOnCaster+1] = {
                    mod = mod,
                }
            end
        end

        --our behavior-builtin modifiers
        for _,modInfo in ipairs(self:try_get("modifiers", {})) do
            local mod = CharacterModifier.new{
                behavior = "power",
                rollType = "ability_power_roll",
                activationCondition = modInfo.condition,
                keywords = {},
                modtype = modInfo.type,
                guid = dmhub.GenerateGuid(),
                name = modInfo.text,
                description = modInfo.details,
            }

            modifiersOnCaster[#modifiersOnCaster+1] = {
                mod = mod,
            }
        end
    end


    for _,behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilityModifyPowerRollBehavior" and behavior:IsFiltered(ability, casterToken, options) == false then
            local modBehavior = behavior --[[@as ActivatedAbilityModifyPowerRollBehavior]]
            local filterCondition = trim(modBehavior.modifier:try_get("filterCondition", ""))
            --EvalGoblinScript returns a string, and "0" is truthy in Lua, so it never filtered.
            --A formula that fails to evaluate defaults to 1 and the option stays offered.
            if filterCondition == "" or ExecuteGoblinScript(filterCondition, caster:LookupSymbol(options.symbols), 1, "Filter condition for power roll modifier") ~= 0 then
                modifiersOnCaster[#modifiersOnCaster+1] = {
                    mod = modBehavior.modifier,
                }
            end
        end
    end

    --For minion squad signature abilities, extra minions from the squad may be
    --attacking specific targets (assigned via options.symbols.targetPairs). The
    --consolidated power roll should pick up any power-roll modifiers those
    --other minions would grant against their assigned target (e.g. a Flanking
    --edge when a different minion in the pair is the one actually flanking).
    --Build a lookup from each non-instigator attacker's charid to its active
    --modifier list so CalculateMultitargets can evaluate them per-target.
    local attackerModifierInfo = nil
    if rollType == "ability_power_roll"
        and ability:UsesSquadCoordination(casterToken)
        and options.symbols ~= nil
        and options.symbols.targetPairs ~= nil then
        attackerModifierInfo = {}
        local squad = caster._tmp_minionSquad
        for _, tok in ipairs(squad.tokens or {}) do
            if tok ~= nil and tok.valid and tok.charid ~= casterToken.charid then
                attackerModifierInfo[tok.charid] = {
                    token = tok,
                    creature = tok.properties,
                    modifiers = tok.properties:GetActiveModifiers(),
                }
            end
        end
    end

    local multitargetsByTokenId = {}

    local multitargets = {}

    local baseBoons = nil
    local baseBanes = nil

    --The targets as first chosen; every recalculation re-applies redirects to these.
    local originalTargets = table.shallow_copy(targets or {})

    local CalculateMultitargets = function()
        while #multitargets > 0 do
            table.remove(multitargets, #multitargets)
        end

        --respect any target redirecting occurring.
        for i,target in ipairs(originalTargets) do
            targets[i] = options.symbols.cast:RedirectTarget(target)
        end

        for i,target in ipairs(targets or {}) do
            if target.token == nil then
                goto continue
            end
            local cached = multitargetsByTokenId[target.token.charid]
            if cached ~= nil then
                --this target has already been processed.
                multitargets[#multitargets+1] = cached
                goto continue
            end

            local boons = 0
            local banes = 0
            local targetCreature = target.token.properties

            if appliedTargetCreature == nil then
                appliedTargetCreature = targetCreature
            end

            local modifiersOnTarget = {}

            if target.token.charid ~= casterToken.charid or environmentRoll then
                --if this is not the caster, we need to check for modifiers on the target.
                --Environment rolls target the roller themselves, but still count as a
                --roll made against them, so their defensive modifiers apply.
                modifiersOnTarget = targetCreature:GetActiveModifiers()
            end

            local candidateModifiers = {}

            --Attackers whose modifiers should be evaluated against this target.
            --The instigating caster is always first (and carries the ability-
            --inherent modifiers added to modifiersOnCaster above). For minion
            --squad signatures with targetPairs, any other squad minion assigned
            --to this target also contributes its own power-roll modifiers so
            --things like Flanking apply when a non-instigator is the one
            --actually flanking.
            local attackerEvalList = {
                {creature = caster, modifiers = modifiersOnCaster},
            }
            if attackerModifierInfo ~= nil then
                for _, pair in ipairs(options.symbols.targetPairs) do
                    if pair.b == target.token.charid and pair.a ~= casterToken.charid then
                        local info = attackerModifierInfo[pair.a]
                        if info ~= nil then
                            attackerEvalList[#attackerEvalList+1] = {
                                creature = info.creature,
                                modifiers = info.modifiers,
                            }
                        end
                    end
                end
            end

            --Dedupe by source modifier guid so global rule mods present on
            --every squad minion (e.g. the Flanking global rule) only show up
            --once in the dialog even though each attacker carries a copy. If
            --an earlier attacker's copy evaluated to hint.result == false but
            --a later attacker's copy evaluates to true (because that attacker
            --is the one actually flanking), replace the entry so the edge
            --applies.
            local indexByGuid = {}
            for _, attackerCtx in ipairs(attackerEvalList) do
                local attackerCreature = attackerCtx.creature
                for _,mod in ipairs(attackerCtx.modifiers) do
                    local m = mod.mod:DescribeModifyPowerRoll(mod, attackerCreature, rollType, {ability = ability, caster = attackerCreature, target = targetCreature, symbols = options.symbols, attribute = self:try_get("attrid"), skills = {self:try_get("skillid")}})
                    if m ~= nil then
                        if options.symbols ~= nil then
                            m.modifier:InstallSymbolsFromContext(options.symbols)
                        end

                        m.hint = m.modifier:HintModifyPowerRolls(mod, attackerCreature, rollType, {
                            ability = ability,
                            target = targetCreature,
                            attribute = self:try_get("attrid"),
                            skills = {self:try_get("skillid")}
                        })
                        if m.hint ~= nil then
                            local guid = m.modifier:try_get("guid")
                            --Two imbued weapons each carry their own core bonus; show only the best one.
                            local coreKey = DSImbuement.CoreDamageBonusKey(m.modifier)
                            if coreKey ~= nil then
                                if indexByGuid[coreKey] == nil then
                                    candidateModifiers[#candidateModifiers+1] = m
                                    indexByGuid[coreKey] = #candidateModifiers
                                elseif DSImbuement.CoreDamageBonusIsBetter(candidateModifiers[indexByGuid[coreKey]], m) then
                                    candidateModifiers[indexByGuid[coreKey]] = m
                                end
                            elseif guid == nil then
                                candidateModifiers[#candidateModifiers+1] = m
                            elseif indexByGuid[guid] == nil then
                                candidateModifiers[#candidateModifiers+1] = m
                                indexByGuid[guid] = #candidateModifiers
                            else
                                local existing = candidateModifiers[indexByGuid[guid]]
                                if (existing.hint == nil or not existing.hint.result) and m.hint.result then
                                    candidateModifiers[indexByGuid[guid]] = m
                                end
                            end
                        end
                    end
                end
            end

            --the defender's modifiers.
            for _,mod in ipairs(modifiersOnTarget) do
                --this is run from the defender's perspective.
                local m = mod.mod:DescribeModifyPowerRoll(mod, targetCreature, "enemy_ability_power_roll", {ability = ability, caster = caster, target = targetCreature, symbols = options.symbols})
                if m ~= nil then
                    if options.symbols ~= nil then
                        m.modifier:InstallSymbolsFromContext(options.symbols)
                    end

                    --Evaluate target-owned modifiers from the defender's
                    --perspective while exposing the attacker as Caster.
                    m.hint = m.modifier:HintModifyPowerRolls(mod, targetCreature, "enemy_ability_power_roll", {
                        ability = ability,
                        caster = caster,
                        target = targetCreature,
                    })

                    if m.hint ~= nil then
                        candidateModifiers[#candidateModifiers+1] = m
                    end
                end
            end

            --modifiers from attached triggers.
            --HACK: For now attached triggers are only used for non-primary targets.
            --work out a way to control which targets attached triggers are used for when
            --we have attached triggers that need to be used for different purposes.
            if options.attachedTriggers ~= nil and i > 1 then
                for _,trigger in ipairs(options.attachedTriggers) do
                    if trigger.powerRollModifier and trigger.powerRollModifier.powerRollModifier then
                        candidateModifiers[#candidateModifiers+1] = {
                            modifier = trigger.powerRollModifier.powerRollModifier,
                            context = {
                                mod = trigger.powerRollModifier.powerRollModifier,
                            },
                            hint = {
                                result = true,
                                justification = {},
                            }
                        }
                    end
                end
            end

            --if we are attacking as part of a minion squad strike (signature ability or
            --free strike), any excess targeting gets to do free strikes against the targets.
            if options.symbols.targetPairs ~= nil and ability:UsesSquadStrike(casterToken) then
                local numAttackers = 0

                for i,pair in ipairs(options.symbols.targetPairs) do
                    if pair.b == target.token.charid then
                        numAttackers = numAttackers + 1
                    end
                end

                if numAttackers > 1 then

                    local mod = CharacterModifier.new{
                        behavior = "power",
                        rollType = "ability_power_roll",
                        activationCondition = true,
                        keywords = {},
                        modtype = "none",
                        guid = dmhub.GenerateGuid(),
                        name = cond(numAttackers-1 == 1, "Extra Attacker", "Extra Attackers"),
                        description = string.format("There %s %d extra minion attacker%s, each of which does free strike against the target.", cond(numAttackers-1 == 1, "is", "are"), numAttackers-1, cond(numAttackers-1 > 1, "s", "")),
                        damageModifier = casterToken.properties:OpportunityAttack()*(numAttackers-1),
                    }

                    candidateModifiers[#candidateModifiers+1] = {
                        modifier = mod,
                        hint = mod:HintModifyPowerRolls(mod, caster, "ability_power_roll", {
                            ability = ability,
                            target = targetCreature,
                        })
                    }

                end
            end

            --Squad maneuvers: replace the power roll with the rule's deterministic
            --formula. Result = 8 + caster's highest characteristic + the number of
            --squad members within range of the target (counting the caster).
            --Members that could not pay for the maneuver are not counted.
            if ability:UsesSquadManeuver(casterToken) then
                local maneuverRange = ability:GetRange(casterToken.properties) or 1
                local squad = casterToken.properties._tmp_minionSquad
                local inRangeCount = 0
                for _,tok in ipairs(squad.tokens or {}) do
                    if tok ~= nil and tok.valid and (not tok.properties:IsDead())
                        and tok.properties:IsActiveInSquad()
                        and ability:SquadMemberCanPay(casterToken, tok, options)
                        and tok:Distance(target.token) <= maneuverRange then
                        inRangeCount = inRangeCount + 1
                    end
                end
                if inRangeCount < 1 then inRangeCount = 1 end

                local highest = casterToken.properties:HighestCharacteristic()
                local maneuverResult = 8 + highest + inRangeCount

                local mod = CharacterModifier.new{
                    behavior = "power",
                    rollType = "ability_power_roll",
                    activationCondition = true,
                    keywords = {},
                    modtype = "replaceroll",
                    replaceText = tostring(maneuverResult),
                    guid = dmhub.GenerateGuid(),
                    name = "Squad Maneuver",
                    description = string.format("Squad maneuver: 8 + %d (highest characteristic) + %d (in-range squad member%s) = %d", highest, inRangeCount, cond(inRangeCount == 1, "", "s"), maneuverResult),
                }

                candidateModifiers[#candidateModifiers+1] = {
                    modifier = mod,
                    hint = mod:HintModifyPowerRolls(mod, caster, "ability_power_roll", {
                        ability = ability,
                        target = targetCreature,
                    })
                }
            end

            local candidateRoll = roll
            for _,mod in ipairs(candidateModifiers) do
                if mod.hint ~= nil and mod.hint.result then
                    candidateRoll = mod.modifier:ModifyPowerRolls(mod.context, caster, "ability_power_roll", candidateRoll, {
                        ability = ability,
                        target = targetCreature,
                    })
                end
            end

            local rollInfo = dmhub.ParseRoll(candidateRoll)

            candidateModifiers = DeepCopy(candidateModifiers)

            if modifiersApplied == nil then
                modifiersApplied = candidateModifiers
                if baseBoons == nil then
                    baseBoons = boons
                end
                if baseBanes == nil then
                    baseBanes = banes
                end
            end


            --A retargeted row uses the new creature's modifiers but keeps the old
            --row's triggers, so the redirecting trigger (and any edge it grants) stays.
            local rowTriggers = {}
            local originalRow = target.originalid ~= nil and multitargetsByTokenId[target.originalid] or nil
            if originalRow ~= nil then
                rowTriggers = originalRow.triggers
            end

            multitargets[#multitargets+1] = {
                token = target.token,
                originalid = target.originalid,
                boons = boons - baseBoons,
                banes = banes - baseBanes,
                modifiers = candidateModifiers,
                triggers = rowTriggers,
            }

            multitargetsByTokenId[target.token.charid] = multitargets[#multitargets]

            ::continue::

        end

        return multitargets
    end

    CalculateMultitargets()

    if rollType == "test_power_roll" then
        local skillid = self:try_get("skillid", "none")
        local skill = dmhub.GetTable(Skill.tableName)[skillid]
        if skill ~= nil and caster:ProficientInSkill(skill) then
            --nil when no target produced a row; the later readers guard the same way.
            for _,mod in ipairs(modifiersApplied or {}) do
                if mod.modifier.name == "Skilled" then
                    mod.hint.result = true
                end
            end
        end
    end




    local m_result = {
        total = nil,
        boons = nil,
        banes = nil,
    }

    local m_canceled = false

    --The roll this cast's roll is stacked over, when a trigger interrupted it. While ours
    --is open the chat card's edge/bane controls point at ours; this one gets them back after.
    ---@type ActiveRollLua?
    local m_coveredActiveRoll = nil

    local tiers = DeepCopy(self.tiers)
    local modeDamageType = ModeDamageType(ability, options)
    if modeDamageType ~= nil then
        for i=1,#tiers do
            tiers[i] = ActivatedAbilityPowerRollBehavior.RetypeTierDamage(tiers[i], modeDamageType)
        end
    end
    --Below Silver, a rule-parseable description (the ability's "Effect:" line) is
    --auto-appended to every tier so it executes as part of the roll -- the
    --auto-parse IS the implementation at that level. At Silver and above the
    --effect is expected to be implemented with explicit behaviors, so appending
    --would execute it twice (confirmed live with the Devil Scrivener's "shift 1"
    --at Gold-eligible settings). Gate is < Silver, not ~= Silver.
    if ability.description ~= "" and ability:try_get("implementation", 3) < gui.ImplementationStatus.Silver and ActivatedAbilityDrawSteelCommandBehavior.ValidateRule(ability.description) == true then
        --append the rule to the tiers if it is a valid rule that could
        --appear on a power roll.
        for i=1,#tiers do
            tiers[i] = trim(tiers[i])
            if string.ends_with(tiers[i], ".") then
                tiers[i] = trim(string.sub(tiers[i], 1, string.len(tiers[i])-1))
            end
            tiers[i] = string.format("%s; %s", tiers[i], ability.description)
        end
    end

    for i,tier in ipairs(tiers) do
        tiers[i] = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(caster, tiers[i], nil, ability:try_get("implementation", 1) >= gui.ImplementationStatus.Bronze)
    end

    local multitargetProperties = nil

    local rollProperties = RollPropertiesPowerTable.new{
        tiers = tiers,
    }

    --Bake in this creature's monster level-scaling tier-damage bonuses before
    --any ResetMods, so they become the persistent baseTiers.
    rollProperties:ApplyCreatureTierDamage(caster, ability)

    for _,token in ipairs(dmhub.allTokens) do
        for _,mod in ipairs(token.properties:GetActiveModifiers()) do
            for _,target in ipairs(multitargets) do
                if target.token ~= nil then
                    mod.mod:TriggerModsPowerRoll(mod, token, casterToken, target.token, ability, rollProperties, target.triggers, options)
                end
            end
        end
    end

    for _,target in ipairs(multitargets) do
        table.sort(target.triggers, function(a,b) return cond(a.hostile, 1, 0) < cond(b.hostile, 1, 0) end)
    end

    --Redirects that apply themselves happen now: the Monster AI rolls the moment
    --the roll card opens, which is too soon to offer a picker.
    if ActivatedAbilityPowerRollBehavior.ApplyAutoRedirects(casterToken, multitargets, options) then
        CalculateMultitargets()
    end

    --Test hook: "/testai <ability> tier2" forces the result. Stamped on
    --rollProperties BEFORE the roll rather than after it, which is what makes it
    --show: rollProperties rides along on dmhub.Roll, so the power table's own
    --finish path (`tier = m_rollInfo.properties:try_get("overrideTier") or tier`)
    --lands the highlight + flash on the forced row, the per-target tiers come out
    --of CalculateMultitargetsFromRollProperties already overridden, and remote
    --clients see it without an extra upload. The dice still animate to their
    --natural tier and then snap -- exactly like a click on that row.
    --overrideMessage is what the chat card prints as the reason.
    local forcedTier = dmhub.GetSettingValue("test:aiforcetier")
    if type(forcedTier) == "number" and forcedTier >= 1 and forcedTier <= #rollProperties.tiers then
        rollProperties.overrideTier = forcedTier
        rollProperties.overrideMessage = string.format("%s forced tier %d (/testai)", dmhub.userDisplayName, forcedTier)
    end

    ---@type ChatMessageDiceRollInfoLua
    local m_rollInfo = nil

    --Turn Rewind: counts this roll on the cast it follows. When the cast is being replayed
    --to a roll point, the target rows get back their pre-roll edges, banes and modifiers,
    --and the dice land where they did. Not for a Double Strike's reused dice.
    ---@type TurnRewindRollStart|nil
    local rewindStart = nil
    local rewind = rawget(_G, "TurnRewind")
    if followUpDice == nil and rewind ~= nil and rewind.PowerRollStarting ~= nil then
        local ok, result = pcall(rewind.PowerRollStarting, options, multitargets)
        if ok then
            rewindStart = result
        else
            print("TurnRewind:: power roll start failed:", result)
        end
    end
    local replayDice = rewindStart ~= nil and rewindStart.dice or nil
    local rewindThrown = false

    --Acquire the embedded roll dialog, queuing behind any other ability roll
    --in progress. The helper installs the cast-aware HideAbility OnFinishCast
    --handler itself. See CharacterPanel.AcquireAbilityRollDialog.
    local dialog, displaying, displayLockId = CharacterPanel.AcquireAbilityRollDialog(casterToken, ability, options.symbols, {lock = true, renderAsAbility = true}, options)
    print("Timeline:: Displaying:", displaying)

    local rollKey
    if dialog == nil or not dialog.valid then
        dialog = GameHud.instance.rollDialog
    end
    if not dialog.valid then
        return
    end

    --Dice the caster threw and cancelled earlier this turn (keepThrownDice below): this roll
    --lands on them. Read once the card is ours, after any roll queued ahead has used them up.
    --A hazard roll made in the caster's name neither uses nor clears them.
    local keptDice = nil
    if followUpDice == nil and replayDice == nil and not environmentRoll then
        keptDice = RollUtils.KeptDice(casterToken)
    end
    --The turn the dice were thrown in (nil out of combat), set at the throw, for keepThrownDice.
    local thrownTurnId = nil

    local rollLabel = ": Power Roll"
    if followUpDice ~= nil then
        rollLabel = ": Power Roll (same dice)"
    elseif keptDice ~= nil then
        rollLabel = ": Power Roll (kept dice)"
    end

    --The caster can only afford this cast if a roll modifier's discount (e.g. an edge)
    --applies. Under strict resources the roll card offers Cancel instead of Roll Dice (or,
    --when an ally's trigger could still add the edge, instead of Accept Result) until it does.
    --Otherwise it warns and lets them roll; without the discount the full cost is charged.
    local requireCostDiscount = nil
    local requireCostDiscountAfterRoll = nil
    local requireCostDiscountMaxBanes = nil
    local costDiscountWarning = nil
    local requireCostDiscountGuids = nil
    if not options.pay and followUpDice == nil then
        --The action bar hands its GetCost result in as costOverride; Lua casts have none.
        local cost = options.costOverride or ability:GetCost(casterToken, {mode = options.symbols ~= nil and options.symbols.mode or 1})
        local conditional = cost.conditionalDiscount
        if conditional ~= nil then
            local explanation = RollUtils.ConditionalDiscountExplanation(ability, caster, conditional)
            if StrictActionEconomyEnforced() then
                local couldHelp, maxBanes, helpers = RollUtils.TriggerCouldGiveDiscountEdge(multitargets, conditional)
                if couldHelp then
                    --An ally's triggered action could give the edge once the dice are thrown,
                    --so the roll goes ahead and Accept Result is held instead. The card names
                    --who could give it, which is why the dice may be thrown at all.
                    local sources = {}
                    for _,helper in ipairs(helpers) do
                        sources[#sources+1] = string.format("from %s with %s", helper.name, helper.trigger)
                    end
                    requireCostDiscountAfterRoll = string.format("%s\nYou can gain an edge %s.", explanation, table.concat(sources, ", or "))
                    requireCostDiscountMaxBanes = maxBanes
                else
                    requireCostDiscount = explanation
                end
            else
                costDiscountWarning = explanation
            end
            requireCostDiscountGuids = conditional.guids
        end
    end

    rollKey = dialog.data.ShowDialog{
        requireCostDiscount = requireCostDiscount,
        requireCostDiscountAfterRoll = requireCostDiscountAfterRoll,
        --With more banes than this on every target, a trigger's edge can't give the
        --discount, so the card holds the roll before the throw after all.
        requireCostDiscountMaxBanes = requireCostDiscountMaxBanes,
        --The roll card calls this when a held roll is cancelled after its throw under
        --"Strictly Enforce Rolls": in combat the dice stand for the caster's next power roll
        --this turn. It is only called after the throw, so thrownTurnId is set by then.
        keepThrownDice = function(thrownRoll)
            RollUtils.KeepThrownDice(casterToken, thrownRoll, thrownTurnId)
        end,
        costDiscountWarning = costDiscountWarning,
        --Only these modifiers release the hold or clear the warning: another cost change
        --the roll used (Hexed by the Jade Hand's +2) must not let an unaffordable cast roll.
        requireCostDiscountGuids = requireCostDiscountGuids,
        description = ability.name .. rollLabel,
        title = ability.name,
        type = "ability_power_roll",
        ability = ability,
        roll = roll,
        forcedDice = followUpDice or replayDice or keptDice,
        --Only set autoroll when forcing -- the dialog's autoroll branch treats
        --any non-nil value (including false) as a table-with-.id and crashes.
        --A Double Strike's second strike reuses dice already rolled, so it rolls itself,
        --as does a Turn Rewind replay.
        autoroll = (forcedroll ~= nil or followUpDice ~= nil or replayDice ~= nil) and true or nil,
        showDialogDuringRoll = true,
        amendable = true,
        modifiers = modifiersApplied,
        multitargets = multitargets,
        CalculateMultiTargets = CalculateMultitargets,
        creature = caster,
        targetCreature = appliedTargetCreature,
        symbols = options.symbols,
        markLineOfSight = options.markLineOfSight,

        rollProperties = rollProperties,

        PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(rollProperties, caster, {
            ability = ability,
            onTierOverride = function(tier)
                if dialog.valid and dialog.data and dialog.data.UpdateArrowLabels then
                    dialog.data.UpdateArrowLabels()
                end
            end,
            --an "or" choice click changes what the targeting-arrow effect
            --preview should show, same as a tier override does.
            onOrChoiceChanged = function()
                if dialog.valid and dialog.data and dialog.data.UpdateArrowLabels then
                    dialog.data.UpdateArrowLabels()
                end
            end,
        }),

        rollActive = function(activeRoll)
            --Another roll is still held open (a trigger roll is stacked over it).
            --A non-amendable roll must not take its edge/bane amend controls at all;
            --an amendable one borrows them and gives them back when it is done.
            if activeRoll ~= nil and g_activeRoll ~= nil and g_activeRoll ~= activeRoll and g_activeRoll.amendable then
                if not activeRoll.amendable then
                    return
                end
                m_coveredActiveRoll = m_coveredActiveRoll or g_activeRoll
            end
            g_activeRoll = activeRoll
        end,

        beginRoll = function(rollInfo)
            -- Generic per-roll animation hook, fired when the dice are thrown.
            -- rollInfo already carries the deterministic result, so a game
            -- system can classify the outcome here and start a dice-synced token
            -- animation (the engine's PlayAttackAnimCo polls the roll key's
            -- timeRemaining to land the strike as the 3D dice settle). Crows uses
            -- this for the melee lunge / dodge attack animation -- see
            -- GameSystem.OnPowerRollBeginAnimation in CrowdexInventory.lua. The
            -- roll key (dialog.data.rollid) is what lets the engine sync timing.
            local fn = GameSystem:try_get("OnPowerRollBeginAnimation")
            if fn and type(fn) == "function" then
            -- if GameSystem.OnPowerRollBeginAnimation ~= nil then
                local rollid = nil
                if dialog ~= nil and dialog.valid and dialog.data ~= nil then
                    rollid = dialog.data.rollid
                end
                fn(ability, casterToken, targets, rollInfo, rollid)
            end

            --Any throw by the caster uses up kept dice, even one that didn't land on them.
            --Turn Rewind restores them with the creature, so the replayed throw must clear
            --them again.
            if not environmentRoll then
                thrownTurnId = KeptDiceTurn()
                RollUtils.ClearKeptDice(casterToken)
            end

            --Turn Rewind: the dice are thrown, so this is a roll point. Re-rolls are not.
            if rewindStart ~= nil and not rewindThrown and rewind ~= nil then
                rewindThrown = true
                local ok, err = pcall(rewind.PowerRollThrown, rewindStart, ability, rollInfo, multitargets, ability.name .. ": Power Roll")
                if not ok then
                    print("TurnRewind:: power roll record failed:", err)
                end
            end
        end,

        completeRoll = function(rollInfo)
            if rollInfo == nil then
                return
            end
            m_rollInfo = rollInfo

            --Turn Rewind: the history lists the accept after the roll point.
            if rewindStart ~= nil and rewind ~= nil and rewind.PowerRollAccepted ~= nil then
                local ok, err = pcall(rewind.PowerRollAccepted, rewindStart)
                if not ok then
                    print("TurnRewind:: power roll accept failed:", err)
                end
            end

            m_result = {
                total = rollInfo.total,
                naturalRoll = rollInfo.naturalRoll,
                boons = rollInfo.boons,
                banes = rollInfo.banes,
                tiers = rollInfo.tiers,
                nottierone = rollInfo.nottierone,
                nottierthree = rollInfo.nottierthree,
                autofailure = rollInfo.autofailure,
                autosuccess = rollInfo.autosuccess,
            }
            
            -- Collect the 2d10 results
            local d10Results = {}
            for _, roll in ipairs(rollInfo.rolls or {}) do
                if not roll.dropped and roll.numFaces == 10 then
                    table.insert(d10Results, roll.result)
                end
            end
            
            -- Determine high and low rolls from the 2d10
            local highroll = 0
            local lowroll = 0
            if #d10Results >= 2 then
                -- Take the first two d10 results and find high/low
                highroll = math.max(d10Results[1], d10Results[2])
                lowroll = math.min(d10Results[1], d10Results[2])
            end

            options.symbols.cast.naturalRoll = rollInfo.naturalRoll
            options.symbols.cast.lowRoll = lowroll
            options.symbols.cast.highRoll = highroll
            options.symbols.cast.boonsApplied = rollInfo.boons
            options.symbols.cast.banesApplied = rollInfo.banes
            options.symbols.cast.casterid = casterToken.id
            --a roll the players could not see: History hides its numbers from them too.
            local hiddenRoll = false
            pcall(function() hiddenRoll = rollInfo.gmonly == true end)
            options.symbols.cast.hiddenRoll = hiddenRoll or nil
        end,

        cancelRoll = function()
            m_canceled = true
        end,
    }

    -- Share targeting and modifier info with other players via the
    -- ability timeline shared document.
    if CharacterPanel.UpdateAbilitySharing ~= nil then
        local targetTokenIds = {}
        for _, target in ipairs(multitargets or {}) do
            if target.token ~= nil then
                targetTokenIds[#targetTokenIds+1] = target.token.charid
            end
        end

        local sharedModifiers = {}
        for _, mod in ipairs(modifiersApplied or {}) do
            if mod.modifier ~= nil then
                sharedModifiers[#sharedModifiers+1] = {
                    name = mod.modifier.name or "",
                    guid = mod.modifier.guid or "",
                    enabled = (mod.hint ~= nil and mod.hint.result) or false,
                }
            end
        end

        CharacterPanel.UpdateAbilitySharing({
            targetTokenIds = targetTokenIds,
            modifiers = sharedModifiers,
        })
    end

    local holdOpenRefreshAt = nil
    local refreshAtPanel = nil

    while m_canceled == false and m_result.total == nil do
        coroutine.yield(0.1)

        --If the dialog is gone or now showing a different roll, our callbacks
        --will never fire and this loop would spin forever, leaving the red
        --targeting arrows stuck on the map. Bail out as a cancel so the cast
        --finishes and cleans them up. A roll that completed during the yield is
        --not a cancel even if its dialog was displaced in the same frame (JF4Q6EJZ).
        if m_result.total == nil and ((not dialog.valid) or rollKey == nil or dialog.data.rollid ~= rollKey) then
            m_canceled = true
        end

        if g_activeRollPanel ~= nil and g_activeRollPanel.valid and g_activeRoll ~= nil and g_activeRoll.guid == rollKey and dmhub.HoldAmendableRollOpen ~= nil and dmhub.HoldAmendableRollOpen() and (holdOpenRefreshAt == nil or holdOpenRefreshAt < dmhub.Time()-2) then
            holdOpenRefreshAt = dmhub.Time()
            refreshAtPanel = g_activeRollPanel
            g_activeRollPanel:FireEvent("recordInteracting")
        elseif refreshAtPanel ~= nil and refreshAtPanel.valid and (not dmhub.HoldAmendableRollOpen()) then
            refreshAtPanel:FireEvent("clearInteracting")
            refreshAtPanel = nil
            holdOpenRefreshAt = nil
        end
    end

    -- Test hook: pause between roll-complete and per-target tier read so a
    -- harness can deterministically write rollProperties.overrideTier. The
    -- harness clears the setting to release. Transient storage means this
    -- never affects production play.
    while m_canceled == false and dmhub.GetSettingValue("test:aiholdroll") do
        coroutine.yield(0.02)
    end

    --Our roll is done: give the chat card's amend controls back to the roll under it.
    if m_coveredActiveRoll ~= nil then
        if m_coveredActiveRoll.amendable then
            g_activeRoll = m_coveredActiveRoll
        end
        m_coveredActiveRoll = nil
    end

    --Our own lock only: a no-op if a later cast has since taken the card.
    CharacterPanel.UnlockDisplayAbility(displayLockId)

    if refreshAtPanel ~= nil and refreshAtPanel.valid then
        refreshAtPanel:FireEvent("clearInteracting")
    end

    if m_canceled then
        options.abort = true
        return
    end

    --Each target's tier, including edges/banes/forced tiers from triggers used
    --after the dice landed. The raw m_result misses those (E8TWPX8B).
    local multitargetResults = CalculateMultitargetsFromRollProperties(m_rollInfo, m_result)

    --A tier picked on the chat card is saved on the roll's message, where each target's tier
    --is also read; one picked in the roll dialog is saved in rollProperties. Resolution, stats
    --and History all take it from here, so they agree.
    local overrideProperties = rollProperties
    if m_rollInfo ~= nil and m_rollInfo.properties ~= nil and m_rollInfo.properties:try_get("overrideTier") ~= nil then
        overrideProperties = m_rollInfo.properties
    end
    local overrideTier = overrideProperties:try_get("overrideTier")

    --The tier for one target token, or for the roll as a whole when nil (the
    --first target's, since the stats record one tier per roll).
    local function EffectiveTier(targetToken)
        for _,multitarget in ipairs(multitargetResults or {}) do
            if multitarget.token ~= nil and (targetToken == nil or multitarget.token.charid == targetToken.charid) then
                return multitarget.tier
            end
        end
        return overrideTier or DiceResultToTier(m_result)
    end

    --The roll properties (with the tier texts) to resolve one target with. A target
    --with its own modifiers in the roll dialog has its own copy; the rest share one.
    local function TierPropertiesFor(targetToken)
        for i,multitarget in ipairs(multitargetResults or {}) do
            if multitarget.token ~= nil and multitarget.token.charid == targetToken.charid then
                return multitargets[i].rollProperties or rollProperties
            end
        end
        return rollProperties
    end

    --Record the tier this hero rolled (tier1/tier2/tier3) for the live encounter
    --stats, along with the edges and banes that were applied to the roll
    --(m_result.boons/banes -- the engine's names for edges/banes, captured from
    --the roll dialog in completeRoll). This runs once per resolved power roll on
    --the authoritative casting client; TrackHeroStats self-guards, so
    --monster/non-hero casters are dropped. Use the same effective tier the rest
    --of Cast applies (manual amend / test overrideTier wins over the natural
    --dice tier).
    local rolledTier = EffectiveTier(nil)
    --an overridden tier: who chose it and what the dice gave, for a record of play (History).
    --Cleared when not overridden: an earlier roll on this cast (an invoking or invoked
    --ability's) may have left its own.
    options.symbols.cast.overrideBy = nil
    options.symbols.cast.diceTier = nil
    if overrideTier ~= nil then
        options.symbols.cast.overrideBy = overrideProperties:try_get("overrideBy")
        options.symbols.cast.diceTier = DiceResultToTier(m_result)
    end
    --The roll's own tier, before any one target's edges, banes or tier changes. History
    --shows it beside the roll's total; cast.tier ends up as the last target's tier.
    --A silenced caster's roll has no tier, as on the target lines.
    options.symbols.cast.rollTier = overrideTier or DiceResultToTier(m_result)
    if rollProperties:try_get("tierSuppressed") then
        options.symbols.cast.rollTier = -1
    end
    if followUpDice == nil and (rolledTier == 1 or rolledTier == 2 or rolledTier == 3) then
        LiveEncounter.TrackHeroStats(casterToken.charid, string.format("tierRolls/tier%d", rolledTier))

        local edges = m_result.boons or 0
        if edges > 0 then
            LiveEncounter.TrackHeroStats(casterToken.charid, "edges", edges)
        end

        local banes = m_result.banes or 0
        if banes > 0 then
            LiveEncounter.TrackHeroStats(casterToken.charid, "banes", banes)
        end
    end

    --Edges/banes for the use_ability analytics event (ActivatedAbility:RecordAbilityUsage).
    --Uses the first target's effective roll, so per-target edges such as flanking count.
    --Only the ability's first power roll is recorded.
    if followUpDice == nil and options.usageAnalytics == nil then
        local effective = m_result
        local multitargets = m_rollInfo ~= nil and m_rollInfo.properties:try_get("multitargets") or nil
        for _,target in ipairs(multitargets or {}) do
            if target.tokenid then
                effective = RollUtils.EffectiveRollForTarget(m_result, target)
                break
            end
        end
        options.usageAnalytics = {
            powerRoll = true,
            edges = effective.boons or 0,
            banes = effective.banes or 0,
            strike = ability.keywords["Strike"] and true or false,
        }
    end

    --Let modifiers change what this cast costs, such as the Shadow's Insight discount.
    --Only modifiers the roll actually used on some target count: one the player
    --unticked, or one whose requirement failed (the discount needs an edge), does not.
    local usedModifierGuids = {}
    local usedRows = m_rollInfo ~= nil and m_rollInfo.properties ~= nil and m_rollInfo.properties:try_get("multitargets") or nil
    for _, row in ipairs(usedRows or {}) do
        for _, usedMod in ipairs(row.modifiersUsed or {}) do
            local guid = usedMod:try_get("guid")
            if guid ~= nil then
                usedModifierGuids[guid] = true
            end
        end
    end
    for _, row in ipairs(multitargets or {}) do
        for _, mod in ipairs(row.modifiers or {}) do
            local guid = mod.modifier:try_get("guid")
            if guid ~= nil and usedModifierGuids[guid] then
                --once per modifier, however many targets used it.
                usedModifierGuids[guid] = nil
                mod.modifier:ModifyPowerRollCasting(mod.context, caster, ability, options)
            end
        end
    end

    CommitToPayingPowerRoll(ability, casterToken, options)

    if ability.keywords["Strike"] then
        --trigger the attack trigger when attacking.

        for _,target in ipairs(targets or {}) do
            local targetToken = target.token
            if targetToken ~= nil then
                local targetTier = EffectiveTier(targetToken)
                local args = {
                    outcome = string.format("tier%d", targetTier),
                    degree = targetTier,
                    target = GenerateSymbols(targetToken.properties),
                    ability = GenerateSymbols(ability),
                    usedability = GenerateSymbols(ability),
                }

                casterToken.properties:TriggerEvent("attack", args)
            end
        end
    end

    --handle any targets that have had the target altered.
    if targets ~= nil then
        for i=1,#targets do
            targets[i] = options.symbols.cast:RedirectTarget(targets[i])
        end
    end

    local triggerInfo = {
        surges = 0,
        tierone = false,
        tiertwo = false,
        tierthree = false,
    }

    local highestTier = 0
    local casterCommand = nil

    local promptWhenResolving = self:try_get("promptWhenResolving", false)

    local targetChoices = {}
    if promptWhenResolving then
        for _,target in ipairs(targets or {}) do
            local targetToken = target.token
            targetChoices[#targetChoices+1] = targetToken
        end
    end

    --promptWhenResolving asks which target to resolve next, so pushes land in the
    --player's chosen order. Skip it when no target's tier pushes, pulls or slides:
    --a tier 1 "2 damage" used to ask which target to push first.
    if promptWhenResolving then
        local orderMatters = false
        for _,targetToken in ipairs(targetChoices) do
            local tierText = TierPropertiesFor(targetToken).tiers[EffectiveTier(targetToken)]
            if type(tierText) == "string" and regex.MatchGroups(string.lower(tierText), "(push|pull|slide)") ~= nil then
                orderMatters = true
                break
            end
        end
        if not orderMatters then
            promptWhenResolving = false
        end
    end

    repeat

        if promptWhenResolving then

            targets = nil
            GameHud.instance.actionBarPanel:FireEventTree("chooseTargetToken", {
                sourceToken = casterToken,
                targets = table.shallow_copy(targetChoices),
                prompt = self:try_get("promptWhenResolvingText", "Choose Target"),
                choose = function(targetToken)
                    targets = {
                        {
                            token = targetToken,
                        }
                    }

                    for i=1,#targetChoices do
                        if targetChoices[i].charid == targetToken.charid then
                            table.remove(targetChoices, i)
                            break
                        end
                    end
                end,
                cancel = function()
                    targets = {}
                    targetChoices = {}
                end,
            })

            while targets == nil do
                coroutine.yield(0.1)
                --If the caster died while we waited, the prompt is gone and
                --no answer will ever come. Treat it as cancelled so the
                --ability can finish instead of hanging.
                if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
                    targets = {}
                    targetChoices = {}
                end
            end
        end

        for numTarget,target in ipairs(targets or {}) do

            local targetToken = target.token
            local tier = overrideTier or DiceResultToTier(m_result)
            local modifiersUsed = rollProperties:try_get("modifiersUsed", {})

            if targetToken ~= nil then
                --Record the tier this target resolves at, after edges, banes and tier
                --changes; behaviors limited to some tiers (an Invoke on Tier 3) read it.
                tier = EffectiveTier(targetToken)
                if rollProperties:try_get("tierSuppressed") then
                    --this means that the caster is 'silenced' and results based on tier won't apply.
                    options.symbols.cast:SetTierResult(targetToken, -1)
                else
                    options.symbols.cast:SetTierResult(targetToken, tier)
                end
            end

            local targetRollProperties = rollProperties

            options.symbols.cast.total = m_result.total

            if targetToken ~= nil then
                targetRollProperties = TierPropertiesFor(targetToken)

                local command = ResolveTierOrChoices(rollProperties, targetRollProperties, tier, targetRollProperties.tiers[tier], targetToken, casterToken, ability)

                local surges = 0
                local potencyApplied = 0
                --An earlier roll on this cast (an invoking or invoked ability's) may have recorded
                --this target's own roll, sources, surges or potency; only this roll's should show.
                options.symbols.cast:ClearTargetRollRecords(targetToken.charid, ActivatedAbilityCast.targetRollRecordFields)
                --this target's row of the roll dialog. Found by token: when targets are chosen as
                --each tier resolves (promptWhenResolving) every pass has one target at position 1.
                local multitarget = nil
                local rows = m_rollInfo.properties ~= nil and m_rollInfo.properties:try_get("multitargets") or nil
                if rows ~= nil then
                    multitarget = rows[numTarget]
                    if multitarget == nil or multitarget.tokenid ~= targetToken.charid then
                        for _, row in ipairs(rows) do
                            if row.tokenid == targetToken.charid then
                                multitarget = row
                                break
                            end
                        end
                    end
                end
                if multitarget ~= nil then
                    surges = multitarget.surges or 0

                    --A target with its own edges or banes rolls a different total. Kept on the
                    --cast beside its tier (tokenToTier) so History can show that target's roll.
                    if (multitarget.boons or 0) ~= 0 or (multitarget.banes or 0) ~= 0 then
                        local effective = RollUtils.EffectiveRollForTarget(m_result, multitarget)
                        local targetRolls = options.symbols.cast:get_or_add("targetRolls", {})
                        targetRolls[targetToken.charid] = {edges = effective.boons, banes = effective.banes, total = effective.total}
                    end
                    --and what gave this target's roll its edges and banes, as the roll dialog named them.
                    if multitarget.edgeSources ~= nil and #multitarget.edgeSources > 0 then
                        local targetSources = options.symbols.cast:get_or_add("targetSources", {})
                        targetSources[targetToken.charid] = multitarget.edgeSources
                    end
                    --what the dialog's modifiers added to this target's damage, and its surges, so
                    --History can split the Tier line. Each surge adds the highest characteristic,
                    --of the type a surge modifier names (as the roll dialog's surge icons do).
                    if multitarget.damageSources ~= nil and #multitarget.damageSources > 0 then
                        local targetDamage = options.symbols.cast:get_or_add("targetDamageSources", {})
                        targetDamage[targetToken.charid] = multitarget.damageSources
                    end
                    if surges > 0 then
                        local surgeType = nil
                        for _, mod in ipairs(multitarget.modifiersUsed or {}) do
                            local damageType = mod:try_get("surgeDamageType")
                            if mod:try_get("rollRequirement") == "surges" and damageType ~= nil and damageType ~= "untyped" then
                                surgeType = damageType
                            end
                        end
                        local targetSurges = options.symbols.cast:get_or_add("targetSurges", {})
                        targetSurges[targetToken.charid] = {count = surges, each = casterToken.properties:HighestCharacteristic(), damagetype = surgeType}
                    end

                    --Check modifiers actually applied to roll for this target
                    --and what raised it, for a record of play (History): "Potency raised with 2 surges".
                    local potencySources = {}
                    for _, mod in ipairs(multitarget.modifiersUsed or {}) do
                        local change = tonumber(mod:try_get("potencymod", 0)) or 0
                        potencyApplied = potencyApplied + change
                        if change ~= 0 then
                            potencySources[#potencySources + 1] = {
                                name = mod.name,
                                potency = change,
                                surges = mod:try_get("resourceCostType") == "surges" and tonumber(mod:try_get("resourceCostAmount", 0)) or nil,
                            }
                        end
                    end
                    if #potencySources > 0 then
                        options.symbols.cast:get_or_add("targetPotencySources", {})[targetToken.charid] = potencySources
                    end

                    options.symbols.cast:SetPotencyApplied(targetToken, potencyApplied)
                end

                options.surges = surges
                triggerInfo.surges = triggerInfo.surges + surges
                triggerInfo.tierone = triggerInfo.tierone or tier == 1
                triggerInfo.tiertwo = triggerInfo.tiertwo or tier == 2
                triggerInfo.tierthree = triggerInfo.tierthree or tier == 3


                triggerInfo.keywords = StringSet.new{
                    strings = table.mapped_keys(ability.keywords, ActivatedAbility.CanonicalKeyword)
                }

                local casterTokenForCommand = casterToken


                options.powerRollPass = "target"

                --Squad coordinated strike: the non-damage effects (forced movement,
                --conditions, etc.) are sourced from the MAIN minion for THIS
                --creature -- the first minion to target it. When a squad splits its
                --attacks across several creatures, each creature gets its own main
                --minion. Only substitute when the main attacker actually differs
                --from the caster, so caster-pass dedup still applies otherwise.
                if options.symbols.cast ~= nil then
                    local mainAttacker = options.symbols.cast:MainAttackerForTarget(options.symbols, targetToken, casterToken)
                    if mainAttacker ~= nil and mainAttacker.charid ~= casterToken.charid then
                        casterTokenForCommand = mainAttacker
                        options.powerRollPass = nil
                    end
                end

                -- "caster"-type retargets remap the source of the command for this
                -- specific target -- e.g. partner-burst abilities (Bring the
                -- Thunder's Spend 1 Ferocity) want enemies in the partner-only
                -- shape to be pushed away from / taunted by the partner caster
                -- (the beastheart) rather than the original caster (the
                -- companion). Apply this AFTER targetPairs so a minion squad
                -- attack's caster is still preferred when both apply.
                if options.symbols.cast ~= nil then
                    casterTokenForCommand = options.symbols.cast:RemapCasterForTarget(targetToken, casterTokenForCommand)
                end

                --Acolyte patron damage: the literal token "patron damage" in
                --tier text is a placeholder for the caster's patron-element
                --damage type. ExecuteCommand still receives the raw `command`
                --so MCDMAbilityBehavior.ExecuteDamage can resolve+tag the
                --damage event, but the chat log line should already show the
                --resolved type (e.g. "corruption damage") rather than the raw
                --placeholder. Untyped fallback drops the prefix entirely.
                local displayCommand = command
                if type(displayCommand) == "string" and string.find(string.lower(displayCommand), "patron damage", 1, true) ~= nil then
                    local resolved = nil
                    if casterTokenForCommand ~= nil and casterTokenForCommand.valid
                        and casterTokenForCommand.properties ~= nil
                        and casterTokenForCommand.properties.PatronDamageType ~= nil then
                        resolved = casterTokenForCommand.properties:PatronDamageType()
                    end
                    local replacement
                    if type(resolved) == "string" and resolved ~= "" then
                        replacement = string.lower(resolved) .. " damage"
                    else
                        replacement = "damage"
                    end
                    displayCommand = string.gsub(displayCommand, "[Pp][Aa][Tt][Rr][Oo][Nn] [Dd][Aa][Mm][Aa][Gg][Ee]", replacement)
                end

                ability.RecordTokenMessage(targetToken, options, string.format("Tier %d (%s)", tier, displayCommand))

                self:ExecuteCommand(ability, casterTokenForCommand, targetToken, options, command)

                -- Generic per-target post-roll extension point: lets a game
                -- system react to the tier outcome on each target with full
                -- context (attacker, target, tier, natural roll). Crows uses
                -- this for the Counter reaction on a melee miss.
                local fn = GameSystem:try_get("OnPowerRollResolvedAgainstTarget")
                if fn ~= nil and type(fn) == "function" then
                    fn(ability, casterTokenForCommand, targetToken, tier, m_rollInfo, options)
                end

                if tier > highestTier and options.powerRollPass == "target" then
                    highestTier = tier
                    casterCommand = function ()
                        options.powerRollPass = "caster"
                        self:ExecuteCommand(ability, casterTokenForCommand, targetToken, options, command)
                    end
                end
            end
        end
    until promptWhenResolving == false or #targetChoices == 0

    --execute any per-caster tier commands.
    if casterCommand ~= nil then
        casterCommand()
    end

    options.powerRollPass = nil

    triggerInfo.naturalroll = m_rollInfo.naturalRoll
    triggerInfo.highroll = options.symbols.cast.highRoll
    triggerInfo.lowroll = options.symbols.cast.lowRoll

    triggerInfo.ability = ability
    triggerInfo.herotokenreroll = CharacterResource.RollUsedHeroTokenReroll(m_rollInfo)

    if casterToken.properties == nil then return end

    --A minion squad's signature ability is one power roll made by one caster,
    --but the book says a critical hit lets every minion that participated take
    --another main action. Record who participated so the Critical Hit rule's
    --action replenish can reach them all (see the ActivatedAbilityReplenishBehavior
    --wrapper in MCDMActivatedAbility.lua). Ids, not tokens: trigger info travels
    --to other clients.
    if options.symbols.targetPairs ~= nil and ability:UsesSquadStrike(casterToken) then
        local participantIds = {}
        local seenParticipants = {}
        for _,pair in ipairs(options.symbols.targetPairs) do
            if pair.a ~= nil and not seenParticipants[pair.a] then
                seenParticipants[pair.a] = true
                participantIds[#participantIds+1] = pair.a
            end
        end
        triggerInfo.squadparticipantids = participantIds
    end

    if followUpDice ~= nil then
        --Double Strike's second strike reuses the first roll: "made a power roll"
        --triggers (a crit's extra main action among them) already fired for it.
        ActivatedAbility.ConsumeTargetsForLater(ability, casterToken)
    else
        --multitargets, not targets: it holds every creature hit, after any redirects.
        ActivatedAbility.SaveTargetsForLater(ability, casterToken, multitargets, m_rollInfo)
        --Temporary: the dice the natural 19-20 triggers will see, next to every die
        --the roll reported. Remove once that bug is confirmed.
        local diceSeen = {}
        for _, die in ipairs(m_rollInfo.rolls or {}) do
            diceSeen[#diceSeen+1] = string.format("d%s=%s%s", tostring(die.numFaces), tostring(die.result), die.dropped and "(dropped)" or "")
        end
        print("ROLL:: POWER DISPATCH", casterToken.name, ability.name, "castid=" .. tostring(options.symbols.castid),
            "natural=" .. tostring(triggerInfo.naturalroll), "high=" .. tostring(triggerInfo.highroll), "low=" .. tostring(triggerInfo.lowroll),
            "dice=" .. table.concat(diceSeen, ","))
        casterToken.properties:DispatchEvent("rollpower", triggerInfo)
    end

    casterToken.properties:ClearMomentaryOngoingEffects()
    for _,target in ipairs(multitargets) do
        if target.token ~= nil and target.token.valid then
            target.token.properties:ClearMomentaryOngoingEffects()
        end
    end

end

ActivatedAbilityPowerRollBehavior.ExecuteCommand = ActivatedAbilityDrawSteelCommandBehavior.ExecuteCommand
ActivatedAbilityPowerRollBehavior.ExecuteCommandInternal = ActivatedAbilityDrawSteelCommandBehavior.ExecuteCommandInternal

ActivatedAbilityPowerRollBehavior.s_modificationTypes = {
{text = "None", id = "none", mod = "", value = 0, hideText = true},
{text = "Edge", id = "edge", mod = "1 edge", value = 1},
{text = "Double Edge", id = "double_edge", mod = "2 edge", value = 2},
{text = "Bane", id = "bane", mod = "1 bane", value = -1},
{text = "Double Bane", id = "double_bane", mod = "2 banes", value = -2},
--lateness sets the order modifiers apply in, lowest first. Edge becomes Bane and Bane
--becomes Edge (Turnabout is Fair Play) change the roll's final result (an edge becomes a
--bane, a double edge an edge), so they go after everything else, Remove and Ignore included.
{text = "Edge becomes Bane", id = "edge_bane", mod = "1 bane", value = -2, remove_edge = true, final_result = true, lateness = 200},
{text = "Bane becomes Edge", id = "bane_edge", mod = "1 edge", value = 2, remove_bane = true, final_result = true, lateness = 200},
--Replaces one source's bane (Soft Underbelly: the prone bane becomes a double edge), so it
--goes after the other edges and banes are on the roll, and before Remove and Ignore.
--take is how the entry takes edges (or banes) off the roll: "ignore" takes them all, "remove"
--takes one (a double bane becomes a bane), "convert" takes one source's for the entry's mod to
--replace. Its remove_ or ignore_ flag says which side; without take or a flag, none come off.
{text = "Bane becomes Double Edge", id = "bane_double_edge", mod = "2 edges", value = 4, remove_bane = true, take = "convert", lateness = 50},
{text = "Remove Edge", id = "remove_edge", mod = "", value = -1, remove_edge = true, take = "remove", lateness = 100},
{text = "Remove Bane", id = "remove_bane", mod = "", value = 1, remove_bane = true, take = "remove", lateness = 100},
{text = "Ignore Edges", id = "ignore_edges", mod = "", value = -2, ignore_edges = true, take = "ignore", lateness = 100},
{text = "Ignore Banes", id = "ignore_banes", mod = "", value = 2, ignore_banes = true, take = "ignore", lateness = 100},
{text = "Tier 3", id = "tier3", mod = "autosuccess", value = 0},
--Forces tier 2: with both flags DiceResultToTier can only land on 2, crits
--included. An autosuccess/autofailure on the same roll still wins.
{text = "Tier 2", id = "tier2", mod = "nottierone nottierthree", value = 0},
{text = "Tier 1", id = "tier1", mod = "autofailure", value = 0},
{text = "Not Tier 3", id = "nottierthree", mod = "nottierthree", value = 0},
{text = "Not Tier 1", id = "nottierone", mod = "nottierone", value = 0},
{text = "Tier Up", id = "tierup", mod = "tierup", value = 0},
{text = "Tier Down", id = "tierdown", mod = "tierdown", value = 0},
{text = "+1", id = "plusone", mod = "+1", value = 1},
{text = "+2", id = "plustwo", mod = "+2", value = 2},
{text = "+3", id = "plusthree", mod = "+3", value = 3},
{text = "-1", id = "minusone", mod = "-1", value = -1},
{text = "-2", id = "minustwo", mod = "-2", value = -2},
{text = "-3", id = "minusthree", mod = "-3", value = -3},
{text = "-3", id = "minusthree", mod = "-3", value = -3},
{text = "Suppress Effects", id = "suppresseffects", mod = "suppresseffects", value = -3},
{text = "Append to Roll", id = "appendroll", hideText = true},
{text = "Replace Roll", id = "replaceroll", hideText = true},
--the roll dialog throws the roll a second time and keeps the higher total.
{text = "Roll Twice, Keep Best", id = "rolltwice", mod = "", value = 0},
}

ActivatedAbilityPowerRollBehavior.s_modificationTypesById = {}

local g_modificationIdToText = {}
for _,option in ipairs(ActivatedAbilityPowerRollBehavior.s_modificationTypes) do
    g_modificationIdToText[option.id] = option.text
    ActivatedAbilityPowerRollBehavior.s_modificationTypesById[option.id] = option
end

--- @param caster creature|nil the creature whose card shows it, when known
--- @return string|nil
function ActivatedAbilityBehavior:GetPowerRollDisplay(caster)
    return nil
end

function ActivatedAbilityPowerRollBehavior:GetPowerRollDisplay(caster)
    local roll = self.roll
    return string.gsub(roll, "2d10", "<b>Power Roll</b>")
end

--An invoked custom ability carries its own power roll (e.g. the Reaver's
--Phalanx Breaker shifts, then invokes a three-target power roll). The card's
--render pass already unwraps those nested tiers to display them, so this
--lookup has to find the same roll -- it gates the whole power-roll section,
--which stays collapsed while it returns "".
--A module's registered invoke type shows its preview's roll the same way.
function ActivatedAbilityInvokeAbilityBehavior:GetPowerRollDisplay(caster)
    --Take the last matching subbehavior, which is what the render pass shows.
    local customAbility = self:HeldAbility(caster)
    local result = nil
    for _, subbehavior in ipairs(customAbility ~= nil and customAbility.behaviors or {}) do
        if subbehavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            result = subbehavior:GetPowerRollDisplay()
        end
    end

    return result
end

--Resolves the value of the characteristic this power roll uses for `caster`,
--e.g. 5 for a hero whose roll is "2d10 + Reason" with Reason +5, or the higher
--of the two for "2d10 + Might or Agility". Returns nil when the roll formula
--names no characteristic (e.g. a flat "2d10 + 3" monster roll) so callers can
--leave the GoblinScript symbol absent.
--- @param caster creature
--- @return number|nil
function ActivatedAbilityPowerRollBehavior:GetRollCharacteristicValue(caster)
    --A stolen ability rolled with its original owner's bonus (Steal Ability's "use
    --target bonus") has the value written into the roll; report that value.
    local baked = self:try_get("bakedRollCharacteristic")
    if baked ~= nil then
        return baked
    end

    local rollFormula = self:try_get("roll", "")
    if rollFormula == "" then
        return nil
    end

    --Replace the dice term with 0 so evaluating the formula yields just the
    --bonus. GoblinScript resolves "Might or Agility" to the higher of the two
    --and "Highest Characteristic" to the highest. If no letters remain after
    --removing the dice, the bonus is a flat number (no characteristic).
    local bonusFormula = regex.ReplaceAll(rollFormula, "\\d*d\\d+", "0")
    if regex.MatchGroups(bonusFormula, "(?<c>[a-zA-Z])") == nil then
        return nil
    end

    local value = tonumber(dmhub.EvalGoblinScript(bonusFormula, caster:LookupSymbol(), "Roll Characteristic Value"))
    if value == nil then
        return nil
    end

    return round(value)
end

--Convenience wrapper: returns the characteristic value used by this ability's
--power roll, or nil. Skips resistance rolls (they roll the target's defending
--characteristic, not the caster's attacking one).
--- @param caster creature
--- @return number|nil
function ActivatedAbility:GetRollCharacteristicValue(caster)
    for _,behavior in ipairs(self.behaviors) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" and not behavior:try_get("resistanceRoll", false) then
            ---@cast behavior ActivatedAbilityPowerRollBehavior
            return behavior:GetRollCharacteristicValue(caster)
        end
    end
    return nil
end

--- @param caster creature|nil the creature whose card shows it, when known
--- @return string
function ActivatedAbility:GetPowerRollDisplay(caster)
    for _,behavior in ipairs(self.behaviors) do
        local result = behavior:GetPowerRollDisplay(caster)
        if result ~= nil then
            return result
        end
    end

    return ""
end

function ActivatedAbilityPowerRollBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

    local rollPanel = gui.Panel{
        classes = {"formPanel", cond(self:try_get("resistanceRoll", false), "collapsed")},
        gui.Label{
            classes = {"formLabel"},
            text = "Roll:",
        },

        gui.GoblinScriptInput{
            value = self.roll,
            events = {
                change = function(element)
                    self.roll = element.value
                    -- Notify the Draw Steel ability editor to rebuild the
                    -- preview card. Bubbles harmlessly into the void in
                    -- editors that don't subscribe (classic editor, etc.).
                    -- See AbilityEditor.lua's rootPanel refreshAbilityPreview
                    -- handler.
                    element:FireEventOnParents("refreshAbilityPreview")
                end,
            },

			documentation = {
				help = string.format("This GoblinScript determines the roll to use for the power table."),
				output = "roll",
				examples = {
					{
						script = "2d10 + Might or Agility",
						text = "2d10 + Might or Agility is used for the roll. Whichever is higher out of Might or Agility will be used.",
					},
					{
						script = "2d10 + 4",
						text = "2d10 + 4 is used for the roll.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature that is casting the spell.",
				symbols = ActivatedAbility.helpCasting,
			},
        },
    }

    local testPanel
    local resistanceTypePanel

    local rollType = "ability"
    if self:try_get("resistanceRoll", false) then
        rollType = cond(self:try_get("isTest", false), "targettest", "resistance")
    elseif self:try_get("isTest", false) then
        rollType = "test"
    end
    local rollTypeDropdown = gui.Dropdown{
        options = {
            {id = "ability", text = "Ability"},
            {id = "test", text = "Test"},
            {id = "resistance", text = "Reactive Test"},
            {id = "targettest", text = "Target Characteristic Test"},
        },
        idChosen = rollType,
        change = function(element)
            ---@cast element Dropdown
            self.isTest = (element.idChosen == "test" or element.idChosen == "targettest")
            self.resistanceRoll = (element.idChosen == "resistance" or element.idChosen == "targettest")
            rollPanel:SetClass("collapsed", self:try_get("resistanceRoll", false))
            resistanceTypePanel:SetClass("collapsed", not self:try_get("resistanceRoll", false))
            testPanel:SetClass("collapsed", not self:try_get("isTest", false))
            -- resistanceRoll flips the preview header between roll text
            -- and "Target makes a X resistance roll" -- notify the editor.
            element:FireEventOnParents("refreshAbilityPreview")
        end,
    }

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Label{
            classes = {"formLabel"},
            text = "Roll Type:",
        },
        rollTypeDropdown,
    }

    local skillOptions = {
        {
            id = "none",
            text = "None",
        }
    }

    local skillsTable = dmhub.GetTable(Skill.tableName)
    for k,skill in pairs(skillsTable) do
        skillOptions[#skillOptions+1] = {
            id = skill.id,
            text = skill.name,
        }
    end

    testPanel = gui.Panel{
        width = "auto",
        height = "auto",
        flow = "vertical",
        classes = {cond(self:try_get("isTest", false), nil, "collapsed")},

        gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Characteristic:",
            },

            gui.Dropdown{
                classes = {"formDropdown"},
                options = creature.attributeDropdownOptionsWithNone,
                idChosen = self:try_get("attrid", "none"),
                change = function(element)
                    ---@cast element Dropdown
                    self.attrid = element.idChosen
                end,
            },
        },

        gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Skill:",
            },

            gui.Dropdown{
                classes = {"formDropdown"},
                options = skillOptions,
                sort = true,
                hasSearch = true,
                idChosen = self:try_get("skillid", "none"),
                change = function(element)
                    ---@cast element Dropdown
                    self.skillid = element.idChosen
                end,
            },
        },

    }

    result[#result+1] = testPanel

    resistanceTypePanel = gui.Panel{
        classes = {"formPanel", cond(self:try_get("resistanceRoll", false), nil, "collapsed")},

        gui.Label{
            classes = {"formLabel"},
            text = "Attribute:",
        },

        gui.Dropdown{
            classes = {"formDropdown"},
            idChosen = self:ResistanceAttr(),
            options = creature.attributeDropdownOptions,
            change = function(element)
                ---@cast element Dropdown
                self.resistanceAttr = element.idChosen
                -- Preview shows the resistance attribute name in its header.
                element:FireEventOnParents("refreshAbilityPreview")
            end,
        },
    }

    result[#result+1] = resistanceTypePanel

    result[#result+1] = rollPanel

    result[#result+1] = gui.Panel{
        width = "90%",
        height = "auto",
        flow = "vertical",
        halign = "left",

        create = function(element)
            if #element.children == 1 and self:has_key("modifiers") then
                element:FireEvent("refreshBehavior")
            end
        end,

        refreshBehavior = function(element)
            local children = {}
            for i,modifier in ipairs(self:try_get("modifiers", {})) do
                -- Row 1: Edge/Bane formula. Label + trash sit together in a
                -- mini horizontal header above the formula input so the
                -- trash is immediately after the modifier name.
                children[#children+1] = gui.Panel{
                    classes = {"formStackedRow"},
                    vmargin = 4,

                    gui.Panel{
                        classes = {"bordered", "bgAlt"},
                        width = "100%",
                        height = "auto",
                        flow = "horizontal",
                        halign = "left",
                        valign = "center",
                        border = {x1 = 0, x2 = 0, y1 = 0, y2 = 1},
                        cornerRadius = 0,
                        vpad = 8,

                        gui.Label{
                            classes = {"sizeXs", "bold"},
                            text = g_modificationIdToText[modifier.type],
                            width = "auto",
                            height = "auto",
                            halign = "left",
                            textAlignment = "left",
                        },

                        gui.Button{
                            classes = {"deleteButton", "sizeXs"},
                            hmargin = 8,
                            halign = "right",
                            click = function(element)
                                local modifiers = self:try_get("modifiers", {})
                                table.remove(modifiers, i)
                                parentPanel:FireEvent("refreshBehavior")
                                -- Modifier removal can change DescribeRoll output.
                                parentPanel:FireEventOnParents("refreshAbilityPreview")
                            end,
                        },
                    },

                    gui.GoblinScriptInput{
                        classes = {"formStacked"},
                        value = modifier.condition,
                        events = {
                            change = function(element)
                                modifier.condition = element.value
                                -- Edge/bane condition feeds DescribeRoll,
                                -- which the preview header consumes.
                                element:FireEventOnParents("refreshAbilityPreview")
                            end,
                        },
                        documentation = (function()
                            local syms = DeepCopy(ActivatedAbility.helpCasting)
                            syms.target = {
                                name = "Target",
                                type = "creature",
                                desc = "The creature being targeted by this ability roll.",
                            }
                            return {
                                help = string.format("This GoblinScript determines whether the modifier will apply."),
                                output = "boolean",
                                examples = {
                                    {
                                        script = "Might > 4",
                                        text = "The modifier will apply if the caster's Might is greater than 4.",
                                    },
                                    {
                                        script = 'target.Ongoing Effects has "Petrified"',
                                        text = "The modifier will apply if the target has the Petrified ongoing effect.",
                                    },
                                },
                                subject = creature.helpSymbols,
                                subjectDescription = "The creature that is casting the ability.",
                                symbols = syms,
                            }
                        end)(),
                    },
                }

                children[#children+1] = gui.Panel{
                    classes = {"formStackedRow"},
                    gui.Label{
                        classes = {"formStacked", "sizeXs"},
                        text = "Name:",
                    },
                    gui.Input{
                        classes = {"formStacked"},
                        text = modifier.text,
                        characterLimit = 80,
                        change = function(element)
                            modifier.text = element.text
                        end,
                    },
                }

                children[#children+1] = gui.Panel{
                    classes = {"formStackedRow"},
                    gui.Label{
                        classes = {"formStacked", "sizeXs"},
                        text = "Details:",
                    },
                    gui.Input{
                        classes = {"formStacked"},
                        text = modifier.details,
                        characterLimit = 240,
                        change = function(element)
                            modifier.details = element.text
                        end,
                    },
                }

            end

            children[#children+1] = element.children[#element.children]

            element.children = children
        end,

        gui.Panel{
            classes = {"formPanel"},

            gui.Dropdown{
                textOverride = "Add Modifier...",
                classes = {"formDropdown"},

                options = {
                    {text = "Edge", id = "edge"},
                    {text = "Double Edge", id = "double_edge"},
                    {text = "Bane", id = "bane"},
                    {text = "Double Bane", id = "double_bane"},
                },
                idChosen = "none",
                change = function(element)
                    ---@cast element Dropdown
                    local modifiers = self:get_or_add("modifiers", {})
                    modifiers[#modifiers+1] = {
                        type = element.idChosen,
                        condition = "",
                        text = "",
                    }

                    parentPanel:FireEvent("refreshBehavior")
                    -- Modifier addition can change DescribeRoll output.
                    parentPanel:FireEventOnParents("refreshAbilityPreview")
                end,
            }
        },
    }

    local rows = {}

    for i=1,#g_TierNames do
        local tier = g_TierNames[i]
        rows[#rows+1] = gui.TableRow{
            gui.Label{ fontSize = 24, text = tier, fontFace = "DrawSteelGlyphs" },
            gui.Input{
                text = self.tiers[i],
                characterLimit = 350,
                halign = "left",
                change = function(element)
                    self.tiers[i] = element.text
                    -- Tier text appears verbatim on the preview card. This
                    -- is the field the original "preview won't update"
                    -- bug was about. See AbilityEditor.lua's
                    -- refreshAbilityPreview handler on rootPanel.
                    element:FireEventOnParents("refreshAbilityPreview")
                end
            },
        }
    end

    result[#result+1] = gui.Panel{
        classes = {"formPanel"},
        gui.Table{
            width = 400,
            height = "auto",
            flow = "vertical",
            minHeight = 30,
            halign = "left",
            styles = {
                {
                    classes = {"input"},
                    width = 300,
                },
            },

            children = rows,
        }
    }

    result[#result+1] = gui.Check{
        text = "Prompt When Resolving",
        value = self:try_get("promptWhenResolving", false),
        change = function(element)
            self.promptWhenResolving = element.value
            parentPanel:FireEvent("refreshBehavior")
        end,
    }

    if self:try_get("promptWhenResolving", false) then
        result[#result+1] = gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Prompt:",
            },
            gui.Input{
                classes = {"formInput"},
                text = self:try_get("promptWhenResolvingText", ""),
                placeholderText = "Choose Target",
                characterLimit = 240,
                change = function(element)
                    self.promptWhenResolvingText = element.text
                end
            }
        }
    end


    return result
end

function RollProperties:GetSymbols(rollInfo, targetCreature)
    return nil
end

--- @class RollPropertiesPowerTable:RollProperties
--- @field new fun(o?: table): RollPropertiesPowerTable
--- Draw Steel variant of RollProperties that resolves outcomes against a power roll table.
RollPropertiesPowerTable = RegisterGameType("RollPropertiesPowerTable", "RollProperties")

--A table with a 4th "Critical" tier can keep it secret: true hides the
--Critical row (roll dialog, chat card, everyone's shared copy) until the
--dice land on a natural 19-20. The Encounter of the Week montage uses it.
RollPropertiesPowerTable.secretCritical = false

--- Is the Critical row of this table (a raw table or a typed object) hidden
--- until a critical is rolled?
--- @param rollProperties nil|table
--- @return boolean
function RollPropertiesPowerTable.IsCriticalSecret(rollProperties)
    if type(rollProperties) ~= "table" then
        return false
    end
    local secret = rawget(rollProperties, "secretCritical")
    if secret == nil and rollProperties.try_get ~= nil then
        secret = rollProperties:try_get("secretCritical")
    end
    return secret == true
end

--- @class TierSymbols: GameType
--- @field new fun(o?: table): TierSymbols
--- @field tier string The tier result text (e.g. "Tier 1", "Tier 2", "Tier 3") exposed to GoblinScript.
--- GoblinScript symbol object representing the outcome tier of a power roll.
TierSymbols = RegisterGameType("TierSymbols")

TierSymbols.tier = ""

TierSymbols.lookupSymbols = {
	debuginfo = function(c)
		return "TIER: " .. c.tier
	end,

    includesforcedmovement = function(c)
        local match = regex.MatchGroups(c.tier, "(push|pull|slide) +(?<value>[0-9]+)")
        return match ~= nil
    end,

    push = function(c)
        local match = regex.MatchGroups(c.tier, "push +(?<value>[0-9]+)")
        return (match ~= nil and tonumber(match.value)) or 0
    end,
    pull = function(c)
        local match = regex.MatchGroups(c.tier, "pull +(?<value>[0-9]+)")
        return (match ~= nil and tonumber(match.value)) or 0
    end,
    slide = function(c)
        local match = regex.MatchGroups(c.tier, "slide +(?<value>[0-9]+)")
        return (match ~= nil and tonumber(match.value)) or 0
    end,

    --The damage types this tier deals ("untyped" for plain damage), e.g.
    --Tier.DamageTypes has "cold". Lets a power-roll trigger react to the type
    --of the damage it answered (Topaz Dragon's Absorption).
    damagetypes = function(c)
        local strings = RollPropertiesPowerTable.new{tiers = {c.tier}}:GetDamageTypes() or {}
        return StringSet.new{strings = strings}
    end,
}

function RollPropertiesPowerTable:GetSymbols(rollInfo, targetCreature)
    local multitargets = CalculateMultitargetsFromRollProperties(rollInfo)
    local token = dmhub.LookupToken(targetCreature)
    if token == nil or multitargets == nil then
        return nil
    end

    for i,entry in ipairs(multitargets) do
        if entry.token.charid == token.charid then
            --resolve "or" choice groups so trigger symbols (push/pull/slide
            --amounts etc.) read the alternative that was actually chosen.
            local tier = ActivatedAbilityDrawSteelCommandBehavior.ResolveOrGroupsForTier(self.tiers[entry.tier], ActivatedAbilityPowerRollBehavior.GetOrChoicesForTarget(self, token.charid), entry.tier)
            return GenerateSymbols(TierSymbols.new{tier = tier})
        end
    end
end

function RollPropertiesPowerTable:HasDamage()
    for i,tier in ipairs(self.tiers) do
        local match = regex.MatchGroups(tier, "(?<damage>\\d+)\\s+" .. g_tierDamageTypes .. "damage", {indexes = true})
        if match ~= nil then
            return true
        end
    end

    return false
end

function RollPropertiesPowerTable:GetDamageTypes()
    local result = {}
    for i,tier in ipairs(self.tiers) do
        --MatchAll, not MatchGroups: a tier can carry more than one damage clause
        --("8 damage; 4 corruption damage") and MatchGroups only ever sees the first.
        --Each row is the capture groups by position, so row[3] is the type group --
        --an empty string, not nil, when the tier's damage is untyped.
        local matches = regex.MatchAll(tier, "(\\d+)\\s+" .. g_tierDamageTypes .. "damage")
        for _,match in ipairs(matches) do
            local typeName = match[3]
            if typeName == nil or typeName == "" then
                typeName = "untyped"
            end

            --A choice of types ("cold, fire, or sonic ") counts every type it
            --offers; each word is trimmed of the list's commas and spaces.
            for word in string.gmatch(string.lower(typeName), "%a+") do
                if word ~= "or" and not table.contains(result, word) then
                    result[#result+1] = word
                end
            end
        end
    end


    if #result == 0 then
        return nil
    end

    return result
end

--- The damage written in one tier's text, summed by type, so callers can measure what a
--- kit, a modifier or a surge added by comparing before and after. Untyped damage is
--- keyed "untyped"; a choice of types keys under its words as written ("cold, fire, or sonic").
--- @param tier string|nil
--- @return table<string, number>
function RollPropertiesPowerTable.DamageByType(tier)
    local result = {}
    --MatchAll numbers named groups after unnamed ones: [2] is the damage type
    --(from g_tierDamageTypes) and [3] the "damage" number.
    for _, match in ipairs(regex.MatchAll(tier or "", g_tierFlatDamage)) do
        local typeName = string.lower(trim(match[2] or ""))
        if typeName == "" then
            typeName = "untyped"
        end
        result[typeName] = (result[typeName] or 0) + (tonumber(match[3]) or 0)
    end
    return result
end

--- Finds a tier's flat damage number: 20 in "20 + 9d6 fire damage". Dice terms and a
--- damage type may sit between the number and "damage"; a die size is never taken as
--- the number, so a bonus added to it can't turn 9d6 into 9d9.
--- @param tier string
--- @return nil|table<string, string|{value: string, index: integer, length: integer}> match match.damage is the number's value, index and length; nil when the tier has no flat damage
function RollPropertiesPowerTable.MatchFlatDamage(tier)
    return regex.MatchGroups(tier, g_tierFlatDamage, {indexes = true})
end

--- Finds the first dice term of a tier's damage: 9d6 in "9d6 fire damage". It also
--- matches "20 + 9d6 damage", so call it only when MatchFlatDamage finds nothing.
--- @param tier string
--- @return nil|table<string, string|{value: string, index: integer, length: integer}> match match.dice is the dice term's value, index and length; nil when the tier has no dice damage
function RollPropertiesPowerTable.MatchDiceOnlyDamage(tier)
    return regex.MatchGroups(tier, g_tierDiceDamage, {indexes = true})
end

function RollPropertiesPowerTable:HasForcedMovement()
    for _,tier in ipairs(self.tiers) do
        local t = string.lower(tier)
        if string.find(t, "%f[%w]push%f[%W]") or string.find(t, "%f[%w]pull%f[%W]") or string.find(t, "%f[%w]slide%f[%W]") then
            return true
        end
    end

    return false
end

function RollPropertiesPowerTable:ResetMods()
    self.surges = nil
    --the surges among them that can be kept (surgesCanBeKept); cleared here so each
    --recalculation counts a kept-surge modifier's surges once, not once more per pass.
    self.nonwastedSurges = nil
    self.shields = nil
    self.tierSuppressed = nil
    if self:has_key("baseTiers") == false then
        self.baseTiers = DeepCopy(self.tiers)
    else
        self.tiers = DeepCopy(self.baseTiers)
    end
end

--- Promote a tier to the optional 4th "Critical" row on a natural 19-20.
--- DiceResultToTier is shared with every other game path and intentionally still
--- caps at 3, so the promotion lives here, gated on this table actually defining a
--- 4th tier. Apply it *after* any multitarget normalization -- per-target tiers are
--- themselves capped at 3, so normalizing a 4 would drag it back down.
--- @param tier number Tier as computed by the shared rules
--- @param result table The roll, read for its naturalRoll
--- @return number tier Unchanged, or 4 on a crit against a 4-tier table
function RollPropertiesPowerTable:PromoteTierOnCrit(tier, result)
    local tiers = self:try_get("tiers")
    if tiers ~= nil and tiers[4] ~= nil and (result.naturalRoll or 0) >= 19 then
        return 4
    end

    return tier
end

function RollPropertiesPowerTable:GetOutcome(rollInfo)
    local tier = self:PromoteTierOnCrit(DiceResultToTier(rollInfo), rollInfo)
    local outcome = cond(tier == 4, "Critical", string.format("Tier %d", tier))

    return {
        outcome = outcome,
        --This is a data color consumed inline by roll-result labels (not a
        --cascade rule), so resolve the @fg token to the active scheme's hex
        --at call time rather than shipping a literal token string.
        color = ThemeEngine.ResolveTokens("@fg"),
    }
end

--@param delta number
--@return nil
function RollPropertiesPowerTable:ModifyDamage(damage)
    if damage == 0 then
        return
    end

    for i,tier in ipairs(self.tiers) do
        --account for damage dice possibility as well as damage type.
        local match = RollPropertiesPowerTable.MatchFlatDamage(tier)
        if match ~= nil then
            local index = match.damage.index
            local length = match.damage.length

            local before = string.sub(tier, 1, index-1)
            local after = string.sub(tier, index+length)

            local damageValue = round(tonumber(match.damage.value))
            damageValue = max(0, round(damageValue + damage))

            local valueBefore = self.tiers[i]
            self.tiers[i] = string.format("%s%d%s", before, damageValue, after)
        end
    end
end

--Add damage of a specific type to all tiers
--@param damage number The amount of damage to add
--@param damageType string The type of damage (e.g., "fire", "cold", "untyped")
function RollPropertiesPowerTable:ModifyDamageWithType(damage, damageType)
    if damage == 0 then
        return
    end
    
    damageType = damageType or "untyped"
    
    for i, tier in ipairs(self.tiers) do
        -- Find existing damage of this type and add to it. Dice terms are skipped and a die
        -- size never counts, so "20 + 9d6 fire damage" adds to the 20, not the 6 of 9d6.
        local pattern = g_tierFlatNumber .. "\\s+" .. g_tierDiceTerms .. damageType .. "\\s+damage"
        local match = regex.MatchGroups(tier, pattern, {indexes = true})
        
        if match ~= nil then
            -- Found existing damage of this type, add to it
            local index = match.damage.index
            local length = match.damage.length
            
            local before = string.sub(tier, 1, index-1)
            local after = string.sub(tier, index+length)
            
            local damageValue = round(tonumber(match.damage.value))
            damageValue = max(0, round(damageValue + damage))
            
            self.tiers[i] = string.format("%s%d%s", before, damageValue, after)
        else
            -- No existing damage of this type found, append new damage
            local extraDamage = string.format("%d %s damage", damage, damageType)
            extraDamage = trim(extraDamage)
            
            -- Try to find any existing damage and place after it
            local anyDamageMatch = regex.MatchGroups(tier, "^(?<prefix>.*?)(?<damage>\\d+\\s+" .. g_tierDamageTypes .. "damage)(?<suffix>.*)$")
            if anyDamageMatch ~= nil then
                self.tiers[i] = string.format("%s%s; %s%s", anyDamageMatch.prefix, anyDamageMatch.damage, extraDamage, anyDamageMatch.suffix)
            else
                -- Just put damage at the front
                self.tiers[i] = string.format("%s; %s", extraDamage, tier)
            end
        end
    end
end

--Add `amount` to the first damage number in a single tier string, mirroring the
--regex rewrite in ModifyDamage but for one tier (so per-tier deltas can differ).
--Returns the tier unchanged if it contains no damage number.
local function AddDamageToTierText(tier, amount)
    local match = RollPropertiesPowerTable.MatchFlatDamage(tier)
    if match == nil then
        return tier
    end

    local index = match.damage.index
    local length = match.damage.length
    local before = string.sub(tier, 1, index-1)
    local after = string.sub(tier, index+length)
    local damageValue = max(0, round(round(tonumber(match.damage.value)) + amount))
    return string.format("%s%d%s", before, damageValue, after)
end

--Apply this creature's monster level-scaling tier-damage bonuses to a freshly
--constructed ability power-roll table. Reads the Tier 1/2/3 Damage Bonus custom
--attributes (added to the matching tier of every power roll) and, for strikes,
--the Strike Damage Bonus (the highest-characteristic delta, added to every
--tier). See .claude/monster-level-scaling.md and MCDMMonsterScaling.
--
--Call this once, right after constructing the table for an ABILITY DAMAGE roll
--and before any ResetMods, so the scaled numbers become the persistent
--baseTiers and situational modifiers stack on top. Only the two ability-damage
--sites call it; opposed / resistance / characteristic rolls must NOT be scaled.
--@param caster Creature
--@param ability ActivatedAbility
function RollPropertiesPowerTable:ApplyCreatureTierDamage(caster, ability)
    if caster == nil then
        return
    end

    local perTier = {
        caster:CalculateNamedCustomAttribute("Tier 1 Damage Bonus") or 0,
        caster:CalculateNamedCustomAttribute("Tier 2 Damage Bonus") or 0,
        caster:CalculateNamedCustomAttribute("Tier 3 Damage Bonus") or 0,
    }

    if ability ~= nil and ability:HasKeyword("Strike") then
        local strikeBonus = caster:CalculateNamedCustomAttribute("Strike Damage Bonus") or 0
        for i=1,3 do
            perTier[i] = perTier[i] + strikeBonus
        end
    end

    --Signature-only damage bonuses (retainer level advancement grants these:
    --a retainer's signature ability grows with level while their other
    --abilities do not).
    if ability ~= nil and ability:try_get("categorization") == "Signature Ability" then
        local sig1 = caster:CalculateNamedCustomAttribute("Tier 1 Damage") or 0
        local sig23 = caster:CalculateNamedCustomAttribute("Tier 2 and 3 Damage") or 0
        perTier[1] = perTier[1] + sig1
        perTier[2] = perTier[2] + sig23
        perTier[3] = perTier[3] + sig23
    end

    for i=1,math.min(#self.tiers, 3) do
        if perTier[i] ~= 0 then
            self.tiers[i] = AddDamageToTierText(self.tiers[i], perTier[i])
        end
    end
end

local g_boonsLabels = {"Bane x 2", "Bane", "None", "Edge", "Edge x 2"}

function RollPropertiesPowerTable:CustomPanel(message)

    local m_resultPanel = nil

    local messageGuid = message.key

    local m_endAt = {}

    local m_activeAmendableRoll = false

    local m_rows = nil

    local m_lastKnownTotal = nil
    local m_naturalRoll = nil

    local m_listening = {}
    local m_mod = 0
    local m_complete = false

    local m_boons = 0
    local m_banes = 0
    local m_tiers = 0

    --Forced-result / tier-clamp flags from the roll. These are carried alongside
    --boons/banes/tiers so the local tier recomputes below (boon-bane bar press,
    --no-dice result, live dice animation) honor autofailure/autosuccess instead of
    --silently dropping them and reverting to the dice-derived tier.
    local m_autofailure = false
    local m_autosuccess = false
    local m_nottierone = false
    local m_nottierthree = false

    --a secret Critical row is built collapsed and only opens when the roll
    --lands on it; until then a tumbling natural 19-20 highlights tier 3.
    local m_critSecret = RollPropertiesPowerTable.IsCriticalSecret(self)
    local function LiveTier(index)
        if m_critSecret and index == 4 then
            return 3
        end
        return index
    end

    local m_multitargetPanels = {}
    local m_selectedMultitarget = 1
    local m_multitargetsPanel = gui.Panel{
        classes = {"collapsed"},
        width = "100%",
        flow = "horizontal",
        height = "auto",

        refreshRollInfo = function(element, rollInfo)
            if rollInfo.properties ~= nil and rollInfo.properties:has_key("multitargetsDISABLED") then
                element:SetClass("collapsed", false)
                local multitargets = rollInfo.properties.multitargets

                for i, target in ipairs(multitargets) do
                    if m_multitargetPanels[i] == nil and target.tokenid then
                        local targetToken = dmhub.LookupToken(target.tokenid)
                        if targetToken ~= nil then
                            m_multitargetPanels[i] = gui.CreateTokenImage(targetToken, {
                                width = 24,
                                height = 24,
                            })
                        end
                    end

                    local targetPanel = gui.Panel{
                        classes = {"multitarget"},
                        width = "100%",
                        height = "auto",
                    }

                    m_multitargetPanels[#m_multitargetPanels+1] = targetPanel
                end

            else
                element:SetClass("collapsed", true)
            end
        end,
    }

    local m_boonsBanesPanel = nil
    local boonsBanesLabels = nil

    if not message.isComplete then
        boonsBanesLabels = {}
        for i,text in ipairs(g_boonsLabels) do
            boonsBanesLabels[#boonsBanesLabels+1] = gui.Label{
                classes = {"boonsBanesLabel"},
                text = text,
                fontSize = 14,

                press = function(element)
                    --Same amend affordance as the roll dialog's edge/bane bar,
                    --reachable from the chat card after the fact; "Strictly
                    --Enforce Rolls" closes both or it closes neither.
                    local isActive = g_activeRoll ~= nil and g_activeRoll.amendable and g_activeRoll.guid == messageGuid
                        and (not StrictRollsEnforced())
                    if isActive  then
                        ---@cast g_activeRoll -nil
                        local oldMod = BoonsAndBanesToMod(m_boons, m_banes)
                        local currentValue = m_boons - m_banes

                        if m_boons > 0 and m_banes > 0 then
                            if m_boons > m_banes then
                                currentValue = 1
                            elseif m_banes > m_boons then
                                currentValue = -1
                            end
                        end

                        local newValue = i - 3

                        local delta = newValue - currentValue
                        if delta ~= 0 then
                            if delta < 0 then
                                m_banes = m_banes - delta
                            else
                                m_boons = m_boons + delta
                            end

                            if m_banes > 2 then
                                m_boons = m_boons - (m_banes - 2)
                                m_banes = 2
                            end

                            if m_boons > 2 then
                                m_banes = m_banes - (m_boons - 2)
                                m_boons = 2
                            end

                            g_activeRoll = g_activeRoll:Amend{
                                categories = {},
                                amendable = true,
                                boons = m_boons,
                                banes = m_banes,
                            }
                            messageGuid = g_activeRoll.guid

                            if m_lastKnownTotal ~= nil then
                                local newMod = BoonsAndBanesToMod(m_boons, m_banes)

                                local total = m_lastKnownTotal + newMod - oldMod

                                local amendedResult = { total = total, naturalRoll = m_naturalRoll, boons = m_boons, banes = m_banes, tiers = m_tiers, autofailure = m_autofailure, autosuccess = m_autosuccess, nottierone = m_nottierone, nottierthree = m_nottierthree }
                                local index = LiveTier(self:try_get("overrideTier") or self:PromoteTierOnCrit(DiceResultToTier(amendedResult), amendedResult))
                                if m_rows ~= nil then
                                    for i,row in ipairs(m_rows) do
                                        if row ~=nil and row.valid then
                                            row:SetClassImmediate("highlighted", i == index)
                                        end
                                    end
                                end
                            end

                        end
                    end

                end,
            }
        end

        m_boonsBanesPanel = gui.Panel{
            classes = {"boonbanePanel"},
            width = "100%",
            height = 22,
            flow = "horizontal",
            children = boonsBanesLabels,

            collapse = function(element)
                element:SetClass("collapsedAnim", true)
                element:ScheduleEvent("die", 0.5)
                m_boonsBanesPanel = nil
                boonsBanesLabels = nil
            end,

            die = function(element)
                element:DestroySelf()
            end,
        }
    end

    local m_diceFinished = false

    local tbl
    tbl = gui.Table{
        width = "100%",
        height = "auto",
        halign = "center",
        flow = "vertical",

        recordInteracting = function(element)
            message:UploadRealtimeInteraction(dmhub.userid, { guid = dmhub.GenerateGuid(), message = dmhub.userDisplayName .. " is reviewing the roll", timestamp = dmhub.serverTime })
        end,

        clearInteracting = function(element)
            message:UploadRealtimeInteraction(dmhub.userid, nil)
        end,

		refreshInfo = function(element, info, diceStyle, complete, rollInfo)
            m_multitargetsPanel:FireEvent("refreshRollInfo", rollInfo)
            if m_complete then
                return
            end

            --StrictRollsEnforced: the chat card's power table offers the very
            --same click-a-tier override as the roll dialog's, so locking only
            --the dialog would leave the result editable one panel over. Drives
            --the "amendable" class (below), which both the tier rows and the
            --edge/bane labels read.
            local isActive = g_activeRoll ~= nil and g_activeRoll.amendable and g_activeRoll.guid == messageGuid
                and (not StrictRollsEnforced())

            m_tiers = info.tiers or 0
            m_boons = info.boons or 0
            m_banes = info.banes or 0
            m_autofailure = info.autofailure or false
            m_autosuccess = info.autosuccess or false
            m_nottierone = info.nottierone or false
            m_nottierthree = info.nottierthree or false

            if boonsBanesLabels ~= nil then
                local selectedIndex = 3 + m_boons - m_banes
                if m_boons > 0 and m_banes > 0 then
                    if m_boons > m_banes then
                        selectedIndex = 4
                    elseif m_banes > m_boons then
                        selectedIndex = 2
                    end
                end
                for i,label in ipairs(boonsBanesLabels) do
                    label:SetClassImmediate("selected", i == selectedIndex)
                end
                --set and cleared together with boonsBanesLabels.
                ---@cast m_boonsBanesPanel -nil
                m_boonsBanesPanel:SetClass("active", isActive)
            end

            local refreshAmendable = false
            if m_activeAmendableRoll ~= isActive then
                m_activeAmendableRoll = isActive
                refreshAmendable = true

                --make the active roll panel point at this, to record the panel that is doing the roll.
                if isActive then
                    g_activeRollPanel = element
                elseif g_activeRollPanel == element then
                    g_activeRollPanel = nil
                end
            end

            if m_rows == nil then
                m_rows = {}

                m_lastKnownTotal = info.total
                m_naturalRoll = info.naturalRoll
                local index = self:try_get("overrideTier") or self:PromoteTierOnCrit(DiceResultToTier(rollInfo), rollInfo)

                for i, tier in ipairs(self.tiers) do
                    if index == i or (not complete) then
                        --DrawSteelGlyphs only has !/@/# for tiers 1-3, so the optional
                        --"Critical" row gets a plain text label in the card's own font.
                        local tierLabel
                        if i > #g_TierNames then
                            tierLabel = gui.Label{ text = "Critical", fontSize = 14, valign = "center", width = 60, height = 20, }
                        else
                            tierLabel = gui.Label{ text = g_TierNames[i], fontSize = 30, fontFace = "DrawSteelGlyphs", valign = "center", width = 60, height = 20, }
                        end

                        m_rows[#m_rows+1] = gui.TableRow{
                            classes = cond(i == 4 and m_critSecret and not (complete and index == 4), {"collapsed"}, nil),
                            height = "auto",
                            tierLabel,
                            gui.Label{
                                --or-aware but display-only in chat: the chosen
                                --alternative shows underlined, unchosen dimmed.
                                --Choices are made in the roll dialog.
                                text = FormatTierTextWithOrChoices(tier, nil, false, i, self),
                                width = "100%-60",
                                height = "auto",
                                refreshTiers = function(element)
                                    element.text = FormatTierTextWithOrChoices(self.tiers[i], nil, false, i, self)
                                end,
                                revealTier = function(element)
                                    local text = self.tiers[i]
                                    text = string.gsub(text, "{#", "{!")
                                    self.tiers[i] = text
                                    element:FireEvent("refreshTiers")
                                end,
                            },
                            width = "100%",
                            press = function(element)
                                --DIAG: log chat tier-row presses for the prompt-hang
                                --investigation. Safe to keep.
                                print(string.format("ROLLDIAG:: chat tier row %d pressed amendable=%s T=%.2f",
                                    i, tostring(element:HasClass("amendable")), dmhub.Time()))
                                if element:HasClass("amendable") then
                                    self.overrideTier = i
                                    self.overrideMessage = string.format("%s overrode the result", dmhub.userDisplayName)
                                    self.overrideBy = dmhub.isDM and "Director" or dmhub.userDisplayName
                                    message:UploadProperties(self)

                                    for j,row in ipairs(m_rows) do
                                        if row ~=nil and row.valid then
                                            row:SetClassImmediate("highlighted", i == j)
                                        end
                                    end
                                end
                            end,
                            collapse = function(element)
                                element:FireEvent("remove")
                                element:SetClass("collapsedAnim", true)
                                element:ScheduleEvent("destroy", 0.5)
                            end,
                            fade = function(element)
                                element:SetClass("highlighted", false)
                            end,
                            destroy = function(element)
                                element:FireEvent("remove")
                                element:DestroySelf()
                            end,
                            remove = function(element)
                                for i,row in ipairs(m_rows) do
                                    if row == element then
                                        table.remove(m_rows, i)
                                    end
                                end
                            end,
                        }

                        if complete then
                            m_rows[#m_rows]:FireEventTree("revealTier")
                        end
                    end
                end

                element.children = m_rows
            end

            element:FireEventTree("refreshTiers")


            m_mod = info.mod or 0

            if complete or m_diceFinished then
                m_complete = complete
                m_lastKnownTotal = info.total
                m_naturalRoll = info.naturalRoll
                local index = self:try_get("overrideTier") or DiceResultToTier(rollInfo)
                if self:has_key("overrideTier") == false then
                    local multitargets = CalculateMultitargetsFromRollProperties(rollInfo)
                    index = NormalizeTierBasedOnMultitargets(index, multitargets)
                    index = self:PromoteTierOnCrit(index, rollInfo)
                end

                --Guards that the full set of rows was built -- when the roll arrives
                --already complete, only the winning row is.
                if #m_rows == #self.tiers then
                    for i,row in ipairs(m_rows) do
                        if row ~= nil and row.valid then
                            if i == 4 and m_critSecret and index == 4 then
                                row:SetClass("collapsed", false)
                            end
                            row:SetClassImmediate("highlighted", i == index)
                            if complete then
                                if i <= index then
                                    row:FireEventTree("revealTier")
                                end
                                if i == index then
                                    row:PulseClass("flash")
                                    row:ScheduleEvent("fade", 3)
                                else
                                    row:ScheduleEvent("collapse", 1)
                                end
                            end
                        end
                    end
                end

                if complete and m_boonsBanesPanel ~= nil then
                    m_boonsBanesPanel:ScheduleEvent("collapse", 1)
                end

                if complete then
                    for k,v in pairs(m_listening) do
                        local events = chat.DiceEvents(k)
                        if events ~= nil then
                            events:Unlisten(element)
                        end
                    end
                end
            elseif not m_complete then

                if #info.rolls == 0 then
                    local total = m_mod
                    local nodiceResult = { total = total, naturalRoll = total - m_mod, boons = m_boons, banes = m_banes, tiers = m_tiers, autofailure = m_autofailure, autosuccess = m_autosuccess, nottierone = m_nottierone, nottierthree = m_nottierthree }
                    local index = LiveTier(self:PromoteTierOnCrit(DiceResultToTier(nodiceResult), nodiceResult))
                    for i,row in ipairs(m_rows) do
                        if row ~=nil and row.valid then
                            row:SetClassImmediate("highlighted", i == index)
                        end
                    end
                end

                for i,roll in ipairs(info.rolls) do
                    if roll.guid ~= nil and roll.guid ~= '' and m_listening[roll.guid] == nil and (not roll.dropped) then
                        m_listening[roll.guid] = true

						local events = chat.DiceEvents(roll.guid)
						if events ~= nil then
							events:Listen(element)
						end
                    end
                end
            end

            if refreshAmendable then
                element:SetClassTree("amendable", m_activeAmendableRoll)
            end
        end,

        diceend = function(element)
            m_diceFinished = true
            element:FireEventOnParents("forceShowResult")
        end,

		diceface = function(element, diceguid, num, timeRemaining)

            if m_complete or self:has_key("overrideTier") then
                return
            end
            
            if m_endAt ~= nil then
                local endAt = dmhub.Time() + timeRemaining
                m_endAt[diceguid] = endAt
                local count = 0
                for k,v in pairs(m_endAt) do
                    count = count + 1
                    if m_endAt[diceguid] > endAt then
                        endAt = m_endAt[diceguid]
                    end
                end

                if count == 2 then
                    m_endAt = nil
                    element:ScheduleEvent("diceend", endAt - dmhub.Time())
                end
            end

            m_listening[diceguid] = num

            local total = m_mod
            for k,v in pairs(m_listening) do
                if type(v) == "number" then
                    total = total + v
                end
            end

            m_lastKnownTotal = total

            if not g_animateTiers:Get() then
                return
            end

            local liveResult = { total = total, naturalRoll = total - m_mod, boons = m_boons, banes = m_banes, tiers = m_tiers, autofailure = m_autofailure, autosuccess = m_autosuccess, nottierone = m_nottierone, nottierthree = m_nottierthree }
            local index = LiveTier(self:PromoteTierOnCrit(DiceResultToTier(liveResult), liveResult))
            --diceface only arrives from dice events the refresh handler listens to after it builds m_rows.
            ---@cast m_rows -nil
            for i,row in ipairs(m_rows) do
                if row ~=nil and row.valid then
                    row:SetClassImmediate("highlighted", i == index)
                end
            end
        end,
    }

    local m_modifiersPanelCache = {}
    local m_modifiersPanel = gui.Panel{
        classes = {"collapsed-anim"},
        width = "100%",
        height = "auto",
        flow = "horizontal",
        wrap = true,
        vmargin = 2,
		refreshInfo = function(element, info, diceStyle, complete, rollInfo)
            if complete then
                element:SetClass("collapsed-anim", true)
                m_modifiersPanelCache = {}
                return
            end

            local newCache = {}
            local children = {}
            local counts = {}

            for _,target in ipairs(rollInfo.properties:try_get("multitargets", {})) do
                for _,modifier in ipairs(target.modifiersUsed or {}) do
                    if rawget(modifier, "guid") == nil then
                        print("COULD NOT FIND GUID FOR MODIFIER", json(modifier))
                        return
                    end
                    local key = modifier.name .. "-" .. modifier.guid
                    if modifier:HasRenderOnRoll() and counts[key] == nil then
                        counts[key] = (counts[key] or 0) + 1

                        --if this modifier is associated with a trigger,
                        --then fish out the information about the trigger and pass it also.
                        local triggerInfo = nil
                        for _,trigger in ipairs(target.triggers or {}) do
							if trigger.triggered and trigger.modifier.powerRollModifier.guid == modifier.guid then
                                triggerInfo = trigger
                                break
                            end
                        end

                        local panel = m_modifiersPanelCache[key] or gui.Panel{
                            classes = {"modifierPanel", "bordered"},
                            width = 60,
                            height = 40,
                            cornerRadius = 4,
                            hmargin = 2,
                            halign = "left",
                        }

                        newCache[key] = panel

                        modifier:RenderOnRoll(rollInfo, triggerInfo, panel)

                        children[#children+1] = panel
                    end
                end
            end

            m_modifiersPanelCache = newCache

            element.children = children
            element:SetClass("collapsed-anim", #children == 0)
        end,
    }

    local m_label = nil
    local m_showingInteraction = false

    local m_complete = false

    m_resultPanel = gui.Panel{
        flow = "vertical",
        width = "100%",
        height = "auto",
        data = {
            complete = false,
        },
		refreshInfo = function(element, info, diceStyle, complete, rollInfo)
            if m_complete then
                return
            end

            m_complete = complete

            m_modifiersPanel:FireEvent("refreshInfo", info, diceStyle, complete, rollInfo)

            tbl:FireEvent("refreshInfo", info, diceStyle, complete, rollInfo)

            local text = self:try_get("overrideMessage")

            if text ~= nil then
                m_showingInteraction = false
            else
                local interactions = message.realtimeInteractions
                if interactions ~= nil or m_showingInteraction then
                    if complete or interactions == nil then
                        text = nil
                        m_showingInteraction = false
                    else
                        local mostRecent = nil
                        for k,v in pairs(interactions) do
                            if mostRecent == nil or mostRecent.timestamp < v.timestamp then
                                mostRecent = v
                            end
                        end

                        if mostRecent ~= nil and mostRecent.timestamp < dmhub.serverTime - 5 then
                            mostRecent = nil
                        end

                        if mostRecent ~= nil then
                            text = mostRecent.message
                            m_showingInteraction = true
                        else
                            m_showingInteraction = false
                        end
                    end
                end
            end


            if text ~= nil then
                if m_label == nil then
                    m_label = gui.Label{
                        classes = {"sizeM"},
                        width = "100%",
                        height = "auto",
                        text = text,
                        
                        data = {
                            interacting = false,
                            text = "",
                            count = 0,
                        },

                        updateLabel = function(element, text, interacting)
                            element.data.text = text
                            if interacting ~= element.data.interacting or interacting == false then
                                element.text = text
                            end
                            element.data.interacting = interacting
                            if interacting then
                                element.thinkTime = 0.5
                            else
                                element.thinkTime = nil
                            end
                        end,

                        think = function(element)
                            element.data.count = element.data.count + 1
                            local text = element.data.text
                            for i=1,element.data.count%4 do
                                text = text .. "."
                            end

                            element.text = text
                        end,
                    }
                    local items = {m_label}
                    for _,child in ipairs(element.children) do
                        items[#items+1] = child
                    end

                    element.children = items

                    element:FireEventOnParents("moveToBottomNowAndDelayed")
                    --local chatPanel = element:Get("chat-panel")
                    --chatPanel:FireEvent("keepAtBottom")
                end

                m_label:FireEvent("updateLabel", text, m_showingInteraction)
                m_label:SetClass("collapsed", false)
            elseif m_label ~= nil then
                m_label:SetClass("collapsed", true)
            end
        end,
        tbl,
        m_boonsBanesPanel,
        m_multitargetsPanel,
        m_modifiersPanel,
    }

    return m_resultPanel
end


RollCheck.RegisterCustom{
    id = "resistance_power_roll",
    rollType = "resistance_power_roll",
	Describe = function(check, isplayer)
        local attrName = check.info.attrid
        local attrInfo = creature.attributesInfo[check.info.attrid]
        attrName = attrInfo and attrInfo.description or attrName
        return "Roll Resistance vs " .. attrName
    end,
	GetRoll = function(check, creature)
        return "2d10 + " .. creature:AttributeMod(check.info.attrid)
    end,
	GetModifiers = function(check, creature)
        local options = check.options or {}
        local rollType = check:CustomInfo().rollType
        options.attribute = check.info.attrid
        -- Expose the rolling creature as 'target' so activationCondition formulas
        -- like 'target.Ongoing Effects has "Petrified"' resolve correctly.
        options.target = creature
        if rollType == "test_power_roll" then
            options.caster = creature
        end
        local result = creature:GetModifiersForPowerRoll(check:GetRoll(creature), rollType, options)
        local behaviorModifiers = options.behaviorModifiers or {}
        for _, mod in ipairs(behaviorModifiers) do
            local modEntry = {mod = mod}
            local m = mod:DescribeModifyPowerRoll(modEntry, creature, rollType, options)
            if m ~= nil then
                m.hint = m.modifier:HintModifyPowerRolls(modEntry, creature, rollType, options)
                if m.hint ~= nil then
                    result[#result+1] = m
                end
            end
        end
        return result
    end,
    --Fills in the power table. Split out of ShowDialog so the roll request can
    --hand the same options to the Timeline roller instead (DSRequestRollsDialog).
    PrepareDialog = function(check, dialogOptions)
        dialogOptions.rollProperties = RollPropertiesPowerTable.new{
            tiers = DeepCopy(check.info.tiers)
        }
        dialogOptions.PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(dialogOptions.rollProperties, dialogOptions.creature)
    end,
	ShowDialog = function(check, dialogOptions)
        RollCheck.customChecks.resistance_power_roll.PrepareDialog(check, dialogOptions)
        return GameHud.instance.rollDialog.data.ShowDialog(dialogOptions)
    end,
}

--dialogOptions tables whose completeRoll already fires the rollpower event.
--PrepareDialog can run twice on the same table (sidebar card unavailable, then
--the pop-up), and the event must fire only once.
local g_testRollCompleteWrapped = setmetatable({}, {__mode = "k"})

--Keep target tests on the existing per-target request path, but give modifiers
--and reactions the creature making the test as their roller.
RollCheck.RegisterCustom{
    id = "target_test_power_roll",
    rollType = "test_power_roll",
    Describe = function(check)
        local attrInfo = creature.attributesInfo[check.info.attrid]
        return (attrInfo and attrInfo.description or check.info.attrid) .. " Test"
    end,
    GetRoll = RollCheck.customChecks.resistance_power_roll.GetRoll,
    GetModifiers = RollCheck.customChecks.resistance_power_roll.GetModifiers,
    --Sets up the test roll: the power table, the creature rolling as its only
    --target, and the reactions that can respond to it. Kept apart from ShowDialog
    --so a requested test can be rolled on the sidebar card instead of the old pop-up.
    PrepareDialog = function(check, dialogOptions)
        local roller = dmhub.LookupToken(dialogOptions.creature)
        local testAbility = check.options.ability
        dialogOptions.ability = testAbility
        dialogOptions.rollProperties = RollPropertiesPowerTable.new{
            tiers = DeepCopy(check.info.tiers),
            fullyImplemented = true,
        }
        dialogOptions.PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(dialogOptions.rollProperties, dialogOptions.creature)
        if roller ~= nil then
            local target = {token = roller, boons = 0, banes = 0, modifiers = dialogOptions.modifiers, triggers = {}}
            dialogOptions.targetCreature = roller.properties
            dialogOptions.multitargets = {target}
            dialogOptions.symbols = {caster = roller.properties, target = roller.properties, ability = testAbility}
            for _,token in ipairs(dmhub.allTokens) do
                for _,modifier in ipairs(token.properties:GetActiveModifiers()) do
                    --These are reactions to a test, not to damage dealt by its roller.
                    if modifier.mod:try_get("trigger") == "powerroll" then
                        modifier.mod:TriggerModsPowerRoll(modifier, token, roller, roller, testAbility, dialogOptions.rollProperties, target.triggers, {symbols = dialogOptions.symbols})
                    end
                end
            end
            table.sort(target.triggers, function(a,b) return cond(a.hostile, 1, 0) < cond(b.hostile, 1, 0) end)
            if not g_testRollCompleteWrapped[dialogOptions] then
                g_testRollCompleteWrapped[dialogOptions] = true
                local completeRoll = dialogOptions.completeRoll
                dialogOptions.completeRoll = function(rollInfo)
                    completeRoll(rollInfo)
                    local tier = rollInfo.properties:try_get("overrideTier") or DiceResultToTier(rollInfo)
                    local dice = {}
                    for _,die in ipairs(rollInfo.rolls or {}) do
                        if not die.dropped and die.numFaces == 10 then
                            dice[#dice+1] = die.result
                        end
                    end
                    table.sort(dice, function(a,b) return a > b end)
                    roller.properties:DispatchEvent("rollpower", {
                        surges = 0,
                        tierone = tier == 1, tiertwo = tier == 2, tierthree = tier == 3,
                        naturalroll = rollInfo.naturalRoll,
                        highroll = dice[1], lowroll = dice[2],
                        ability = testAbility,
                        herotokenreroll = CharacterResource.RollUsedHeroTokenReroll(rollInfo),
                    })
                end
            end
        end
    end,
    ShowDialog = function(check, dialogOptions)
        RollCheck.customChecks.target_test_power_roll.PrepareDialog(check, dialogOptions)
        return GameHud.instance.rollDialog.data.ShowDialog(dialogOptions)
    end,
}

function ActivatedAbilityPowerRollBehavior:ResistanceAttr()
    return self:try_get("resistanceAttr", "inu")
end

--cast vs resistance.
function ActivatedAbilityPowerRollBehavior:CastResistance(ability, casterToken, targets, options)
    options = options or {}
	local tokenids = ActivatedAbility.GetTokenIds(targets)
    local isTest = self:try_get("isTest", false)
    local rollType = cond(isTest, "test_power_roll", "resistance_power_roll")
    local testAbility = nil
    if isTest then
        testAbility = ActivatedAbility.Create{isTest = true, name = ability.name, abilityType = "none", attrid = self:ResistanceAttr()}
    end

    -- Build ability-level modifiers so conditions like
    -- 'target.Ongoing Effects has "Petrified"' apply per-target on the resistance roll.
    local behaviorModifiers = {}
    for _, modInfo in ipairs(self:try_get("modifiers", {})) do
        behaviorModifiers[#behaviorModifiers+1] = CharacterModifier.new{
            behavior = "power",
            rollType = rollType,
            activationCondition = modInfo.condition,
            keywords = {},
            modtype = modInfo.type,
            guid = dmhub.GenerateGuid(),
            name = modInfo.text,
            description = modInfo.details,
        }
    end

    local dcaction = ability:RequireSavingThrowsCo(self, casterToken, tokenids, {
        id = cond(isTest, "target_test_power_roll", "resistance_power_roll"),
        rollType = rollType,
        text = cond(isTest, "Test", "Resistance"),
        explanation = cond(isTest, "Roll Test vs ", "Roll Resistance vs ") .. ability.name,
        targets = targets,
        info = {
            attrid = self:ResistanceAttr(),
            tiers = DeepCopy(self.tiers),
        },
        dc_options = {
            behaviorModifiers = behaviorModifiers,
            ability = testAbility,
            --Display only: the Timeline roller puts this card up above the
            --target's resistance roll. Kept out of `ability`, which feeds the
            --roller's modifier filters.
            cardAbility = cond(isTest, nil, ability),
        },
    })

    if dcaction == nil then
        --the roll was canceled.
        return
    end

    CommitToPayingPowerRoll(ability, casterToken, options)

    for i,target in ipairs(targets) do
        if target.token ~= nil then
		    local dcinfo = dcaction.info.tokens[target.token.charid]
            if dcinfo ~= nil then
                local tier = DiceResultToTier{ total = dcinfo.result, naturalRoll = dcinfo.naturalRoll, boons = dcinfo.boons, banes = dcinfo.banes }
                if isTest and dcinfo.tier ~= nil then
                    tier = dcinfo.tier
                end
                options.symbols.cast:SetTierResult(target.token, tier)
                local command = self.tiers[tier]
                self:ExecuteCommand(ability, casterToken, target.token, options, command)
            end
        end
    end
end

RollCheck.RegisterCustom{
    id = "power_roll_custom",
    rollType = "power_roll_custom",
	Describe = function(check, isplayer)
        return check.info.explanation
    end,
	GetRoll = function(check, creature)
        return "2d10 + " .. creature:AttributeMod(check.info.attrid)
    end,
	GetModifiers = function(check, creature)
        return {}
    end,
	ShowDialog = function(check, dialogOptions)
        dialogOptions.rollProperties = RollPropertiesPowerTable.new{
            tiers = DeepCopy(check.info.tiers)
        }
        dialogOptions.PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(dialogOptions.rollProperties, dialogOptions.creature)
        return GameHud.instance.rollDialog.data.ShowDialog(dialogOptions)
    end,
}

--cast custom.
function ActivatedAbilityPowerRollBehavior:CastCustom(ability, casterToken, targets, options)
	local tokenids = ActivatedAbility.GetTokenIds(targets)
    local dcaction = ability:RequireSavingThrowsCo(self, casterToken, tokenids, {
        id = "power_roll_custom",
        rollType = "power_roll_custom",
        text = "Custom Roll",
        explanation = ability.explanation,
        targets = targets,
        info = {
            attrid = self:ResistanceAttr(),
            tiers = DeepCopy(self.tiers),
            explanation = ability.explanation,
        },
    })

    if dcaction == nil then
        --the roll was canceled.
        return
    end

    CommitToPayingPowerRoll(ability, casterToken, options)

    for i,target in ipairs(targets) do
        if target.token ~= nil then
		    local dcinfo = dcaction.info.tokens[target.token.charid]
            if dcinfo ~= nil then
                local tier = DiceResultToTier{ total = dcinfo.result, naturalRoll = dcinfo.naturalRoll, boons = dcinfo.boons, banes = dcinfo.banes }
                if self:has_key("callback") then
                    self.callback(target.token, tier)
                end
            end
        end
    end
end

function ActivatedAbilityPowerRollBehavior.CustomRoll(options)
    local ability = DeepCopy(MCDMUtils.GetStandardAbility("Ability Power Roll"))
    local explanation = options.explanation or "Custom Power Roll"
    for i,behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            behavior.tiers = options.tiers
            behavior.resistanceAttr = options.resistanceAttr or behavior.resistanceAttr
            behavior.callback = options.callback
        end
    end

    local targets = {}
    for _,target in ipairs(options.targets) do
        targets[#targets+1] = {
            token = target,
        }
    end

    ability:Cast(options.caster, targets, {
        symbols = {}
    })
end

----------------------------------------------------------------------------
-- Block Editor: the power roll as a block (DMHub Utils/Block.lua). Its three
-- tiers hold tier blocks, one per part of the tier text, read and written by
-- the tier grammar (Draw Steel Core Rules/BlockTiers.lua), so an unedited part keeps its
-- saved words.
----------------------------------------------------------------------------

--- The characteristic stats, from the Block stat registry (the Draw Steel
--- characteristics, declared in MCDMAbilityBlocks.lua).
--- @return BlockStat[]
local function Characteristics()
    local result = {}
    for _, stat in ipairs(Block.All("stat")) do
        --- @cast stat BlockStat
        if stat.kind == "characteristic" then
            result[#result + 1] = stat
        end
    end
    return result
end

--The power roll's default: the hero rolls with whichever characteristic is
--highest. It is saved as this name, as most abilities in the compendium are.
local HIGHEST = { id = "highest", words = "Highest Characteristic" }

--A roll on any of several characteristics ("2d10 + Might or Agility", the
--hero's best of them) keeps its stat ids in one value, joined by this.
local LIST_SEPARATOR = "|"

--- The stat id of a characteristic's name ("Might" -> "mgt"), or nil.
--- @param name string
--- @return string|nil
local function StatId(name)
    for _, stat in ipairs(Characteristics()) do
        if string.lower(stat.words) == string.lower(name) then
            return stat.id
        end
    end
    return nil
end

--- The stat ids in a value, in order ("mgt|agl" -> {"mgt", "agl"}).
--- @param value any
--- @return string[]
local function StatList(value)
    local result = {}
    if type(value) == "string" and value ~= HIGHEST.id then
        for id in string.gmatch(value, "[^" .. LIST_SEPARATOR .. "]+") do
            result[#result + 1] = id
        end
    end
    return result
end

--- What a power roll adds to 2d10, read from the roll's syntax tree: "2d10 +
--- Might" -> "mgt", "2d10 + Highest Characteristic" -> "highest", "2d10 +
--- Might or Agility" -> "mgt|agl"; anything else as written ("2d10 + 2" ->
--- "2", a monster's flat bonus). Nil when it is not 2d10 plus something.
--- @param roll any
--- @return string|nil
local function RollStat(roll)
    local dice, added, name = Block.SplitRoll(roll)
    if dice ~= "2d10" or added == nil then
        return nil
    end
    if name ~= nil then
        if Block.NormName(name) == Block.NormName(HIGHEST.words) then
            return HIGHEST.id
        end
        return StatId(name) or added
    end
    --"Might or Agility (or ...)": an "or" of characteristic names, each once.
    local ids = {}
    local seen = {}
    local function Walk(node)
        if node == nil or node.parens then
            return false
        end
        if node.kind == "or" then
            return Walk(node.left) and Walk(node.right)
        end
        if node.kind ~= "id" or node.path == nil or #node.path ~= 1 then
            return false
        end
        local id = StatId(node.path[1])
        if id == nil or seen[id] then
            return false
        end
        seen[id] = true
        ids[#ids + 1] = id
        return true
    end
    local ast = Block.ParseFormula(added)
    if ast == nil or ast.kind ~= "or" or not Walk(ast) then
        return added
    end
    return table.concat(ids, LIST_SEPARATOR)
end

--- How a power roll's stat reads and saves: "Might", "Highest Characteristic",
--- "Might or Agility".
--- @param statId any
--- @return string|nil
local function StatWords(statId)
    if statId == HIGHEST.id then
        return HIGHEST.words
    end
    local words = {}
    for _, id in ipairs(StatList(statId)) do
        local stat = Block.Get("stat", id)
        if stat == nil then
            return nil
        end
        words[#words + 1] = stat.words
    end
    return #words > 0 and table.concat(words, " or ") or nil
end

local TIER_BODIES = { "tier1", "tier2", "tier3" }

Block.RegisterBehaviorBlock{
    id = "ability.powerroll",
    family = "step",
    group = "rolls",
    label = "Power roll",
    desc = "Roll 2d10 + a characteristic; three tiers of results.",
    sentence = { { text = "Power roll", bold = true }, " + ", { slot = "stat" } },
    slots = {
        stat = {
            --a formula slot: the menu below, or any bonus typed in ("2", "Summoner.Might").
            kind = "formula",
            default = HIGHEST.id,
            --the highest characteristic, then each characteristic, then the
            --roll as it is with one more characteristic ("Might or Agility").
            options = function(value)
                local result = { { id = HIGHEST.id, text = HIGHEST.words, group = 1 } }
                for _, stat in ipairs(Characteristics()) do
                    result[#result + 1] = { id = stat.id, text = stat.words, group = 2 }
                end
                --a typed bonus ("2") has no characteristics to add to.
                local chosen = StatList(value)
                if #chosen == 0 or StatWords(value) == nil then
                    return result
                end
                local taken = {}
                for _, id in ipairs(chosen) do
                    taken[id] = true
                end
                --the value itself, when it is a list, so it reads and shows as chosen.
                if #chosen > 1 and StatWords(value) ~= nil then
                    result[#result + 1] = { id = value, text = StatWords(value), group = 3 }
                end
                for _, stat in ipairs(Characteristics()) do
                    if not taken[stat.id] then
                        local more = value .. LIST_SEPARATOR .. stat.id
                        result[#result + 1] = { id = more, text = StatWords(more) or more, group = 3 }
                    end
                end
                return result
            end,
        },
    },
    bodies = {
        { id = "tier1", fits = "tier", label = "Tier 1" },
        { id = "tier2", fits = "tier", label = "Tier 2" },
        { id = "tier3", fits = "tier", label = "Tier 3" },
    },
    fits = { "step" },
    order = 10,
    claims = { "ActivatedAbilityPowerRollBehavior" },
    accept = function(behavior)
        local tiers = rawget(behavior, "tiers")
        return RollStat(rawget(behavior, "roll")) ~= nil and type(tiers) == "table" and #tiers == 3
    end,
    fields = {
        stat = {
            read = function(behavior)
                return RollStat(rawget(behavior, "roll"))
            end,
            write = function(behavior, value)
                local words = StatWords(value)
                if words == nil and value ~= nil and trim(tostring(value)) ~= "" then
                    words = trim(tostring(value))
                end
                behavior.roll = "2d10 + " .. (words or HIGHEST.words)
            end,
        },
    },
    readBodies = function(behavior)
        local bodies = {}
        for i, bodyId in ipairs(TIER_BODIES) do
            bodies[bodyId] = Block.TierInstances(rawget(behavior, "tiers")[i])
        end
        return bodies
    end,
    writeBodies = function(behavior, bodies)
        --this block claims only power roll behaviours.
        --- @cast behavior ActivatedAbilityPowerRollBehavior
        local tiers = rawget(behavior, "tiers")
        if type(tiers) ~= "table" then
            tiers = {}
            behavior.tiers = tiers
        end
        for i, bodyId in ipairs(TIER_BODIES) do
            local text = Block.TierText(bodies[bodyId])
            if tiers[i] ~= text then
                tiers[i] = text
            end
        end
    end,
}

--- The tier text of a power roll block's tiers, for the ability card.
--- @param instance BlockInstance a placed "ability.powerroll"
--- @return string[]
function ActivatedAbilityPowerRollBehavior.BlockTierTexts(instance)
    local result = {}
    for i, bodyId in ipairs(TIER_BODIES) do
        result[i] = Block.TierText((instance.bodies or {})[bodyId])
    end
    return result
end

--- The roll's characteristic as a word, for the ability card ("Might").
--- @param instance BlockInstance a placed "ability.powerroll"
--- @return string
function ActivatedAbilityPowerRollBehavior.BlockRollWord(instance)
    local value = (instance.values or {}).stat
    return StatWords(value) or (value ~= nil and tostring(value)) or "?"
end

--Tier blocks. Their values are the tier grammar's, except damage, whose
--amount reads as one formula ("3 + M") and is written back as words.

--- @param values table
--- @return table
local function DamageFrom(values)
    return { amount = Block.TierDamageAmount(values), damageType = values.damageType or "untyped" }
end

--- The damage types, as slot options; a tier stores no type as "untyped".
--- @return {id: string, text: string}[]
local function DamageTypeOptions()
    return Block.DamageTypeOptions("untyped")
end

local DAMAGE_KINDS = { "damage", "formulaDamage", "kitDamage" }
--The kinds of tier damage amount, as the book writes them (one per kind, not per value).
local DAMAGE_KINDS_OF_AMOUNT = {
    { name = "A number", example = "3", value = "3" },
    { name = "A number plus a characteristic", example = "3 + M", value = "3 + M" },
    { name = "Plus a choice of characteristics", example = "3 + M or A", value = "3 + M or A" },
    { name = "A formula", example = "{2 * Reason}", value = "{2 * Reason}" },
}

Block.RegisterBlock{
    id = "tier.damage",
    family = "step",
    group = "harm",
    label = "Deal damage",
    --the same block as the ordinary "Deal damage": the shelf shows one, and it becomes this inside a power roll.
    variantOf = "ability.damage",
    desc = "Deal damage to each target, or to you.",
    sentence = { { slot = "amount" }, " ", { slot = "damageType" }, " damage" },
    slots = {
        amount = { kind = "formula", style = "formula", default = "2 + M", kinds = DAMAGE_KINDS_OF_AMOUNT, title = "Damage", help = "How much damage this result deals.", who = DSBlockWords.formulaWho },
        damageType = { kind = "choice", default = "untyped", options = DamageTypeOptions, empty = "+ type" },
    },
    fits = { "tier" },
    order = 110,
    tier = {
        kinds = DAMAGE_KINDS,
        accepts = function(values) return not values.added end,
        from = DamageFrom,
        words = function(values) return Block.TierDamageWords(values, false) end,
    },
}

Block.RegisterBlock{
    id = "tier.addeddamage",
    family = "step",
    group = "harm",
    label = "Extra damage",
    desc = "Damage added to the ability's damage on this tier.",
    sentence = { { slot = "amount" }, " ", { slot = "damageType" }, " damage (added)" },
    slots = {
        amount = { kind = "formula", style = "formula", default = "2", kinds = DAMAGE_KINDS_OF_AMOUNT, title = "Extra damage", help = "How much damage this result adds.", who = DSBlockWords.formulaWho },
        damageType = { kind = "choice", default = "untyped", options = DamageTypeOptions, empty = "+ type" },
    },
    fits = { "tier" },
    order = 115,
    tier = {
        kinds = DAMAGE_KINDS,
        accepts = function(values) return values.added == true end,
        from = DamageFrom,
        words = function(values) return Block.TierDamageWords(values, true) end,
    },
}

--The kinds of forced movement distance the tier text takes: a number or a formula.
local FORCED_KINDS_OF_DISTANCE = {
    { name = "A number", example = "2", value = "2" },
    { name = "A formula", example = "{Might}", value = "{Might}" },
}

Block.RegisterBlock{
    id = "tier.forced",
    family = "step",
    group = "movement",
    label = "Forced movement",
    --the shelf shows only the "Forced movement" step; dropped into a power roll tier, it turns into this block.
    variantOf = "ability.forced",
    desc = "Push, pull or slide the target.",
    sentence = { { slot = "movement" }, " ", { slot = "distance" } },
    slots = {
        movement = {
            kind = "choice",
            default = "push",
            options = {
                { id = "push", text = "push" },
                { id = "pull", text = "pull" },
                { id = "slide", text = "slide" },
                { id = "vertical push", text = "vertical push" },
                { id = "vertical pull", text = "vertical pull" },
                { id = "vertical slide", text = "vertical slide" },
                { id = "vertical push straight up", text = "vertical push straight up" },
            },
        },
        distance = { kind = "formula", style = "formula", default = "1", kinds = FORCED_KINDS_OF_DISTANCE, title = "Distance", help = "How many squares the target is moved.", who = DSBlockWords.forcedDistanceWho },
    },
    fits = { "tier" },
    order = 120,
    tier = {
        kinds = { "forced" },
        --the tier text takes a number or a {formula}, so a typed formula is put in braces.
        words = function(values)
            local distance = trim(tostring(values.distance or "1"))
            if tonumber(distance) == nil and not string.match(distance, "^%b{}$") then
                distance = "{" .. distance .. "}"
            end
            return tostring(values.movement) .. " " .. distance
        end,
    },
}

--- The conditions, riders or effects the tier grammar knows, as slot options.
--- @param lookup string a Block.TierLookups key
--- @param none? {id: string, text: string} an option for nothing, first
--- @return fun(value?: any): {id: string, text: string}[]
local function LookupOptions(lookup, none)
    return function(value)
        local result = {}
        local ok, rows = pcall(Block.TierLookups[lookup])
        for _, row in ipairs(ok and rows or {}) do
            local text = row.name or row.words
            --one the game does not read in tier text is only listed while it is the saved value.
            if type(text) == "string" and (not row.unread or row.id == value) then
                result[#result + 1] = { id = row.id, text = string.lower(text) }
            end
        end
        table.sort(result, function(first, second) return first.text < second.text end)
        if none ~= nil then
            table.insert(result, 1, none)
        end
        return result
    end
end

local TIER_DURATIONS = {
    { id = "none", text = "" },
    { id = "save ends", text = "(save ends)" },
    { id = "EoT", text = "(EoT)" },
    { id = "EoE", text = "(EoE)" },
}

Block.RegisterBlock{
    id = "tier.condition",
    family = "step",
    group = "conditions",
    label = "Apply condition",
    --the shelf shows only the "Apply condition" step; dropped into a power roll tier, it turns into this block.
    variantOf = "ability.condition",
    desc = "Give the target a condition, such as slowed or prone, until it saves or for a set time.",
    sentence = { { slot = "condition" }, " ", { slot = "rider" }, " ", { slot = "duration" } },
    slots = {
        condition = { kind = "choice", default = "", options = LookupOptions("conditions") },
        rider = {
            kind = "choice",
            default = "none",
            --only the chosen condition's riders: the game reads a rider only after its own condition.
            options = function(value, values)
                local condition = values ~= nil and values.condition or nil
                local result = { { id = "none", text = "" } }
                local ok, riders = pcall(Block.TierLookups.riders)
                for _, rider in ipairs(ok and riders or {}) do
                    if rider.condition == condition or rider.id == value then
                        result[#result + 1] = { id = rider.id, text = string.lower(rider.words) }
                    end
                end
                table.sort(result, function(first, second) return first.text < second.text end)
                return result
            end,
            empty = "+ rider",
        },
        duration = {
            kind = "choice",
            default = "save ends",
            --no duration only suits a condition that lasts until removed (grabbed), or one with a rider.
            options = function(_, values)
                local needsDuration = values ~= nil and (values.rider == nil or values.rider == "none") and Block.TierConditionNeedsDuration(values.condition)
                if not needsDuration then
                    return TIER_DURATIONS
                end
                local result = { { id = "none", text = "", disabled = "This condition needs a duration: the game does not apply it without one." } }
                for i = 2, #TIER_DURATIONS do
                    result[#result + 1] = TIER_DURATIONS[i]
                end
                return result
            end,
            empty = "+ duration",
        },
    },
    fits = { "tier" },
    order = 130,
    tier = {
        kinds = { "condition" },
        from = function(values)
            return { condition = values.condition, rider = values.rider or "none", duration = values.duration or "none" }
        end,
        words = function(values)
            local rule = Block.GetTierRule("condition")
            return rule ~= nil and rule.compile{
                condition = values.condition,
                rider = values.rider ~= "none" and values.rider or nil,
                duration = values.duration ~= "none" and values.duration or nil,
            } or ""
        end,
    },
}

Block.RegisterBlock{
    id = "tier.effect",
    family = "step",
    group = "effects",
    label = "Ongoing effect",
    desc = "One of the compendium's ongoing effects: burning, hexed, a buff...",
    sentence = { { slot = "effect" }, " ", { slot = "duration" } },
    slots = {
        effect = { kind = "choice", default = "", options = LookupOptions("effects") },
        duration = { kind = "choice", default = "save ends", options = { TIER_DURATIONS[2], TIER_DURATIONS[3], TIER_DURATIONS[4] } },
    },
    fits = { "tier" },
    order = 62,
    tier = { kinds = { "effect" } },
}

Block.RegisterBlock{
    id = "tier.potency",
    family = "step",
    group = "potency",
    label = "Potency",
    desc = "Results inside only apply if the target's characteristic is below the potency, as in M < AVERAGE on a card.",
    sentence = { "if ", { slot = "characteristic" }, " < ", { slot = "threshold" } },
    slots = {
        characteristic = {
            kind = "choice",
            default = "M",
            options = { { id = "M", text = "M" }, { id = "A", text = "A" }, { id = "R", text = "R" }, { id = "I", text = "I" }, { id = "P", text = "P" } },
        },
        threshold = {
            kind = "choice",
            default = "weak",
            options = { { id = "weak", text = "weak" }, { id = "average", text = "average" }, { id = "strong", text = "strong" } },
            --a hero's potency is a word; a monster's is a fixed number ("I < 2"), typed in.
            typed = {
                text = "Number...",
                start = "2",
                accept = function(text)
                    local number = math.tointeger(tonumber(text))
                    if number == nil or number < 0 then
                        return nil
                    end
                    return tostring(number)
                end,
            },
        },
    },
    bodies = { { id = "inner", fits = "tier", max = 1 } },
    fits = { "tier" },
    order = 150,
    tier = { kinds = { "potency" } },
}

Block.RegisterBlock{
    id = "tier.surges",
    family = "step",
    group = "help",
    label = "Gain surges",
    --the shelf shows only the "Gain surges" step; dropped into a power roll tier, it turns into this block.
    variantOf = "ability.surges",
    desc = "The target gains surges.",
    sentence = { "the target gains ", { slot = "count" }, " surges" },
    slots = { count = { kind = "number", default = 1 } },
    fits = { "tier" },
    order = 215,
    tier = { kinds = { "surges" } },
}

--Steps that apply one power roll result with no roll ("push 2"). They save the
--same kind of step "Apply a result" saves, holding just that one result.
local RULE_TYPE = "ActivatedAbilityDrawSteelCommandBehavior"

--- Registers the step version of a tier block, as "Deal damage" is for damage.
--- The step's slots are the tier block's, plus who it applies to.
--- @param spec {id: string, tierId: string, sentence: table}
local function RegisterRuleStep(spec)
    local tierId = spec.tierId
    local tierDecl = Block.GetBlock(tierId)
    if tierDecl == nil then
        dmhub.Error(string.format("RegisterRuleStep: no tier block '%s' for '%s'", tostring(tierId), tostring(spec.id)))
        return
    end

    --- The rule's one result, when the rule is only this tier block.
    --- @param behavior table
    --- @return BlockInstance|nil
    local function OnePart(behavior)
        local parts = Block.TierInstances(rawget(behavior, "rule") or "")
        if #parts == 1 and parts[1].block == tierId and parts[1].bodies == nil then
            return parts[1]
        end
        return nil
    end

    local slots = { who = Block.WhoSlot() }
    for slotId, slot in pairs(tierDecl.slots or {}) do
        slots[slotId] = slot
    end

    Block.RegisterBlock{
        id = spec.id,
        family = "step",
        group = tierDecl.group,
        label = tierDecl.label,
        desc = tierDecl.desc,
        sentence = spec.sentence,
        slots = slots,
        fits = { "step" },
        order = tierDecl.order,
        claims = { RULE_TYPE },
        read = function(behavior)
            local part = OnePart(behavior)
            if part == nil then
                return nil
            end
            local values = DeepCopy(part.values)
            values.who = Block.FieldValue(behavior, "applyto") or "targets"
            return values, nil
        end,
        --the rule is written from all of the step's values at once, so no change undoes
        --another; values the author left alone keep their saved words.
        write = function(values, saved)
            local behavior = saved or ActivatedAbilityDrawSteelCommandBehavior.new{}
            --- @cast behavior ActivatedAbilityDrawSteelCommandBehavior
            local who = values.who or "targets"
            --a new step saves who it applies to even at the default: the game reads it.
            if saved == nil or Block.FieldValue(behavior, "applyto") ~= who then
                behavior.applyto = who
            end
            local part = OnePart(behavior) or Block.Instantiate(tierId) --[[@as BlockInstance]]
            for slotId, slot in pairs(tierDecl.slots or {}) do
                local value = values[slotId]
                local current = part.values[slotId]
                --a formula retyped with the same meaning ("Might*2", "Might * 2") is not a change.
                local same
                if slot.kind == "formula" and type(value) == "string" and type(current) == "string" then
                    same = Block.SameFormula(value, current)
                else
                    same = Block.SameValue(value, current)
                end
                if not same then
                    part.values[slotId] = value
                end
            end
            local text = Block.TierText({ part })
            if (rawget(behavior, "rule") or "") ~= text then
                behavior.rule = text
            end
            return behavior
        end,
    }
end

RegisterRuleStep{
    id = "ability.condition",
    tierId = "tier.condition",
    sentence = { "Apply ", { slot = "condition" }, " ", { slot = "rider" }, " ", { slot = "duration" }, " to ", { slot = "who" } },
}
RegisterRuleStep{
    id = "ability.forced",
    tierId = "tier.forced",
    sentence = { { slot = "movement" }, " ", { slot = "who" }, " ", { slot = "distance" } },
}
RegisterRuleStep{
    id = "ability.surges",
    tierId = "tier.surges",
    sentence = { { slot = "who" }, " gain ", { slot = "count" }, " surges" },
}

Block.RegisterBlock{
    id = "tier.both",
    family = "step",
    group = "logic",
    label = "Both",
    desc = "Two results joined by \"and\".",
    sentence = { { text = "Both", bold = true } },
    slots = {},
    bodies = { { id = "first", fits = "tier", max = 1 }, { id = "second", fits = "tier", max = 1 } },
    fits = { "tier" },
    shelf = false,
    order = 170,
    tier = { kinds = { "both" } },
}

Block.RegisterBlock{
    id = "tier.note",
    family = "step",
    group = "display",
    label = "Card text only",
    desc = "Words on the card that nothing automates, such as a narrative result.",
    sentence = { { slot = "text" } },
    slots = { text = { kind = "text", default = "", long = true } },
    tag = "Text",
    italic = true,
    convert = Block.TierWordsToBlocks,
    fits = { "tier" },
    order = 180,
    tier = { kinds = { "note" } },
}

--Words no tier block reads: kept as written, and still applied by the game's
--own reading of the tier.
Block.RegisterBlock{
    id = Block.TIER_TEXT_BLOCK,
    unread = true,
    family = "step",
    group = "advanced",
    label = "Tier words",
    desc = "Tier words no block reads yet. They are kept as written.",
    sentence = { { slot = "text" } },
    slots = { text = { kind = "text", default = "", long = true } },
    convert = Block.TierWordsToBlocks,
    tag = "Words",
    italic = true,
    shelf = false,
    fits = { "tier" },
    order = 190,
    tier = { kinds = { "todo", "empty" } },
}
