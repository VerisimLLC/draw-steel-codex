local mod = dmhub.GetModLoading()

--The Summoner's Sacrifice Minions, as a cost reducer (see ActivatedAbility.RegisterCostReducer):
--when a Summoner uses an ability that costs essence, they can sacrifice minions within
--Summoner's Range to lower the cost by 1 (by 1 per minion from 10th level), to a minimum of 1.
--Which minions qualify comes from the "Summoner Sacrifice Minions" standard ability's own
--range and target filters, and casting that ability is what kills them when the cost is paid,
--or just before Call Forth counts minions.

local STANDARD_ABILITY = "Summoner Sacrifice Minions"

--- @class SummonerSacrificeMinion
--- @field token CharacterToken
--- @field eligible boolean false when the minion fails the ability's filters (it has acted this turn).

--- @class SummonerSacrificeState
--- @field casterToken CharacterToken
--- @field ability ActivatedAbility the ability whose cost is being lowered.
--- @field minions SummonerSacrificeMinion[] the Summoner's minions within range.
--- @field picked table<string, boolean> charids of the minions chosen.
--- @field level number the Summoner's level.

--A strict player's menu asks about every unaffordable ability at once, so one scan per
--Summoner per frame serves them all.
--- @type {charid: string, frame: number, minions: SummonerSacrificeMinion[]}|nil
local g_scanCache = nil

--- The Summoner's minions within the standard ability's range, marking which ones its
--- filters allow (a minion that used a main action or maneuver this turn is not allowed).
--- @param casterToken CharacterToken
--- @param standard ActivatedAbility the Summoner Sacrifice Minions standard ability.
--- @return SummonerSacrificeMinion[]
local function ScanMinions(casterToken, standard)
    local frame = dmhub.FrameCount()
    if g_scanCache ~= nil and g_scanCache.charid == casterToken.charid and g_scanCache.frame == frame then
        return g_scanCache.minions
    end

    local caster = casterToken.properties
    local range = tonumber(standard:GetRange(caster, {})) or 0
    local minions = {}
    for _, entry in ipairs(caster:GetLiveSummonedEntries()) do
        local tok = dmhub.GetTokenById(entry.charid)
        if tok ~= nil and tok.valid and tok.properties ~= nil and tok:Distance(casterToken) <= range then
            local eligible = standard:TargetPassesAuthoredFilters(casterToken, tok, {})
            minions[#minions+1] = { token = tok, eligible = eligible }
        end
    end

    g_scanCache = { charid = casterToken.charid, frame = frame, minions = minions }
    return minions
end

--- How much the sacrifice takes off: 1 for any number of minions, or 1 per minion from 10th level.
--- @param level number
--- @param count number
--- @return number
local function Discount(level, count)
    if count <= 0 then
        return 0
    end
    if level >= 10 then
        return count
    end
    return 1
end

--- The chosen minions that are still alive.
--- @param state SummonerSacrificeState
--- @return CharacterToken[]
local function ChosenTokens(state)
    local result = {}
    for _, minion in ipairs(state.minions) do
        if state.picked[minion.token.charid] and minion.token.valid then
            result[#result+1] = minion.token
        end
    end
    return result
end

ActivatedAbility.RegisterCostReducer{
    id = "summonersacrifice",
    needsText = "Must Sacrifice Minions to Afford",

    Offer = function(casterToken, ability)
        local caster = casterToken.properties
        if (caster:CalculateNamedCustomAttribute("SummonerRange") or 0) <= 0 then
            return nil
        end

        --Any essence cost qualifies, including Call Forth's per-minion channeled essence.
        local essence = CharacterResource.heroicResourceId
        local costsEssence = ability.channeledResource == essence
        if not costsEssence then
            for _, entry in ipairs(ability:GetCost(casterToken, { mode = 1 }).details or {}) do
                if entry.cost == essence and (entry.quantity or 0) > 0 then
                    costsEssence = true
                end
            end
        end
        if not costsEssence then
            return nil
        end

        local standard = MCDMUtils.GetStandardAbility(STANDARD_ABILITY)
        if standard == nil then
            return nil
        end
        local minions = ScanMinions(casterToken, standard)
        if #minions == 0 then
            return nil
        end

        return {
            minions = minions,
            picked = {},
            level = tonumber(ExecuteGoblinScript("Level", caster:LookupSymbol(), 1, "Sacrifice level")) or 1,
        }
    end,

    MaxDiscount = function(state)
        local eligible = 0
        for _, minion in ipairs(state.minions) do
            if minion.eligible then
                eligible = eligible + 1
                --Before 10th level one minion is as good as many.
                if state.level < 10 then
                    break
                end
            end
        end
        return Discount(state.level, eligible)
    end,

    Discount = function(state)
        return Discount(state.level, #ChosenTokens(state))
    end,

    Describe = function(state)
        local chosen = ChosenTokens(state)
        local title = "Sacrifice Minions"
        local detail = ""
        if #chosen > 0 then
            title = string.format("Sacrificing %d", #chosen)
            detail = string.format("(-%d %s)", Discount(state.level, #chosen), state.casterToken.properties:GetHeroicResourceName())
        end
        return {
            title = title,
            detail = detail,
            tokens = chosen,
            tooltip = "Sacrifice one or more of your minions within Summoner's Range to lower this cost by 1. You can sacrifice more minions than that. A cost can't go below 1. Minions that used a main action or maneuver this turn can't be sacrificed. Press to choose them on the map.",
        }
    end,

    --The standard ability's own targeting (range, filters, "has acted" shown as invalid),
    --with no behaviors: the step only picks, and the minions die in Resolve.
    ChooserAbility = function(state)
        local standard = MCDMUtils.GetStandardAbility(STANDARD_ABILITY)
        if standard == nil then
            return nil
        end
        local chooser = standard:MakeTemporaryClone()
        chooser.name = "Sacrifice Minions"
        chooser.behaviors = {}
        chooser.promptOverride = "Choose minions to sacrifice"
        return chooser
    end,

    Preset = function(state)
        local targets = {}
        for _, tok in ipairs(ChosenTokens(state)) do
            targets[#targets+1] = { token = tok }
        end
        return targets
    end,

    SetChoices = function(state, targets)
        local picked = {}
        for _, target in ipairs(targets) do
            if target.token ~= nil then
                picked[target.token.charid] = true
            end
        end
        state.picked = picked
    end,

    MinionsRemoved = function(state)
        return #ChosenTokens(state)
    end,

    --True once every chosen minion is gone or dying, so they no longer count toward the
    --Summoner's minion limit.
    Resolved = function(state)
        for _, minion in ipairs(state.minions) do
            local tok = minion.token
            if state.picked[tok.charid] then
                local live = dmhub.GetTokenById(tok.charid)
                if live ~= nil and live.properties ~= nil and not live.properties:IsDeadOrDying() then
                    return false
                end
            end
        end
        return true
    end,

    --Casting the standard ability on the chosen minions kills them. Minions that died
    --or vanished during the cast are skipped.
    Resolve = function(state)
        if mod.unloaded or not state.casterToken.valid then
            return
        end
        local standard = MCDMUtils.GetStandardAbility(STANDARD_ABILITY)
        if standard == nil then
            return
        end
        local targets = {}
        for _, tok in ipairs(ChosenTokens(state)) do
            if tok.properties ~= nil then
                targets[#targets+1] = { token = tok, loc = tok.loc }
            end
        end
        if #targets == 0 then
            return
        end
        standard:MakeTemporaryClone():Cast(state.casterToken, targets, {
            costOverride = { canAfford = true, details = {} },
            symbols = {},
        })
    end,
}
