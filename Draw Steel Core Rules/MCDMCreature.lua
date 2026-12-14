local mod = dmhub.GetModLoading()

--Creature hooks let another mod change or react to creature rules (maximum Stamina, Stamina
--changes, token refreshes) without replacing functions in this file. The table is kept across
--reloads, so a mod's hooks survive whichever mod reloads first. Sets run in no fixed order.
--- @class CreatureHookSet
--- @field maxHitpoints? fun(creature: creature, maxStamina: number): number Adjusts maximum Stamina; return the new value. Each set adjusts the value the previous one returned.
--- @field baseRecoveryValue? fun(creature: creature): number|nil Supplies the base Recovery Value, or nil to leave it alone. The first set to return a value wins.
--- @field staminaChanged? fun(creature: creature, note: string|nil, staminaBefore: number, staminaAfter: number) Called after damage, healing or a direct Stamina change, with the Stamina before and after it. Can be called when nothing changed, so compare the two.
--- @field refreshToken? fun(creature: creature, token: CharacterToken) Called on every token refresh.
--- @field invalidate? fun(creature: creature) Called when the creature's remembered values are cleared.
--- @field sharesStaminaBar? fun(creature: creature): boolean True when the creature's Stamina is shown somewhere else, to hide the token's own Stamina bar.

--- Hook sets by the registering mod's own id. Register with CreatureHooks["myid"] = {...};
--- registering the same id again replaces the old set.
--- @type table<string, CreatureHookSet>
CreatureHooks = rawget(_G, "CreatureHooks") or {}

--- Calls one kind of creature hook on every registered set, passing on any extra arguments.
--- @param hookName string
--- @param creatureProps creature
--- @param ... any
local function RunCreatureHooks(hookName, creatureProps, ...)
    if mod.unloaded then
        return
    end
    for _, hookSet in pairs(CreatureHooks) do
        local hook = hookSet[hookName]
        if hook ~= nil then
            hook(creatureProps, ...)
        end
    end
end

local function track(eventType, fields)
    if dmhub.GetSettingValue("telemetry_enabled") == false then
        return
    end
    fields.type = eventType
    fields.userid = dmhub.userid
    fields.gameid = dmhub.gameid
    fields.version = dmhub.version
    analytics.Event(fields)
end

--Draw Steel fields this file adds to creature (the class itself is declared in
--Creature.lua). The defaults are set on the prototype below.
--- @class creature
--- @field minion boolean
--- @field minionDead boolean
--- @field initiativeGrouping? false|string Initiative group id; writing nil clears it back to the false default.
--- @field skipTurnInitiativeId string The initiative id for which this creature's turn was skipped.
--- @field skipTurnRoundId string The round ID in which this creature's turn was skipped.
--- @field skipTurnTurnsTaken number The turnsTaken value for the entry at the time of the skip.
--- @field _tmp_minionSquad SquadInfo
--- @field summonedMinions table List of { charid, squad, monsterType } entries tracking this creature's active summons.
--- @field sharesSurgesWithSummoner boolean If true, surges granted to this summoned creature are redirected to its summoner.
--- @field sharesHeroicResourceWithSummoner boolean If true, heroic resource consumed/granted on this summoned creature is redirected to its summoner.
--- @field minionDamageTime number|string Server time this minion was last damaged; a ServerTimestamp() placeholder string until the server fills it in.
--- @field hiddenBenefitsLostTurnId? string Turn id (InitiativeQueue:GetTurnId) in which LoseHiddenBenefits ran; Hidden This Turn reads false for that turn.

--- @alias SquadInfo table

creature.minion = false

creature.minionDead = false

--The damage type of the blow that killed this creature ("" until it dies).
--Persisted, unlike _tmp_lastdamagetype, so Encounter of the Week can tell a
--Revenant burned to death after its token was despawned.
creature.killingDamageType = ""

creature.initiativeGrouping = false

creature.skipTurnInitiativeId = ""

creature.skipTurnRoundId = ""

creature.skipTurnTurnsTaken = 0

creature.summonedMinions = {}

creature.sharesSurgesWithSummoner = false

creature.sharesHeroicResourceWithSummoner = false

function creature:MinionSquad()
    if self:has_key("minionSquad") then
        return self.minionSquad
    end

    if self.minion then
        return string.format("%s Squad 1", self.monster_type)
    end

    return nil
end

--- Returns the subset of summonedMinions entries whose tokens still exist and are living minions.
--- Does not mutate the stored list; callers wanting to prune should compare the returned list to the stored one.
--- @return table[] entries Array of { charid, squad, monsterType } entries.
function creature:GetLiveSummonedEntries()
    local entries = self:try_get("summonedMinions") or {}
    local live = {}
    for _,entry in ipairs(entries) do
        if entry ~= nil and entry.charid ~= nil then
            local token = dmhub.GetTokenById(entry.charid)
            --Only minions count toward squads. Older casts also put non-minion
            --summons (e.g. a Summoner's Dominion fixture) here, so skip those.
            if token ~= nil and token.properties ~= nil and token.properties.minion and not token.properties:IsDeadOrDying() then
                live[#live+1] = entry
            end
        end
    end
    return live
end

--- Groups this creature's live summoned minions by squad name, optionally filtered to a single monster type.
--- @param monsterType string|nil If provided, only squads whose monsterType matches are returned.
--- @return table squads Map of squadName -> { monsterType, count, charids }
function creature:GetSummonedSquadsByType(monsterType)
    local squads = {}
    for _,entry in ipairs(self:GetLiveSummonedEntries()) do
        if monsterType == nil or entry.monsterType == monsterType then
            -- Group by the minion's current squad, not the name stored at summon
            -- time, so reassignments show up without patching the roster.
            local liveSquad = entry.squad
            local token = dmhub.GetTokenById(entry.charid)
            if token ~= nil and token.properties ~= nil then
                liveSquad = token.properties:MinionSquad() or entry.squad
            end
            local squad = squads[liveSquad]
            if squad == nil then
                squad = { monsterType = entry.monsterType, count = 0, charids = {} }
                squads[liveSquad] = squad
            end
            squad.count = squad.count + 1
            squad.charids[#squad.charids+1] = entry.charid
        end
    end
    return squads
end

--- Counts live minions and squads against the summoner's limits. Informational only.
--- @param extraSquads number|nil Extra squads to test against the cap (default 0).
--- @param extraMinions number|nil Extra minions to test against the cap (default 0).
--- @return table { minionCount, squadCount, maxMinions, maxSquads, exceededMinions, exceededSquads }
function creature:GetSummonerLimitInfo(extraSquads, extraMinions)
    extraSquads = extraSquads or 0
    extraMinions = extraMinions or 0

    local minionCount = #self:GetLiveSummonedEntries()
    local squadCount = 0
    for _ in pairs(self:GetSummonedSquadsByType(nil)) do
        squadCount = squadCount + 1
    end

    local maxMinions = self:CalculateNamedCustomAttribute("MaximumMinions") or 0
    local maxSquads = self:CalculateNamedCustomAttribute("MaxMinionSquads") or 0

    return {
        minionCount = minionCount,
        squadCount = squadCount,
        maxMinions = maxMinions,
        maxSquads = maxSquads,
        exceededMinions = maxMinions > 0 and (minionCount + extraMinions) > maxMinions,
        exceededSquads = maxSquads > 0 and (squadCount + extraSquads) > maxSquads,
    }
end

--- Appends a summoned minion to this creature's roster. Caller must be inside a ModifyProperties block.
--- @param charid string
--- @param squadName string
--- @param monsterType string
function creature:RegisterSummonedMinion(charid, squadName, monsterType)
    local entries = self:get_or_add("summonedMinions", {})
    -- Prune stale entries opportunistically to keep the list from growing unbounded.
    local pruned = {}
    for _,entry in ipairs(entries) do
        if entry ~= nil and entry.charid ~= nil and entry.charid ~= charid then
            local token = dmhub.GetTokenById(entry.charid)
            --Summons that are not minions don't belong here. Older games may
            --still have some (e.g. a Summoner's Dominion fixture), so drop them.
            if token ~= nil and token.properties ~= nil and token.properties.minion and not token.properties:IsDeadOrDying() then
                pruned[#pruned+1] = entry
            end
        end
    end
    pruned[#pruned+1] = { charid = charid, squad = squadName, monsterType = monsterType }
    self.summonedMinions = pruned
end

local g_baseInvalidate = creature.Invalidate
function creature:Invalidate()
    g_baseInvalidate(self)

    if mod.unloaded then
        return
    end

    self._tmp_movementRestrictionCalculation = nil
    self._tmp_calculatedAttributes = nil
    self._tmp_adjacentLocs = nil
    self._tmp_occupiedLocs = nil
    self._tmp_flankfromanydirection = nil
    self._tmp_flankonlywithsummoner = nil
    self._tmp_grantsFlanking = nil
    self._tmp_highestCharacteristic = nil
    self._tmp_maxSurgeCount = nil
    self._tmp_creaturesize = nil

    RunCreatureHooks("invalidate", self)
end

--A hot reload re-runs this file but not Creature.lua, so creature.MaxHitpoints may already be
--this file's wrapper. Each wrapper is recorded against the function it wraps; following the
--record back to the real base keeps it to one wrapper.
--- @type table<function, function>
g_mcdmMaxHitpointsWrapped = rawget(_G, "g_mcdmMaxHitpointsWrapped") or setmetatable({}, { __mode = "k" })

local g_creatureSingleMaxHitpoints = creature.MaxHitpoints
while g_mcdmMaxHitpointsWrapped[g_creatureSingleMaxHitpoints] ~= nil do
    g_creatureSingleMaxHitpoints = g_mcdmMaxHitpointsWrapped[g_creatureSingleMaxHitpoints]
end

--Minions being relinked to their squad right now (see EnsureMinionSquadLinked), so a
--Stamina read made during the relink cannot start a second one for the same minion.
--- @type table<creature, boolean>
local g_relinkingMinionSquad = setmetatable({}, { __mode = "k" })

--- A minion's Stamina is its squad's pool, found through _tmp_minionSquad. The engine nils
--- every _tmp_ field (each checkpoint restore, aura rebuilds) and the link only comes back
--- in the minion's own RefreshToken. A read in between counted the squad's whole damage
--- against one minion's Stamina, so a damaged squad read as dead and conditions it
--- sustained ended: a rewind dropped the heroes it had grabbed (ZXZK8PTU). Relinks now.
--- Only minions on the board: the engine never refreshes an off-map or killed one, so
--- those keep reading as they always have.
--- @param self creature
local function EnsureMinionSquadLinked(self)
    if self:has_key("_tmp_minionSquad") or g_relinkingMinionSquad[self] then
        return
    end
    local token = dmhub.LookupToken(self)
    if token == nil or (not token.valid) or (not token.onBoard) then
        return
    end
    g_relinkingMinionSquad[self] = true
    local ok, err = pcall(self.RefreshSquadInfo, self, token, true)
    g_relinkingMinionSquad[self] = nil
    if not ok then
        error(err, 0)
    end
end

--- The work behind creature:MaxHitpointsWithoutHooks below.
--- @param self creature
--- @param modifiers nil|CharacterModifier[]
--- @return number
local function MaxHitpointsWithoutHooks(self, modifiers)
    if (not mod.unloaded) and self.minion then
        EnsureMinionSquadLinked(self)
    end
    if (not mod.unloaded) and self.minion and self:has_key("_tmp_minionSquad") then
        local squad = self:MinionSquad()
        if squad ~= nil then
            local liveMinions = self._tmp_minionSquad.liveMinions or 0
            return liveMinions * g_creatureSingleMaxHitpoints(self)
        end
    end

    return g_creatureSingleMaxHitpoints(self, modifiers)
end

--- Maximum Stamina before any creature hook adjusts it: a minion squad's pool, or the
--- creature's own maximum.
--- @param modifiers nil|CharacterModifier[]
--- @return number
function creature:MaxHitpointsWithoutHooks(modifiers)
    return MaxHitpointsWithoutHooks(self, modifiers)
end

function creature.MaxHitpoints(self, modifiers)
    --Call this file's own copy: after a reload, self:MaxHitpointsWithoutHooks would find the newly loaded version instead.
    local maxStamina = MaxHitpointsWithoutHooks(self, modifiers)
    if mod.unloaded then
        return maxStamina
    end
    for _, hookSet in pairs(CreatureHooks) do
        if hookSet.maxHitpoints ~= nil then
            maxStamina = hookSet.maxHitpoints(self, maxStamina)
        end
    end
    return maxStamina
end
g_mcdmMaxHitpointsWrapped[creature.MaxHitpoints] = g_creatureSingleMaxHitpoints

function creature:SingleMinionMaxStamina()
    return g_creatureSingleMaxHitpoints(self)
end

function creature:Potency()
    local summonerToken = self:GetPotencySummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:Potency()
    end
    return self:HighestCharacteristic()
end

--- Returns the creature's summoner token, or nil if it has none.
--- Also finds a summoner who is off the map: a summon that replaces its caster (such as
--- Loverboy, from the Demon Lover complication) takes the caster off the map until it
--- goes away, and the summon still belongs to them meanwhile.
--- @param selfToken CharacterToken
--- @return CharacterToken|nil
local function FindSummonerToken(selfToken)
    if not selfToken.summonerid then
        return nil
    end

    local summonerToken = dmhub.GetTokenById(selfToken.summonerid) or dmhub.GetCharacterById(selfToken.summonerid)
    if summonerToken ~= nil and summonerToken.valid then
        return summonerToken
    end

    return nil
end

--- If this creature is a minion flagged to use its summoner's potency, returns the summoner token.
--- Otherwise returns nil (the creature uses its own potency).
--- @return CharacterToken|nil
function creature:GetPotencySummonerToken()
    if not self.minion then return nil end
    if (self:CalculateNamedCustomAttribute("Minion Summoner Potency") or 0) <= 0 then
        return nil
    end
    local selfToken = dmhub.LookupToken(self)
    if selfToken == nil then return nil end
    return FindSummonerToken(selfToken)
end

function creature:BaseNamedCustomAttribute(id)
    id = string.lower(id:gsub("%s+", ""))
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol[id]
    if customAttr == nil then
        return 0
    end

    return customAttr:CalculateBaseValue(self)
end

function creature:DescribeModificationsToNamedCustomAttribute(id)
    id = string.lower(id:gsub("%s+", ""))
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol[id]
    if customAttr == nil then
        return {}
    end

    local baseValue = customAttr:CalculateBaseValue(self)
    local result = self:DescribeModifications(customAttr.id, baseValue)
    return result
end

function creature:CalculateNamedCustomAttribute(id)
    local cacheKey = id
    --keyed to tablesUpdateId so values derived from compendium tables/assets are
    --recalculated after a reload rather than memoized for the whole session.
    local cache = self:try_get("_tmp_calculatedAttributes")
    if cache == nil or cache.__tablesUpdateId ~= dmhub.tablesUpdateId then
        cache = { __tablesUpdateId = dmhub.tablesUpdateId }
        self._tmp_calculatedAttributes = cache
    end

    local cachedValue = cache[cacheKey]
    if cachedValue ~= nil then
        return cachedValue
    end

    id = string.lower(id:gsub("%s+", ""))
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol[id]
    if customAttr == nil then
        cache[cacheKey] = 0
        return 0
    end

    local result = self:GetCustomAttribute(customAttr)
    cache[cacheKey] = result
    return result
end

function creature:IsPassthrough()
    return (self:CalculateNamedCustomAttribute("Passthrough") or 0) > 0
end

function creature:GetForcedPushOptions()
    local options = {}
    local rebound = self:CalculateNamedCustomAttribute("Rebound")
    if rebound > 0 then
        options.rebound = true
        options.maxBounces = math.max(1, rebound)
    end
    return options
end

function creature:AllowNegativeResources()
    return self:CalculateNamedCustomAttribute("Negative Heroic Resource")
end

function creature:ExtraHeroicResource()
    return self:CalculateNamedCustomAttribute("Extra Heroic Resource Available")
end

--@param attrid string
--@return number|nil
function creature:AttributeForPotencyResistance(attrid)
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol
        [string.lower(creature.attributesInfo[attrid].description) .. "potencyresistance"]
    local value = nil
    if customAttr ~= nil then
        local result = self:GetCustomAttribute(customAttr)
        return result
    else
        local attr = self:GetAttribute(attrid)
        if attr ~= nil then
            return attr:Modifier()
        end
    end

    return nil
end

--@param attrid string
--@return { key: string, value: string}[]
function creature:AttributeForPotencyResistanceDescription(attrid)
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol
        [string.lower(creature.attributesInfo[attrid].description) .. "potencyresistance"]
    if customAttr ~= nil then
        local baseValue = customAttr:CalculateBaseValue(self)
        local result = self:DescribeModifications(customAttr.id, baseValue)
        return result
    end

    return nil
end

function creature:CarefulMovementSpeed()
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol["disengagespeed"]
    if customAttr ~= nil then
        local result = self:GetCustomAttribute(customAttr)
        return math.min(self:CurrentMovementSpeed(), result)
    end
    return math.min(self:CurrentMovementSpeed(), 1)
end

function creature:DescribeForcedMovementBonus(moveType)
    local result = {}

    for _, attrname in ipairs({ "Forced Movement Bonus", moveType .. " Bonus" }) do
        local mods = self:DescribeModificationsToNamedCustomAttribute(attrname)
        if mods ~= nil then
            for _, mod in ipairs(mods) do
                result[#result + 1] = mod
            end
        end
    end

    return result
end

function creature:ForcedMovementBonus(moveType)
    local result = 0

    local customAttr = CustomAttribute.attributeInfoByLookupSymbol["forcedmovementbonus"]
    if customAttr ~= nil then
        result = result + self:GetCustomAttribute(customAttr)
    end

    local customAttr = CustomAttribute.attributeInfoByLookupSymbol[moveType .. "bonus"]
    if customAttr ~= nil then
        result = result + self:GetCustomAttribute(customAttr)
    end

    return result
end

function creature:HighestCharacteristic()
    if not self:has_key("_tmp_highestCharacteristic") then
        local highest = nil
        for _, attrid in ipairs(creature.attributeIds) do
            local value = self:AttributeMod(attrid)
            if highest == nil or value > highest then
                highest = value
            end
        end

        self._tmp_highestCharacteristic = highest
    end

    return self._tmp_highestCharacteristic
end

--- @return CharacterToken|nil summoner token if this creature shares surges with its summoner, else nil.
function creature:GetSurgeSharingSummonerToken()
    if not self.sharesSurgesWithSummoner then
        return nil
    end

    local selfToken = dmhub.LookupToken(self)
    if selfToken == nil then
        return nil
    end

    return FindSummonerToken(selfToken)
end

--- @return creature|nil mentor whose surge pool this retainer shares, else nil.
function creature:GetSurgeSharingMentor()
    if not self:IsRetainer() then
        return nil
    end

    -- GetMentor scans whole parties and this runs from per-frame UI, so cache it per game update.
    -- false (not nil) marks "no mentor" as a cached answer.
    if self:try_get("_tmp_surgeMentorUpdate") ~= dmhub.ngameupdate then
        local mentor = self:GetMentor()
        if mentor == self then
            mentor = nil
        end
        self._tmp_surgeMentor = mentor or false
        self._tmp_surgeMentorUpdate = dmhub.ngameupdate
    end

    return self._tmp_surgeMentor or nil
end

--- @return creature the creature whose surge pool this one spends from: its mentor, its surge-sharing summoner, or itself.
function creature:GetSurgePoolOwner()
    local mentor = self:GetSurgeSharingMentor()
    if mentor ~= nil then
        return mentor
    end

    local summonerToken = self:GetSurgeSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties
    end

    return self
end

-- History note for surge counts typed into the character sheet. ConsumeSurges skips
-- the Use Resource trigger for this note, so pass it from any manual surge edit.
creature.manualSurgeNote = "Manually Set"

--- Spends surges (a negative count gains them) and fires the Use Resource trigger for a spend.
--- @param ncount number surges to spend
--- @param note nil|string|table line for the surge history
--- @param spentOn nil|"damage"|"potency"|"other" what the surges bought, shown to triggers as Spent On; defaults to "other"
function creature:ConsumeSurges(ncount, note, spentOn)
    local surgeid = CharacterResource.nameToId["Surges"]
    if surgeid == nil then
        return
    end

    -- Retainers spend from their mentor's pool, matching where Resource.lua sends their surge gains.
    local mentor = self:GetSurgeSharingMentor()
    local mentorToken = mentor ~= nil and dmhub.LookupToken(mentor) or nil
    local summonerToken = self:GetSurgeSharingSummonerToken()
    if mentorToken ~= nil then
        mentorToken:ModifyProperties{
            description = "Consume Surges",
            execute = function()
                mentorToken.properties:AddUnboundedResource(surgeid, -ncount, note or "Consumed Surges")
            end,
        }
    elseif summonerToken ~= nil then
        summonerToken:ModifyProperties{
            description = "Consume Surges",
            execute = function()
                summonerToken.properties:AddUnboundedResource(surgeid, -ncount, note or "Consumed Surges")
            end,
        }
    else
        self:AddUnboundedResource(surgeid, -ncount, note or "Consumed Surges")
    end

    -- Fire the Use Resource trigger on the creature that spent the surges, even when
    -- they came from a shared pool. Gaining surges or editing the count on the sheet doesn't count.
    local resourceInfo = dmhub.GetTable(CharacterResource.tableName)[surgeid]
    if ncount > 0 and note ~= creature.manualSurgeNote and resourceInfo ~= nil then
        self:DispatchEvent("useresource", {
            resource = string.lower(resourceInfo.name),
            quantity = ncount,
            spenton = spentOn or "other",
        })
    end
end

function creature:GetAvailableSurges()
    local surgeid = CharacterResource.nameToId["Surges"]
    if surgeid == nil then
        return 0
    end

    local mentor = self:GetSurgeSharingMentor()
    if mentor ~= nil then
        return mentor:GetUnboundedResourceQuantity(surgeid)
    end

    local summonerToken = self:GetSurgeSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:GetUnboundedResourceQuantity(surgeid)
    end

    local result = self:GetUnboundedResourceQuantity(surgeid)
    return result
end

function creature:GetMaxSurgeCount()
    local mentor = self:GetSurgeSharingMentor()
    if mentor ~= nil then
        return mentor:GetMaxSurgeCount()
    end

    local summonerToken = self:GetSurgeSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:GetMaxSurgeCount()
    end

    if not self:has_key("_tmp_maxSurgeCount") then
        local customAttr = CustomAttribute.attributeInfoByLookupSymbol["maximumsurges"]
        if customAttr == nil then
            self._tmp_maxSurgeCount = 3
        else
            self._tmp_maxSurgeCount = self:GetCustomAttribute(customAttr)
        end
    end

    return self._tmp_maxSurgeCount
end

--- @return CharacterToken|nil summoner token if this creature shares its heroic resource with its summoner, else nil.
function creature:GetHeroicResourceSharingSummonerToken()
    if not self.sharesHeroicResourceWithSummoner then
        return nil
    end

    local selfToken = dmhub.LookupToken(self)
    if selfToken == nil then
        return nil
    end

    return FindSummonerToken(selfToken)
end

local g_baseMonsterGetHeroicOrMaliceResources = monster.GetHeroicOrMaliceResources
function monster:GetHeroicOrMaliceResources()
    local summonerToken = self:GetHeroicResourceSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:GetHeroicOrMaliceResources()
    end
    return g_baseMonsterGetHeroicOrMaliceResources(self)
end

local g_baseCharacterGetHeroicOrMaliceResources = character.GetHeroicOrMaliceResources
function character:GetHeroicOrMaliceResources()
    local summonerToken = self:GetHeroicResourceSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:GetHeroicOrMaliceResources()
    end
    return g_baseCharacterGetHeroicOrMaliceResources(self)
end

--Any ancestry without names of its own uses human names. A Revenant still
--waiting on a former life gets none, so the sheet asks for one first.
local g_baseCharacterGetNameGeneratorTable = character.GetNameGeneratorTable
function character:GetNameGeneratorTable()
    local result = g_baseCharacterGetNameGeneratorTable(self)
    if result ~= nil or self:Race():IsInherited() then
        return result
    end
    for _, race in unhidden_pairs(GetTableCached(Race.tableName) or {}) do
        if race.name == "Human" then
            local key = race:try_get("nameGenerator")
            return key ~= nil and GetTableCached("nameGenerators")[key] or nil
        end
    end
    return nil
end

--A summon that shares its summoner's heroic resource surfaces the summoner's
--heroic/epic quantities in GetResources, so ability costs paid in those
--resources pass affordability checks (see ActivatedAbility:GetCost). Spends
--against these keys already route to the summoner in Resource.lua.
local g_baseMonsterGetResources = monster.GetResources
function monster:GetResources()
    local summonerToken = self:GetHeroicResourceSharingSummonerToken()
    if summonerToken == nil then
        return g_baseMonsterGetResources(self)
    end

    local cached = self:try_get("_tmp_sharedresources")
    if cached ~= nil and self:try_get("_tmp_sharedresourcesUpdate") == dmhub.ngameupdate then
        return cached
    end

    local result = table.shallow_copy(g_baseMonsterGetResources(self))
    local summonerResources = summonerToken.properties:GetResources()
    result[CharacterResource.heroicResourceId] = summonerResources[CharacterResource.heroicResourceId]
    result[CharacterResource.epicResourceId] = summonerResources[CharacterResource.epicResourceId]

    self._tmp_sharedresources = result
    self._tmp_sharedresourcesUpdate = dmhub.ngameupdate

    return result
end

--- Returns true if this creature is a summon owned by a hero. Hero-summoned monsters
--- should not surface villain/malice-cost abilities (malice is a GM resource).
function creature:IsHeroSummon()
    local selfToken = dmhub.LookupToken(self)
    if selfToken == nil then
        return false
    end
    local summonerToken = FindSummonerToken(selfToken)
    if summonerToken == nil then
        return false
    end
    return summonerToken.properties:IsHero()
end

local g_minionSquadTables = {}

--Tracks the last game update on which we pruned defunct squads from
--g_minionSquadTables. That table is per-client transient state keyed by squad
--name and is otherwise only cleared by MinionDeath (click-driven and client
--local), so a dead squad's entry can linger on clients that never ran it. See
--the sweep in RefreshSquadInfo.
local g_lastSquadSweepUpdate = nil

local g_baseRefreshToken = creature.RefreshToken

function creature:GetFollowers()
    return {}
end

function character:GetFollowers()
    return self:get_or_add("followers", {})
end

function creature:IsRetainer()
    return false
end

function monster:IsRetainer()
    return self:try_get("followerType") == "retainer"
end

function creature:IsArtisan()
    return false
end

function monster:IsArtisan()
    return self:try_get("followerType") == "artisan"
end

function creature:IsSage()
    return false
end

function monster:IsSage()
    return self:try_get("followerType") == "sage"
end

function creature:IsFollower()
    return false
end

function monster:IsFollower()
    local follower = false
    if self:IsRetainer() or self:IsArtisan() or self:IsSage() then
        follower = true
    end
    return follower
end

function creature:Retainers()
    return {}
end

function character:Retainers()
    local retainers = {}
    local followers = self:GetFollowers()

    for id, _ in pairs(followers) do
        local follower = dmhub.GetCharacterById(id)
        if follower and follower.properties and follower.properties:IsRetainer() then
            retainers[#retainers + 1] = follower
        end
    end

    return retainers
end

function creature:IsHero()
    return false
end

function character:IsHero()
    return true
end

function creature:GetMentor()
    return
end

function monster:GetMentor()
    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    --Check our party for a Mentor first
    local partyMembers = dmhub.GetCharacterIdsInParty(token.partyid) or {}
    for _, charid in pairs(partyMembers) do
        local charToken = dmhub.GetTokenById(charid)
        if charToken ~= nil then
            local followers = charToken.properties:GetFollowers()
            if followers[token.charid] then
                return charToken.properties
            end
        end
    end

    --Check other allied parties
    local partyInfo = GetParty(token.partyid)
    for id, _ in pairs(rawget(partyInfo, "allyParties") or {}) do
        partyMembers = dmhub.GetCharacterIdsInParty(id) or {}
        for _, charid in ipairs(partyMembers) do
            local charToken = dmhub.GetTokenById(charid)
            if charToken ~= nil then
                local followers = charToken.properties:GetFollowers()
                if followers[token.charid] then
                    return charToken.properties
                end
            end
        end
    end

    return
end

function creature:HeroicResourceHighWaterMarkForTurn()
    local resources = self:try_get("resources")
    if resources == nil then
        return 0
    end

    local heroicResource = resources[CharacterResource.heroicResourceId]
    if heroicResource == nil then
        return 0
    end

    local quantity = heroicResource.unbounded or 0

    --Count the most held this turn, not just what is left after spending.
    local q = dmhub.initiativeQueue
    if q ~= nil and (not q.hidden) then
        local turnid = q:GetTurnId()
        if turnid ~= nil and heroicResource:try_get("turnPeakId") == turnid then
            return math.max(heroicResource.turnPeak, quantity)
        end
    end

    return quantity
end

local g_conditionHiddenId = "31daf7f6-f77c-4f73-8eab-43e2d0f123c0"

--"Hidden Creatures are Invisible": while a creature the Director runs has the Hidden
--condition, players (a player host included) do not see it at all. Each client decides
--for itself in the engine (CharacterToken.hiddenFromLocalViewer), so the token still
--exists everywhere and the Monster AI can play it. Heroes never vanish: their enemies
--are Director-run, so for them Hidden is enforced at targeting time instead.
local g_settingHiddenInvisible = setting{
    id = "strict:hiddeninvisible",
    description = "Hidden Creatures are Invisible",
    help = "While a creature the director controls has the Hidden condition, players do not see it at all: no token, HUD, auras or targeting. It reappears the moment it stops being Hidden, and acting reveals it as the ability begins. It cannot stay Hidden while Grabbed or adjacent to a hero: a hero moving next to it finds it. Heroes always remain visible.",
    storage = "game",
    editor = "check",
    default = false,
    section = "GameStrictRules",
    onchange = function()
        --RefreshToken only runs on game-state changes, so re-run it for every token on
        --this client. Other clients catch up at their next token refresh.
        for _, tok in ipairs(dmhub.allTokens) do
            tok:InvalidateObjects()
        end
    end,
}

--- True when "Hidden Creatures are Invisible" is on for this game.
--- @return boolean
function creature.HiddenCreaturesInvisible()
    return g_settingHiddenInvisible:Get() == true
end

--- Removes the Hidden condition from this creature, keeping the "Hidden This Turn"
--- edge for the rest of the current turn. Call inside token:ModifyProperties.
function creature:LoseHidden()
    if self:HasCondition(g_conditionHiddenId) == false then
        return
    end

    --stamp the turn first: the stamp normally comes from a refresh while still hidden.
    local q = dmhub.initiativeQueue
    if q ~= nil and not q.hidden then
        self._tmp_hiddenTurnId = q:GetTurnId()
    end

    self:InflictCondition(g_conditionHiddenId, {purge = true})
end

--- Takes away every benefit of being hidden for the rest of the current turn: removes
--- Hidden and makes Hidden This Turn read false, so later rolls this turn get no hidden
--- edge. A roll that is already open keeps the edge it counted; a trigger takes that off
--- with removeModifiers (Shoot First, Ask Questions Later). The turn stamp is a saved
--- field, so every client sees it, unlike the local stamp Hidden This Turn normally
--- reads. Call inside token:ModifyProperties.
function creature:LoseHiddenBenefits()
    self:LoseHidden()

    local queue = dmhub.initiativeQueue
    if queue ~= nil and not queue.hidden then
        self.hiddenBenefitsLostTurnId = queue:GetTurnId()
    end
end

--- True when this creature has the Hidden condition, whatever applied it.
--- @return boolean
function creature:IsHidden()
    return self:HasCondition(g_conditionHiddenId) ~= false
end

--The Panic status emoji (the one Instantaneous Excavation shows): the startled look a
--creature gives when it walks into something it couldn't see.
local g_emojiAlert = "f87c3226-ad2f-425d-98d8-44e84a734cda"
local g_alertSeconds = 2.5

--- Called by the engine on the mover's client when this creature's own move is cut short
--- in front of a creature that client can't see (Hidden Creatures are Invisible): the drag
--- planned straight through it, so the move stops on the square before. Plays the alert
--- emote once the token has stopped. Stopping adjacent to a hero reveals the hidden
--- creature anyway (CannotStayHidden).
--- @param hiddenToken CharacterToken
function creature:OnStoppedByHiddenCreature(hiddenToken)
    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end
    local charid = token.charid

    dmhub.Coroutine(function()
        --give the move a frame to start, then wait for the token to arrive.
        coroutine.yield(0.05)
        local tok = dmhub.GetTokenById(charid)
        while tok ~= nil and tok.valid and tok.isMoving do
            coroutine.yield(0.05)
            tok = dmhub.GetTokenById(charid)
        end
        if mod.unloaded or tok == nil or not tok.valid then
            return
        end

        tok.properties:Emote(g_emojiAlert, {start = true, ttl = g_alertSeconds})

        --a looping emote only drops its expired ttl on a later refresh, so end it on time.
        dmhub.Schedule(g_alertSeconds, function()
            if mod.unloaded then
                return
            end
            local t = dmhub.GetTokenById(charid)
            if t ~= nil and t.valid and t.properties ~= nil then
                t.properties:Emote(g_emojiAlert, {start = false})
            end
        end)
    end)
end

--- Gives this creature the Hidden condition, as the Hide maneuver does. Encounter
--- spawns use it for monsters banked as starting the encounter hidden. Call it on a
--- fresh token before its upload, or inside token:ModifyProperties.
--- @param token CharacterToken this creature's token
function creature:BecomeHidden(token)
    self:InflictCondition(g_conditionHiddenId, {duration = "eoe", casterInfo = {tokenid = token.charid}})
end

--Ambush banner: with "Hidden Creatures are Invisible" on, a creature the Director runs
--that has been Hidden since before combat began shows a Malice banner the first time it
--comes out of hiding. Reveals a moment apart (an AI turn revealing a whole group) share
--one banner, and a round shows at most one, whichever client does the revealing.
local g_ambushBannerDocId = "hidden_ambush_banner"
local g_ambushPending = nil --charids revealed in the current collection window.

local function CombatActive()
    local q = dmhub.initiativeQueue
    return q ~= nil and not q.hidden
end

local function ShowAmbushBanner(charids)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return
    end

    local first = nil
    for _, charid in ipairs(charids) do
        local tok = dmhub.GetTokenById(charid)
        if tok ~= nil and tok.valid then
            first = first or tok
        end
    end
    if first == nil then
        return
    end

    --the shared record of the last round that had one keeps it to one per round.
    local roundKey = string.format("%s:%d", tostring(q.guid), q.round or 0)
    local doc = mod:GetDocumentSnapshot(g_ambushBannerDocId)
    if doc.data.roundKey == roundKey then
        return
    end
    doc:BeginChange()
    doc.data.roundKey = roundKey
    doc:CompleteChange("Ambush banner", {undoable = false})

    --no monster names: players may not know them yet (Monster Info).
    local subtitle = "A hidden enemy reveals itself!"
    if #charids > 1 then
        subtitle = string.format("%d hidden enemies reveal themselves!", #charids)
    end
    DramaticBanner.Show{
        tokenid = first.charid,
        text = "Ambush!",
        subtitle = subtitle,
        bannerType = "malice",
    }
end

--Called as Hidden is purged from a creature hidden since before combat.
--- @param c creature
local function NoteAmbushReveal(c)
    if not g_settingHiddenInvisible:Get() or not CombatActive() then
        return
    end
    local tok = dmhub.LookupToken(c)
    if tok == nil or tok.playerControlled then
        return
    end

    if g_ambushPending ~= nil then
        g_ambushPending[#g_ambushPending + 1] = tok.charid
        return
    end
    g_ambushPending = {tok.charid}
    --deferred out of the ModifyProperties that is purging, and to collect a group.
    dmhub.Schedule(0.4, function()
        local charids = g_ambushPending or {}
        g_ambushPending = nil
        if mod.unloaded then
            return
        end
        ShowAmbushBanner(charids)
    end)
end

--Publishes _tmp_hiddenFromPlayers, which the engine reads to hide the token from every
--client that is not the Director or its controller. Also undoes the old networked
--version of this setting (invisibleToPlayers) on tokens it left invisible.
local g_legacyHiddenClearPending = {}
local g_adjacentRevealPending = {}
local g_conditionGrabbedId = "70504ebe-3899-41d3-9f60-74b52ce35e39"

--True while this creature cannot stay Hidden: it is Grabbed, or a hero (a creature a
--player or party owns that is not its friend) is adjacent. Ownership, not
--playerControlled: that reads false for heroes outside the default party.
--- @param token CharacterToken
--- @return boolean
local function CannotStayHidden(token)
    if token.properties:HasCondition(g_conditionGrabbedId) ~= false then
        return true
    end
    for _, nearby in ipairs(token:GetNearbyTokens(1) or {}) do
        local ownerId = nearby.ownerId
        if ownerId ~= nil and ownerId ~= "" and (not nearby.isObject) and (not nearby:IsFriend(token)) then
            return true
        end
    end
    return false
end

local function RefreshHiddenFromPlayers(c, token)
    local hiddenFromPlayers = g_settingHiddenInvisible:Get() == true and (not token.playerControlled)
        and (not token.isObject) and c:HasCondition(g_conditionHiddenId) ~= false
        --hidden from some creatures only (Bloody Vapors): others still see it, so keep it shown.
        and RuleUtils.LimitedHiddenEffect(token) == nil

    --Grabbed or next to a hero: every client shows it at once, and the host strips Hidden
    --for real (6JVBTDAJ: an invisible adjacent slink gave a hero's ranged strike a bane).
    if hiddenFromPlayers and CannotStayHidden(token) then
        hiddenFromPlayers = false
        if IsDMOrPlayerHost() and not g_adjacentRevealPending[token.charid] then
            local charid = token.charid
            g_adjacentRevealPending[charid] = true
            --deferred out of the refresh path to avoid re-entrant uploads.
            dmhub.Schedule(0.05, function()
                g_adjacentRevealPending[charid] = nil
                if mod.unloaded then
                    return
                end
                local tok = dmhub.GetTokenById(charid)
                if tok == nil or (not tok.valid) or tok.properties == nil
                    or (not tok.properties:IsHidden()) or (not CannotStayHidden(tok)) then
                    return
                end
                tok:ModifyProperties{
                    description = "Revealed: grabbed or next to a hero",
                    undoable = false,
                    execute = function()
                        --being found is not an ambush: no Ambush banner for this reveal.
                        local entry = tok.properties:try_get("inflictedConditions", {})[g_conditionHiddenId]
                        if entry ~= nil then
                            entry.hiddenBeforeCombat = nil
                        end
                        tok.properties:LoseHidden()
                    end,
                }
            end)
        end
    end

    c._tmp_hiddenFromPlayers = hiddenFromPlayers

    if c:try_get("hiddenInvisibilityApplied", false) and IsDMOrPlayerHost()
        and not g_legacyHiddenClearPending[token.charid] then
        local charid = token.charid
        g_legacyHiddenClearPending[charid] = true
        --deferred out of the refresh path to avoid re-entrant uploads.
        dmhub.Schedule(0.05, function()
            g_legacyHiddenClearPending[charid] = nil
            if mod.unloaded then
                return
            end
            local tok = dmhub.GetTokenById(charid)
            if tok == nil or (not tok.valid) or tok.properties == nil
                or not tok.properties:try_get("hiddenInvisibilityApplied", false) then
                return
            end
            tok.invisibleToPlayers = false
            tok:ModifyProperties{
                description = "Clear legacy Hidden visibility",
                undoable = false,
                execute = function()
                    tok.properties.hiddenInvisibilityApplied = nil
                end,
            }
        end)
    end
end

function creature:RefreshToken(token)
    if (not mod.unloaded) and self.minion then
        self:RefreshSquadInfo(token)
    end

    if not mod.unloaded then
        RefreshHiddenFromPlayers(self, token)
    end

    if (not mod.unloaded) then
        self:RefreshConditionCasterInfo(token)
    end

    if (not mod.unloaded) and (not self.minion) and self.initiativeGrouping then
        self:RefreshInitiativeGrouping(token)
    end

    if (not mod.unloaded) then
        self:RefreshBoundOngoingEffects(token)
    end

    if self:IsMonster() then
        self._tmp_retainer = token.playerControlled
    end

    -- Set up initiative grouping for retainers with their mentor
    -- Should this be moved to RefreshInitiativeGrouping?
    if (not mod.unloaded) and self:IsRetainer() then
        local mentor = self:GetMentor()
        if mentor then
            local mentorToken = dmhub.LookupToken(mentor)
            if mentorToken then
                local mentorInitiativeId = InitiativeQueue.GetInitiativeId(mentorToken)
                if self.initiativeGrouping ~= mentorInitiativeId then
                    self.initiativeGrouping = mentorInitiativeId
                end
            end
        end
    end

    g_baseRefreshToken(self, token)

    if not mod.unloaded then
        self:RefreshInitiativeInfo(token)

        local givesCoverAttr = CustomAttribute.LookupCustomAttributeBySymbol("givescover")
        if givesCoverAttr ~= nil then
            local givesCover = self:GetCustomAttribute(givesCoverAttr) or 0
            self._tmp_givesCover = givesCover > 0
        end
    end

    RunCreatureHooks("refreshToken", self, token)
end

function creature:MarkTurnSkipped(initiativeid)
    local q = dmhub.initiativeQueue
    if q == nil then return end
    self.skipTurnInitiativeId = initiativeid or ""
    self.skipTurnRoundId = q:GetRoundId() or ""
    local entry = q.entries[initiativeid]
    self.skipTurnTurnsTaken = (entry ~= nil) and (entry.turnsTaken or 0) or 0
end

function creature:IsTurnSkipped(token)
    local q = dmhub.initiativeQueue
    if q == nil then return false end
    if self:try_get("skipTurnRoundId", "") ~= (q:GetRoundId() or "") then return false end
    local myInitiativeId = InitiativeQueue.GetInitiativeId(token)
    if self:try_get("skipTurnInitiativeId", "") ~= myInitiativeId then return false end
    local entry = q.entries[myInitiativeId]
    if entry ~= nil then
        if (entry.turnsTaken or 0) > self:try_get("skipTurnTurnsTaken", 0) then
            return false  -- multi-turn boss used another turn; skip has expired
        end
    end
    return true
end

function creature:RefreshInitiativeInfo(token)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        self._tmp_initiativeStatus = nil
    else
        -- Check if this creature's turn was skipped. Show as "Done" even during
        -- a grouped turn where other creatures still have their turns available.
        if self:IsTurnSkipped(token) then
            self._tmp_initiativeStatus = "Done"
            return
        end
        local initiativeid = InitiativeQueue.GetInitiativeId(token)
        local initiativeEntry = q:GetFirstInitiativeEntry()
        if initiativeEntry ~= nil and initiativeEntry.initiativeid == initiativeid then
            self._tmp_initiativeStatus = "OurTurn"
        elseif not q:HasInitiative(initiativeid) then
            if self:try_get("treatAsObject", false) then
                --Object-tagged creatures are scenery, not skipped combatants; don't grey them out.
                self._tmp_initiativeStatus = nil
            else
                self._tmp_initiativeStatus = "NonCombatant"
            end
        elseif q:HasHadTurn(initiativeid) then
            self._tmp_initiativeStatus = "Done"
        elseif q:ChoosingTurn() and q:IsPlayersTurn() == q:IsEntryPlayer(initiativeid) and (q:has_key("priorityids") == false or q:EntriesUnmoved()[initiativeid]) then
            self._tmp_initiativeStatus = "ActiveAndReady"
        else
            self._tmp_initiativeStatus = "Active"
        end

        --the engine rings an OurTurn token in white and puts claim swords on an
        --ActiveAndReady one, even while hiding it: a viewer it is hidden from sees neither.
        if token.hiddenFromLocalViewer and (self._tmp_initiativeStatus == "OurTurn" or self._tmp_initiativeStatus == "ActiveAndReady") then
            self._tmp_initiativeStatus = "Active"
        end
    end
end

local g_groupIndex = 0
local g_lastGroupIdGameUpdate = nil
local g_lastGroupId = nil
local g_lastSquadId = nil
local g_lastSquadMonsterType = nil
local g_lastSquadGameUpdate = nil

local g_OnCreateFromBestiary = monster.OnCreateFromBestiary

function monster.OnCreateFromBestiary(self, token, groupid)
    g_OnCreateFromBestiary(self, token, groupid)

    if mod.unloaded then
        return
    end

    if g_lastGroupIdGameUpdate ~= dmhub.gameupdateid then
        g_groupIndex = 0
    end

    self.initiativeGrouping = groupid
    if groupid ~= g_lastGroupId then
        g_groupIndex = g_groupIndex + 1
    end

    local minionName = nil

    --get the encounter this is being spawned from (if any).
    local assignToSquad = self.minion
    local numSquads = 1
    --The codex's GetSelectedEncounter (EncounterPanel.lua) returns an Encounter clone;
    --the engine stub types it as a bare {groups} table.
    local encounter = dmhub.GetSelectedEncounter() --[[@as Encounter?]]
    if encounter ~= nil and (encounter.groups or {})[g_groupIndex] ~= nil then
        local group = encounter.groups[g_groupIndex]
        if group.minHeroes then
            --mark that this monster should only appear with that number of heroes.
            self.minHeroes = group.minHeroes
        end

        --see if this is grouped with minions in which case make it a captain.
        for monsterid, quantity in pairs(group.monsters or {}) do
            local monsterInfo = assets.monsters[monsterid]
            if monsterInfo ~= nil and monsterInfo.properties:IsMonster() and monsterInfo.properties.minion then
                assignToSquad = true
                minionName = monsterInfo.properties.monster_type

                numSquads = Encounter.MinionSquadCount(quantity, group.squadSize)
                break
            end
        end
    end

    if assignToSquad then
        --clear out any squad information for minions.
        self.squadpos = nil

        --Compare against the squad's MINION type, not our own: a captain
        --(non-minion) placed with a minion group must join the squad already
        --handed out to those minions. The engine's click-to-place walks the
        --group's monsters in hash order, so the captain may come before or
        --after its minions; keying the reset on self.monster_type gave a
        --captain that spawned after them a fresh squad of its own.
        local squadMonsterType = minionName or self.monster_type
        if g_lastGroupId ~= groupid or g_lastSquadMonsterType ~= squadMonsterType or g_lastSquadGameUpdate ~= dmhub.gameupdateid then
            --we are a new minion type or the game has been updated, so reset the last squad id.
            g_lastSquadId = nil
            g_lastSquadMonsterType = nil
            g_lastSquadGameUpdate = 0
        end

        --try to assign our minion to a fresh squad of undamaged minions.
        if g_lastSquadId == nil then
            g_lastSquadId = {}
            for i=1,numSquads do
                g_lastSquadId[i] = monster.FindFreshSquadName(minionName or self.monster_type)
            end
        end

        self.minionSquad = g_lastSquadId[1]
        local squadid = g_lastSquadId[1]
        table.remove(g_lastSquadId, 1)
        g_lastSquadId[#g_lastSquadId + 1] = squadid
    end

    g_lastGroupId = groupid
    g_lastGroupIdGameUpdate = dmhub.gameupdateid
end

function monster.FindFreshSquadName(monster_type)
    --The g_minionSquadTables registry is client-local and wiped by a Lua
    --reload, so also consult the squads live tokens actually occupy (including
    --the implicit "<type> Squad 1" default for squadless minions) or a freshly
    --reloaded client can hand out a name an existing squad is already using.
    local usedNames = {}
    for _,tok in ipairs(dmhub.GetTokens{haveProperties = true}) do
        if tok.valid and tok.properties.minion then
            local squadName = nil
            pcall(function() squadName = tok.properties:MinionSquad() end)
            if squadName ~= nil then
                usedNames[squadName] = true
            end
        end
    end

    for i = 1, 1000 do
        local squadid = string.format("%s Squad %d", monster_type, i)
        local minionSquad = g_minionSquadTables[squadid]
        if minionSquad == nil and usedNames[squadid] == nil then
            g_minionSquadTables[squadid] = {
                name = squadid,
            }
            g_lastSquadMonsterType = monster_type
            g_lastSquadGameUpdate = dmhub.gameupdateid
            --this is a fresh squad to put our minion into.
            return squadid
        end
    end

    return "Squad"
end

--get info about the squad we are in.
function creature:GetMinionSquadInfo()
    local squadid = self:MinionSquad()
    if squadid == nil then
        return nil
    end

    return g_minionSquadTables[squadid]
end

function creature.GetMinionSquadInfoForNamedSquad(squadid)
    return g_minionSquadTables[squadid]
end

-- When a minion dies, we see if we need to demote their captain.
function creature:MinionDeath()
    if self:has_key("_tmp_minionSquad") == false then
        return
    end

    if (self._tmp_minionSquad.liveMinions or 0) > 1 then
        --we still have more minions so don't remove the captain yet.
        return
    end

    --there are no more minions in this squad. Try to remove the captain's status and destroy the squad.

    g_minionSquadTables[self:MinionSquad()] = nil

    local captain = self._tmp_minionSquad.captain
    if captain == nil or (not captain.valid) then
        return
    end

    captain:ModifyProperties {
        description = "Remove captain",
        undoable = false,
        combine = true,
        execute = function()
            captain.properties.minionSquad = nil
        end,
    }
end

--- "Maneuver or Action" squad rule.
function creature:HasManeuverOrActionRule()
    if not self.minion then
        return false
    end
    return (self:CalculateNamedCustomAttribute("Maneuver or Action") or 0) > 0
end

--- Individual maneuver tracking
local function g_currentTurnId()
    local q = dmhub.initiativeQueue
    if q == nil then
        return "no-combat"
    end
    return q:GetTurnId()
end

function creature:HasUsedIndividualManeuver()
    local stamp = self:try_get("_tmp_individualManeuverTurnId")
    if stamp == nil then
        return false
    end
    return stamp == g_currentTurnId()
end

function creature:MarkIndividualManeuverUsed()
    self._tmp_individualManeuverTurnId = g_currentTurnId()
end

--- True if this minion is still participating in their squad's coordinated
--- action/maneuver this turn. False if they've broken off for an individual
--- maneuver. Always true for minions that don't use the Maneuver or Action rule.
function creature:IsActiveInSquad()
    return not self:HasUsedIndividualManeuver()
end

--- Refresh info about the squad.
--- @param token CharacterToken
--- @param skipHud? boolean true to leave the squad HUD alone (a relink from a Stamina read).
function creature:RefreshSquadInfo(token, skipHud)
    if not self.minion then
        return
    end

    --create a shared table for our minion squad.
    local squad = self:MinionSquad()
    --MinionSquad only returns nil for non-minions, which returned above.
    ---@cast squad -nil
    if self:has_key("_tmp_minionSquad") == false or self._tmp_minionSquad.name ~= squad then
        local minionSquad = g_minionSquadTables[squad]

        if minionSquad == nil then
            minionSquad = {
                name = squad,
            }
            g_minionSquadTables[squad] = minionSquad
        end

        self._tmp_minionSquad = minionSquad
    end

    if self._tmp_minionSquad.updateid ~= dmhub.gameupdateid then
        self._tmp_minionSquad.updateid = dmhub.gameupdateid
        self._tmp_minionSquad.tokens = {}
        self._tmp_minionSquad.captain = nil

        local squad = self:MinionSquad()
        --MinionSquad only returns nil for non-minions, which returned at the top.
        ---@cast squad -nil
        local tokens = dmhub.GetTokens {
            haveProperties = true,
        }

        local liveMinions = 0
        local activeMinions = 0

        --Prune defunct squads from the per-client registry, throttled to once per
        --game update. g_minionSquadTables is keyed by squad name; FindFreshSquadName
        --recycles a name as soon as its slot is free, so leaving dead entries around
        --lets a brand new squad inherit a defunct squad's cached damage pool. Drop any
        --populated entry (updateid set -- bare FindFreshSquadName reservations have
        --none and are left alone to avoid racing name assignment) that no longer has a
        --live minion. The current squad always contains at least this token, so it is
        --never pruned.
        if g_lastSquadSweepUpdate ~= dmhub.gameupdateid then
            g_lastSquadSweepUpdate = dmhub.gameupdateid
            local liveSquadNames = {}
            for _, tok in ipairs(tokens) do
                if tok.valid and tok.properties.minion and (not tok.properties.minionDead) then
                    local squadName = tok.properties:MinionSquad()
                    if squadName ~= nil then
                        liveSquadNames[squadName] = true
                    end
                end
            end
            for squadName, entry in pairs(g_minionSquadTables) do
                if entry.updateid ~= nil and (not liveSquadNames[squadName]) then
                    g_minionSquadTables[squadName] = nil
                end
            end
        end

        --Seed the squad damage pool from the cached _tmp_minionSquad for stability,
        --but only when the token that last recorded that damage is still a live member
        --of this squad. When a squad name is recycled the fresh minions carry no
        --damage_taken_seq, so a stale seed would never be overwritten by the per-token
        --scan below and the new squad would show phantom skulls / read as killable for
        --this client only. The damage write fans out to every member, so any genuinely
        --damaged survivor still carries the true value and the scan re-derives it; a
        --fully turned-over squad correctly re-derives to zero.
        local cachedDamageCharid = self._tmp_minionSquad.damage_taken_charid
        local cacheCorroborated = false
        if cachedDamageCharid ~= nil then
            for _, tok in ipairs(tokens) do
                if tok.charid == cachedDamageCharid and tok.properties.minion and tok.properties:MinionSquad() == squad then
                    cacheCorroborated = true
                    break
                end
            end
        end

        local damage_taken_charid = nil
        local damage_taken = 0
        local damage_taken_seq = 0
        local damage_taken_minion_count = nil
        if cacheCorroborated then
            damage_taken_charid = cachedDamageCharid
            damage_taken = self._tmp_minionSquad.damage_taken or 0
            damage_taken_seq = self._tmp_minionSquad.damage_taken_seq or 0
            damage_taken_minion_count = self._tmp_minionSquad.liveMinions or nil
        end
        local damage_time = self._tmp_minionSquad.damage_time or 0
        local damage_time_pending = false
        local num_recently_damaged = 0

        for _, tok in ipairs(tokens) do
            if tok.properties:MinionSquad() == squad then
                if tok.properties.minion then
                    self._tmp_minionSquad.tokens[#self._tmp_minionSquad.tokens + 1] = tok
                    if (not tok.properties.minionDead) and tok.properties.minion then
                        liveMinions = liveMinions + 1
                        if not tok.properties:IsTurnSkipped(tok) then
                            activeMinions = activeMinions + 1
                        end
                    end

                    if tok.properties:has_key("squadpos") then
                        self._tmp_minionSquad.pos = tok.properties.squadpos
                    end

                    if damage_taken_charid and damage_taken_seq > 0 and damage_taken_charid == tok.charid and tok.properties:try_get("damage_taken_seq", 0) < damage_taken_seq then
                        --damage taken seq has gone down for this minion so some kind of revert has happened.
                        --rerun this entire function. This is a super rare event so okay to do this.
                        self._tmp_minionSquad.damage_taken_seq = nil
                        self._tmp_minionSquad.damage_taken_charid = nil
                        --Clear the stamp first, or the rerun sees this update as already
                        --done, returns straight away, and leaves squad.tokens half-built.
                        --Every squad-wide count reads that table, so the squad collapses.
                        self._tmp_minionSquad.updateid = nil
                        self:RefreshSquadInfo(token, skipHud)
                        return
                    end

                    if tok.properties:has_key("damage_taken_seq") and tok.properties.damage_taken_seq > damage_taken_seq then
                        damage_taken_seq = tok.properties.damage_taken_seq
                        damage_taken = tok.properties.damage_taken
                        damage_taken_charid = tok.charid
                        damage_taken_minion_count = tok.properties:try_get("damage_taken_minion_count")
                    end

                    local minionDamageTime = tok.properties.minionDamageTime
                    if damage_time_pending or type(minionDamageTime) ~= "number" then
                        damage_time_pending = true
                    elseif minionDamageTime >= damage_time then
                        damage_time = minionDamageTime
                        if minionDamageTime > damage_time then
                            num_recently_damaged = 0
                        end
                        num_recently_damaged = num_recently_damaged + 1
                    end
                else
                    self._tmp_minionSquad.captain = tok
                end
            end
        end

        if damage_taken_minion_count == nil then
            damage_taken_minion_count = liveMinions
        end

        local health_single = g_creatureSingleMaxHitpoints(self)

        if damage_taken_minion_count > liveMinions then
            damage_taken = damage_taken - (damage_taken_minion_count - liveMinions) * health_single
            if damage_taken < 0 then
                damage_taken = 0
            end
        end

        local newHasCaptain = self._tmp_minionSquad.captain ~= nil and self._tmp_minionSquad.captain.valid and
            (not self._tmp_minionSquad.captain.properties:IsDead())
        local needInvalidate = self._tmp_minionSquad.hasCaptain ~= newHasCaptain

        self._tmp_minionSquad.hasCaptain = newHasCaptain
        --Logs when this client's per-minion Stamina for the squad is set or changes.
        if self._tmp_minionSquad.health_single ~= health_single then
            print(string.format("MINIONSQUAD:: %s healthSingle %s -> %s (%s, summoner=%s)",
                tostring(squad), tostring(self._tmp_minionSquad.health_single), tostring(health_single),
                tostring(token ~= nil and token.valid and token.charid or nil),
                tostring(token ~= nil and token.valid and token.summonerid or nil)))
        end

        self._tmp_minionSquad.liveMinions = liveMinions
        self._tmp_minionSquad.activeMinions = activeMinions
        self._tmp_minionSquad.health_single = health_single
        self._tmp_minionSquad.maximum_health = health_single * liveMinions
        self._tmp_minionSquad.damage_taken = damage_taken
        self._tmp_minionSquad.damage_taken_seq = damage_taken_seq
        self._tmp_minionSquad.damage_taken_charid = damage_taken_charid
        self._tmp_minionSquad.color = DrawSteelMinion.GetSquadColor(squad)
        self._tmp_minionSquad.damage_time = damage_time
        self._tmp_minionSquad.damage_time_pending = damage_time_pending
        self._tmp_minionSquad.num_recently_damaged = num_recently_damaged

        if needInvalidate then
            for _, tok in ipairs(self._tmp_minionSquad.tokens) do
                tok.properties:Invalidate()
            end
        end
    end

    if (not skipHud) and self._tmp_minionSquad.tokens[1] ~= nil and self._tmp_minionSquad.tokens[1].charid == token.charid then
        local onCurrentFloor = false
        local curFloor = dmhub.floorid
        for _, tok in ipairs(self._tmp_minionSquad.tokens) do
            if tok.valid and tok.floorid == curFloor then
                onCurrentFloor = true
                break
            end
        end
        if onCurrentFloor then
            DrawSteelMinion.SquadHud(curFloor, self._tmp_minionSquad)
        end
    end
end

--override moved and make it so when we move if we are pending initiative
--that indicates we automatically declare it our turn.
local g_baseMoved = creature.Moved
function creature:Moved(path)
    g_baseMoved(self, path)

    if mod.unloaded then
        return
    end

    --Per-encounter hero stat: accumulate spaces moved during combat. Count only the
    --creature's own-turn voluntary movement (normal move / shift) -- IsOurTurn() is the
    --same gate the base Moved uses for movement-cost accounting, so this matches the
    --engine's notion of "moving on your turn". Forced movement (pushes/pulls/slides) and
    --teleports are excluded since they are not the hero choosing to walk spaces.
    --path.numSteps is the number of tiles traversed. Runs once on the moving
    --(authoritative) client; TrackHeroStats self-guards to heroes in the live encounter,
    --so non-hero movers are dropped (a summon attributes to its summoner).
    if path ~= nil and (not path.forced) and path.movementType ~= "teleport" and self:IsOurTurn() then
        local spaces = path.numSteps or 0
        if spaces > 0 then
            local token = dmhub.LookupToken(self)
            if token ~= nil then
                LiveEncounter.TrackHeroStats(token.charid, "spacesMoved", spaces)
            end
        end
    end

    --no longer make just moving auto claim turn?
    --self:TryClaimTurn()
end

--Above zero while ActivatedAbility:ConsumeResources pays for a triggered or
--invoked cast. Such a cast reacts to something else (Metakinetic Mastery's
--Knockback after Inertial Shield, N3/6BP3KFZ6), so its Action or Maneuver
--must not start the hero's turn.
local g_payingForReactionCast = 0

--- @param ability ActivatedAbility
--- @param options table|nil
--- @return boolean
local function IsTriggeredOrInvokedCast(ability, options)
    if ability.typeName == "TriggeredAbility" or ability:try_get("invoker") ~= nil then
        return true
    end
    local symbols = options ~= nil and options.symbols or nil
    return type(symbols) == "table" and rawget(symbols, "invoker") ~= nil
end

local g_baseConsumeResources = ActivatedAbility.ConsumeResources
function ActivatedAbility:ConsumeResources(casterToken, options)
    if mod.unloaded or not IsTriggeredOrInvokedCast(self, options) then
        return g_baseConsumeResources(self, casterToken, options)
    end
    g_payingForReactionCast = g_payingForReactionCast + 1
    local ok, err = xpcall(g_baseConsumeResources, debug.traceback, self, casterToken, options)
    g_payingForReactionCast = g_payingForReactionCast - 1
    if not ok then
        error(err, 0)
    end
end

--when using an action or a maneuver we also are claiming the turn if
local g_baseConsumeResource = creature.ConsumeResource
function creature:ConsumeResource(key, refreshType, quantity, note)
    g_baseConsumeResource(self, key, refreshType, quantity, note)

    if mod.unloaded or g_payingForReactionCast > 0 then
        return
    end

    local resourceTable = dmhub.GetTable(CharacterResource.tableName)
    local resourceInfo = resourceTable[key]
    if resourceInfo ~= nil and (resourceInfo.name == "Action" or resourceInfo.name == "Maneuver") then
        self:TryClaimTurn()
    end
end

--function to claim our turn if we are ready to go for initiative.
function creature:TryClaimTurn()
    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    local q = dmhub.initiativeQueue
    if q ~= nil and (not q.hidden) then
        --if we are ready to go into initiative then assume this starts our turn.
        local initiativeid = InitiativeQueue.GetInitiativeId(token)
        local initiativeEntry = initiativeid == q:GetFirstInitiativeEntry()
        if q:HasInitiative(initiativeid) and (not q:HasHadTurn(initiativeid)) and q:ChoosingTurn() and q:IsPlayersTurn() == q:IsEntryPlayer(initiativeid) then
            q:SelectTurn(initiativeid)
            dmhub:UploadInitiativeQueue()

            --Run the start of turn too (heroic resource gain, start-of-turn triggers),
            --which selecting the turn alone skipped (PQ2BXBNN). Deferred because we are
            --inside the ability's ModifyProperties and BeginTurn opens its own.
            dmhub.Schedule(0.01, function()
                if mod.unloaded then
                    return
                end
                local liveQueue = dmhub.initiativeQueue
                if liveQueue ~= nil and (not liveQueue.hidden) and liveQueue.currentTurn == initiativeid then
                    InitiativeQueue.BeginTurnForEntry(initiativeid)
                end
            end)
        end
    end
end

--- @return boolean
function creature:IsHero()
    return false
end

--- @return boolean
function character:IsHero()
    return true
end

--Where a token stands, as a cache key for the location caches below. Moving
--(walking, forced movement, teleport) does not Invalidate the properties, so
--these caches are keyed on the square instead: unkeyed, a pushed hero went on
--provoking opportunity attacks from the squares around her old spot.
--- @param token CharacterToken
--- @return string
local function TokenLocKey(token)
    local loc = token.loc
    return string.format("%d,%d,%d,%g,%d", loc.x, loc.y, loc.floor, token.floorAltitude, token.tileSize)
end

--The returned array is shared by every caller: copy it before changing it.
--- @return Loc[]
function creature:OccupiedLocs()
    local token = dmhub.LookupToken(self)
    if token == nil then
        return {}
    end
    local key = TokenLocKey(token)
    if rawget(self, "_tmp_occupiedLocs") == nil or rawget(self, "_tmp_occupiedLocsKey") ~= key then
        self._tmp_occupiedLocs = token.locsOccupying
        self._tmp_occupiedLocsKey = key
    end

    return self._tmp_occupiedLocs
end

--The returned array is shared by every caller: copy it before changing it.
--- @return Loc[]
function creature:AdjacentLocations()
    local token = dmhub.LookupToken(self)
    if token == nil then
        return {}
    end
    local key = TokenLocKey(token)
    if rawget(self, "_tmp_adjacentLocs") == nil or rawget(self, "_tmp_adjacentLocsKey") ~= key then
        self._tmp_adjacentLocs = MCDMLocUtils.GetTokenAdjacentLocsInOpposingPairs(token)
        self._tmp_adjacentLocsKey = key
    end

    return self._tmp_adjacentLocs
end

CustomAttribute.RegisterAttribute {
    id = "flankfromanydirection",
    text = "Flank From Any Direction",
    attributeType = "number",
    category = "Basic Attributes",
}

function creature:FlankFromAnyDirection()
    local result = self:try_get("_tmp_flankfromanydirection")
    if result ~= nil then
        return result ~= 0
    end

    self._tmp_flankfromanydirection = self:CalculateAttribute("flankfromanydirection", 0)
    return self._tmp_flankfromanydirection ~= 0
end

--Set to 1 on a creature that can flank only together with the creature that summoned
--it, such as the Familiar perk's familiar. ComputeFlankingTokens enforces it.
CustomAttribute.RegisterAttribute {
    id = "flankonlywithsummoner",
    text = "Flank Only With Summoner",
    attributeType = "number",
    category = "Basic Attributes",
}

--- True if this creature can only flank together with its summoner.
--- @return boolean
function creature:FlanksOnlyWithSummoner()
    local result = self:try_get("_tmp_flankonlywithsummoner")
    if result ~= nil then
        return result ~= 0
    end

    self._tmp_flankonlywithsummoner = self:CalculateAttribute("flankonlywithsummoner", 0)
    return self._tmp_flankonlywithsummoner ~= 0
end

creature.RegisterSymbol {
    symbol = "object",
    lookup = function(c)
        if c:try_get("treatAsObject", false) then
            return true
        end
        local token = dmhub.LookupToken(c)
        if token ~= nil and token.valid then
            return token.isObject
        end
        return false
    end,
    help = {
        name = "Object",
        type = "boolean",
        desc = "If this 'creature' is actually an object, this will be true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "playerallied",
    lookup = function(c)
        local token = dmhub.LookupToken(c)
        if token ~= nil and token.valid and token.playerControlled then
            return true
        end

        local initiativeid = InitiativeQueue.GetInitiativeId(token)
        if initiativeid ~= nil and dmhub.initiativeQueue ~= nil and not dmhub.initiativeQueue.hidden then
            return dmhub.initiativeQueue:IsEntryPlayer(initiativeid)
        end

        return false
    end,
    help = {
        name = "Player Allied",
        type = "boolean",
        desc = "If this creature is a player or allied with the players this will be true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "dying",
    lookup = function(c)
        return c:IsDying()
    end,
    help = {
        name = "Dying",
        type = "boolean",
        desc = "If this creature is dying this will be true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "winded",
    lookup = function(c)
        return c:IsWinded()
    end,
    help = {
        name = "Winded",
        type = "boolean",
        desc = "True if this creature is winded (current Stamina at or below half their maximum).",
        seealso = {"Stamina", "Maximum Stamina", "Dying", "Dead"},
    },
}

--Hidden from some creatures only (Bloody Vapors): the Hiding rule's edge reads this so a
--hider gets no hidden edge against a creature it is not hidden from.
creature.RegisterSymbol {
    symbol = "limitedhiddenexcludes",
    lookup = function(c)
        return function(other)
            local a = dmhub.LookupToken(c)
            local b = dmhub.LookupToken(other)
            if a == nil or b == nil or (not a.valid) or (not b.valid) then
                return false
            end
            return RuleUtils.LimitedHiddenExcludes(b, a)
        end
    end,
    help = {
        name = "Limited Hidden Excludes",
        type = "function",
        desc = "Given a creature, true if this creature is hidden only from some creatures (Hidden From Some Creatures) and the given creature is not one of them.",
        seealso = {"Hidden This Turn"},
    },
}

--True only on the very first turn of combat, for the creature taking it.
--The Troubadour's introduction used to be offered on every turn of round 1.
creature.RegisterSymbol {
    symbol = "firstturnofencounter",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden or q.round ~= 1 then
            return false
        end
        local entry = q:GetFirstInitiativeEntry()
        return entry ~= nil and entry.turn == 1 and c:IsOurTurn()
    end,
    help = {
        name = "First Turn Of Encounter",
        type = "boolean",
        desc = "True if it is this creature's turn and it is the first turn of the combat encounter.",
        seealso = {"Combat Round"},
    },
}

--Winded isn't a condition, so register it separately to make "Winded" usable as a
--criteria string in Count Nearby Creatures and friends.
creature.RegisterMatchString{
    name = "winded",
    match = function(c)
        return c:IsWinded()
    end,
}

creature.RegisterSymbol{
    symbol = "herotokens",
    --the pool is party-global; global = true lets rail buttons and other
    --consumers evaluate this with no character selected.
    global = true,
    lookup = function(c)
        return c:GetHeroTokens()
    end,
    help = {
        name = "HeroTokens",
        type = "number",
        desc = "The number of hero tokens the party has available.",
        seealso = {},
    }
}

creature.RegisterSymbol{
    symbol = "malice",
    --game-wide pool; the lookup ignores the creature entirely.
    global = true,
    lookup = function(c)
        return CharacterResource.GetMalice()
    end,
    help = {
        name = "Malice",
        type = "number",
        desc = "The amount of malice the Director has available.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "hero",
    lookup = function(c)
        return c:IsHero()
    end,
    help = {
        name = "Hero",
        type = "boolean",
        desc = "If this creature is a hero this will be true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "heroicresourcesavailabletospend",
    lookup = function(c)
        return c:GetHeroicOrMaliceResourcesAvailableToSpend()
    end,
    help = {
        name = "Heroic Resources Available to Spend",
        type = "number",
        desc = "The number of heroic resources this creature has available to spend. It accounts for things like the Talent's resources being able to be negative.",
        seealso = { "Resources" },
    }
}


creature.RegisterSymbol {
    symbol = "heroicresourcesthisturn",
    lookup = function(c)
        return c:HeroicResourceHighWaterMarkForTurn()
    end,
    help = {
        name = "Heroic Resources This Turn",
        type = "number",
        desc = "The highest number of heroic resources this creature has had this turn. This is the high water mark for the turn and will not go down until the next turn.",
        seealso = { "Resources" },
    }
}

creature.RegisterSymbol {
    symbol = "retainer",
    lookup = function(c)
        return c:IsRetainer()
    end,
    help = {
        name = "Retainer",
        type = "boolean",
        desc = "If this creature is a retainer, this will be true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "mentor",
    lookup = function(c)
        return c:GetMentor()
    end,
    help = {
        name = "Mentor",
        type = "creature",
        desc = "The mentor of this Retainer. Only valid if Retainer is true.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "numdeadlanguages",
    lookup = function(c)
        local langs = c:LanguagesKnown()
        local result = 0
		local languagesTable = GetTableCached("languages")
        for k,_ in pairs(langs) do
			local lang = languagesTable[k]
			if lang ~= nil and lang.dead then
				result = result + 1
			end
		end

        return result
    end,
    help = {
        name = "Number Dead Languages",
        type = "number",
        desc = "The number of dead languages known by this creature.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "deadlanguages",
    lookup = function(c)
        local langs = c:LanguagesKnown()
        local result = {}
		local languagesTable = GetTableCached("languages")
        for k,_ in pairs(langs) do
			local lang = languagesTable[k]
			if lang ~= nil and lang.dead then
				result[#result+1] = lang.name
			end
		end

        return StringSet.new{
			strings = result,
		}
    end,
    help = {
        name = "Dead Languages",
        type = "set",
        desc = "A list of dead languages known by this creature.",
        eexamples = {
            'Dead Languages has "Old Variac"',
        },
    },
}

creature.RegisterSymbol{
    symbol = "magictreasurecount",
    lookup = function(self)
        local gearTable = dmhub.GetTable("tbl_Gear")
        local count = 0

        -- Count equipped magic items
        for _, itemid in ipairs(self:EquipmentInUse()) do
            local item = gearTable[itemid]
            if item ~= nil and item:try_get("keywords", {})["Magic"] then
                count = count + 1
            end
        end

        -- Count carried (inventory) magic items
        for itemid, info in pairs(self:try_get("inventory", {})) do
            local item = gearTable[itemid]
            if item ~= nil and item:try_get("keywords", {})["Magic"] then
                count = count + (info.quantity or 1)
            end
        end

        return count
    end,
    help = {
        name = "Magic Treasure Count",
        type = "number",
        desc = "The number of magic treasures this creature has equipped or carried.",
        seealso = {},
    },
}

function creature:RecoveriesAvailableToSpend()
    local usage = self:GetResourceUsage(CharacterResource.recoveryResourceId, "long") or 0
    local max = self:GetResources()[CharacterResource.recoveryResourceId] or 0
    local quantity = max - usage

    local recoverySharing = self:ShareRecoveriesWith()
    if recoverySharing ~= nil then
        local mytoken = dmhub.LookupToken(self)
        for i, token in ipairs(recoverySharing) do
            if mytoken and token.charid ~= mytoken.charid then
                local usage = token.properties:GetResourceUsage(CharacterResource.recoveryResourceId, "long") or 0
                local max = token.properties:GetResources()[CharacterResource.recoveryResourceId] or 0
                quantity = quantity + (max - usage)
            end
        end
    end

    return quantity
end

function creature:CalculatePotencyValue(potency)
    --When this minion redirects potency to its summoner, forward the entire calculation
    --(including the "Potency Bonus" custom attribute) to the summoner's creature.
    local summonerToken = self:GetPotencySummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:CalculatePotencyValueSelf(potency)
    end
    return self:CalculatePotencyValueSelf(potency)
end

function creature:CalculatePotencyValueSelf(potency)
    local potencyBonus = self:CalculateNamedCustomAttribute("Potency Bonus")
    if tonumber(potency) ~= nil then
        return tonumber(potency) + potencyBonus
    end
    local potencyValue = self:Potency()
    if potency ~= nil then
        local potencyType = string.lower(potency)
        if potencyType == "weak" then
            return potencyValue - 2 + potencyBonus + self:CalculateNamedCustomAttribute("Weak Potency Bonus")
        elseif potencyType == "average" then
            return potencyValue - 1 + potencyBonus + self:CalculateNamedCustomAttribute("Average Potency Bonus")
        elseif potencyType == "strong" then
            return potencyValue + potencyBonus + self:CalculateNamedCustomAttribute("Strong Potency Bonus")
        end
    end
    return potencyValue + potencyBonus
end

--The amount to shift an ability's *literal* potency gate (e.g. "M < 3") for this
--creature. Only level-scaled monsters carry a shift (see
--monster:ScaledPotencyGateBonus); every other creature -- heroes included --
--returns 0, so non-scaled potency gates are completely unaffected.
function creature:ScaledPotencyGateBonus()
    return 0
end

creature.RegisterSymbol {
    symbol = "recoveriesavailabletospend",
    lookup = function(c)
        return c:RecoveriesAvailableToSpend()
    end,
    help = {
        name = "Recoveries Available to Spend",
        type = "number",
        desc = "The number of recoveries this creature has available to spend. It accounts for things like Bloodbound Band allowing use of other hero's recoveries.",
        seealso = { "Resources" },
    }
}

creature.RegisterSymbol {
    symbol = "maximumrecoveries",
    lookup = function(c)
        return c:GetResources()[CharacterResource.recoveryResourceId] or 0
    end,
    help = {
        name = "Maximum Recoveries",
        type = "number",
        desc = "The maximum number of recoveries this creature has.",
        seealso = { "Recoveries Available to Spend" },
    }
}

creature.RegisterSymbol {
    symbol = "dead",
    lookup = function(c)
        return c:IsDead()
    end,
    help = {
        name = "Dead",
        type = "boolean",
        desc = "If this creature is dead this will be true.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "hascaptain",
    lookup = function(c)
        return c.minion and c:has_key("_tmp_minionSquad") and c._tmp_minionSquad.captain ~= nil and
            c._tmp_minionSquad.captain.valid and (not c._tmp_minionSquad.captain.properties:IsDead())
    end,
    help = {
        name = "HasCaptain",
        type = "boolean",
        desc = "If this creature is a minion and the squad they are in has a captain this will be true.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "squadcaptain",
    lookup = function(c)
        return c.minion and c:has_key("_tmp_minionSquad") and c._tmp_minionSquad.captain ~= nil and
            c._tmp_minionSquad.captain.valid and (not c._tmp_minionSquad.captain.properties:IsDead()) and
            c._tmp_minionSquad.captain.properties
    end,
    help = {
        name = "Squad Captain",
        type = "creature",
        desc = "If we have a captain, this will return the captain of the squad this creature is a member of.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "squad",
    lookup = function(c)
        --Captains report their squad too; pair with Minion to exclude them.
        return c:MinionSquad() or ""
    end,
    help = {
        name = "Squad",
        type = "text",
        desc = "The minion squad this creature belongs to, or empty text if none.",
        seealso = { "Minion", "Squad Captain", "Living Squad Members" },
    }
}

creature.RegisterSymbol {
    symbol = "livingsquadmembers",
    lookup = function(c)
        --resolve the squad this creature belongs to. Minions report their squad
        --via MinionSquad(); a captain is not a minion but still tracks its squad
        --via the minionSquad property (so MinionSquad() also resolves for them).
        local squadid = c:MinionSquad()
        if squadid == nil and c:has_key("_tmp_minionSquad") then
            squadid = c._tmp_minionSquad.name
        end

        if squadid == nil then
            return 0
        end

        --Count fresh rather than reading the cached _tmp_minionSquad.liveMinions.
        --That cache is only recomputed by a living minion's RefreshSquadInfo (gated
        --once per game-update), so when the LAST minion dies there is no surviving
        --minion left to refresh it and the cache stays frozen at its prior value.
        --Enumerating live squad tokens here is always accurate at evaluation time.
        local count = 0
        local tokens = dmhub.GetTokens { haveProperties = true }
        for _, tok in ipairs(tokens) do
            if tok.valid and tok.properties.minion and tok.properties:MinionSquad() == squadid and (not tok.properties:IsDead()) then
                count = count + 1
            end
        end

        return count
    end,
    help = {
        name = "Living Squad Members",
        type = "number",
        desc = "If this creature is a minion (or the captain of a squad), the number of members in its squad that are currently alive. Returns 0 if this creature is not part of a squad.",
        seealso = { "SquadLiveMembers", "HasCaptain", "Minion" },
    }
}

creature.RegisterSymbol {
    symbol = "takenturnthisround",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return false
        end

        local tok = dmhub.LookupToken(c)
        if tok == nil or (not tok.valid) then
            return false
        end

        local initiativeid = q.GetInitiativeId(tok)
        return q:HasHadTurn(initiativeid)
    end,
}

creature.RegisterSymbol {
    symbol = "passespotency",
    lookup = function(c)
        return function(characteristicid, val)
            if type(characteristicid) ~= "string" then
                return false
            end
            if type(val) ~= "number" then
                val = 0
            end
            local attrid = GameSystem.AttributeByFirstLetter[string.lower(characteristicid)] or "-"
            local result = (c:AttributeForPotencyResistance(attrid) or 0) >= (val or 0)
            return result
        end
    end,

    help = {
        name = "Passes Potency",
        type = "function",
        desc = "Given a characteristic id and a potency value, returns true if this creature passes the potency check for that characteristic.",
    },
}

creature.RegisterSymbol {
    symbol = "weak",
    lookup = function(c)
        return c:CalculatePotencyValue("Weak")
    end,
    help = {
        name = "Weak",
        type = "number",
        desc = "This creature's weak potency. Equal to their highest characteristic - 2.",
    }
}

creature.RegisterSymbol {
    symbol = "average",
    lookup = function(c)
        return c:CalculatePotencyValue("Average")
    end,
    help = {
        name = "Average",
        type = "number",
        desc = "This creature's average potency. Equal to their highest characteristic - 1.",
    }
}

creature.RegisterSymbol {
    symbol = "strong",
    lookup = function(c)
        return c:CalculatePotencyValue("Strong")
    end,
    help = {
        name = "Strong",
        type = "number",
        desc = "This creature's strong potency. Equal to their highest characteristic.",
    }
}

creature.RegisterSymbol {
    symbol = "highestcharacteristic",
    lookup = function(c)
        return c:HighestCharacteristic()
    end,
    help = {
        name = "Highest Characteristic",
        type = "number",
        desc = "This creature's highest characteristic. This is the highest of their characteristics.",
    },
}

--Detects whether this creature is sharing a tile with at least one allied
--creature. Useful for traits like the Sporeling's Skulker that key off
--"ending movement in an ally's space" -- gate a follow-on modifier with
--filterCondition: InAllySpace.
creature.RegisterSymbol {
    symbol = "inallyspace",
    lookup = function(c)
        local token = dmhub.LookupToken(c)
        if token == nil or not token.valid or token.loc == nil then return false end
        local locTokens = game.GetTokensAtLoc(token.loc)
        if locTokens == nil then return false end
        for _, other in ipairs(locTokens) do
            if other.valid and other.charid ~= token.charid and token:IsFriend(other) then
                return true
            end
        end
        return false
    end,
    help = {
        name = "In Ally Space",
        type = "boolean",
        desc = "True if this creature is sharing a space with at least one allied creature.",
    },
}

creature.RegisterSymbol {
    symbol = "captain",
    lookup = function(c)
        --Only minions carry _tmp_minionSquad; the captain is recorded on the shared
        --squad table by the minions' RefreshSquadInfo, so look it up from there.
        if c.minion then
            return false
        end
        local squadName = c:MinionSquad()
        if squadName == nil then
            return false
        end
        local squad = g_minionSquadTables[squadName]
        return squad ~= nil and squad.captain ~= nil and squad.captain.valid and
            squad.captain.properties == c and (squad.liveMinions or 0) > 0
    end,
    help = {
        name = "Captain",
        type = "boolean",
        desc = "Is this creature a captain of a squad?",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "minion",
    lookup = function(c)
        return c.minion
    end,
    help = {
        name = "Minion",
        type = "boolean",
        desc = "Is this creature a minion?",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "solo",
    lookup = function(c)
        return string.find(string.lower(c:try_get("role", "")), "solo") ~= nil
    end,
    help = {
        name = "Solo",
        type = "boolean",
        desc = "Is this creature a solo?",
        seealso = {},
    }
}

--True if the creature has a condition or ongoing effect that ends on a save (options.save)
--or at the end of its turn (options.eot). options.skipBuffs leaves out the ones marked as buffs.
--- @param creature creature
--- @param options {save?: boolean, eot?: boolean, skipBuffs?: boolean}
--- @return boolean
local function HasEffectsEnding(creature, options)
    if creature:has_key("inflictedConditions") then
        --The table is only needed to tell buffs apart.
        local conditionsTable = options.skipBuffs and dmhub.GetTable(CharacterCondition.tableName) or {}
        for condid, cond in pairs(creature.inflictedConditions) do
            if (options.save and cond.duration == "save") or (options.eot and cond.duration == "eot") then
                local info = conditionsTable[condid]
                if (not options.skipBuffs) or info == nil or info.buffType ~= "buff" then
                    return true
                end
            end
        end
    end

    local effectsTable = options.skipBuffs and dmhub.GetTable("characterOngoingEffects") or {}
    for _, effectInstance in ipairs(creature:ActiveOngoingEffects()) do
        if (options.save and effectInstance.removeOnSave) or (options.eot and effectInstance.removeAtNextTurnEnd) then
            local info = effectsTable[effectInstance.ongoingEffectid]
            if (not options.skipBuffs) or info == nil or info.buffType ~= "buff" then
                return true
            end
        end
    end

    return false
end

creature.RegisterSymbol {
    symbol = "saveendseffects",
    lookup = function(c)
        return HasEffectsEnding(c, {save = true})
    end,
    help = {
        name = "Save Ends Effects",
        type = "boolean",
        desc = "Does this creature have any save ends effects?",
    }
}

creature.RegisterSymbol {
    symbol = "eoteffects",
    lookup = function(c)
        return HasEffectsEnding(c, {eot = true})
    end,
    help = {
        name = "EoT Effects",
        type = "boolean",
        desc = "Does this creature have any end of turn effects?",
    }
}

--True if the creature has a save-ends or end-of-turn effect that is not a buff.
--Used to stop Reorder prompting when there is nothing worth ending.
--- @param creature creature
--- @return boolean
local function HasEndableEffects(creature)
    return HasEffectsEnding(creature, {save = true, eot = true, skipBuffs = true})
end

creature.RegisterSymbol {
    symbol = "endableeffects",
    lookup = HasEndableEffects,
    help = {
        name = "Endable Effects",
        type = "boolean",
        desc = "Does this creature have a save ends or end of turn condition or effect that is not a buff?",
    }
}

--Lets Count Nearby Creatures(range, "ally", "endable effects") filter on the same state.
creature.RegisterMatchString {
    name = "endable effects",
    match = HasEndableEffects,
}

creature.RegisterSymbol {
    symbol = "leader",
    lookup = function(c)
        return string.find(string.lower(c:try_get("role", "")), "leader") ~= nil
    end,
    help = {
        name = "Leader",
        type = "boolean",
        desc = "Is this creature a leader?",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "flankedby",
    lookup = function(c)
        return function(otherCreature, secondCreature)
            if otherCreature == secondCreature then
                return false
            end
            local tok = dmhub.LookupToken(otherCreature)
            if tok == nil then
                return false
            end
            if not c:FlankedBy(tok) then
                return false
            end

            if secondCreature ~= nil then
                local secondTok = dmhub.LookupToken(secondCreature)
                if secondTok == nil then
                    return false
                end

                if not c:FlankedBy(secondTok) then
                    return false
                end

                --A creature using an ability from another's space flanks from that space, so
                --the creature standing there can't also be its partner.
                local firstFlanker = creature.FlankingStandIn(tok)
                local secondFlanker = creature.FlankingStandIn(secondTok)
                local actors = {[firstFlanker.charid] = tok, [secondFlanker.charid] = secondTok}
                if firstFlanker.charid == secondFlanker.charid or #c:GetFlankingTokens({ firstFlanker, secondFlanker }, actors) < 2 then
                    return false
                end
            end

            return true
        end
    end,

    help = {
        name = "Flanked By",
        type = "function",
        desc = "Given another creature, tells us if this creature is flanked by that creature. Can be given two creatures in which case it will return true if those two creatures are co-flanking this creature (They must not only be flanking but be flanking with each other).",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "flanked",
    lookup = function(c)
        return c:IsFlankedByAnyone()
    end,

    help = {
        name = "Flanked",
        type = "boolean",
        desc = "Returns true if this creature is currently being flanked, that is, Flanked By is true for at least one creature. A creature using an ability as if in another creature's space flanks from that space while the ability resolves.",
        seealso = {},
    },
}

creature.RegisterSymbol {
    symbol = "immunities",
    lookup = function(c)
        return function(damageType)
            if damageType == nil then
                return 0
            end
            local immunities = c:DamageResistance(damageType, {})
            if immunities and immunities.dr ~= nil then
                return tonumber(immunities.dr) or 0
            end
            return 0
        end
    end,
    help = {
        name = "Immunities",
        type = "function",
        desc = "Given a damage type, will return a creatures total immunity. Will provide a negative when they have a weakness.",
        examples = { 'Target.Immunities("Fire") > 5' },
    },
}


local function AddTokenOnce(list, token)
    for _, existing in ipairs(list) do
        if existing.charid == token.charid then
            return
        end
    end
    list[#list + 1] = token
end

local function GetEnemyCreaturesAtLoc(token, loc, result)
    local tokensAtLoc = dmhub.GetTokensAtLoc(loc)
    if tokensAtLoc ~= nil then
        for _, otherTok in ipairs(tokensAtLoc) do
            --GetLineOfSight returns nil when a token stands on a floor whose data has not loaded (RD3WUFCR).
            --A flanker is on the other side and regards this creature as an enemy. Allegiance effects
            --can only remove a flanker (Guise), never turn an ally into one (Poison Haze).
            if token.charid ~= otherTok.charid and token:IsFriend(otherTok) == false and IsEnemyOf(otherTok, token) and (otherTok:GetLineOfSight(token, otherTok.properties:GetPierceWalls(), "basic") or 0) > 0 and (not otherTok.properties:IsDead()) then
                AddTokenOnce(result, otherTok)
            end
        end
    end
end

--Bounding rectangle of a token's space in grid coordinates, or nil if it occupies no squares.
local function GetTokenBounds(token)
    local locs = token.locsOccupying
    if locs == nil or #locs == 0 then
        return nil
    end
    local x1, y1, x2, y2 = locs[1].x, locs[1].y, locs[1].x + 1, locs[1].y + 1
    for _, loc in ipairs(locs) do
        x1 = math.min(x1, loc.x)
        y1 = math.min(y1, loc.y)
        x2 = math.max(x2, loc.x + 1)
        y2 = math.max(y2, loc.y + 1)
    end
    return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, anchor = locs[1] }
end

local function GetLocsAdjacentToToken(token)
    local bounds = GetTokenBounds(token)
    if bounds == nil then
        return {}
    end

    --start one square up and left of the token's space.
    local topLeft = bounds.anchor:dir(bounds.x1 - 1 - bounds.anchor.x, bounds.y1 - 1 - bounds.anchor.y)

    local w = bounds.x2 - bounds.x1 + 1
    local h = bounds.y2 - bounds.y1 + 1

    local result = {}

    local p = topLeft
    for i = 1, w do
        result[#result + 1] = p
        p = p:dir(1, 0)
    end

    for i = 1, h do
        result[#result + 1] = p
        p = p:dir(0, 1)
    end

    for i = 1, w do
        result[#result + 1] = p
        p = p:dir(-1, 0)
    end

    for i = 1, h do
        result[#result + 1] = p
        p = p:dir(0, -1)
    end

    result[#result + 1] = p

    return result
end

local function GetEnemiesAdjacentToToken(token)
    local locs = GetLocsAdjacentToToken(token)
    local result = {}
    for _, loc in ipairs(locs) do
        GetEnemyCreaturesAtLoc(token, loc, result)
    end

    return result
end

--True if the line between the centers of boxes a and b crosses target from one side/corner to the opposite one.
local function LineCrossesOppositeSides(a, b, target)
    local eps = 1e-6
    local px, py = (a.x1 + a.x2) / 2, (a.y1 + a.y2) / 2
    local dx, dy = (b.x1 + b.x2) / 2 - px, (b.y1 + b.y2) / 2 - py

    --Clip the segment to the target rectangle (Liang-Barsky).
    local t0, t1 = 0, 1
    local p = { -dx, dx, -dy, dy }
    local q = { px - target.x1, target.x2 - px, py - target.y1, target.y2 - py }
    for k = 1, 4 do
        if math.abs(p[k]) < eps then
            if q[k] < 0 then
                return false
            end
        else
            local r = q[k] / p[k]
            if p[k] < 0 then
                t0 = math.max(t0, r)
            else
                t1 = math.min(t1, r)
            end
        end
    end
    if t1 - t0 < eps then
        return false
    end

    --Reject lines that only run along an edge.
    local tm = (t0 + t1) / 2
    local mx, my = px + dx * tm, py + dy * tm
    if mx <= target.x1 + eps or mx >= target.x2 - eps or my <= target.y1 + eps or my >= target.y2 - eps then
        return false
    end

    local function sides(t)
        local x, y = px + dx * t, py + dy * t
        return {
            left = math.abs(x - target.x1) < eps, right = math.abs(x - target.x2) < eps,
            top = math.abs(y - target.y1) < eps, bottom = math.abs(y - target.y2) < eps,
        }
    end
    local s0, s1 = sides(t0), sides(t1)
    return (s0.left and s1.right) or (s0.right and s1.left) or (s0.top and s1.bottom) or (s0.bottom and s1.top)
end

--Sets an adjacent enemy's _tmp_grantsFlanking and, when writes is given, records the write
--so a cached flanking answer can make it again (see GetFlankingTokens).
local function SetGrantsFlanking(props, value, writes)
    props._tmp_grantsFlanking = value
    if writes ~= nil then
        writes[#writes+1] = { props = props, value = value }
    end
end

--actors: stand-in token charid -> the creature acting from its space. The stand-in's
--position counts; whether it can flank (and how) is the acting creature's.
local function ComputeFlankingTokens(self, tokensOverride, writes, adjacentOut, actors)
    local function Actor(enemy)
        return (actors ~= nil and actors[enemy.charid]) or enemy
    end
    local token = dmhub.LookupToken(self)
    if token == nil or (not token.valid) then
        return {}
    end

    if self:ImmuneFromFlanking() then
        return {}
    end

    --copy the override so filtering below doesn't change the caller's table.
    local adjacentEnemies = tokensOverride and { table.unpack(tokensOverride) } or GetEnemiesAdjacentToToken(token)
    if adjacentOut ~= nil then
        for _, enemy in ipairs(adjacentEnemies) do
            adjacentOut[#adjacentOut+1] = enemy.properties
        end
    end
    if #adjacentEnemies <= 1 then
        return {}
    end

    --remove any enemies that we don't have line of sight to or that can't grant flanking.
    for i = #adjacentEnemies, 1, -1 do
        local actor = Actor(adjacentEnemies[i])
        local los = adjacentEnemies[i]:GetLineOfSight(token, actor.properties:GetPierceWalls(), "basic")
        if los <= 0 or not actor.properties:CanGrantFlanking() then
            table.remove(adjacentEnemies, i)
        end
    end

    --a creature that flanks only with its summoner (a familiar) can't flank here unless its
    --summoner is one of the possible flankers too. This runs before the shortcuts below, so
    --without its summoner it also gets nothing from "flank from any direction" or granted flanking.
    local presentActors = {}
    for _, enemy in ipairs(adjacentEnemies) do
        presentActors[Actor(enemy).charid] = true
    end
    for i = #adjacentEnemies, 1, -1 do
        local actor = Actor(adjacentEnemies[i])
        if actor.properties:FlanksOnlyWithSummoner() and (actor.summonerid == nil or not presentActors[actor.summonerid]) then
            table.remove(adjacentEnemies, i)
        end
    end

    if #adjacentEnemies <= 1 then
        return {}
    end

    for _, enemy in ipairs(adjacentEnemies) do
        local allflanking = Actor(enemy).properties:FlankFromAnyDirection()
        if allflanking then
            return adjacentEnemies
        end
    end

    local granterIds = {}
    local numGranters = 0
    for _, enemy in ipairs(adjacentEnemies) do
        if Actor(enemy).properties:GrantFlankingToAllies() then
            granterIds[enemy.charid] = true
            numGranters = numGranters + 1
        end
    end

    --a creature that grants flanking to its allies can't grant it to itself, so it is marked
    --as a grantor (and then excluded by FlankedBy) only when it is the *only* grantor here.
    --If a second creature also grants flanking then that creature is an ally granting flanking
    --to this one, so neither of them is marked and both count as flankers.
    --NOTE: this deliberately writes to the live creature properties. FlankedBy and the token
    --hud read _tmp_grantsFlanking back off tokens they look up separately, so the write must
    --not be made against a copy.
    local grantedFlanking = {}
    if numGranters > 0 then
        grantedFlanking = adjacentEnemies
        for _, enemy in ipairs(adjacentEnemies) do
            if numGranters == 1 and granterIds[enemy.charid] then
                SetGrantsFlanking(Actor(enemy).properties, token.charid, writes)
            else
                SetGrantsFlanking(Actor(enemy).properties, nil, writes)
            end
        end
    end

    --Two enemies flank if the line between their centers passes through opposite sides of our space.
    local result = {}
    local targetBox = GetTokenBounds(token)
    local enemyBoxes = {}
    --actorIds[i]: id of whoever flanks from adjacentEnemies[i]'s square (usually that creature,
    --or one using an ability from its space). pairsOnlyWith[i]: id of the summoner it must pair
    --with, or nil if it can pair with anyone.
    local actorIds = {}
    local pairsOnlyWith = {}
    for i, enemy in ipairs(adjacentEnemies) do
        enemyBoxes[i] = GetTokenBounds(enemy)
        local actor = Actor(enemy)
        actorIds[i] = actor.charid
        if actor.properties:FlanksOnlyWithSummoner() then
            pairsOnlyWith[i] = actor.summonerid
        end
    end
    for i = 1, #adjacentEnemies - 1 do
        for j = i + 1, #adjacentEnemies do
            local a, b = enemyBoxes[i], enemyBoxes[j]
            local canPair = (pairsOnlyWith[i] == nil or pairsOnlyWith[i] == actorIds[j])
                and (pairsOnlyWith[j] == nil or pairsOnlyWith[j] == actorIds[i])
            if canPair and targetBox ~= nil and a ~= nil and b ~= nil and LineCrossesOppositeSides(a, b, targetBox) then
                AddTokenOnce(result, adjacentEnemies[i])
                AddTokenOnce(result, adjacentEnemies[j])
            end
        end
    end

    for _, enemy in ipairs(grantedFlanking) do
        local found = false
        for _, tok in ipairs(result) do
            if tok.charid == enemy.charid then
                found = true
                SetGrantsFlanking(Actor(enemy).properties, nil, writes)
                break
            end
        end
        if not found then
            result[#result + 1] = enemy
        end
    end

    return result
end

--One game update asks for each creature's flankers several times (its token hud twice, free
--strike banes, the "flanked" GoblinScript symbol): about 50 calls per move in a 17-creature
--combat. Positions, walls and line of sight only change with a game update, so the answer
--is kept for the rest of the update -- unless this creature or one of the adjacent enemies
--it considered has its modifiers rebuilt in the meantime (CreatureCache serials), since
--immunity and who can grant flanking come from modifiers. A call made while a creature's
--modifiers are being built always computes, so that build records the token reads it
--depends on.
--- @param tokensOverride nil|CharacterToken[] the creatures to consider instead of every adjacent enemy
--- @param actors nil|table<string, CharacterToken> a stand-in token's charid -> the creature acting from its space; needs tokensOverride
function creature:GetFlankingTokens(tokensOverride, actors)
    local top = CreatureCache.stack[#CreatureCache.stack]
    if tokensOverride ~= nil or (top ~= nil and top.creature ~= false) then
        return ComputeFlankingTokens(self, tokensOverride, nil, nil, actors)
    end

    local cache = self:try_get("_tmp_flankingCache")
    if cache ~= nil and cache.update == dmhub.ngameupdate and cache.epoch == CreatureCache.epoch then
        local valid = true
        for c, serial in pairs(cache.serials) do
            if CreatureCache.SerialOf(c) ~= serial then
                valid = false
                break
            end
        end
        if valid then
            --make the _tmp_grantsFlanking writes a fresh computation would have made.
            for _, write in ipairs(cache.writes) do
                write.props._tmp_grantsFlanking = write.value
            end
            return { table.unpack(cache.result) }
        end
    end

    local writes = {}
    local adjacent = {}
    local result = ComputeFlankingTokens(self, nil, writes, adjacent)
    --read the serials afterwards: the computation itself may rebuild modifiers.
    local serials = { [self] = CreatureCache.SerialOf(self) }
    for _, c in ipairs(adjacent) do
        serials[c] = CreatureCache.SerialOf(c)
    end
    self._tmp_flankingCache = {
        update = dmhub.ngameupdate,
        epoch = CreatureCache.epoch,
        serials = serials,
        result = result,
        writes = writes,
    }
    return { table.unpack(result) }
end

--- The token whose square a creature flanks from right now: its own, or the creature
--- whose space it is using an ability from. Pass the result to GetFlankingTokens with
--- actors = {[standIn.charid] = token}, so the creature's own flanking rules still apply.
--- @param token CharacterToken
--- @return CharacterToken
function creature.FlankingStandIn(token)
    return ActivatedAbility.ActingFromToken(token.charid) or token
end

--- True when Flanked By is true for at least one creature, so the Flanked symbol always
--- agrees with it. With no ability being used from another creature's space (the usual
--- case) this is the plain flanking check.
--- @return boolean
function creature:IsFlankedByAnyone()
    local standInByActor = ActivatedAbility.ActingFromAll()
    if next(standInByActor) == nil then
        return #self:GetFlankingTokens() > 0
    end
    local token = dmhub.LookupToken(self)
    if token == nil then
        return false
    end
    --A creature acting from another space may not be next to this one, so ask about it too.
    local candidates = GetEnemiesAdjacentToToken(token)
    for charid, _ in pairs(standInByActor) do
        local actor = dmhub.GetTokenById(charid)
        if actor ~= nil then
            AddTokenOnce(candidates, actor)
        end
    end
    local flanked = false
    for _, candidate in ipairs(candidates) do
        if self:FlankedBy(candidate) then
            flanked = true
            break
        end
    end
    --Last on purpose: puts back the grantor marks for where creatures really stand, which the token HUD's flank arrows read.
    self:GetFlankingTokens()
    return flanked
end

--A creature's cached modifiers can depend on FlankedBy, which reads who is acting from
--another creature's space. Making that part of every cache key rebuilds each creature
--once when such a cast starts and once when it ends.
CreatureCache.RegisterSignature("actingfrom", function(_token)
    return ActivatedAbility.ActingFromSignature()
end)

function creature:FlankedBy(otherToken)
    local token = dmhub.LookupToken(self)
    local flanking
    --Whose square otherToken flanks from: its own, or the creature whose space it is using an ability from.
    local flankSquare = otherToken
    --A creature using an ability as if in another creature's space flanks from that
    --space with its own flanking rules, and its own body is left out: it can't be its
    --own flanking partner.
    local actingFrom = ActivatedAbility.ActingFromToken(otherToken.charid)
    if actingFrom ~= nil and token ~= nil then
        local others = {}
        for _, enemy in ipairs(GetEnemiesAdjacentToToken(token)) do
            if enemy.charid ~= otherToken.charid then
                others[#others+1] = enemy
            end
        end
        flanking = self:GetFlankingTokens(others, {[actingFrom.charid] = otherToken})
        flankSquare = actingFrom
    else
        flanking = self:GetFlankingTokens()
    end
    for _, tok in ipairs(flanking) do
        --GetFlankingTokens returns {} when LookupToken(self) is nil, so this loop only runs with a token.
        ---@cast token -nil
        --Read _tmp_grantsFlanking from otherToken, not tok, on purpose: otherToken holds it
        --even when it flanks from another creature's space (then tok is that creature).
        if tok.charid == flankSquare.charid and otherToken.properties:try_get("_tmp_grantsFlanking", "") ~= token.charid then
            return true
        end
    end

    return false
end

function creature:CanGrantFlanking()
    return self:CanUseTriggeredAbilities() and self:CalculateNamedCustomAttribute("Cannot Grant Flanking") == 0
end

function creature:ImmuneFromFlanking()
    local flankingAttr = CustomAttribute.LookupCustomAttributeBySymbol("flankingimmunity")
    if flankingAttr == nil then
        return false
    end
    return (self:GetCustomAttribute(flankingAttr) or 0) >= 1
end

function creature:GrantFlankingToAllies()
    return self:CalculateNamedCustomAttribute("Grant Flanking to Allies") > 0
end

function creature:GetPierceWalls()
    return self:CalculateNamedCustomAttribute("Pierce Walls")
end

function creature:Echelon()
    return math.min(4, math.ceil(self:CharacterLevel() / 3))
end

creature.RegisterSymbol {
    symbol = "echelon",
    lookup = function(c)
        return c:Echelon()
    end,
    help = {
        name = "Echelon",
        type = "number",
        desc = "The creature's echelon, derived from its level: 1 (levels 1-3), 2 (4-6), 3 (7-9), 4 (10 and up). Useful for scaling values that step up once per echelon, e.g. a solo's End Effect damage of 5 * Echelon.",
        seealso = { "Level" },
    }
}

function creature:Keywords()
    return {}
end

function creature:GetNumDeathSavingThrowSuccesses()
    return 0
end

function creature:GetNumDeathSavingThrowFailures()
    return 0
end

--- @return boolean
function creature:IsDeadOrDying()
    return self:IsDead() or self:IsDying()
end

--- The stamina value at or below which this creature is dead: characters and
--- retainers die at -BloodiedThreshold, everything else (including minion squad
--- pools) at 0. IsDead/IsDying compare against this, and the stat tracking in
--- InflictDamageInstance uses it to split landed damage into damageDealt and
--- overkill.
--- @return number
function creature:KillThresholdStamina()
    return 0
end

--- @return number
function character:KillThresholdStamina()
    return -self:BloodiedThreshold()
end

--- @return number
function monster:KillThresholdStamina()
    if self:IsRetainer() then
        return -self:BloodiedThreshold()
    end
    --Monsters normally die at 0 Stamina. The "killthreshold" attribute lets a
    --monster survive below 0 (e.g. Ajax the Invincible dies only at -350, via
    --a killthreshold of 350). The default of 0 leaves every other monster
    --unchanged.
    return -self:CalculateAttribute("killthreshold", 0)
end

--- @return boolean
function creature:IsDying()
    return false
end

--- @return boolean
function monster:IsDying()
    if self:IsRetainer() then
        local hp = self:CurrentHitpoints()
        local dyingAt = self:CalculateNamedCustomAttribute("Dying Stamina") or 0
        return hp <= dyingAt and hp > self:KillThresholdStamina()
    end

    return false
end

--- @return boolean
function creature:IsDown()
    return self:IsDead()
end

--- @return boolean
function character:IsDead()
    return self:CurrentHitpoints() <= self:KillThresholdStamina()
end

--- @return boolean
function monster:IsDead()
    --Death-gated squad minions (e.g. Group Appetite trolls): the shared pool
    --reaching 0 does not kill them, so a minion only reads as dead once its
    --death is actually confirmed (director skull click or a trait trigger
    --removing it). Without this, a negative pool paints every member with the
    --dead-token overlay and gets the squad skipped in initiative, so the
    --end-of-turn death trigger could never fire.
    if self.minion and (self:CalculateNamedCustomAttribute("Gated Minion Deaths") or 0) > 0 then
        return self.minionDead
    end
    return self:CurrentHitpoints() <= self:KillThresholdStamina()
end

CustomAttribute.RegisterAttribute { id = "extraturns", text = "Extra Turns", attributeType = "number", category = "Basic Attributes" }
CustomAttribute.RegisterAttribute { id = "killthreshold", text = "Kill Threshold", attributeType = "number", category = "Basic Attributes" }

function creature:TurnsPerRound()
    return 1 + self:CalculateAttribute("extraturns", 0)
end

CustomAttribute.RegisterAttribute { id = "forcedmoveresistance", text = "Stability", attributeType = "number", category = "Forced Movement" }

--- @return number
function creature:BaseForcedMoveResistance()
    return self.stability
end

--- @return number
function creature:BaseReach()
    return self.reach
end

--- @return number
function creature:BaseWeight()
    return self.weight
end

--- @return number
function creature:Stability()
    return math.floor(math.max(0, self:CalculateAttribute("forcedmoveresistance", self:BaseForcedMoveResistance())))
end

--- True if push, pull and slide can't move this creature or object. Always true for one
--- that can't be repositioned.
--- @return boolean
function creature:CannotBeForceMoved()
    return self:CalculateNamedCustomAttribute("Cannot Be Force Moved") > 0 or self:CannotBeRepositioned()
end

--- True if nothing but a Director's drag may move this creature or object, as Rooted says
--- ("can't be moved or repositioned"). No ability teleports, swaps or otherwise relocates it,
--- its own included, and it can't be force moved either.
--- @return boolean
function creature:CannotBeRepositioned()
    return self:CalculateNamedCustomAttribute("Cannot Be Repositioned") > 0
end

--- Floats "Cannot be moved" over the token and returns true when it can't be repositioned.
--- Call it just before an ability moves a token, and stop if it returns true.
--- @param token CharacterToken
--- @return boolean
function creature.RefuseReposition(token)
    if not token.properties:CannotBeRepositioned() then
        return false
    end
    token:ModifyProperties{
        description = "Cannot be moved",
        undoable = false,
        execute = function()
            token.properties:FloatLabel("Cannot be moved", "#ff0000")
        end,
    }
    return true
end

--- If the creature can teleport. The engine asks this when a token drag begins to decide
--- whether holding Ctrl may turn the move into a teleport for a non-Director, so it must
--- count teleport granted by features (Cinder Step, Translation) as well as an innate speed.
--- A creature that can't be repositioned never gets the Ctrl-drag teleport.
--- @return boolean
function creature:CanTeleport()
    return self:GetSpeed("teleport") > 0 and not self:CannotBeRepositioned()
end

--- Whether the creature can fly up or down under its own power. False for a creature
--- that may only fly horizontally (the "Horizontal Flight Only" attribute, set by
--- the levitation from the Ghost's Spirited Away). Effects that lift or drop it
--- (rising each turn, falling when the effect ends) don't ask this.
--- @return boolean
function creature:CanFlyVertically()
    return self:CanFly() and self:CalculateNamedCustomAttribute("Horizontal Flight Only") <= 0
end

--- How many squares this creature's token is above the ground under it. In deep
--- water the ground is the water surface, and a platform deck (a bridge) the
--- creature is on or above counts as ground. 0 when standing, swimming at the
--- surface, diving or burrowing.
--- @return number
function creature:HeightAboveGround()
    local token = dmhub.LookupToken(self)
    if token == nil or not token.valid then
        return 0
    end
    local loc = token.loc
    local ground = loc.withGroundAltitude.altitude
    local platform = loc.platformAltitude
    if platform ~= nil and platform > ground and platform <= loc.altitude then
        ground = platform
    end
    return math.max(0, loc.altitude - ground)
end

--- The movement modes a player can pick in the Move drawer, in the order shown.
--- Teleport is only shown to a creature that can teleport; in it a drag teleports.
creature.selectableMoveTypes = { "walk", "fly", "swim", "burrow", "climb", "teleport" }

--- Why this creature can't switch to the given movement mode right now, or nil if
--- it can. The mode it is already in is always allowed. Walk and swim are not
--- really chosen: CurrentMoveType picks between them from the ground under the
--- token, so picking either one means "on the ground or in the water".
--- @param moveType string one of creature.selectableMoveTypes
--- @return nil|string reason player-facing text
function creature:MoveTypeUnavailableReason(moveType)
    local token = dmhub.LookupToken(self)
    if token == nil or not token.valid or moveType == self:CurrentMoveType() then
        return nil
    end

    local T = UIText.T
    local inAir = self:HeightAboveGround() > 0
    local inWater = token:GetGroundMoveType(false) == "swim"
    local belowGround = token.distanceBelowGround > 0

    if moveType == "walk" then
        if self:GetSpeed("walk") <= 0 then
            return T("movemode.reason.cannot_walk")
        elseif inAir then
            return T("movemode.reason.in_air")
        elseif inWater then
            return T("movemode.reason.in_deep_water")
        elseif belowGround then
            return T("movemode.reason.underground")
        end
    elseif moveType == "fly" then
        if not self:CanFly() then
            return T("movemode.reason.cannot_fly")
        elseif belowGround then
            return cond(inWater, T("movemode.reason.underwater"), T("movemode.reason.underground"))
        end
    elseif moveType == "swim" then
        if inAir then
            return T("movemode.reason.in_air")
        elseif not inWater then
            return T("movemode.reason.not_in_water")
        end
    elseif moveType == "burrow" then
        if not self:CanBurrow() then
            return T("movemode.reason.cannot_burrow")
        elseif inAir then
            return T("movemode.reason.in_air")
        elseif inWater then
            return T("movemode.reason.in_deep_water")
        end
    elseif moveType == "climb" then
        if not self:CanClimb() then
            return T("movemode.reason.prone")
        elseif not token.canCurrentlyClimb and not self:IsClingingToCeiling() then
            return T("movemode.reason.nothing_to_climb")
        end
    end
    --Teleport has no reason: the Move drawer hides it from a creature that can't teleport.

    return nil
end

creature.stability = 0
creature.reach = 1
creature.range = 0
creature.weight = 1
creature.creatureSize = "1M"

CustomAttribute.RegisterAttribute { id = "creaturesizewhenforcemoved", text = "Size When Force Moved", attributeType = "number", category = "Forced Movement" }

--- The effective size of this creature when it is being force moved.
--- If isKnockback is true, the data-defined "Knockback Target Size" attribute
--- is used instead; its base value formula (SizeWhenForceMoved) chains back
--- through this function, so knockback-specific size features layer on top of
--- general force-move size features.
--- @param isKnockback boolean|nil
--- @return number
function creature:CreatureSizeWhenBeingForceMoved(isKnockback)
    if isKnockback then
        local customAttr = CustomAttribute.attributeInfoByLookupSymbol["knockbacktargetsize"]
        if customAttr ~= nil then
            return self:GetCustomAttribute(customAttr)
        end
    end

    local token = dmhub.LookupToken(self)
    local size = 3
    if token ~= nil and token.valid then
        size = token.creatureSizeNumber
    else
        size = self:GetBaseCreatureSizeNumber() or size
    end

    return self:CalculateAttribute("creaturesizewhenforcemoved", size)
end

--- The effective size of this creature when it force moves another creature:
--- the pusher's side of the "Big Versus Little" rule. Uses the data-defined
--- "SizeWhenForceMoving" attribute (base value: Size) so features that
--- artificially increase size when force moving are recognized. If isKnockback
--- is true, uses "Knockback Caster Size" (base value: SizeWhenForceMoving)
--- so knockback-specific size features layer on top.
--- @param isKnockback boolean|nil
--- @return number
function creature:CreatureSizeWhenForceMoving(isKnockback)
    local attrNames = {"sizewhenforcemoving"}
    if isKnockback then
        attrNames = {"knockbackcastersize", "sizewhenforcemoving"}
    end

    for _, attrName in ipairs(attrNames) do
        local customAttr = CustomAttribute.attributeInfoByLookupSymbol[attrName]
        if customAttr ~= nil then
            return self:GetCustomAttribute(customAttr)
        end
    end

    --fallback if the compendium does not define the size attributes: raw size.
    local token = dmhub.LookupToken(self)
    if token ~= nil and token.valid then
        return token.creatureSizeNumber
    end

    return self:GetBaseCreatureSizeNumber() or 3
end

creature.RegisterSymbol {
    symbol = "sizewhenforcemoved",
    lookup = function(c)
        return c:CreatureSizeWhenBeingForceMoved()
    end,
    help = {
        name = "SizeWhenForceMoved",
        type = "number",
        desc = "The size of the creature when force moved.",
        seealso = {},
    }
}

CustomAttribute.RegisterAttribute { id = "reach", text = "Reach", attributeType = "number", category = "Combat" }
function creature:GetReach()
    return self:CalculateAttribute("reach", self:BaseReach())
end

function creature:BonusRange()
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol.bonusrange
    if customAttr ~= nil then
        return self:GetCustomAttribute(customAttr)
    end

    return 0
end

creature.RegisterSymbol {
    symbol = "aurasaffecting",
    lookup = function(c)
        local result = {}
        local token = dmhub.LookupToken(c)
        if token == nil then
            return StringSet.new {
                strings = result,
            }
        end

        local aurasTouching = token.properties:GetAurasAffecting(token) or {}
        for i, info in ipairs(aurasTouching) do
            result[#result + 1] = info.auraInstance.aura.name
        end

        return StringSet.new {
            strings = result,
        }
    end,
    help = {
        name = "Auras Affecting",
        type = "set",
        desc = "The names of auras affecting this creature.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "aurascaster",
    lookup = function(c)
        return function(auraname)
            auraname = string.lower(auraname)
            local token = dmhub.LookupToken(c)

            if token then
                local aurasTouching = token.properties:GetAurasAffecting(token) or {}
                for i, info in ipairs(aurasTouching) do
                    if string.lower(info.auraInstance.aura.name) == auraname and info.auraInstance.casterid then
                        local casterToken = dmhub.GetTokenById(info.auraInstance.casterid)
                        if casterToken ~= nil then
                            return casterToken.properties
                        end
                    end
                end
            end
            return
        end
    end,
    help = {
        name = "AurasCaster",
        type = "function",
        desc = "Given the name of an aura will return the creature that's controlling it.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "environment",
    lookup = function(c)
        local result = {}
        local token = dmhub.LookupToken(c)
        if token == nil then
            return StringSet.new{
                strings = result,
            }
        end

        --Map-markup zone auras carry the id of the Environmental Keyword they
        --were built from (see MapMarkup BuildZoneAuraInstance); resolve each
        --id to the keyword's live name. A deleted or unresolvable keyword
        --contributes nothing; multiple zones of the same keyword contribute
        --its name once.
        local keywordsTable = dmhub.GetTable("environmentalKeywords") or {}
        local seenIds = {}
        local seenNames = {}
        local aurasTouching = token.properties:GetAurasAffecting(token) or {}
        for _,info in ipairs(aurasTouching) do
            local keywordid = info.auraInstance.aura:try_get("environmentalKeywordId")
            if keywordid ~= nil and seenIds[keywordid] == nil then
                seenIds[keywordid] = true
                local keyword = keywordsTable[keywordid]
                if keyword ~= nil and (not keyword:try_get("hidden", false)) then
                    local name = keyword.name
                    if name ~= nil and seenNames[string.lower(name)] == nil then
                        seenNames[string.lower(name)] = true
                        result[#result + 1] = name
                    end
                end
            end
        end

        return StringSet.new{
            strings = result,
        }
    end,
    help = {
        name = "Environment",
        type = "set",
        desc = "The names of the Environmental Keywords of the map zones the creature is currently inside. Zone display names do not matter; the underlying keyword's name is what appears in the set.",
        seealso = {"Auras Affecting"},
        examples = {"Environment has \"Darkness\"", "target.Environment has \"Darkness\""},
    }
}

creature.RegisterSymbol {
    symbol = "reach",
    lookup = function(c)
        return c:GetReach()
    end,
    help = {
        name = "Reach",
        type = "number",
        desc = "The reach of the creature.",
        seealso = {},
    }
}

CustomAttribute.RegisterAttribute { id = "weight", text = "Weight", attributeType = "number", category = "Basic Attributes" }

creature.RegisterSymbol {
    symbol = "weight",
    lookup = function(c)
        return c:GetWeight()
    end,
    help = {
        name = "Weight",
        type = "number",
        desc = "The weight of the creature.",
        seealso = {},
    }
}

function creature:GetWeight()
    return self:CalculateAttribute("weight", self:BaseWeight())
end

function creature:GrappleTN()
    return 7 + self:CalculateAttribute("mgt", 0)
end

function creature:BloodiedThreshold()
    return self:CalculateNamedCustomAttribute("dying value") or math.floor(self:MaxHitpoints() / 2)
end

CustomAttribute.RegisterAttribute { id = "recoveryvalue", text = "Recovery Value", attributeType = "number", category = "Basic Attributes" }

creature.RegisterSymbol {
    symbol = "recoveryvalue",
    lookup = function(c)
        return c:RecoveryAmount()
    end,
    help = {
        name = "Recovery Value",
        type = "number",
        desc = "The Recovery Value of the creature.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "stamina",
    lookup = function(c)
        return c:CurrentHitpoints()
    end,
    help = {
        name = "Stamina",
        type = "number",
        desc = "The Stamina of the creature.",
        seealso = { "Maximum Stamina", "Recovery Value" },
    }
}

creature.RegisterSymbol {
    symbol = "maximumstamina",
    lookup = function(c)
        return c:MaxHitpoints()
    end,
    help = {
        name = "Maximum Stamina",
        type = "number",
        desc = "The Maximum Stamina of the creature.",
        seealso = { "Stamina", "Recovery Value" },
    }
}

--- The Recovery Value before "recoveryvalue" modifiers: a third of maximum Stamina.
--- Use this wherever the base value is needed instead of repeating the calculation.
--- @return number
function creature:BaseRecoveryValue()
    if not mod.unloaded then
        for _, hookSet in pairs(CreatureHooks) do
            if hookSet.baseRecoveryValue ~= nil then
                local hookValue = hookSet.baseRecoveryValue(self)
                if hookValue ~= nil then
                    return hookValue
                end
            end
        end
    end
    return math.floor(self:MaxHitpoints() / 3)
end

function creature:RecoveryAmount()
    local baseValue = self:BaseRecoveryValue()
    return self:CalculateAttribute("recoveryvalue", baseValue)
end

function creature.ResistanceEntries(self)
    local entries = self:CalculateResistances()
    if #entries <= 0 then
        return {}
    end

    -- Build a canonical key for an entry based on damageType and keywords.
    local function entryKey(entry)
        local parts = {entry:try_get("damageType", "all")}
        local kws = entry:try_get("keywords")
        if kws ~= nil then
            local sorted = {}
            for kw, _ in pairs(kws) do
                sorted[#sorted+1] = kw
            end
            table.sort(sorted)
            for _, kw in ipairs(sorted) do
                parts[#parts+1] = kw
            end
        end
        return table.concat(parts, "|")
    end

    -- For non-stacking entries, keep only the best per (damageType, keywords) group:
    -- highest immunity (max dr >= 0) and worst weakness (min dr < 0) tracked separately.
    local stackingEntries = {}
    -- nonStacking maps key -> {immunity = entry or nil, weakness = entry or nil}
    local nonStacking = {}

    for _, entry in ipairs(entries) do
        if entry.apply == 'Damage Reduction' then
            if entry:try_get("stacks", false) then
                stackingEntries[#stackingEntries+1] = entry
            else
                local key = entryKey(entry)
                local dr = entry:try_get("dr", 0)
                if nonStacking[key] == nil then
                    nonStacking[key] = {}
                end
                local group = nonStacking[key]
                if dr >= 0 then
                    if group.immunity == nil or dr > group.immunity:try_get("dr", 0) then
                        group.immunity = entry
                    end
                else
                    if group.weakness == nil or dr < group.weakness:try_get("dr", 0) then
                        group.weakness = entry
                    end
                end
            end
        end
    end

    -- Collect all entries to format: stacking first, then best non-stacking.
    local toFormat = {}
    for _, entry in ipairs(stackingEntries) do
        toFormat[#toFormat+1] = entry
    end
    for _, group in pairs(nonStacking) do
        if group.immunity ~= nil then
            toFormat[#toFormat+1] = group.immunity
        end
        if group.weakness ~= nil then
            toFormat[#toFormat+1] = group.weakness
        end
    end

    local items = {}
    for _, entry in ipairs(toFormat) do
        local keywordDescription = "Damage"

        if entry:try_get("keywords") ~= nil then
            for keyword, _ in pairs(entry.keywords) do
                local canonical = ActivatedAbility.CanonicalKeyword(keyword)
                if keywordDescription == "Damage" then
                    keywordDescription = canonical
                else
                    keywordDescription = keywordDescription .. "/" .. canonical
                end
            end
        end

        local damageTypeDescription = ""

        if entry:has_key("damageType") and string.lower(entry.damageType) ~= "all" then
            damageTypeDescription = entry.damageType .. " "
        end

        --upper case the first character of damage type description.
        if damageTypeDescription ~= "" then
            damageTypeDescription = string.upper(string.sub(damageTypeDescription, 1, 1)) ..
                string.sub(damageTypeDescription, 2)
        end

        items[#items + 1] = {
            text = string.format("%s%s %s %d.", damageTypeDescription, keywordDescription,
                cond(entry:try_get("dr", 0) < 0, "weakness", "immunity"), math.abs(entry:try_get("dr", 0))),
            entry = entry,
        }
    end

    return items
end

function creature.ResistanceDescription(self)
    local result = ""
    for _, entry in ipairs(self:ResistanceEntries()) do
        if result ~= "" then
            result = result .. "\n"
        end
        result = result .. entry.text
    end

    return result
end

function creature:AbilityCategorySingular(abilityCategory)
    return abilityCategory
end

function character:AbilityCategorySingular(abilityCategory)
    if abilityCategory == "Basic Attack" then
        return "Free Strike"
    end

    return abilityCategory
end

function creature:AbilityCategoryPlural(abilityCategory)
    return abilityCategory
end

function character:AbilityCategoryPlural(abilityCategory)
    if abilityCategory == "Basic Attack" then
        return "Free Strikes"
    end

    if abilityCategory == "Ability" then
        return "Abilities"
    end

    local classes = self:GetClassesAndSubClasses()
    if #classes > 0 then
        local entry = classes[1].class:try_get("abilityCategoryNames", {})[abilityCategory]
        if entry ~= nil then
            return entry.plural or abilityCategory
        end
    end

    return abilityCategory
end

function creature:GetResourceName(resourceid)
    if resourceid == CharacterResource.heroicResourceId then
        return self:GetHeroicResourceName()
    end

    local resourceTable = dmhub.GetTable("characterResources") or {}
    local resource = resourceTable[resourceid]
    return resource.name
end

function character:GetClass()
    local classes = self:try_get("classes")
    if classes == nil or #classes == 0 then
        return nil
    end

    local classesTable = dmhub.GetTable('classes')
    return classesTable[classes[1].classId]
end

function creature:GetSubclasses()
    return {}
end

function character:GetSubclasses()
    local result = {}
    local classes = self:GetClassesAndSubClasses()
    for i, entry in ipairs(classes) do
        if entry.class.isSubclass then
            result[#result + 1] = entry.class
        end
    end

    return result
end

function creature:GetHeroicResourceName()
    return "Heroic Resource"
end

function monster:GetHeroicResourceName()
    local summonerToken = self:GetHeroicResourceSharingSummonerToken()
    if summonerToken ~= nil then
        return summonerToken.properties:GetHeroicResourceName()
    end
    return "Malice"
end

function character:GetHeroicResourceName()
    local classInfo = self:GetClass()
    if classInfo ~= nil then
        return classInfo.heroicResourceName
    end

    return "Heroic Resource"
end

function creature:GetEpicResourceName()
    return "Epic Resource"
end

function character:GetEpicResourceName()
    local classInfo = self:GetClass()
    if classInfo ~= nil then
        return classInfo.epicResourceName
    end

    return "Epic Resource"
end

function creature:GetHeroicOrMaliceId()
    return CharacterResource.heroicResourceId
end

function character:GetHeroicOrMaliceId()
    return CharacterResource.heroicResourceId
end

function monster:GetHeroicOrMaliceId()
    --A summon sharing its summoner's heroic resource pays costs in that
    --resource, not Malice (same treatment as AnimalCompanion).
    if self:GetHeroicResourceSharingSummonerToken() ~= nil then
        return CharacterResource.heroicResourceId
    end
    return CharacterResource.maliceResourceId
end

function creature:IsHero()
    return false
end

function character:IsHero()
    return true
end

--Heroes can never have a characteristic above 5. Capping the final value means the
--order level-up modifiers apply in can't push a score past it. A Director override still wins.
creature.heroCharacteristicMax = 5

local g_baseGetAttribute = creature.GetAttribute

--- @param attrid string
--- @return CharacterAttribute
function creature:GetAttribute(attrid)
    local result = g_baseGetAttribute(self, attrid)
    if self:HeroCharacteristicIsCapped(attrid, result.baseValue) then
        result.baseValue = creature.heroCharacteristicMax
    end
    return result
end

--- True if this hero's characteristic is over the cap and will be clamped to it.
--- @param attrid string
--- @param value number The value before capping
--- @return boolean
function creature:HeroCharacteristicIsCapped(attrid, value)
    if value <= creature.heroCharacteristicMax or not self:IsHero() or creature.attributesInfo[attrid] == nil then
        return false
    end
    local attrOverride = self:try_get("attributesOverride")
    return attrOverride == nil or attrOverride[attrid] == nil
end

function creature:IsStrained()
    return self:CalculateNamedCustomAttribute("Strained") > 0
end

--We modify the important GetActivatedAbilities function.
--options:
--  excludeGlobal: no global modifiers.
--  bindCaster: make sure the abilities all have _tmp_boundCaster set so they can resolve who their caster is.
--  allLoadouts: get abilities from all loadouts, not just the equipped loadout.
--  characterSheet: is getting for display on character sheets.
--  manualTriggers: gets the manual version of triggered abilities.
--
--An important property is that innate abilities are not clones unless bindCaster is true. This allows the character sheet
--and other parts of the app to modify the innate abilities to update the creature.
--Kept on the global table so reloading only this file keeps the keywords modules added.
g_companionExcludeKeywords = rawget(_G, "g_companionExcludeKeywords") or { "Companion" }
local g_defaultExcludeKeywords = g_companionExcludeKeywords

--- Reserve an ability keyword for a companion. Every creature drops abilities with
--- it by default, as it does "Companion" ones; the companion type that uses them
--- passes its own excludeKeywords, built with creature.OtherCompanionKeywords so it
--- still drops the other kinds' keywords (see AnimalCompanion:GetActivatedAbilities).
--- @param keyword string
function creature.AddCompanionKeyword(keyword)
    if not table.contains(g_defaultExcludeKeywords, keyword) then
        g_defaultExcludeKeywords[#g_defaultExcludeKeywords + 1] = keyword
    end
end

--- The reserved keywords a companion leaves out of the abilities it takes from its
--- hero: every one except its own. A companion type passes this (plus any keywords
--- of its own to drop) as excludeKeywords, so another kind's abilities don't reach it.
--- @param ownKeywords string[] the reserved keywords this companion uses
--- @return string[]
function creature.OtherCompanionKeywords(ownKeywords)
    local result = {}
    for _, keyword in ipairs(g_defaultExcludeKeywords) do
        if not table.contains(ownKeywords, keyword) then
            result[#result + 1] = keyword
        end
    end
    return result
end

--- True when the ability carries any companion-reserved keyword (see creature.AddCompanionKeyword).
--- @return boolean
function ActivatedAbility:HasCompanionKeyword()
    if not self:has_key("keywords") then
        return false
    end
    for _, keyword in ipairs(g_defaultExcludeKeywords) do
        if self:HasKeyword(keyword) then
            return true
        end
    end
    return false
end

--Hook called by ActivatedAbilityInvokeAbilityBehavior on the invoker creature
--right before a custom invoked ability is cast. Lets per-creature subclasses
--apply the same post-processing they'd do in GetActivatedAbilities (e.g. the
--companion melee bonus that AnimalCompanion adds outside the modifier pipeline).
--Default: no-op. Returns the (possibly modified) ability.
function creature:PostProcessInvokedAbility(ability)
    return ability
end

--Once-per-session flag so a persistent bad trigger doesn't flood the cloud
--error log: the action bar re-runs GetActivatedAbilities on every refresh.
local g_reportedManualTriggerError = false
local g_reportedBadConsumableError = false

function creature:GetActivatedAbilities(options)
    options = options or {}

    local excludeKeywords = options.excludeKeywords or g_defaultExcludeKeywords

    local result = {}

    ---@type creature|nil
    local boundCaster = self
    if not options.bindCaster then
        boundCaster = nil
    end

    self:FillMonsterActivatedAbilities(options, result)

    --options.excludeKitAbilities lets a derived caller skip the kit's signature
    --abilities when pulling abilities from this creature -- e.g. an animal
    --companion deriving abilities from its beastheart summoner doesn't take
    --the kit's signature ability with it.
    local kit = (not options.excludeKitAbilities) and self:Kit() or nil
    if kit ~= nil then
        for _, a in ipairs(kit:SignatureAbilities()) do
            local ability = a:MakeTemporaryClone()
            if options.bindCaster and (not options.characterSheet) then
                ability._tmp_boundCaster = self
            end
            result[#result + 1] = ability
        end
    end

    --Retainers can't use abilities or effects that require Malice, so their
    --malice-cost innate abilities are suppressed here rather than deleted
    --from the creature (converting back restores them).
    local suppressMalice = self:IsRetainer()
    for i, a in ipairs(self.innateActivatedAbilities) do
        if not (suppressMalice and a.resourceCost == CharacterResource.maliceResourceId) then
            local ability = a:MakeTemporaryClone()
            if options.bindCaster and (not options.characterSheet) then
                ability._tmp_boundCaster = self
            end
            result[#result + 1] = ability
        end
    end

    local modifiers = self:GetActiveModifiers()

    for i, mod in ipairs(modifiers) do
        if (not mod._global) or (not options.excludeGlobal) then
            mod.mod:FillActivatedAbilities(mod, self, result)
        end
    end

    if self:has_key("ongoingEffects") then
        for i, cond in ipairs(self.ongoingEffects) do
            if cond:try_get('_tmp_endAbility') ~= nil and not cond:Expired() then
                result[#result + 1] = cond._tmp_endAbility
            elseif cond:try_get("stolenAbility") ~= nil and not cond:Expired() then
                result[#result + 1] = cond.stolenAbility
            end
        end
    end

    --for i, aura in ipairs(self:try_get("auras", {})) do
        --aura:FillActivatedAbilities(self, result)
    --end

    if options.manualTriggers then
        local triggeredAbilities = self:GetTriggeredAbilities()
        for i, trigger in ipairs(triggeredAbilities) do
            --Per-entry isolation: GenerateManualVersion executes authored
            --trigger data, so one malformed trigger must drop only itself,
            --not abort the whole ability list (which kills the action bar).
            local ok, ability = pcall(function()
                if trigger.ability.typeName == "ActivatedAbility" then
                    local a = DeepCopy(trigger.ability)
                    a._tmp_temporaryClone = true
                    return a
                elseif trigger.ability:try_get("hasManualVersion", false) and not trigger.ability:IsLocalOnly() then
                    return trigger.ability:GenerateManualVersion()
                end
                return nil
            end)
            if ok then
                result[#result + 1] = ability
            elseif not g_reportedManualTriggerError then
                g_reportedManualTriggerError = true
                dmhub.CloudError(string.format("GetActivatedAbilities: dropping manual trigger that failed to generate: %s", tostring(ability)))
            end
        end
    end

    --lookup any objects existing with affinity to our character (e.g. auras we control) and see if they provide us with abilities.
    local charid = dmhub.LookupTokenId(self)
    if charid ~= nil then
        local objects = game.GetObjectsWithAffinityToCharacter(charid)
        for _, obj in ipairs(objects) do
            for _, entry in ipairs(obj.attachedRulesObjects) do
                entry:FillActivatedAbilities(self, result)
            end
        end

        --Abilities granted by dynamic terrain objects we are adjacent to (a
        --Field Ballista's Deactivate). Not on the character sheet, which lists
        --the creature's own abilities.
        if not options.characterSheet then
            for _, ability in ipairs(ActivatedAbility.GetGrantedAbilities(dmhub.GetTokenById(charid))) do
                result[#result + 1] = ability
            end
            local dropToGround = ActivatedAbility.GetDropToGroundAbility(dmhub.GetTokenById(charid))
            if dropToGround ~= nil then
                result[#result + 1] = dropToGround
            end
        end
    end

    local gearTable = dmhub.GetTable('tbl_Gear')
    for k, info in pairs(self:try_get('inventory', {})) do
        local itemInfo = gearTable[k]
        -- The type check guards against bad import data leaving `consumable` as
        -- a boolean flag instead of an embedded ActivatedAbility; one malformed
        -- item must not error out GetActivatedAbilities for the whole creature.
        local consumableAbility = nil
        if itemInfo ~= nil then
            consumableAbility = itemInfo:try_get("consumable")
            if consumableAbility ~= nil and type(consumableAbility) ~= "table" then
                if not g_reportedBadConsumableError then
                    g_reportedBadConsumableError = true
                    dmhub.CloudError(string.format("GetActivatedAbilities: gear item %s has a %s in its consumable field instead of an ActivatedAbility; skipping it.", tostring(k), type(consumableAbility)))
                end
                consumableAbility = nil
            end
        end
        if consumableAbility ~= nil then
            local ability = consumableAbility:MakeTemporaryClone()
            ability._tmp_boundCaster = self
            result[#result + 1] = ability
        end
    end

    local hasMeleeAndRanged = false

    local reach = self:GetReach()

    --reach of greater than 1 modifies melee abilities to have a bonus to their range.
    if (reach or 0) > 1 and (not options.characterSheet) then
        for i = 1, #result do
            local ability = result[i]
            if ability:HasKeyword("Melee") then
                ability = ability:MakeTemporaryClone()
                result[i] = ability
                ability.rangeBonusFromReach = reach - 1
            end
        end
    end

    --all abilities should be temporary clones.
    for i=1,#result do
        local ability = result[i]
        if not rawget(ability, "_tmp_temporaryClone") then
            ability = ability:MakeTemporaryClone()
            result[i] = ability
        end
    end

    --split out into melee and ranged abilities.
    if not options.characterSheet then
        for i = 1, #result do
            local ability = result[i]:BifurcateIntoMeleeAndRanged(self)
            result[i] = ability
        end
    end


    --let our modifiers modify the abilities we are returning.
    --options.excludeKitModifications skips the kitmodifyability step. Used by
    --the companion when it pulls abilities from its summoner -- the companion
    --doesn't get the kit's full bonus pile, only a chosen melee-damage bonus
    --that gets applied on the companion side instead.
    --Only the modifiers that can change an ability run (CharacterModifier.AbilityModifiers):
    --for a hero that is 1-3 of ~100, and calling the rest on every ability cost more than
    --cloning the abilities did.
    local abilityModifiers = CharacterModifier.AbilityModifiers(modifiers, options.excludeKitModifications)
    local j = 1
    local nitems = #result
    for i = 1, #result do
        local ability = result[i]
        if ability._tmp_temporaryClone or (not options.characterSheet) then
            for _, mod in ipairs(abilityModifiers) do
                ability = mod.mod:ModifyAbility(mod, self, ability)
                if ability == nil then
                    break
                end

                local variations = ability:GetVariations()
                if variations ~= nil then
                    for v = 1, #variations do
                        mod.mod:ModifyAbility(mod, self, variations[v])
                    end
                end
            end
        end

        if ability ~= nil then
            result[j] = ability
            j = j + 1
        end
    end

    while j <= nitems do
        result[j] = nil
        j = j + 1
    end

    local j = 1
    while j <= #result do
        local exclude = false
        local ability = result[j]
        if ability:has_key("keywords") then
            for _, keyword in ipairs(excludeKeywords) do
                if ability:HasKeyword(keyword) then
                    exclude = true
                    break
                end
            end
        end

        if exclude then
            table.remove(result, j)
        else
            j = j + 1
        end
    end

    --a Double Strike used on one target this turn offers its free second strike.
    if not options.characterSheet then
        self:AddFinishLaterAbilities(result)
    end

    return result
end

function character:GetClass()
    local classes = self:try_get("classes")
    if classes == nil or #classes == 0 then
        return nil
    end


    local classesTable = dmhub.GetTable(Class.tableName)
    return classesTable[classes[1].classid]
end

function character:BaseHitpoints()
    local c = self:GetClass()
    if c == nil then
        return 1
    end

    return ExecuteGoblinScript(c.hitpointsCalculation, self:LookupSymbol {}, 1, "Base hitpoints")
end

--Writhing Envelopment (and similar effects): a creature carrying the
--"Cannot Save Against Other Effects" custom attribute can't roll saving throws
--to end any other condition or ongoing effect. Rather than prompting for a roll
--that would just be wasted, the creature protests via a speech bubble and the
--save is skipped. Returns true when the save should be suppressed.
local function SuppressSaveAgainstOtherEffects(self)
    if (self:CalculateNamedCustomAttribute("Cannot Save Against Other Effects") or 0) <= 0 then
        return false
    end

    local token = dmhub.LookupToken(self)
    if token ~= nil and token.valid then
        token:ModifyProperties{
            description = "Cannot Save",
            undoable = false,
            execute = function()
                self:CharacterSpeech{
                    text = "I can't make Saving Throws while grabbed this way!",
                    --rules feedback, so in a language the heroes share
                    langid = self:LanguageForHeroes(),
                }
            end,
        }
    end

    return true
end

function creature:RollOngoingEffectSave(id, abilityOptions)
    abilityOptions = abilityOptions or {}
    abilityOptions.symbols = abilityOptions.symbols or {}

    local ongoingEffects = self:try_get("ongoingEffects", {})
    local index = nil
    local instance = nil

    for i, effect in ipairs(ongoingEffects) do
        if effect.id == id then
            index = i
            instance = effect
            break
        end
    end

    if index == nil then
        return
    end
    --instance is set together with index.
    ---@cast instance -nil

    if SuppressSaveAgainstOtherEffects(self) then
        return
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    local t = dmhub.GetTable(CharacterOngoingEffect.tableName)
    local ongoingEffectEntry = t[instance.ongoingEffectid]
    if ongoingEffectEntry == nil then
        return
    end

    local abilityTemplate = MCDMUtils.GetStandardAbility("Save vs Ongoing Effect")
    if abilityTemplate == nil then
        printf("RollOngoingEffectSave: unknown standard ability: Save vs Ongoing Effect")
        return
    end
    local ability = abilityTemplate:MakeTemporaryClone()
    MCDMUtils.DeepReplace(ability, "<<condition>>", ongoingEffectEntry.name)
    for _, behavior in ipairs(ability.behaviors) do
        if behavior:has_key("ongoingEffect") then
            behavior.ongoingEffect = instance.ongoingEffectid
        end
    end

    ability:Cast(token, { { token = token } }, abilityOptions)
end

--Local cache for pooled squad saves. Tracks the state of the first save roll
--a squad made for a given (squad, condition) pair during a given initiative round.
--Key format: squadName .. "|" .. condid .. "|" .. roundId.
--Values:
--  "pending" - a save is in-flight (dialog open / coroutine running); additional
--              squad-mate save calls should bail out without opening a second dialog.
--  "purged"  - the in-flight save succeeded; the condition was propagated to
--              squad mates, subsequent calls just early-return.
--  "held"    - the in-flight save failed; subsequent calls early-return without
--              rolling again this round.
--Per the "Minion Squad Saves" rule: once any squad mate rolls a save, subsequent
--squad mates read the cached outcome instead of rolling their own.
local g_squadSaveOutcomes = {}

local function squadSaveCacheKey(squadName, condid, roundId)
    return string.format("%s|%s|%s", squadName, condid, tostring(roundId))
end

--Returns the active initiative round id, or nil if combat isn't running.
local function activeRoundId()
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then return nil end
    return q:GetRoundId()
end

--Purges a save-ends condition on a minion without rolling (used when the squad's
--pooled save already succeeded this round and the result is being propagated).
local function purgeSaveEndsCondition(creatureSelf, condid, description)
    local entry = creatureSelf:try_get("inflictedConditions", {})[condid]
    if entry == nil or entry.duration == "eoe" or entry.duration == "eot" then
        return
    end
    local token = dmhub.LookupToken(creatureSelf)
    if token == nil then return end
    token:ModifyProperties{
        description = description,
        execute = function()
            creatureSelf:InflictCondition(condid, { purge = true })
        end,
    }
end

function creature:RollConditionSave(condid, abilityOptions)
    abilityOptions = abilityOptions or {}
    abilityOptions.symbols = abilityOptions.symbols or {}

    local entry = self:try_get("inflictedConditions", {})[condid]
    if entry == nil or entry.duration == "eoe" then
        return
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    if entry.duration == "eot" then
        token:ModifyProperties {
            description = "Purge condition",
            execute = function()
                self:InflictCondition(condid, { purge = true })
            end,
        }
        return
    end

    if SuppressSaveAgainstOtherEffects(self) then
        return
    end

    --"Minion Squad Saves" rule: pool save rolls across the squad so only the first save
    --per (squad, condition) per round is actually rolled.
    local squadSaveKey = nil
    if self.minion and (self:CalculateNamedCustomAttribute("Minion Squad Saves") or 0) > 0 then
        local squadName = self:MinionSquad()
        local roundId = activeRoundId()
        if squadName ~= nil and roundId ~= nil then
            squadSaveKey = squadSaveCacheKey(squadName, condid, roundId)
            local outcome = g_squadSaveOutcomes[squadSaveKey]
            if outcome == "pending" then
                --Another squad mate's save is already in pending this round; do not open
                --a second roll dialog.
            elseif outcome == "purged" then
                --Squad already saved successfully this round, now purge.
                purgeSaveEndsCondition(self, condid, "Squad save purge")
                return
            elseif outcome == "held" then
                --Squad already failed this round; no further rolls.
                return
            end
        end
    end

    local conditionTable = dmhub.GetTable(CharacterCondition.tableName)
    local conditionInfo = conditionTable[condid]
    local abilityTemplate = MCDMUtils.GetStandardAbility("Save")
    if abilityTemplate == nil then
        printf("RollConditionSave: unknown standard ability: Save")
        return
    end
    local ability = abilityTemplate:MakeTemporaryClone()
    MCDMUtils.DeepReplace(ability, "<<condition>>", conditionInfo.name)

    --this is from when saves could be associated with an ability.
    --MCDMUtils.DeepReplace(ability, "<<attribute>>", entry.duration)

    if squadSaveKey ~= nil then
        g_squadSaveOutcomes[squadSaveKey] = "pending"

        --After the save resolves, transition "pending" to "purged" or "held". 
        abilityOptions.OnFinishCastHandlers = abilityOptions.OnFinishCastHandlers or {}
        local savingSelf = self
        local cacheKey = squadSaveKey
        local savedSquadName = savingSelf:MinionSquad()
        local savedCondid = condid
        abilityOptions.OnFinishCastHandlers[#abilityOptions.OnFinishCastHandlers + 1] = function(_, _, finishOptions)
            if finishOptions ~= nil and (finishOptions.abort or finishOptions.atexit) then
                --Cast didn't complete a real resolution; don't lock the squad out.
                g_squadSaveOutcomes[cacheKey] = nil
                return
            end
            local entryAfter = savingSelf:try_get("inflictedConditions", {})[savedCondid]
            if entryAfter == nil then
                g_squadSaveOutcomes[cacheKey] = "purged"
                local squadInfo = savedSquadName ~= nil
                    and creature.GetMinionSquadInfoForNamedSquad(savedSquadName)
                    or nil
                if squadInfo ~= nil and squadInfo.tokens ~= nil then
                    for _, tok in ipairs(squadInfo.tokens) do
                        if tok ~= nil and tok.valid and tok.properties ~= nil and tok.properties ~= savingSelf then
                            purgeSaveEndsCondition(tok.properties, savedCondid, "Squad save propagate purge")
                        end
                    end
                end
            else
                g_squadSaveOutcomes[cacheKey] = "held"
            end
        end
    end

    ability:Cast(token, { { token = token } }, abilityOptions)
end

--True if this creature is immune to the Concealment condition, so nothing
--(concealing zones, auras, terrain, invisibility) makes it concealed.
--modifiers: optional modifier list to read immunities from instead of
--GetActiveModifiers. GetActiveModifiersExcludingAuras passes the list it is
--still building, because calling GetActiveModifiers there would recurse.
--- @param modifiers nil|table
--- @return boolean
function creature:IsImmuneToConcealment(modifiers)
    local condition = CharacterCondition.conditionsByName["concealment"]
    if condition == nil then
        return false
    end

    if modifiers == nil then
        return self:GetConditionImmunities()[condition.id] and true or false
    end

    local innate = rawget(self, "innateConditionImmunities")
    if innate ~= nil and innate[condition.id] then
        return true
    end

    local immunities = {}
    for _,mod in ipairs(modifiers) do
        mod.mod:FillConditionImmunities(mod, self, immunities)
    end
    return immunities[condition.id] and true or false
end

--True if the creature has the Concealment condition itself: from an ongoing
--effect (e.g. a Concealment Potion), a direct infliction, or a modifier that
--bestows it (e.g. the grilp's Shifting Camouflage). The condition carries no
--rules of its own; it counts toward "Concealed", and the Concealment global
--rule mod gives the bane. Callers check immunity separately.
--- @return boolean
function creature:HasConcealmentCondition()
    local condition = CharacterCondition.conditionsByName["concealment"]
    return condition ~= nil and self:HasCondition(condition.id) ~= false
end

--True if the creature has concealment: it stands where the map grants it
--(zones, auras, terrain) or has the Concealment condition, and is not immune.
--Invisibility is not checked here; it marks _tmp_concealed from OnTokenRefresh.
function creature:IsConcealed()
    local token = dmhub.LookupToken(self)
    return token ~= nil and (token.hasConcealment or self:HasConcealmentCondition()) and not self:IsImmuneToConcealment()
end

creature.RegisterSymbol {
    symbol = "concealed",
    lookup = function(c)
        return c:try_get("_tmp_concealed")
    end,
    help = {
        name = "Concealed",
        type = "boolean",
        desc = "True if the creature has concealment: it is in a concealing area, is invisible, or has the Concealment condition.",
    }
}

--The living enemy tokens relevant to this creature: every token on the map
--that is not friendly to this creature's token and is not dead. Friendliness
--uses token:IsFriend, which consults the initiative queue when an encounter
--is running and otherwise falls back to party allegiance. When an
--initiative encounter is active (an unhidden initiative queue exists), only
--enemies participating in the initiative queue count; out of combat, all
--enemy tokens on the current map count. Neutral (non-friendly) tokens count
--as enemies, matching the Monster AI's combatant enumeration.
function creature:GetRelevantEnemyTokens()
    local token = dmhub.LookupToken(self)
    --floorid is nil when the wrapper has no token on the loaded map. A
    --compendium/bestiary stat block still yields a "valid" token wrapper, but
    --it has no map presence, so no enemy on the map is relevant to it.
    if token == nil or not token.valid or token.floorid == nil then
        return {}
    end

    local q = dmhub.initiativeQueue
    local combatActive = q ~= nil and (not q.hidden)

    local result = {}
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.properties ~= nil and tok.charid ~= token.charid
                and (not tok.properties:IsDead())
                and (not token:IsFriend(tok)) then
            local include = true
            if combatActive then
                --combatActive is only true when q is non-nil.
                ---@cast q -nil
                local initiativeid = InitiativeQueue.GetInitiativeId(tok)
                include = initiativeid ~= nil and q.entries[initiativeid] ~= nil
            end
            if include then
                result[#result+1] = tok
            end
        end
    end

    return result
end

--How long (seconds) a computed cover-from-enemies result stays fresh. These
--symbols are evaluated by action-bar and tooltip refreshes, so the O(enemies)
--cover raycasts are cached per-creature in a transient _tmp_ field rather
--than recomputed every UI frame.
local g_coverFromEnemiesCacheSeconds = 0.5

--Computes whether this creature has cover from all/any relevant enemies.
--Returns a table {all = boolean, any = boolean}. "all" is vacuously true and
--"any" false when there are no relevant enemies. An enemy grants cover when
--dmhub.GetCoverInfo(enemyToken, selfToken, pierce) is non-nil (nil means no
--cover); the observing enemy is the attacker, and pierce follows the
--RuleUtils.HasLineOfEffect idiom of using the attacker's PierceWalls.
--Pass fresh = true to skip the cache, e.g. right after the creature moved.
function creature:CalculateCoverFromEnemies(fresh)
    local now = dmhub.Time()
    local cached = self:try_get("_tmp_coverFromEnemies")
    if (not fresh) and cached ~= nil and (now - cached.time) < g_coverFromEnemiesCacheSeconds then
        return cached
    end

    local result = { time = now, all = true, any = false }

    --The "Has Cover" custom attribute (granted by traits like Iron Barricade)
    --means the creature counts as having cover from everyone. It is folded in
    --here rather than referenced in formulas because "has" is a reserved
    --GoblinScript operator, making the attribute's name unparseable in a
    --formula with its natural spacing.
    if (self:CalculateNamedCustomAttribute("Has Cover") or 0) > 0 then
        result.any = true
        self._tmp_coverFromEnemies = result
        return result
    end

    local token = dmhub.LookupToken(self)
    --Requires a token on the loaded map: dmhub.GetCoverInfo raycasts between
    --two scene tokens and hard-crashes on one that has none. A compendium
    --stat block (e.g. rendering an ability tooltip on its sheet) reports
    --valid = true but has no map token; floorid is nil in exactly that case.
    if token ~= nil and token.valid and token.floorid ~= nil then
        for _,enemyTok in ipairs(self:GetRelevantEnemyTokens()) do
            local pierce = 0
            if enemyTok.properties ~= nil then
                pierce = enemyTok.properties:GetPierceWalls()
            end
            --favorTarget = true: hider-favoring bias -- any sampled sightline the enemy
            --has that clips an obstruction counts as the hider being behind cover.
            local coverInfo = dmhub.GetCoverInfo(enemyTok, token, pierce, true)
            if coverInfo ~= nil then
                result.any = true
            else
                result.all = false
            end
        end
    end

    self._tmp_coverFromEnemies = result
    return result
end

--NOTE: these symbol names deliberately avoid the word "has" -- "has" is a
--reserved (case-insensitive) GoblinScript operator, so a symbol name starting
--with it can never be referenced with natural spacing in a formula.
creature.RegisterSymbol {
    symbol = "coverfromallenemies",
    lookup = function(c)
        return c:CalculateCoverFromEnemies().all
    end,
    help = {
        name = "Cover From All Enemies",
        type = "boolean",
        desc = "True if every living enemy has cover to this creature (in combat, only enemies in the initiative queue count; out of combat, all enemy tokens on the map count), or if the creature has the Has Cover custom attribute. Vacuously true when there are no relevant enemies.",
        seealso = {"Cover From Any Enemy", "Concealed"},
        examples = {"Concealed or Cover From All Enemies"},
    }
}

creature.RegisterSymbol {
    symbol = "coverfromanyenemy",
    lookup = function(c)
        return c:CalculateCoverFromEnemies().any
    end,
    help = {
        name = "Cover From Any Enemy",
        type = "boolean",
        desc = "True if at least one living enemy has cover to this creature (in combat, only enemies in the initiative queue count; out of combat, all enemy tokens on the map count), or if the creature has the Has Cover custom attribute. False when there are no relevant enemies and the attribute is absent.",
        seealso = {"Cover From All Enemies", "Concealed"},
        examples = {"Concealed or Cover From Any Enemy"},
    }
}

--Concealed and CoverFromAllEnemies are cached (per game update / for half a
--second), so straight after a teleport they can still describe the square the
--creature left. This answers the same question measured at its current square.
--Not for modifier filterConditions: IsConcealed reads the modifier list.
creature.RegisterSymbol {
    symbol = "canhidehere",
    lookup = function(c)
        return c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
    end,
    help = {
        name = "CanHideHere",
        type = "boolean",
        desc = "True if the creature has concealment, or cover from every relevant enemy, at the square it stands on right now -- the cover or concealment the Hide maneuver needs. Measured fresh, so it is correct straight after the creature moves or teleports. Use it in ability filters, not in modifier conditions.",
        seealso = {"Concealed", "Cover From All Enemies", "Automatic Rule Adjudication"},
        examples = {"AutomaticRuleAdjudication and CanHideHere"},
    }
}

--For "while no enemy has line of effect to them" rules (Banded Predator's hide).
--Named without "has", a reserved GoblinScript operator (see the NOTE above).
creature.RegisterSymbol {
    symbol = "inenemylineofeffect",
    lookup = function(c)
        local token = dmhub.LookupToken(c)
        if token == nil or not token.valid then
            return false
        end
        for _,enemyTok in ipairs(c:GetRelevantEnemyTokens()) do
            if RuleUtils.HasLineOfEffect(enemyTok, token) then
                return true
            end
        end
        return false
    end,
    help = {
        name = "In Enemy Line Of Effect",
        type = "boolean",
        desc = "True if at least one living enemy has line of effect to this creature (in combat, only enemies in the initiative queue count). Measured fresh each time.",
        seealso = {"CanHideHere", "Has Line Of Effect To"},
        examples = {"CanHideHere and not InEnemyLineOfEffect"},
    }
}

creature.RegisterSymbol {
    symbol = "automaticruleadjudication",
    lookup = function(c)
        return AutomaticRuleAdjudication()
    end,
    help = {
        name = "AutomaticRuleAdjudication",
        type = "boolean",
        desc = "True when the game's Automatic Rule Adjudication setting is on (always on in Encounter of the Week). Content uses it to decide a rules question automatically instead of prompting the player.",
        seealso = {"CanHideHere"},
        examples = {"AutomaticRuleAdjudication and CanHideHere"},
    }
}

--Reads the game setting itself, not StrictActionEconomyEnforced(), which is false on the
--Director's client: a modifier filter must give the same answer on every client, or a
--trigger dispatched from the Director's machine would never fire.
creature.RegisterSymbol {
    symbol = "strictactioneconomy",
    lookup = function(c)
        return dmhub.GetSettingValue("strict:resources") == true
    end,
    help = {
        name = "StrictActionEconomy",
        type = "boolean",
        desc = "True when the game's Strictly Enforce Action Economy and Resource Costs setting is on (always on in Encounter of the Week). Under it, players cannot use triggers by hand, so content can switch on automatic triggers that would otherwise prompt too often.",
        seealso = {"AutomaticRuleAdjudication"},
        examples = {"StrictActionEconomy"},
    }
}

--True if the creature has concealment from a source other than darkness:
--invisibility, the Concealment condition, a concealment aura or zone whose
--Environmental Keyword is not Darkness, or terrain tiles flagged as concealing. Used by the Concealment
--global rule mod so "ignores concealment created by darkness" features (e.g.
--shadow elf Of the Umbra) still take the bane when the target is also
--concealed by something else.
function creature:HasConcealmentIgnoringDarkness()
    --Invisibility marks concealment via a game-update stamp rather than the
    --map; use the same freshness rule as the _tmp_concealed refresh.
    if self:try_get("_tmp_concealedInvisibleUpdate", -10) >= dmhub.ngameupdate - 1 then
        return true
    end

    --The Concealment condition comes from potions, traits and effects, never
    --from darkness (darkness conceals through its keyword's aura instead).
    if self:HasConcealmentCondition() then
        return true
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return false
    end

    --Concealment auras/zones affecting the creature. A concealment aura whose
    --keyword does not resolve to "Darkness" counts, as does one with no
    --keyword at all: only auras stamped with the Darkness keyword are
    --"created by darkness". Keyword resolution mirrors the Environment
    --symbol, including hidden keywords contributing no name.
    local aurasTouching = self:GetAurasAffecting(token)
    if aurasTouching ~= nil then
        local keywordsTable = nil
        for _,info in ipairs(aurasTouching) do
            local instance = info.auraInstance
            local ok, concealing = pcall(function() return instance:GetConcealment() end)
            if ok and concealing then
                local isDarkness = false
                local keywordid = instance.aura:try_get("environmentalKeywordId")
                if keywordid ~= nil then
                    keywordsTable = keywordsTable or dmhub.GetTable("environmentalKeywords") or {}
                    local keyword = keywordsTable[keywordid]
                    if keyword ~= nil and (not keyword:try_get("hidden", false)) and string.lower(keyword.name or "") == "darkness" then
                        isDarkness = true
                    end
                end
                if not isDarkness then
                    return true
                end
            end
        end
    end

    --Terrain tiles flagged as concealing. hasTerrainConcealment excludes
    --aura/zone contributions, unlike the merged tile rules which fold
    --apply-to-all zone auras in. pcall guards engine builds that predate the
    --property; they degrade to treating the overlap as darkness-only.
    local ok, terrain = pcall(function() return token.hasTerrainConcealment end)
    if ok and terrain == true then
        return true
    end

    return false
end

creature.RegisterSymbol {
    symbol = "concealedignoringdarkness",
    lookup = function(c)
        return c:HasConcealmentIgnoringDarkness()
    end,
    help = {
        name = "Concealed Ignoring Darkness",
        type = "boolean",
        desc = "True if the creature has concealment from a source other than darkness: invisibility, the Concealment condition, a concealment zone or aura whose keyword is not Darkness, or concealing terrain.",
        seealso = {"Concealed", "Environment"},
    }
}

--True if a keyword set (keyword -> true) names Magic or Psionic, which makes
--the concealment it describes supernatural. nil or empty = mundane.
--- @param keywords table<string, boolean>|nil
--- @return boolean
function creature.IsSupernaturalKeywordSet(keywords)
    if type(keywords) ~= "table" then
        return false
    end
    for k, v in pairs(keywords) do
        if v == true then
            local name = string.lower(ActivatedAbility.CanonicalKeyword(k))
            if name == "magic" or name == "psionic" then
                return true
            end
        end
    end
    return false
end

--The concealment keywords for a modifier entry from GetActiveModifiers (an
--Invisibility or Bestow Condition modifier): the modifier's own, else those of
--the ongoing effect it belongs to, else nil (mundane).
--- @param entry table
--- @param effectsTable table
--- @return table<string, boolean>|nil
local function ConcealmentKeywordsForModifierEntry(entry, effectsTable)
    local own = entry.mod:try_get("concealmentKeywords")
    if own ~= nil then
        return own
    end
    local effectInstance = entry.ongoingEffect
    if type(effectInstance) == "table" then
        local effect = effectsTable[effectInstance.ongoingEffectid]
        if effect ~= nil then
            return effect:try_get("concealmentKeywords")
        end
    end
    return nil
end

--True if the creature has concealment from a source that is not supernatural:
--anything not tagged Magic or Psionic. The tags live on concealing auras and
--zones (concealmentKeywords, stamped from the creating ability or the zone's
--Environmental Keyword), on ongoing effects that grant Concealment, and on
--Invisibility and Bestow Condition modifiers. Concealing terrain tiles, a
--Concealment condition inflicted directly, and any source this cannot trace
--count as mundane. Used by the Concealment global rule mod so "ignores
--concealment granted by a supernatural effect" (Ignore Supernatural
--Concealment, e.g. a Human's Supernatural Insight) still takes the bane when
--something mundane also conceals the target.
--- @return boolean
function creature:HasConcealmentIgnoringSupernatural()
    local effectsTable = GetTableCached("characterOngoingEffects") or {}

    --Invisibility: same freshness rule as the _tmp_concealed refresh. Every
    --Invisibility modifier marks concealment (none is filtered), so any one
    --that is mundane makes it mundane.
    if self:try_get("_tmp_concealedInvisibleUpdate", -10) >= dmhub.ngameupdate - 1 then
        local foundSupernatural = false
        for _,entry in ipairs(self:GetActiveModifiers()) do
            if entry.mod.behavior == "invisibility" then
                if creature.IsSupernaturalKeywordSet(ConcealmentKeywordsForModifierEntry(entry, effectsTable)) then
                    foundSupernatural = true
                else
                    return true
                end
            end
        end
        if not foundSupernatural then
            return true
        end
    end

    --The Concealment condition: from ongoing effects, Bestow Condition
    --modifiers, or a direct infliction (which records no source).
    local concealment = CharacterCondition.conditionsByName["concealment"]
    if concealment ~= nil and self:HasConcealmentCondition() then
        local inflicted = self:try_get("inflictedConditions")
        if inflicted ~= nil and inflicted[concealment.id] ~= nil then
            return true
        end

        local foundSupernatural = false
        for _,effectInstance in ipairs(self:ActiveOngoingEffects()) do
            local effect = effectsTable[effectInstance.ongoingEffectid]
            if effect ~= nil and effect.condition == concealment.id then
                if creature.IsSupernaturalKeywordSet(effect:try_get("concealmentKeywords")) then
                    foundSupernatural = true
                else
                    return true
                end
            end
        end

        for _,entry in ipairs(self:GetActiveModifiers()) do
            local mod = entry.mod
            if mod.behavior == "bestowcondition" and mod:try_get("conditionid") == concealment.id and mod:PassesFilter(self, entry) then
                if creature.IsSupernaturalKeywordSet(ConcealmentKeywordsForModifierEntry(entry, effectsTable)) then
                    foundSupernatural = true
                else
                    return true
                end
            end
        end

        if not foundSupernatural then
            return true
        end
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return false
    end

    --Concealing auras and zones affecting the creature.
    local aurasTouching = self:GetAurasAffecting(token)
    if aurasTouching ~= nil then
        for _,info in ipairs(aurasTouching) do
            local instance = info.auraInstance
            local ok, concealing = pcall(function() return instance:GetConcealment() end)
            if ok and concealing and not creature.IsSupernaturalKeywordSet(instance:GetConcealmentKeywords()) then
                return true
            end
        end
    end

    --Terrain tiles flagged as concealing are always mundane.
    local ok, terrain = pcall(function() return token.hasTerrainConcealment end)
    if ok and terrain == true then
        return true
    end

    return false
end

creature.RegisterSymbol {
    symbol = "concealedignoringsupernatural",
    lookup = function(c)
        return c:HasConcealmentIgnoringSupernatural()
    end,
    help = {
        name = "Concealed Ignoring Supernatural",
        type = "boolean",
        desc = "True if the creature has concealment from a source that is not supernatural (not tagged Magic or Psionic): mundane zones, auras and terrain, and untagged invisibility or Concealment.",
        seealso = {"Concealed", "Concealed Ignoring Darkness"},
    }
}

creature.RegisterSymbol {
    symbol = "indifficultterrain",
    --- @param c creature
    lookup = function(c)
        return c:InDifficultTerrain()
    end,
    help = {
        name = "In Difficult Terrain",
        type = "boolean",
        desc = "True if this creature is currently in difficult terrain that affects it. False if the creature is flying, burrowing, or ignores difficult terrain.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "temporarystamina",
    --- @param c creature
    lookup = function(c)
        return c:TemporaryHitpoints()
    end,
    help = {
        name = "Temporary Stamina",
        type = "number",
        desc = "The creature's current temporary stamina.",
        seealso = { "stamina" },
    }
}

creature.RegisterSymbol {
    symbol = "lastdamagedby",
    lookup = function(c)
        return function(other)
            local result = nil
            if type(other) == "string" then
                result = c:LastDamagedBy(other)
            end

            return result or 0
        end
    end,
    help = {
        name = "LastDamagedBy",
        type = "function",
        desc = "The numeric timestamp when this creature last damaged you.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "endturntimestamp",
    lookup = function(c)
        return c:GetEndTurnTimestamp()
    end,
    help = {
        name = "End Turn Timestamp",
        type = "number",
        desc = "The numeric timestamp when this creature ended its last turn.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "conditioncount",
    lookup = function(c)
        local result = {}
        local conditions = {}
        local ongoingEffects = c:ActiveOngoingEffects()
        if #ongoingEffects > 0 then
            local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}
            for i, cond in ipairs(ongoingEffects) do
                local ongoingEffectInfo = ongoingEffectsTable[cond.ongoingEffectid]
                --if this ongoing effect has an underlying condition then record us having that condition since conditions can also have modifiers.
                if ongoingEffectInfo.condition ~= 'none' then
                    conditions[ongoingEffectInfo.condition] = 1
                end
            end
        end

        --get bestowed conditions.
        for i, modifier in ipairs(c:GetActiveModifiers()) do
            if modifier.mod:CanBestowConditions() and modifier.mod:PassesFilter(c) then
                modifier.mod:BestowConditions(modifier, c, conditions)
            end
        end

        --we have a table of conditions based on ongoing effects, add any of their modifiers.
        local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
        for k, _ in pairs(conditions) do
            local conditionInfo = conditionsTable[k]
            result[#result + 1] = conditionInfo.name
        end

        local inflictedConditions = c:get_or_add("inflictedConditions", {})
        for condid, _ in pairs(inflictedConditions) do
            result[#result + 1] = conditionsTable[condid].name
        end

        return #result
    end,
    help = {
        name = "ConditionCount",
        type = "number",
        desc = "The number of active conditions on this creature.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "effectscount",
    lookup = function(c)
        local result = {}
        local conditions = {}
        local ongoingEffects = c:ActiveOngoingEffects()
        local pureOngoingEffectsCount = 0
        if #ongoingEffects > 0 then
            local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}
            for i, cond in ipairs(ongoingEffects) do
                local ongoingEffectInfo = ongoingEffectsTable[cond.ongoingEffectid]
                if ongoingEffectInfo.condition ~= 'none' then
                    --effect has an underlying condition; count it as a condition only.
                    conditions[ongoingEffectInfo.condition] = 1
                else
                    pureOngoingEffectsCount = pureOngoingEffectsCount + 1
                end
            end
        end

        --get bestowed conditions.
        for i, modifier in ipairs(c:GetActiveModifiers()) do
            if modifier.mod:CanBestowConditions() and modifier.mod:PassesFilter(c) then
                modifier.mod:BestowConditions(modifier, c, conditions)
            end
        end

        local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
        for k, _ in pairs(conditions) do
            local conditionInfo = conditionsTable[k]
            result[#result + 1] = conditionInfo.name
        end

        local inflictedConditions = c:get_or_add("inflictedConditions", {})
        for condid, _ in pairs(inflictedConditions) do
            result[#result + 1] = conditionsTable[condid].name
        end

        return #result + pureOngoingEffectsCount
    end,
    help = {
        name = "Effects Count",
        type = "number",
        desc = "The number of conditions and ongoing effects currently active on this creature.",
        seealso = {"ConditionCount"},
    }
}

--override default InflictCondition to include MCDM condition rules.

--The official Draw Steel conditions counted in per-encounter hero stats
--(conditionsInflicted/conditionsReceived). Keyed by lowercased condition name.
--Deliberately excludes surprised and any homebrew/internal conditions.
local g_officialStatConditions = {
    bleeding = true,
    dazed = true,
    frightened = true,
    grabbed = true,
    prone = true,
    restrained = true,
    slowed = true,
    taunted = true,
    weakened = true,
}

--Custom in-character speech shown when a creature is immune to a condition.
--Keyed by lowercased condition name. Conditions not listed fall back to a
--generic "I can't be <Name>!" line.
local g_conditionImmunitySpeech = {
    ["bleeding"] = "I don't bleed like everyone else",
    ["dazed"] = "You can't daze me!",
    ["frightened"] = "Nothing frightens me!",
    ["grabbed"] = "You can't grab me!",
    --a list picks one line at random each time.
    ["hidden"] = {"I can't hide right now", "I cannot hide currently"},
    ["prone"] = "I'll never be knocked down",
    ["restrained"] = "You can't tie me down!",
    ["slowed"] = "I won't be Slowed",
    ["surprised"] = "Nothing ever surprises me!",
    ["weakened"] = "I won't be weakened; not by you, not by anybody!",
}

--A conditionimmunity modifier with `silent: true` blocks the condition without the
--"I can't be X!" speech. For bookkeeping immunities that exist only to keep an ability
--from re-applying a condition the target already has (Hampering Roots on a prone target).
--- @param c creature
--- @param conditionid string
--- @return boolean
local function ConditionImmunityIsSilent(c, conditionid)
    for _,mod in ipairs(c:GetActiveModifiers()) do
        local m = mod.mod
        if m.behavior == "conditionimmunity" and m:try_get("silent", false) and table.contains(m:try_get("conditions", {}), conditionid) then
            return true
        end
    end
    return false
end

--The name of the modifier that makes this creature immune to a condition (a feature such as
--Fearless), so a record of play can say why. Nil when no modifier of its own grants it.
local function ConditionImmunitySource(c, conditionid)
    for _,mod in ipairs(c:GetActiveModifiers()) do
        local m = mod.mod
        if m.behavior == "conditionimmunity" and table.contains(m:try_get("conditions", {}), conditionid) then
            return m.name
        end
    end
    return nil
end

--- Inflict a condition on a creature. (Or purge the condition using the 'purge' argument.)
--- @param conditionid string
--- @param args {duration:string, fullNextTurn: nil|boolean, force: nil|boolean, purge: nil|boolean, silent: nil|boolean, riders: nil|(string[]), sourceDescription: string, casterInfo:nil|{tokenid:string, timestamp: string|number|nil}, cast: ActivatedAbilityCast}
--- When purge=true and casterInfo is provided, only removes the condition if it was inflicted by that caster.
function creature:InflictCondition(conditionid, args)
    local immunities = self:GetConditionImmunities()

    --this creature is immune to the condition.
    if immunities[conditionid] and (not args.purge) then
        --give feedback that immunity blocked the condition: the creature "speaks"
        --in character, e.g. "I can't be Slowed!". Falls back to floating text when
        --the creature has no spoken language. Skipped when the application is
        --silent (e.g. internal bookkeeping) via args.silent, or when the immunity
        --itself is marked silent (see ConditionImmunityIsSilent).
        if not args.silent and not ConditionImmunityIsSilent(self, conditionid) then
            local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
            local conditionInfo = conditionsTable[conditionid]
            if conditionInfo ~= nil then
                --A modifier that grants the immunity may specify its own custom
                --line (immunityMessage), used verbatim to override the generic
                --speech. This lets special-case effects (e.g. Olothec
                --transformations that specifically block hiding) say something
                --context-appropriate instead of "I can't be Hidden!". Otherwise
                --fall back to the per-condition variations table, then a generic
                --line.
                --Said so the players can read it: in a language the heroes share.
                local language = self:LanguageForHeroes()
                if language ~= nil then
                    --the creature can speak: use its custom immunity line, a
                    --flavorful per-condition variation, or a generic first-person
                    --fallback, rendered as an in-character speech bubble.
                    local variation = g_conditionImmunitySpeech[string.lower(conditionInfo.name)]
                    if type(variation) == "table" then
                        variation = variation[math.random(#variation)]
                    end
                    local text = self:GetConditionImmunityMessage(conditionid)
                        or variation
                        or string.format("I can't be %s!", conditionInfo.name)
                    self:CharacterSpeech{
                        text = text,
                        langid = language,
                    }
                else
                    --no spoken language: a first-person speech line reads oddly as
                    --floating text, so show a plain descriptive label instead.
                    self:FloatLabel(string.format("Cannot be %s", conditionInfo.name), "white")
                end
            end
        end
        return
    end

    --Avoidance: a save-ends condition on a creature with this attribute set
    --is downgraded to end-of-target's-next-turn instead. Used by the
    --Lightbender companion's Avoidance trait.
    if args.duration == "save" and self:CalculateNamedCustomAttribute("Avoidance Save Ends Conversion") > 0 then
        args.duration = "eot"
    end

    local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
    local conditionInfo = conditionsTable[conditionid]

    local inflictedConditions = self:get_or_add("inflictedConditions", {})

    if args.purge and inflictedConditions[conditionid] == nil then
        return
    end

    --Whether the condition was already active before this call -- refreshing an
    --active condition (new caster, new duration) is not a new infliction for the
    --purposes of stat tracking.
    local wasActive = inflictedConditions[conditionid] ~= nil

    local entry = inflictedConditions[conditionid] or {}
    inflictedConditions[conditionid] = entry

    --remembers a creature lying in wait from before the fight, for the ambush banner.
    if conditionid == g_conditionHiddenId and not wasActive and not args.purge then
        entry.hiddenBeforeCombat = (not CombatActive()) or nil
    end

    if entry.duration ~= "eoe" or args.force then
        entry.stacks = 1
        entry.sourceDescription = args.sourceDescription
        entry.duration = args.duration
        --fullNextTurn: an EoT imposed on the target's own turn survives this turn's
        --end and expires at the end of their next one. The End Turn Effects rule
        --(MCDMAbilitySaveBehavior) clears the flag instead of purging, once.
        entry.skipTurnEnd = nil
        if args.fullNextTurn and args.duration == "eot" and self:IsOurTurn() then
            entry.skipTurnEnd = true
        end
        entry.casterInfo = args.casterInfo
        if entry.casterInfo ~= nil then
            entry.casterInfo.timestamp = ServerTimestamp()

            if conditionInfo.trackCaster and conditionInfo:try_get("maxInstancesFormula", "") ~= "" then
                --make sure we aren't over the max instances.
                local casterToken = dmhub.GetTokenById(entry.casterInfo.tokenid)
                if casterToken ~= nil then
                    local caster = casterToken.properties
                    local maxInstances = ExecuteGoblinScript(conditionInfo.maxInstancesFormula,
                        caster:LookupSymbol {}, 1, "Max instances of condition")
                    if maxInstances > 0 then
                        caster:CheckConditionInstances(conditionid, maxInstances, dmhub.LookupTokenId(self))
                    end
                end
            end
        end
    end

    if args.riders then
        entry.riders = entry.riders or {}
        for _, rider in ipairs(args.riders) do
            if not table.contains(entry.riders, rider) then
                entry.riders[#entry.riders + 1] = rider
            end
        end
    end

    if not args.purge then
        if args.cast ~= nil then
            args.cast:RecordInflictedCondition(conditionid, dmhub.LookupTokenId(self))
        end

        --A creature clinging to the ceiling that is knocked prone lets go and falls. Deferred
        --so this change has been committed before the engine re-runs its fall check.
        if conditionid == "da6867b1-01e3-4570-8d1b-1b94ea1ea343" --[[Prone]] and self:try_get("ceilingCling") then
            local clingToken = dmhub.LookupToken(self)
            if clingToken ~= nil then
                dmhub.Schedule(0.1, function()
                    if clingToken.valid then
                        clingToken:TryFall()
                    end
                end)
            end
        end

        local attacker = nil
        if args.casterInfo ~= nil then
            local attackerToken = dmhub.GetTokenById(args.casterInfo.tokenid)
            if attackerToken ~= nil then
                attacker = attackerToken.properties
            end
        end
        self:DispatchEvent("inflictcondition", {
            attacker = attacker,
            hasattacker = attacker ~= nil,
            condition = conditionInfo.name,
        })

        --Per-encounter hero stats: official conditions only, and only genuinely
        --new applications (immunity returned earlier; refreshes of an active
        --condition and purges don't count). Nested stat paths give a
        --per-condition breakdown, e.g. stats.conditionsInflicted.frightened.
        --The victim records conditionsReceived; the inflicter (args.casterInfo)
        --records conditionsInflicted unless they inflicted it on themselves
        --(e.g. voluntarily dropping prone). TrackHeroStats self-guards to
        --heroes, so monster victims/inflicters are dropped.
        if (not wasActive) and conditionInfo ~= nil and g_officialStatConditions[string.lower(conditionInfo.name)] then
            local lowerName = string.lower(conditionInfo.name)
            local victimToken = dmhub.LookupToken(self)
            local inflicterTokenid = args.casterInfo ~= nil and args.casterInfo.tokenid or nil

            if victimToken ~= nil then
                LiveEncounter.TrackHeroStats(victimToken.charid, "conditionsReceived/" .. lowerName)
            end

            if inflicterTokenid ~= nil and (victimToken == nil or inflicterTokenid ~= victimToken.charid) then
                LiveEncounter.TrackHeroStats(inflicterTokenid, "conditionsInflicted/" .. lowerName)
            end
        end

        audio.DispatchSoundEvent(conditionInfo:SoundEvent(), {
            tokenid = dmhub.LookupTokenId(self),
            attackerid = args.casterInfo ~= nil and args.casterInfo.tokenid or nil,
        })
    else
        --the condition gets purged if we are purging it.
        local entry = inflictedConditions[conditionid]
        if entry ~= nil and entry.riders then
            local ridersTable = dmhub.GetTable(CharacterCondition.ridersTableName)

            --see if there is a rider that is removed instead of the entire condition being removed.
            for i, rider in ipairs(entry.riders) do
                local riderInfo = ridersTable[rider]
                if riderInfo ~= nil and riderInfo.removeThisInsteadOfCondition then
                    table.remove(entry.riders, i)
                    entry.duration = "eoe"
                    return
                end
            end
        end
        --if a caster filter is provided, only purge if the condition was inflicted by that caster.
        if args.casterInfo ~= nil then
            local entryCasterInfo = entry and entry.casterInfo
            if entryCasterInfo == nil or entryCasterInfo.tokenid ~= args.casterInfo.tokenid then
                return
            end
        end
        if inflictedConditions[conditionid] ~= nil then
            audio.DispatchSoundEvent(conditionInfo:SoundEvent() .. "_End", { tokenid = dmhub.LookupTokenId(self) })
        end
        if conditionid == g_conditionHiddenId and entry ~= nil and entry.hiddenBeforeCombat then
            NoteAmbushReveal(self)
        end
        inflictedConditions[conditionid] = nil
    end

    self.inflictedConditions = inflictedConditions
end

--Where conditions start and are purged, for a record of play: this wraps the whole
--function so each of its exits is covered.
local g_creatureInflictCondition = creature.InflictCondition
function creature:InflictCondition(conditionid, args)
    if args.purge then
        return self:EndingEffects(nil, function()
            return g_creatureInflictCondition(self, conditionid, args)
        end)
    end

    local inflicted = self:try_get("inflictedConditions", {})
    local hadIt = inflicted[conditionid] ~= nil
    local immune = self:GetConditionImmunities()[conditionid]
    local result = g_creatureInflictCondition(self, conditionid, args)
    if immune then
        --a silent immunity (bookkeeping such as Hampering Roots') shows nothing at the table,
        --so play observers aren't told of it either.
        if not args.silent and not ConditionImmunityIsSilent(self, conditionid) then
            GameSystem.NotifyPlayObservers("conditionimmune", self, conditionid, ConditionImmunitySource(self, conditionid))
        end
    else
        local entry = self:try_get("inflictedConditions", {})[conditionid]
        if entry ~= nil then
            GameSystem.NotifyPlayObservers("effectstarted", self, {
                conditionid = conditionid,
                duration = entry.duration,
                source = args.sourceDescription,
                renewed = hadIt or nil,
            })
        end
    end
    return result
end

local g_creatureApplyOngoingEffect = creature.ApplyOngoingEffect
function creature:ApplyOngoingEffect(ongoingEffectid, duration, casterInfo, options)
    local hadIt = false
    for _, instance in ipairs(self:try_get("ongoingEffects", {})) do
        if instance.ongoingEffectid == ongoingEffectid and not instance:Expired() then
            hadIt = true
        end
    end
    local result = g_creatureApplyOngoingEffect(self, ongoingEffectid, duration, casterInfo, options)
    if result ~= nil then
        GameSystem.NotifyPlayObservers("effectstarted", self, {
            ongoingeffectid = ongoingEffectid,
            duration = duration,
            source = options ~= nil and options.sourceDescription or nil,
            renewed = hadIt or nil,
            instanceid = result.id,
        })
    end
    return result
end

function creature:GetInflictedConditionCasterTime(conditionid, casterid)
    local inflictedConditions = self:try_get("inflictedConditions", {})
    local entry = inflictedConditions[conditionid]
    if entry == nil then
        return nil
    end

    local casterInfo = entry.casterInfo
    if casterInfo == nil then
        return nil
    end

    if casterInfo.tokenid == casterid then
        return casterInfo.timestamp
    end

    return nil
end

function creature:GetOngoingEffectCasterTime(conditionid, casterid)
    local items = self:try_get('ongoingEffects', {})
    for i, cond in ipairs(items) do
        if cond.typeName == "CharacterOngoingEffectInstance" and not cond:Expired() then
            local casterInfo = cond:try_get("casterInfo")
            if casterInfo ~= nil then
                local ongoingEffectInfo = dmhub.GetTable(CharacterOngoingEffect.tableName)[cond.ongoingEffectid]
                if ongoingEffectInfo ~= nil and ongoingEffectInfo.condition == conditionid and ongoingEffectInfo.countsTowardInstanceLimit then
                    return cond.timestamp
                end
            end
        end
    end

    return nil
end

function creature:GetConditionCasterTime(conditionid, casterid)
    local a = self:GetOngoingEffectCasterTime(conditionid, casterid)

    local b = self:GetInflictedConditionCasterTime(conditionid, casterid)
    local conditionInfo = dmhub.GetTable(CharacterCondition.tableName)[conditionid]

    if type(a) == "string" then
        return math.huge
    end
    if type(b) == "string" then
        return math.huge
    end

    if a ~= nil and type(a) ~= "number" then
        a = 0
    end
    if b ~= nil and type(b) ~= "number" then
        b = 0
    end

    return math.max(a or 0, b or 0)
end

function creature:IsCasterOfConditions()
    return self:has_key("_tmp_conditionCasterSource")
end

--- @param visitor function(conditionid:string, targetToken:CharacterToken)
function creature:VisitConditionCasterSource(visitor)
    local conditionCasterSource = self:try_get("_tmp_conditionCasterSource")
    if conditionCasterSource == nil then
        return
    end

    for conditionid, tokenMap in pairs(conditionCasterSource) do
        for tokenid, _ in pairs(tokenMap) do
            local targetToken = dmhub.GetTokenById(tokenid)
            if targetToken ~= nil then
                local timestamp = targetToken.properties:GetConditionCasterTime(conditionid, dmhub.LookupTokenId(self))
                if timestamp ~= nil and timestamp > 0 then
                    visitor(conditionid, targetToken)
                end
            end
        end
    end
end

--- @param conditionid string
--- @param maxInstances number
--- @param newTokenid string|nil Token of the creature just given the condition; nil when it has no token.
function creature:CheckConditionInstances(conditionid, maxInstances, newTokenid)
    --Not redundant with RefreshToken, which records targets too late for a multi-target cast to count its own.
    local newToken = newTokenid and dmhub.GetTokenById(newTokenid)
    if newToken ~= nil then
        self:NotifyConditionCaster(newToken, conditionid)
    end

    local conditionCasterSource = self:try_get("_tmp_conditionCasterSource")
    if conditionCasterSource == nil then
        return
    end


    local tokenMap = conditionCasterSource[conditionid] or {}
    local count = 1
    for key, value in pairs(tokenMap) do
        if key ~= newTokenid then
            count = count + 1
        end
    end

    if count > maxInstances then
        local casterTokenid = dmhub.LookupTokenId(self)
        local instances = {}
        for key, value in pairs(tokenMap) do
            if key ~= newTokenid then
                local timestamp = 0
                local targetToken = dmhub.GetTokenById(key)
                if targetToken ~= nil then
                    timestamp = targetToken.properties:GetConditionCasterTime(conditionid, casterTokenid)
                end

                if timestamp ~= 0 then
                    instances[#instances + 1] = {
                        timestamp = timestamp,
                        tokenid = key,
                    }
                else
                    tokenMap[key] = nil
                end
            end
        end

        table.sort(instances, function(a, b)
            return a.timestamp < b.timestamp
        end)

        local numRemove = (#instances + 1) - maxInstances
        for i = 1, numRemove do
            if instances[i] ~= nil then
                local targetToken = dmhub.GetTokenById(instances[i].tokenid)
                if targetToken ~= nil then
                    tokenMap[instances[i].tokenid] = nil
                    targetToken:ModifyProperties {
                        description = "Purge condition",
                        undoable = false,
                        execute = function()
                            targetToken.properties:PurgeCondition(conditionid)
                        end,
                    }
                end
            end
        end
    end
end

--Purge a condition that was applied by an instance-limited effect. Only ongoing
--effects that count toward the instance limit are removed.
function creature:PurgeCondition(condid)
    local ongoingEffects = self:ActiveOngoingEffects(true)
    local nonCountingRemains = false
    for i = #ongoingEffects, 1, -1 do
        local ongoingEffectInfo = dmhub.GetTable(CharacterOngoingEffect.tableName)[ongoingEffects[i].ongoingEffectid]
        if ongoingEffectInfo ~= nil and ongoingEffectInfo.condition == condid then
            if ongoingEffectInfo.countsTowardInstanceLimit then
                self:RemoveOngoingEffect(ongoingEffects[i].ongoingEffectid)
            else
                nonCountingRemains = true
            end
        end
    end

    if not nonCountingRemains then
        self:InflictCondition(condid, { purge = true })
    end
end

--- @param token CharacterToken
function creature:RefreshConditionCasterInfo(token)
    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions ~= nil then
        for key, conditionInfo in pairs(inflictedConditions) do
            local casterInfo = conditionInfo.casterInfo
            if casterInfo ~= nil then
                local casterToken = dmhub.GetTokenById(casterInfo.tokenid)
                if casterToken ~= nil then
                    casterToken.properties:NotifyConditionCaster(token, key)
                end
            end
        end
    end

    local items = self:try_get('ongoingEffects', {})
    for i, cond in ipairs(items) do
        if cond.typeName == "CharacterOngoingEffectInstance" and not cond:Expired() then
            local casterInfo = cond:try_get("casterInfo")
            if casterInfo ~= nil then
                local ongoingEffectInfo = dmhub.GetTable(CharacterOngoingEffect.tableName)[cond.ongoingEffectid]
                if ongoingEffectInfo ~= nil and ongoingEffectInfo.condition ~= "none" and ongoingEffectInfo.countsTowardInstanceLimit then
                    local conditionInfo = dmhub.GetTable(CharacterCondition.tableName)[ongoingEffectInfo.condition]
                    if conditionInfo ~= nil and conditionInfo.trackCaster then
                        local casterToken = dmhub.GetTokenById(casterInfo.tokenid)
                        if casterToken ~= nil then
                            casterToken.properties:NotifyConditionCaster(token, ongoingEffectInfo.condition)
                        end
                    end
                end
            end
        end
    end
end

--- function which notifies that we casted a condition on the given token.
--- token CharacterToken
--- conditionid string
function creature:NotifyConditionCaster(token, conditionid)
    local conditionCasterSource = self:get_or_add("_tmp_conditionCasterSource", {})
    conditionCasterSource[conditionid] = conditionCasterSource[conditionid] or {}
    if conditionCasterSource[conditionid][token.charid] == nil then
        -- New condition caster data; invalidate modifier cache so it
        -- recalculates with the updated _tmp_conditionCasterSource.
        self._tmp_ccKey = nil
        self._tmp_modifiersRefresh = nil
        self._tmp_modifiersRefreshExcludingAuras = nil
    end
    conditionCasterSource[conditionid][token.charid] = dmhub.ngameupdate
end

--- @param conditionid string
--- @param casterInfo {tokenid:string}
function creature:SetInflictedConditionSource(conditionid, casterInfo)
    local inflictedConditions = self:get_or_add("inflictedConditions", {})
    local entry = inflictedConditions[conditionid]
    if entry == nil then
        return
    end
    entry.casterInfo = casterInfo
end

--- @param conditionid string
--- @param riderid string
--- @param value boolean
--- @return boolean
function creature:SetConditionRider(conditionid, riderid, value)
    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions == nil or inflictedConditions[conditionid] == nil then
        return false
    end

    local info = inflictedConditions[conditionid]
    if info.riders == nil then
        info.riders = {}
    end

    if value then
        if table.contains(info.riders, riderid) then
            return false
        end

        info.riders[#info.riders + 1] = riderid
        return true
    else
        return table.remove_value(info.riders, riderid)
    end
end

function creature:GetConditionRiders(conditionid)
    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions == nil then
        return nil
    end

    local entry = inflictedConditions[conditionid]
    if entry == nil then
        return nil
    end

    return entry.riders
end

--- @param conditionid string indexes conditions table.
--- @param riderid string indexes condition riders table.
--- @return boolean
function creature:ConditionHasRider(conditionid, riderid)
    local inflictedConditions = self:try_get("inflictedConditions")
    if inflictedConditions == nil or inflictedConditions[conditionid] == nil or inflictedConditions[conditionid].riders == nil then
        return false
    end

    return table.contains(inflictedConditions[conditionid].riders, riderid)
end

--- Get the duration the given condition will last on the creature, or nil if it doesn't have this condition.
--- @param conditionid string
--- @return nil|string
function creature:ConditionDuration(conditionid)
    local inflictedConditions = self:try_get("inflictedConditions", {})
    local entry = inflictedConditions[conditionid]
    if entry == nil then
        return nil
    end

    return entry.duration
end

creature.RegisterSymbol {
    symbol = "effectcaster",
    lookup = function(c)
        return function(condName, caster)
            --A scoped symbol such as Caster arrives as a lookup function; ask it for its creature.
            if type(caster) == "function" then
                caster = caster("self")
            end
            if caster == nil then
                return 0
            end

            -- Get the caster's token ID for comparison
            local casterTokenId = dmhub.LookupTokenId(caster)
            if casterTokenId == nil then
                return 0
            end
            
            local result = 0
            
            -- Check inflicted conditions
            local inflictedConditions = c:try_get("inflictedConditions", {})
            local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
            for k, v in pairs(conditionsTable) do
                if not v:try_get("hidden", false) and string.lower(v.name) == string.lower(condName) then
                    local entry = inflictedConditions[k]
                    if entry ~= nil and entry.casterInfo ~= nil then
                        if entry.casterInfo.tokenid == casterTokenId then
                            result = result + (entry.stacks or 1)
                        end
                    end
                end
            end

            -- Check ongoing effects
            local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}
            local ongoingEffects = c:ActiveOngoingEffects()
            for _, effect in ipairs(ongoingEffects) do
                local effectInfo = ongoingEffectsTable[effect.ongoingEffectid]
                if effectInfo ~= nil and string.lower(effectInfo.name) == string.lower(condName) then
                    if effect.casterInfo ~= nil and effect.casterInfo.tokenid == casterTokenId then
                        result = result + (effect.stacks or 1)
                    end
                end
            end

            return result > 0
        end
    end,

    help = {
        name = "Effect Caster",
        type = "function",
        desc = "Given the name of a condition or ongoing effect and a creature, returns the total stacks of that effect/condition that were cast by the given caster.",
        seealso = {},
        examples = {
            'Effect Caster("Carefully Observed", Caster)',
        },
    },
}

creature.RegisterSymbol {
    symbol = "conditionstacks",
    lookup = function(c)
        return function(condName)
            local inflictedConditions = c:try_get("inflictedConditions", {})
            local conditionsTable = dmhub.GetTable(CharacterCondition.tableName)
            for k, v in pairs(conditionsTable) do
                if not v:try_get("hidden", false) and string.lower(v.name) == string.lower(condName) then
                    local entry = inflictedConditions[k]
                    if entry ~= nil then
                        return entry.stacks
                    end
                end
            end

            local ongoingEffectsTable = dmhub.GetTable("characterOngoingEffects") or {}

            local result = 0

            --try looking at ongoing effects.
            local ongoingEffects = c:ActiveOngoingEffects()
            for _, effect in ipairs(ongoingEffects) do
                local effectInfo = ongoingEffectsTable[effect.ongoingEffectid]
                if effectInfo ~= nil and string.lower(effectInfo.name) == string.lower(condName) then
                    result = result + effect.stacks
                end
            end

            return result
        end
    end,

    help = {
        name = "Condition Stacks",
        type = "number",
        desc = "The number of stacks of the given condition the creature has.",
        seealso = {},
    },
}

--Creatures whose ability list is being built right now. Building the list runs
--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMMonster.lua:24
function creature:PowerRollBonus()
    return 0
end
--]==]

creature.RegisterSymbol {
    symbol = "powerrollbonus",
    lookup = function(c)
        return c:PowerRollBonus()
    end,

    help = {
        name = "Power Roll Bonus",
        type = "number",
        desc = "The bonus that monsters get to their power rolls. Zero for heroes.",
        seealso = {},
    },
}

function creature:GetModifiersForPowerRoll(roll, rollType, options)
    options = options or {}
    local result = {}
    local modifiers = self:GetActiveModifiers()
    for _, mod in ipairs(modifiers) do
        local m = mod.mod:DescribeModifyPowerRoll(mod, self, rollType, options)
        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRolls(mod, self, rollType, options)
            if m.hint ~= nil then
                result[#result + 1] = m
            end
        end
    end

    return result
end

function creature:GetAfterRollModifiersForPowerRoll(rollType, options)
    options = options or {}
    local result = {}
    local modifiers = self:GetActiveModifiers()
    for _, mod in ipairs(modifiers) do
        local m = mod.mod:DescribeModifyPowerRollAfter(mod, self, rollType, options)
        if m ~= nil then
            m.hint = m.modifier:HintModifyPowerRollsAfter(mod, self, rollType, options)
            if m.hint ~= nil then
                result[#result + 1] = m
            end
        end
    end
    return result
end

--Tracks creatures with a queued user-initiated roll (a characteristic test or a
--journal power-table test) that is waiting for the roll gate to clear, so repeat
--clicks do not stack multiple waiters that would displace each other. File-local
--on purpose: it resets on every Lua reload, so a flag left set by a waiter
--coroutine killed mid-wait (e.g. an F5/F4 reload) cannot persist -- unlike a
--_tmp_ field on the creature, which survives reloads and would pin future clicks.
local g_pendingQueuedRoll = {}

local function NotifyTested(creature, attrInfo, rollInfo, details)
    --runs before the test's own completion: History's notice must never stop that.
    pcall(function()
        RollUtils.NotifyTested(creature, attrInfo.description .. " test", rollInfo, details, attrInfo.description)
    end)
end

--options (optional): { modifiers = { modifierEntry, ... } } -- extra
--entries for the roll dialog's modifier list, in the same shape
--GetModifiersForPowerRoll returns ({ modifier, hint, context }). The
--journal uses it for a power roll's rider chips (TestRiders).
--onComplete(tier, naturalRoll) is called when the roll lands; onCancel when
--it is cancelled or never shown (puzzle tests use both).
---@param options {modifiers: table[]|nil, onComplete: fun(tier: integer, natural: number|nil)|nil, onCancel: fun()|nil}|nil
function creature:RollCustomPowerTableTest(title, characteristics, skills, tiers, options)
    local onComplete = options ~= nil and options.onComplete or nil
    local onCancel = options ~= nil and options.onCancel or nil
    local function Cancelled()
        if onCancel ~= nil then
            pcall(onCancel)
        end
    end
    local attrid = nil
    local bestModifier = nil
    for id, _ in pairs(characteristics) do
        local attr = self:GetAttribute(id)
        if attr ~= nil then
            local modifier = self:GetAttribute(id):Modifier()
            if bestModifier == nil or modifier > bestModifier then
                bestModifier = modifier
                attrid = id
            end
        end
    end

    if attrid == nil then
        printf("RollCustomPowerTableTest: no matching characteristic for '%s'", title)
        Cancelled()
        return
    end

    local attrInfo = creature.attributesInfo[attrid]

    local rollProperties = RollPropertiesPowerTable.new {
        tiers = tiers,
        fullyImplemented = true,
    }

    local rollType = "test_power_roll"
    local roll = string.format("2d10 + %d", self:GetAttribute(attrid):Modifier())
    local modifiers = self:GetModifiersForPowerRoll(roll, rollType, { attribute = attrid, title = title })
    for i, mod in ipairs(modifiers) do
        if mod.modifier.name == "Skilled" then
            local skillNames = {}
            local found = false
            for _, skillid in ipairs(skills) do
                local skillInfo = dmhub.GetTable(Skill.tableName)[skillid]
                if skillInfo ~= nil and self:ProficientInSkill(skillInfo) then
                    found = true
                    mod.modifier = DeepCopy(mod.modifier)
                    mod.modifier.name = string.format(tr("Skilled in %s"), skillInfo.name)
                    mod.modifier.description = string.format(tr("Skill in %s gives you +2 on this roll"), skillInfo.name)
                    mod.modifier.activationCondition = true
                    mod.hint.result = true
                    break
                elseif skillInfo ~= nil then
                    skillNames[#skillNames + 1] = skillInfo.name
                end
            end
            print("SKILLED::", json(mod))
            if (not found) and #skillNames > 0 then
                mod.modifier = DeepCopy(mod.modifier)
                mod.modifier.description = string.format(tr("Not skilled in %s"), table.concat(skillNames, " or "))
            end
        end
    end
    for _, extra in ipairs((options or {}).modifiers or {}) do
        modifiers[#modifiers + 1] = extra
    end

    --Respect the global roll gate: showing the card displaces whatever roll is
    --embedded in the sidebar, so without this it would destroy an in-flight
    --roll (e.g. a start-of-turn damage or prayer roll). We cannot yield in this
    --synchronous UI handler, so wait for every surface to clear inside a
    --coroutine before showing. The pending registry stops repeated link clicks
    --from stacking waiters.
    if g_pendingQueuedRoll[self] then
        Cancelled()
        return
    end
    g_pendingQueuedRoll[self] = true

    dmhub.Coroutine(function()
        --Wait for every roll surface to clear, with a hard cap so a stuck dialog
        --can never pin this flag (and thus future clicks) forever.
        local waited = 0
        while (not mod.unloaded) and CharacterPanel.AnyRollDialogShown() do
            coroutine.yield(0.05)
            waited = waited + 1
            if waited > 600 then break end
        end

        g_pendingQueuedRoll[self] = nil

        --Bail without showing if a reload is underway or we hit the cap with a
        --roll still up (showing now would overlap). The click is dropped and the
        --user can retry; nothing stays queued.
        if mod.unloaded or CharacterPanel.AnyRollDialogShown() then
            Cancelled()
            return
        end

        --Shown as ShowCharacteristicRollDialog shows a test: a synthetic test
        --ability in the sidebar with the roll dialog embedded in its card, and
        --the roller as the single target so post-roll edges/banes refresh the tier.
        local syntheticAbility = ActivatedAbility.Create{ isTest = true, name = title }
        local token = dmhub.LookupToken(self)
        local multitargets = nil
        local displaying = false
        if token ~= nil then
            multitargets = {
                {
                    token = token,
                    boons = 0,
                    banes = 0,
                    modifiers = modifiers,
                    triggers = {},
                },
            }
            CharacterPanel.ForceUnlockDisplayAbility()
            displaying = CharacterPanel.DisplayAbility(token, syntheticAbility, nil, {lock = true, renderAsAbility = true})
        end

        local function HideCard()
            if displaying then
                CharacterPanel.HideAbility(syntheticAbility)
            end
        end

        local function ShowRollDialog(dialog)
            if dialog == nil or not dialog.valid then
                dialog = GameHud.instance.rollDialog
            end
            if not dialog.valid then
                HideCard()
                Cancelled()
                return
            end

            local settled = false
            dialog.data.ShowDialog {
                title = title,
                description = title,
                creature = self,
                ability = syntheticAbility,

                type = rollType,
                roll = roll,
                modifiers = modifiers,
                multitargets = multitargets,
                targetCreature = cond(multitargets ~= nil, self, nil),
                showDialogDuringRoll = true,
                amendable = true,
                --once the dice are thrown the result stands: no close (X) or
                --ESC back to the options, where a failed test could be retried.
                noCancelOnceThrown = true,

                rollProperties = rollProperties,
                PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(rollProperties),

                completeRoll = function(rollInfo, details)
                    settled = true
                    HideCard()
                    NotifyTested(self, attrInfo, rollInfo, details)
                    if onComplete ~= nil then
                        local tier = 1
                        pcall(function() tier = RollUtils.DiceResultToTier(rollInfo) end)
                        pcall(onComplete, tier, rollInfo.naturalRoll)
                    end
                end,

                cancelRoll = function()
                    if settled then
                        return
                    end
                    settled = true
                    HideCard()
                    Cancelled()
                end,
            }
        end

        local embeddedDialog = CharacterPanel.EmbedDialogInAbility()
        if embeddedDialog ~= nil then
            dmhub.Schedule(0.05, function()
                if mod.unloaded then
                    HideCard()
                    Cancelled()
                    return
                end
                ShowRollDialog(embeddedDialog)
            end)
        else
            ShowRollDialog(nil)
        end
    end)
end

--options (optional): onComplete(tier) is called with 1-3 when the roll lands,
--for callers that act on the result (a puzzle lock's bypass test). autoroll
--throws the dice as soon as the card is up (a quick roll).
---@param attrid string
---@param options {onComplete: fun(tier: integer)|nil, autoroll: boolean|nil}|nil
function creature:ShowCharacteristicRollDialog(attrid, options)
    local attrInfo = creature.attributesInfo[attrid]
    local title = string.format("%s Test", attrInfo.description)
    local onComplete = options ~= nil and options.onComplete or nil
    local autoroll = options ~= nil and options.autoroll == true or nil

    local rollProperties = RollPropertiesPowerTable.new {
        tiers = {
            "Tier 1 Result",
            "Tier 2 Result",
            "Tier 3 Result",
        }
    }

    local rollType = "test_power_roll"
    local roll = string.format("2d10 + %d", self:GetAttribute(attrid):Modifier())
    local modifiers = self:GetModifiersForPowerRoll(roll, rollType, { attribute = attrid })
    CharacterModifier.MarkSkilledRollerDecides(modifiers)

    local syntheticAbility = ActivatedAbility.Create{ isTest = true, name = title }

    --Assigned inside the queue coroutine below (after any in-flight roll clears)
    --so the displacing steps do not run until it is safe. ShowRollDialog closes
    --over these upvalues, so they are read at call time, not capture time.
    local token = nil
    local multitargets = nil
    local displaying = false

    local function ShowRollDialog(dialog)
        if dialog == nil or not dialog.valid then
            dialog = GameHud.instance.rollDialog
        end
        if not dialog.valid then return end

        dialog.data.ShowDialog {
            title = title,
            description = title,
            creature = self,
            ability = syntheticAbility,

            type = rollType,
            roll = roll,
            modifiers = modifiers,
            multitargets = multitargets,
            targetCreature = cond(multitargets ~= nil, self, nil),
            showDialogDuringRoll = true,
            amendable = true,
            autoroll = autoroll,

            rollProperties = rollProperties,
            PopulateCustom = ActivatedAbilityPowerRollBehavior.GetPowerTablePopulateCustom(rollProperties),

            completeRoll = function(rollInfo, details)
                if displaying then
                    CharacterPanel.HideAbility(syntheticAbility)
                end
                if token == nil or token.properties == nil then return end

                local d10Results = {}
                for _, r in ipairs(rollInfo.rolls or {}) do
                    if not r.dropped and r.numFaces == 10 then
                        table.insert(d10Results, r.result)
                    end
                end
                local highroll = 0
                local lowroll = 0
                if #d10Results >= 2 then
                    highroll = math.max(d10Results[1], d10Results[2])
                    lowroll = math.min(d10Results[1], d10Results[2])
                end

                local tier = RollUtils.DiceResultToTier(rollInfo)
                if onComplete ~= nil then
                    pcall(onComplete, tier)
                end
                NotifyTested(self, attrInfo, rollInfo, details)

                token.properties:DispatchEvent("rollpower", {
                    surges = 0,
                    tierone = tier == 1,
                    tiertwo = tier == 2,
                    tierthree = tier == 3,
                    naturalroll = rollInfo.naturalRoll,
                    highroll = highroll,
                    lowroll = lowroll,
                    ability = syntheticAbility,
                    herotokenreroll = CharacterResource.RollUsedHeroTokenReroll(rollInfo),
                })
            end,

            cancelRoll = function()
                if displaying then
                    CharacterPanel.HideAbility(syntheticAbility)
                end
            end,
        }
    end

    --This is a synchronous UI handler (a characteristic click), so we cannot
    --yield here to queue. Run the displacing steps -- DisplayAbility clears the
    --embedded panel and EmbedDialogInAbility mounts a fresh dialog -- inside a
    --coroutine that first waits for every roll surface to clear. Without this,
    --clicking a characteristic mid-roll destroyed the in-flight dialog (e.g. an
    --ongoing-damage roll) and silently lost its result. The pending registry
    --stops repeated clicks from stacking multiple queued waiters.
    if g_pendingQueuedRoll[self] then
        return
    end
    g_pendingQueuedRoll[self] = true

    dmhub.Coroutine(function()
        --Wait for every roll surface to clear, with a hard cap so a stuck dialog
        --can never pin this flag (and thus future clicks) forever.
        local waited = 0
        while (not mod.unloaded) and CharacterPanel.AnyRollDialogShown() do
            coroutine.yield(0.05)
            waited = waited + 1
            if waited > 600 then break end
        end

        g_pendingQueuedRoll[self] = nil

        --Bail without showing if a reload is underway or we hit the cap with a
        --roll still up (showing now would displace/overlap). The click is dropped
        --and the user can retry; nothing stays queued.
        if mod.unloaded or CharacterPanel.AnyRollDialogShown() then
            return
        end

        token = dmhub.LookupToken(self)

        --Give the test roll a synthetic single-target (the roller itself) so the
        --post-roll edge/bane -> tier refresh pipeline runs. That pipeline is plumbed
        --entirely through RecalculateMultiTargets -> "recalculatedMultiTargets" ->
        --message:UploadProperties, which bails when m_multitargets is nil. Without
        --this, applying banes/edges after the dice land does not update the displayed
        --tier (it only works before the roll, where the boons are baked into the
        --formula). markLineOfSight is intentionally left unset so no targeting-ray
        --labels are drawn, and CalculateMultiTargets is omitted so this static
        --single-target array is preserved across recalculations.
        if token ~= nil then
            multitargets = {
                {
                    token = token,
                    boons = 0,
                    banes = 0,
                    modifiers = modifiers,
                    triggers = {},
                },
            }

            --Force: we waited above for every roll surface to clear, so any lock
            --left is stale. The new lock is id-only (no coroutine): this
            --coroutine returns as soon as the dialog is scheduled, while the roll
            --stays up until the next AcquireAbilityRollDialog displaces it.
            CharacterPanel.ForceUnlockDisplayAbility()
            displaying = CharacterPanel.DisplayAbility(token, syntheticAbility, nil, {lock = true, renderAsAbility = true})
        end

        local embeddedDialog = CharacterPanel.EmbedDialogInAbility()
        if embeddedDialog ~= nil then
            dmhub.Schedule(0.05, function()
                if mod.unloaded then return end
                ShowRollDialog(embeddedDialog)
            end)
        else
            ShowRollDialog(nil)
        end
    end)
end

--hitpoints handling overridden. We include handling of minions.
local g_creatureCurrentHitpoints = creature.CurrentHitpoints
function creature.CurrentHitpoints(self)
    if (not mod.unloaded) and self.minion then
        EnsureMinionSquadLinked(self)
    end
    if (not mod.unloaded) and self.minion and self:has_key("_tmp_minionSquad") then
        local damage_taken = self._tmp_minionSquad.damage_taken or 0
        local maxhp = self:MaxHitpoints()
        return maxhp - damage_taken
    end

    return g_creatureCurrentHitpoints(self)
end

local g_creatureSetCurrentHitpoints = creature.SetCurrentHitpoints
function creature.SetCurrentHitpoints(self, amount, note)
    if type(amount) == 'string' then
        amount = tonumber(amount)
    end

    if type(amount) ~= 'number' then
        return
    end

    --without the link this would write one minion's damage instead of the squad's.
    if (not mod.unloaded) and self.minion then
        EnsureMinionSquadLinked(self)
    end
    if (not mod.unloaded) and self.minion and self:has_key("_tmp_minionSquad") then
        local token = dmhub.LookupToken(self)
        if token ~= nil then
            local damage_taken_seq = (self._tmp_minionSquad.damage_taken_seq or 0) + 1
            local damage_taken = self:MaxHitpoints() - amount
            if damage_taken < 0 then
                damage_taken = 0
            end

            local tokenCount = 0
            for _, tok in ipairs(self._tmp_minionSquad.tokens or {}) do
                if tok ~= nil and tok.valid then
                    tokenCount = tokenCount + 1
                end
            end

            self._tmp_minionSquad.damage_taken = damage_taken
            self._tmp_minionSquad.damage_time_pending = true

            for _, tok in ipairs(self._tmp_minionSquad.tokens or {}) do
                if tok ~= nil and tok.valid then
                    tok:ModifyProperties {
                        description = note,
                        combine = true,
                        undoable = false,
                        execute = function()
                            tok.properties.damage_taken = damage_taken
                            tok.properties.damage_taken_seq = damage_taken_seq
                            tok.properties.damage_taken_minion_count = tokenCount
                        end,
                    }
                end
            end
        end

        return
    end

    g_creatureSetCurrentHitpoints(self, amount, note)
end

--How many TakeDamage or Heal calls each creature is inside right now. A minion's damage and
--healing go through SetCurrentHitpoints, which must not report the same change a second time.
--- @type table<creature, integer>
local g_staminaHooksMuted = setmetatable({}, { __mode = "k" })

--- Calls fn(creatureProps, ...) with this creature's staminaChanged hooks held back, so the
--- caller can report the whole change once. Errors still come through.
--- @param fn function
--- @param creatureProps creature
--- @param ... any
local function CallWithStaminaHooksMuted(fn, creatureProps, ...)
    g_staminaHooksMuted[creatureProps] = (g_staminaHooksMuted[creatureProps] or 0) + 1
    local ok, err = pcall(fn, creatureProps, ...)
    local depth = g_staminaHooksMuted[creatureProps] - 1
    g_staminaHooksMuted[creatureProps] = cond(depth > 0, depth, nil)
    if not ok then
        error(err, 0)
    end
end

--The function above has several early returns, so the hook is called from this wrapper to cover all of them.
local g_creatureSetCurrentHitpointsBeforeHooks = creature.SetCurrentHitpoints
function creature.SetCurrentHitpoints(self, amount, note)
    if g_staminaHooksMuted[self] ~= nil then
        g_creatureSetCurrentHitpointsBeforeHooks(self, amount, note)
        return
    end
    local staminaBefore = self:CurrentHitpoints()
    g_creatureSetCurrentHitpointsBeforeHooks(self, amount, note)
    RunCreatureHooks("staminaChanged", self, note, staminaBefore, self:CurrentHitpoints())
end

--creature.temporary_hitpoints_source (declared in Creature.lua) is the tokenid of whoever
--granted the current temporary stamina, so damage it absorbs can be credited to them as
--damagePrevention. A creature has at most one temp-stamina source at a time.
local g_creatureSetTemporaryHitpoints = creature.SetTemporaryHitpoints
function creature.SetTemporaryHitpoints(self, amount, note, options)
    options = options or {}
    local poolBefore = self:TemporaryHitpoints()
    g_creatureSetTemporaryHitpoints(self, amount, note, options)
    local poolAfter = self:TemporaryHitpoints()
    if poolAfter > poolBefore then
        GameSystem.NotifyPlayObservers("temporarystamina", self, poolBefore, poolAfter, note)
    end


    if mod.unloaded then
        return
    end

    --Track who granted the current temporary stamina (options.source, set only on
    --genuine grants). The RemoveTemporaryHitpoints round-trip that absorbs damage
    --passes no source, so the source survives until the pool is depleted; once
    --temporary stamina is gone we forget it so a later grant starts clean.
    if self:TemporaryHitpoints() <= 0 then
        if self:has_key("temporary_hitpoints_source") then
            self.temporary_hitpoints_source = nil
        end
    elseif options.source ~= nil then
        self.temporary_hitpoints_source = options.source
    end
end

--removes temporary hitpoints, returning the overflow amount.
local g_creatureRemoveTemporaryHitpoints = creature.RemoveTemporaryHitpoints
function creature:RemoveTemporaryHitpoints(amount, note)
    return g_creatureRemoveTemporaryHitpoints(self, amount, note)
end

local g_creatureTemporaryHitpoints = creature.TemporaryHitpoints
function creature.TemporaryHitpoints(self)
    return g_creatureTemporaryHitpoints(self)
end

local g_creatureTemporaryHitpointsStr = creature.TemporaryHitpointsStr
function creature.TemporaryHitpointsStr(self)
    return g_creatureTemporaryHitpointsStr(self)
end

-- Action-log entry broadcast whenever a creature carrying an active damage immunity
-- or weakness takes damage that the immunity/weakness actually modified (e.g. the
-- Ogre Juggernaut's Defiant Anger, which grants Damage Immunity 1 only while winded).
-- It shows the victim (the creature the modifier runs on, who took the damage) and the
-- attacker who inflicted it, plus a shield chip tinted to the battle-compass color:
-- blue (heroes turn) for an immunity, red (enemy turn) for a weakness. The source of
-- the modification is named (the ability name like "Defiant Anger", or a synthesized
-- "Fire Immunity 5" for innate resistances) and hovering it shows the source's
-- description. Purpose is to communicate to all players WHY the damage was reduced or
-- increased and where to look for it.
--- @class DamageModifierChatMessage: GameType
--- @field new fun(o?: table): DamageModifierChatMessage
DamageModifierChatMessage = RegisterGameType("DamageModifierChatMessage")
DamageModifierChatMessage.victimid = ""
DamageModifierChatMessage.attackerid = ""
DamageModifierChatMessage.prevented = 0  -- damage prevented (>0) or added by weakness (<0)
DamageModifierChatMessage.rating = 0     -- the immunity/weakness value (signed); used for innate hover text
DamageModifierChatMessage.damageType = ""
DamageModifierChatMessage.source = ""            -- name of the ability/resistance providing it (the headline)
DamageModifierChatMessage.sourceDescription = "" -- description shown on hover (empty for innate -> synthesized in Render)
DamageModifierChatMessage.abilityName = ""       -- the ability/attack that inflicted the damage

-- Battle-compass colors (see MCDMInitiativeBar): heroes-turn blue for an immunity,
-- enemy-turn red for a weakness. The same MCDM shield image is used for both -- only
-- the color differentiates immunity from weakness.
local g_damageModifierImmunityColor = "#1194FF"
local g_damageModifierWeaknessColor = "#DE1E47"
local g_damageModifierShield = "c86775c1-72d6-4a46-8493-a8b9c341a1ee"

function DamageModifierChatMessage:GetVictimToken()
    return dmhub.GetCharacterById(self.victimid)
end

function DamageModifierChatMessage:GetAttackerToken()
    if self.attackerid == nil or self.attackerid == "" then
        return nil
    end
    return dmhub.GetCharacterById(self.attackerid)
end

function DamageModifierChatMessage.Render(self, message)
    local victimToken = self:GetVictimToken()
    if victimToken == nil or not victimToken.valid then
        return nil
    end

    -- Direction is taken from the damage that was actually prevented/added.
    local immunity = self.prevented > 0
    local chipColor = cond(immunity, g_damageModifierImmunityColor, g_damageModifierWeaknessColor)

    -- Headline: the trait/source that modified the damage (e.g. "Defiant Anger" or the
    -- synthesized "Fire Immunity 5"). Hovering it shows the source's description. For a
    -- modifier the description is supplied; for an innate resistance we synthesize one
    -- here using the creature's name so the hover never falls through to the card's
    -- default timestamp tooltip.
    local sourceName = self:try_get("source", "")
    local hoverDescription = self:try_get("sourceDescription", "")
    if hoverDescription == "" then
        local rating = self:try_get("rating", 0)
        if rating == 0 then rating = self.prevented end
        local typeWord = ""
        local dt = self.damageType
        if dt ~= nil and dt ~= "" and string.lower(dt) ~= "all" then
            typeWord = string.lower(dt) .. " "
        end
        local vname = "This creature"
        if victimToken.canLocalPlayerSeeName and victimToken.name ~= nil then
            vname = "The " .. victimToken.name
        end
        hoverDescription = string.format("%s has %sdamage %s %d", vname, typeWord,
            cond(immunity, "immunity", "weakness"), math.abs(rating))
    end

    local headlineLabel = gui.Label{
        classes = {"action-log-name", "sizeS", "bold"},
        color = chipColor,
        text = sourceName,
        linger = function(element)
            gui.Tooltip{ maxWidth = 400, text = hoverDescription }(element)
        end,
    }

    -- A common height for everything in the row so the attacker portrait, shield and
    -- number all share the same size and vertical center.
    local rowHeight = 40

    local attackerToken = self:GetAttackerToken()
    local attackerPortrait = nil
    if attackerToken ~= nil and attackerToken.valid then
        attackerPortrait = gui.CreateTokenImage(attackerToken, {
            width = rowHeight,
            height = rowHeight,
            halign = "center",
            valign = "center",
        })
    end

    -- The chip: the MCDM shield tinted blue for an immunity or red for a weakness. No
    -- text overlay -- the big delta number sits next to it instead.
    local chip = gui.Panel{
        width = rowHeight,
        height = rowHeight,
        valign = "center",
        bgimage = g_damageModifierShield,
        bgcolor = chipColor,
    }

    -- The damage delta in big white text, next to the shield: negative when an immunity
    -- reduced the damage (e.g. -2), positive when a weakness increased it (e.g. +3).
    local deltaLabel = gui.Label{
        width = "auto",
        height = rowHeight,
        valign = "center",
        textAlignment = "left",
        fontSize = 28,
        bold = true,
        color = "white",
        text = string.format("%+d", -self.prevented),
    }

    -- Fixed-height row, width auto so the attacker portrait, shield and number pack
    -- tightly together on the left and share a single vertical center line.
    local mainRow = gui.Panel{
        width = "auto",
        height = rowHeight,
        halign = "left",
        flow = "horizontal",
        valign = "center",
        attackerPortrait,
        gui.Panel{ width = 6, height = 1 },
        chip,
        gui.Panel{ width = 8, height = 1 },
        deltaLabel,
    }

    local content = {headlineLabel, mainRow}

    -- The ability/attack that inflicted the damage, so players can see which attack
    -- didn't land full damage (e.g. "Ranged Free Strike").
    local abilityName = self:try_get("abilityName", "")
    if abilityName ~= "" then
        content[#content+1] = gui.Label{
            classes = {"action-log-subtext", "sizeXxs", "fgMuted"},
            text = abilityName,
        }
    end

    local card = CreateActionLogCard{
        token = victimToken,
        hideName = true,
        content = content,
    }

    return gui.Panel{
        classes = {"chat-message-panel"},
        flow = "vertical",
        width = "100%",
        height = "auto",
        -- Defining our own linger stops the Action Log from attaching its default
        -- timestamp tooltip (which renders garbage for these messages). Hovering
        -- anywhere on the card now shows the source's description instead.
        linger = function(element)
            gui.Tooltip{ maxWidth = 400, text = hoverDescription }(element)
        end,
        refreshMessage = function(element, message)
        end,
        card,
    }
end

--- The single immunity or weakness entry that matches this damage type (or "all"): the largest
--- immunity, or the worst weakness. Stacking entries are not added up, so others counts every other
--- matching entry; when it is above 0 the hit was changed by more than this one entry.
--- @param damageType string The hit's damage type ("fire", "magic fire", "untyped").
--- @param immunity boolean True to find an immunity, false a weakness.
--- @return ResistanceEntry|nil entry
--- @return integer others
function creature:DamageResistanceEntry(damageType, immunity)
    local dt = string.lower(damageType or "")
    if string.startswith(dt, "magic ") then dt = string.sub(dt, 7)
    elseif string.startswith(dt, "magical ") then dt = string.sub(dt, 9) end

    local bestEntry = nil
    local matching = 0
    for _, entry in ipairs(self:CalculateResistances()) do
        if entry.apply == "Damage Reduction" and (entry.damageType == dt or entry.damageType == "all") then
            local dr = entry:try_get("dr", 0)
            if dr ~= 0 then
                matching = matching + 1
            end
            if immunity and dr > 0 then
                if bestEntry == nil or dr > bestEntry:try_get("dr", 0) then bestEntry = entry end
            elseif (not immunity) and dr < 0 then
                if bestEntry == nil or dr < bestEntry:try_get("dr", 0) then bestEntry = entry end
            end
        end
    end
    return bestEntry, bestEntry ~= nil and matching - 1 or matching
end

-- Per-encounter hero stat tracking hangs off the central attack-damage path. The base
-- creature.InflictDamageInstance (DMHub Game Rules/Creature.lua) is the single choke
-- point that knows the victim (self), the attacker (symbols.attacker), and the actual
-- post-resistance damage that landed (result.damageDealt). We wrap it here, in the
-- Draw Steel layer, rather than reaching for the DS-specific LiveEncounter from the
-- system-agnostic base file. It runs once on the resolving client (inside the damaging
-- ModifyProperties execute, alongside the existing cast:CountDamage), so the networked
-- increment is not multiplied across clients.
--
-- LiveEncounter.TrackHeroStats is fully self-guarding: it no-ops unless the token
-- resolves to a hero participating in the current live encounter (a summon attributes
-- to its summoner), so feeding it every victim/attacker here is safe -- monsters,
-- objects, and out-of-combat hits are silently ignored.
local g_baseInflictDamageInstance = creature.InflictDamageInstance
function creature.InflictDamageInstance(self, amount, damageType, keywords, sourceDescription, symbols)
    --Snapshot temporary stamina (and who granted it) before the hit. Temp stamina is
    --consumed inside TakeDamage, AFTER the base call computes result.damageDealt, so
    --damageDealt is the pre-temp post-resistance amount. We split it into the part
    --soaked by temp stamina (damagePrevention, credited to the granter) and the actual
    --stamina loss (damageTaken). tempSource must be read now: SetTemporaryHitpoints
    --clears it when the pool empties during this very call.
    local tempBefore = self:TemporaryHitpoints()
    local tempSource = self:try_get("temporary_hitpoints_source")
    local hpBefore = self:CurrentHitpoints()

    local result = g_baseInflictDamageInstance(self, amount, damageType, keywords, sourceDescription, symbols)

    local landed = (type(result) == "table" and result.damageDealt) or 0

    --damage prevented by the victim's own damage immunity, applied inside the base
    --call: the pre-immunity amount (floored the same way the base call floors it)
    --minus what landed. Clamped at zero so vulnerability/amplification, which
    --increase damage, never record negative prevention. Credited to the victim --
    --it is their immunity. Tracked outside the landed > 0 block because full
    --immunity (landed == 0) is the maximal prevention case.
    local immunityPrevented = math.floor(amount) - landed
    if immunityPrevented > 0 then
        local victimToken = dmhub.LookupToken(self)
        if victimToken ~= nil then
            LiveEncounter.TrackHeroStats(victimToken.charid, "damagePrevention", immunityPrevented)
        end
    end

    -- Communicate to all players when an active damage immunity or weakness modified
    -- this hit. immunityPrevented is non-zero only when the resistance actually took
    -- effect: positive when an immunity reduced the damage, negative when a weakness
    -- increased it. Bypassed immunities (cannotBeReduced / Ignore X Immunity) leave it
    -- at zero, so they correctly produce no entry.
    if immunityPrevented ~= 0 and math.floor(amount) > 0 then
        local victimToken = dmhub.LookupToken(self)
        if victimToken ~= nil then
            local immunity = immunityPrevented > 0

            -- Find the resistance entry that drove this modification so we can name its source.
            local bestEntry = self:DamageResistanceEntry(damageType, immunity)

            -- Name + description of the source. Modifier-sourced entries carry e.source
            -- (the ability name, e.g. "Defiant Anger"); innate resistances do not, so we
            -- synthesize "Fire Immunity 5". sourceDescriptionText is left empty for innate
            -- resistances -- Render builds the hover text from the rating and creature name.
            local sourceName = ""
            local sourceDescriptionText = ""
            local rating = immunityPrevented
            if bestEntry ~= nil then
                rating = bestEntry:try_get("dr", immunityPrevented)
                local entrySource = bestEntry:try_get("source")
                if entrySource ~= nil and entrySource ~= "" then
                    sourceName = entrySource
                    for _, mod in ipairs(self:GetActiveModifiers()) do
                        if mod.mod ~= nil and mod.mod.name == entrySource then
                            sourceDescriptionText = mod.mod:try_get("description", "")
                            break
                        end
                    end
                else
                    local prefix = ""
                    local etype = bestEntry:try_get("damageType", "all")
                    if string.lower(etype) ~= "all" then
                        prefix = string.upper(string.sub(etype, 1, 1)) .. string.sub(etype, 2) .. " "
                    end
                    sourceName = string.format("%s%s %d", prefix, cond(immunity, "Immunity", "Weakness"), math.abs(rating))
                end
            end

            local attacker = symbols ~= nil and symbols.attacker or nil
            local attackerToken = (attacker ~= nil and attacker ~= self) and dmhub.LookupToken(attacker) or nil

            -- Monster Info: an innate immunity or weakness that changed the damage
            -- reveals that stat block entry to the players (self-guarding).
            if bestEntry ~= nil then
                MonsterKnowledge.RecordDamageModifier(self, bestEntry)
            end

            -- The ability/attack that inflicted the damage (e.g. "Ranged Free Strike").
            -- Prefer the ability's name; fall back to the damage source description string.
            local abilityName = ""
            if symbols ~= nil and symbols.ability ~= nil then
                abilityName = symbols.ability:try_get("name", "")
            end
            if abilityName == "" and type(sourceDescription) == "string" then
                abilityName = sourceDescription
            end

            chat.SendCustom(DamageModifierChatMessage.new{
                victimid = victimToken.charid,
                attackerid = attackerToken ~= nil and attackerToken.charid or "",
                prevented = immunityPrevented,
                rating = rating,
                damageType = damageType,
                source = sourceName,
                sourceDescription = sourceDescriptionText,
                abilityName = abilityName,
            })
        end
    end

    if landed > 0 then
        --How much of the landed damage temporary stamina absorbed this hit. Damage
        --never raises temp stamina, and the only temp reduction during the base call
        --is this hit, so the before/after delta is the absorbed amount.
        local absorbed = tempBefore - self:TemporaryHitpoints()
        if absorbed < 0 then absorbed = 0 end
        if absorbed > landed then absorbed = landed end
        local staminaLoss = landed - absorbed

        --damage taken by the victim -- only actual stamina loss, not what temp
        --stamina soaked.
        if staminaLoss > 0 then
            local victimToken = dmhub.LookupToken(self)
            if victimToken ~= nil then
                LiveEncounter.TrackHeroStats(victimToken.charid, "damageTaken", staminaLoss)
            end
        end

        --damage prevented by temporary stamina, credited to whoever granted it. This
        --intentionally keys on the grantor, not the victim, so a hero who shields a
        --non-hero ally still gets the credit. TrackHeroStats self-guards to heroes in
        --the encounter, so an unknown / non-hero grantor is dropped.
        if absorbed > 0 and tempSource ~= nil then
            LiveEncounter.TrackHeroStats(tempSource, "damagePrevention", absorbed)
        end

        --Split the landed damage into the part that mattered (damageDealt) and the
        --excess past what was needed to kill (overkill). Useful damage is the temp
        --stamina absorbed plus the stamina the pool actually lost, with the pool
        --loss capped at what brings the creature exactly to its kill threshold.
        --Measuring pool loss from the actual before/after delta means the minion
        --squad clamps inside TakeDamage (area damage capped at one minion's max,
        --Strikes with Multiple Targets ignoring redundant instances) are respected
        --without re-deriving them here.
        local poolLoss = hpBefore - self:CurrentHitpoints()
        if poolLoss < 0 then poolLoss = 0 end
        local usefulCapacity = hpBefore - self:KillThresholdStamina()
        if usefulCapacity < 0 then usefulCapacity = 0 end
        if poolLoss > usefulCapacity then poolLoss = usefulCapacity end
        local counted = absorbed + poolLoss
        if counted > landed then counted = landed end
        local overkill = landed - counted

        --damage dealt by the attacker (nil for environmental / aura damage). The
        --attacker is still credited for damage temp stamina soaked, but not for
        --overkill, which accumulates in its own stat. Self-inflicted damage
        --(strain, collisions with yourself as the source) is the victim's
        --problem, not damage dealt -- it records damageTaken above but must not
        --inflate damageDealt or the turn-relative stats.
        local attacker = symbols ~= nil and symbols.attacker or nil
        if attacker ~= nil and attacker ~= self then
            local attackerToken = dmhub.LookupToken(attacker)
            if attackerToken ~= nil then
                if counted > 0 then
                    LiveEncounter.TrackHeroStats(attackerToken.charid, "damageDealt", counted)
                end
                if overkill > 0 then
                    LiveEncounter.TrackHeroStats(attackerToken.charid, "overkill", overkill)
                end

                --Turn-relative damage stats, both using the same overkill-excluded
                --amount as damageDealt:
                --
                --allyDamageDealt: damage an allied hero dealt while it was THIS
                --hero's turn (e.g. triggered free strikes the turn enabled),
                --credited to the hero whose turn it is. Needs the turn owner's
                --exact token, so it only applies when the current initiativeid is
                --a tokenid (true for heroes; squads/groupings use MONSTER-/grouping
                --ids). The attacker's summoner chain is walked first so a hero's
                --own summon attacking on their turn counts as their own damage,
                --not ally damage.
                --
                --enemyTurnDamage: damage the attacker dealt while an ENEMY was
                --taking their turn (triggered abilities, free strikes, etc.),
                --credited to the attacker (a summon's damage attributes to its
                --hero via TrackHeroStats). Only needs to classify which SIDE owns
                --the turn, so when the initiativeid is not a tokenid (monster
                --type groups, minion squads) any token on that initiative serves.
                if counted > 0 and dmhub.initiativeQueue ~= nil then
                    local currentId = dmhub.initiativeQueue:CurrentInitiativeId()
                    if currentId ~= nil then
                        local turnToken = dmhub.GetTokenById(currentId)

                        if turnToken ~= nil and turnToken.valid then
                            --walk to the attacker's root owner: summoner chain
                            --first, falling back to the retainer/follower mentor
                            --link (mirrors LiveEncounter.ResolveStatHero), so a
                            --hero's own follower attacking on their turn counts
                            --as their own damage, not ally damage.
                            local rootAttacker = attackerToken
                            for _ = 1, 10 do
                                local nextToken = nil
                                if rootAttacker.summonerid ~= nil and rootAttacker.summonerid ~= "" then
                                    nextToken = dmhub.GetTokenById(rootAttacker.summonerid)
                                end
                                if nextToken == nil then
                                    local rootProps = rootAttacker.properties
                                    if rootProps ~= nil and rootProps.IsRetainer ~= nil and rootProps:IsRetainer()
                                        and rootProps.GetMentor ~= nil then
                                        local mentor = rootProps:GetMentor()
                                        if mentor ~= nil then
                                            nextToken = dmhub.LookupToken(mentor)
                                        end
                                    end
                                end
                                if nextToken == nil or (not nextToken.valid) then
                                    break
                                end
                                rootAttacker = nextToken
                            end

                            if rootAttacker.charid ~= turnToken.charid and turnToken:IsFriend(attackerToken) then
                                LiveEncounter.TrackHeroStats(turnToken.charid, "allyDamageDealt", counted)
                            end
                        end

                        local sideToken = turnToken
                        if sideToken == nil or (not sideToken.valid) then
                            for _,tok in ipairs(dmhub.allTokens) do
                                if tok.valid and InitiativeQueue.GetInitiativeId(tok) == currentId then
                                    sideToken = tok
                                    break
                                end
                            end
                        end

                        if sideToken ~= nil and sideToken.valid and (not sideToken:IsFriend(attackerToken)) then
                            LiveEncounter.TrackHeroStats(attackerToken.charid, "enemyTurnDamage", counted)
                        end
                    end
                end
            end
        end
    end

    return result
end

--Per-encounter hero stats: heroic resource flow. ConsumeResource, RefreshResource,
--and AddUnboundedResource are the three engine entry points that change the heroic
--resource pool, so we wrap all three and measure the actual before/after delta of
--GetResources()[heroicResourceId]. The delta approach means clamping (gains capped
--at max, spends capped at available), no-op calls, and the combat-id rollover are
--all handled for free -- GetResources ignores stale unbounded entries from a
--previous combat, so the first gain of a new combat measures from 0, not from the
--leftover display value.
--
--Gated to characters: heroic resource sharing (a companion spending its hero's
--pool) redirects the call to the summoner hero, which re-enters these wrappers as
--the hero, so tracking the companion's outer call too would double count.
--TrackHeroStats self-guards to heroes in the live encounter as usual.
local function TrackHeroicResourceDelta(c, before)
    local after = c:GetResources()[CharacterResource.heroicResourceId] or 0
    local delta = after - before
    if delta == 0 then
        return
    end

    local token = dmhub.LookupToken(c)
    if token == nil then
        return
    end

    if delta > 0 then
        LiveEncounter.TrackHeroStats(token.charid, "heroicResourcesGained", delta)
    else
        LiveEncounter.TrackHeroStats(token.charid, "heroicResourcesSpent", -delta)
    end
end

local function HeroicResourceBefore(c, key)
    if key ~= CharacterResource.heroicResourceId or c.typeName ~= "character" then
        return nil
    end

    return c:GetResources()[CharacterResource.heroicResourceId] or 0
end

--What a creature has left of a resource a record of play follows, nil for any other.
--Actions, maneuvers and triggers are not among them: every turn spends those.
--It runs inside every spend and refresh, so a failure here reads as "not followed".
local function RecordedAmount(self, key)
    if key ~= CharacterResource.heroicResourceId and key ~= CharacterResource.surgeResourceId
        and key ~= CharacterResource.recoveryResourceId then
        return nil
    end
    local ok, amount = pcall(function()
        local info = dmhub.GetTable(CharacterResource.tableName)[key]
        local usage = info ~= nil and self:GetResourceUsage(key, info.usageLimit) or 0
        return (self:GetResources()[key] or 0) - (usage or 0)
    end)
    return ok and amount or nil
end

--Compares after the change: a spend can be routed to a mentor or a summoner, and a
--refresh can be capped, so what was asked for is not always what happened.
local function ReportResource(self, key, before, refreshType, note)
    if before == nil then
        return
    end
    local after = RecordedAmount(self, key)
    if after ~= before then
        GameSystem.NotifyPlayObservers("resource", self, key, before, after, refreshType, note)
    end
end

local g_baseConsumeResource = creature.ConsumeResource
function creature.ConsumeResource(self, key, refreshType, quantity, note)
    local before = HeroicResourceBefore(self, key)
    local amountBefore = RecordedAmount(self, key)
    local result = g_baseConsumeResource(self, key, refreshType, quantity, note)
    if before ~= nil then
        TrackHeroicResourceDelta(self, before)
    end
    ReportResource(self, key, amountBefore, refreshType, note)
    return result
end

local g_baseRefreshResource = creature.RefreshResource
function creature.RefreshResource(self, key, refreshType, quantity, note)
    local before = HeroicResourceBefore(self, key)
    local amountBefore = RecordedAmount(self, key)
    local result = g_baseRefreshResource(self, key, refreshType, quantity, note)
    if before ~= nil then
        TrackHeroicResourceDelta(self, before)
    end
    ReportResource(self, key, amountBefore, refreshType, note)
    return result
end

local g_baseAddUnboundedResource = creature.AddUnboundedResource
function creature.AddUnboundedResource(self, key, quantity, note)
    local before = HeroicResourceBefore(self, key)
    local amountBefore = RecordedAmount(self, key)
    local result = g_baseAddUnboundedResource(self, key, quantity, note)
    if before ~= nil then
        TrackHeroicResourceDelta(self, before)
    end
    ReportResource(self, key, amountBefore, "unbounded", note)
    return result
end

creature.minionDamageTime = 0

--Largest damage each strike has dealt to a minion squad's shared pool:
--g_summonerSquadCastDamage[cast][ability][squadName] = amount. One cast covers a whole activation,
--including abilities it invokes, so the ability splits a repeated or free strike from the one that triggered it.
local g_summonerSquadCastDamage = setmetatable({}, {__mode = "k"})

--Batching and confirmation gating for the "squadminiondeaths" trigger.
--
--A single cast that hits several minions of a squad applies damage in
--SEPARATE TakeDamage calls (one per target), each of which can empty one
--stamina band. A naive per-call dispatch would fire the trigger once per
--call with 1 kill each, so a condition like "Minions Killed >= 2" could
--never pass on the canonical area-wipe case. Each application's kills
--therefore accumulate into a batch keyed by (squad, cast identity).
--
--A batch does NOT flush on a timer: squad minion deaths are not real until
--the director confirms them by clicking the red skulls, which fires the
--creaturedeath trigger and then calls creature:MinionDeath() on the
--confirmed minion (see DrawSteelTokenHud.lua). Flushing earlier races that
--flow: the placement UI of a triggered summon goes up underneath the
--confirmation clicks and the Monster Death removals tear it down. Instead
--the batch flushes exactly when the number of CONFIRMED deaths reaches the
--batch's kill count. Confirmations are observed two ways:
--  * synchronously, via the creature:MinionDeath() wrapper below, on the
--    client where the skulls are clicked; and
--  * by polling, for batches held on a different client than the one
--    confirming (damage accumulates on the damaging client, confirmation
--    happens on the director's): a recorded squad member whose token has
--    been removed or marked minionDead counts as confirmed.
--If the director never confirms, the batch simply stays pending: deaths
--that were never confirmed never happened. A batch is dropped if the
--squad's shared pool is healed back above the killed bands (deaths undone).
--
--The flush dispatches the trigger event ONCE per damage type group (2 fire
--kills + 1 untyped kill in one cast = one dispatch with 2 kills of fire and
--one dispatch with 1 kill of none), on a single creature so a squad-wide
--trait fires once, not once per member: a live surviving squad member when
--one exists (reliable now that confirmations are complete), or on a full
--squad wipe the last-confirmed minion at its confirmation moment, while its
--token is still valid (the Monster Death removal lands behind a Delay
--behavior). Damage with no cast (falling, terrain) gets its own batch per
--application but is confirmation-gated all the same.
local g_squadMinionDeathBatches = {}
local g_squadMinionDeathBatchSeq = 0

--Flushes the batch if enough deaths are confirmed. lastConfirmed is the
--creature whose confirmation completed the batch (nil on the polling path);
--it is the dispatch target on a full squad wipe, while its token is still
--valid.
local function CheckFlushSquadMinionDeathBatch(key, lastConfirmed)
    local batch = g_squadMinionDeathBatches[key]
    if batch == nil then
        return
    end

    if batch.confirmedCount < batch.totalKills then
        return
    end

    g_squadMinionDeathBatches[key] = nil

    --Prefer dispatching on a squad member that survived: still on the map,
    --not confirmed, not director-marked dead, shared pool alive. Every
    --member of the squad carries the same traits, so any live member is an
    --equivalent dispatch target, and the batch still dispatches exactly
    --once.
    local victim = nil
    for _,tok in ipairs(dmhub.GetTokens()) do
        if tok.valid and tok.properties ~= nil and tok.properties.minion
            and (not tok.properties.minionDead)
            and (not batch.confirmed[tok.charid])
            and tok.properties:MinionSquad() == batch.squadName
            and (not tok.properties:IsDead()) then
            victim = tok.properties
            break
        end
    end

    --Full squad wipe: dispatch from the last-confirmed minion before its
    --removal lands, falling back to the most recently damaged one. The
    --summon pipeline tolerates a caster that goes defunct mid-cast (see
    --ApplySummonLook and the auto-place fallback in AbilitySummon.lua).
    if victim == nil then
        victim = lastConfirmed
    end
    if victim == nil or dmhub.LookupToken(victim) == nil then
        victim = batch.victim
    end
    if victim == nil or dmhub.LookupToken(victim) == nil then
        return
    end

    --the damage behind the deaths, all types together.
    local batchDamage = 0
    for _, group in pairs(batch.groups) do
        batchDamage = batchDamage + (group.damage or 0)
    end
    GameSystem.NotifyPlayObservers("minionsdied", victim, {
        squad = batch.squadName,
        killed = batch.totalKills,
        left = batch.expectedBands,
        cast = batch.cast,
        damage = batchDamage,
        each = batch.singleHealth,
    })

    for damagetype,group in pairs(batch.groups) do
        victim:DispatchEvent("squadminiondeaths", {
            minionskilled = group.kills,
            damage = group.damage,
            damagetype = damagetype,
            attacker = group.attacker,
            hasattacker = group.attacker ~= nil,
            cast = batch.cast,
            hascast = batch.cast ~= nil,
        })
    end
end

--Synchronous confirmation hook: called from the creature:MinionDeath()
--wrapper below at the moment a minion death is confirmed on this client.
local function NoteSquadMinionDeathConfirmed(minion)
    if not minion.minion then
        return
    end
    local squadName = minion:MinionSquad()
    if squadName == nil then
        return
    end
    local token = dmhub.LookupToken(minion)
    if token == nil then
        return
    end
    local charid = token.charid

    for key,batch in pairs(g_squadMinionDeathBatches) do
        if batch.squadName == squadName and batch.members[charid] and (not batch.confirmed[charid]) then
            batch.confirmed[charid] = true
            batch.confirmedCount = batch.confirmedCount + 1
            CheckFlushSquadMinionDeathBatch(key, minion)
        end
    end
end

--Polling observer for a pending batch: picks up confirmations that happened
--on another client (a recorded member's token removed or marked minionDead)
--and drops the batch if the squad's pool has been healed back above the
--killed bands. Never fires the trigger on time alone.
local function PollSquadMinionDeathBatch(key)
    local batch = g_squadMinionDeathBatches[key]
    if batch == nil then
        return
    end

    for charid,_ in pairs(batch.members) do
        if not batch.confirmed[charid] then
            local tok = dmhub.GetTokenById(charid)
            if tok == nil or (not tok.valid) or tok.properties == nil or tok.properties.minionDead then
                batch.confirmed[charid] = true
                batch.confirmedCount = batch.confirmedCount + 1
            end
        end
    end

    --deaths undone: a live member's pool shows more full stamina bands than
    --the last damage application left behind. Drop the batch.
    if batch.singleHealth ~= nil and batch.singleHealth > 0 then
        for _,tok in ipairs(dmhub.GetTokens()) do
            if tok.valid and tok.properties ~= nil and tok.properties.minion
                and (not tok.properties.minionDead)
                and tok.properties:MinionSquad() == batch.squadName then
                local bands = math.max(0, math.ceil(tok.properties:CurrentHitpoints() / batch.singleHealth))
                if bands > batch.expectedBands then
                    g_squadMinionDeathBatches[key] = nil
                    return
                end
                break
            end
        end
    end

    CheckFlushSquadMinionDeathBatch(key, nil)

    if g_squadMinionDeathBatches[key] ~= nil then
        dmhub.Schedule(0.3, function()
            if mod.unloaded then
                return
            end
            PollSquadMinionDeathBatch(key)
        end)
    end
end

--Records one damage application's minion kills into the per-cast batch.
--Counts kills even when there is no attacker. minionsAfter/healthSingle
--describe the pool state this application left behind; the poll uses them
--for the healed-back staleness check.
local function AccumulateSquadMinionDeaths(victim, eventArg, minionsKilled, minionsAfter, healthSingle)
    local squadName = victim:MinionSquad() or "squad"

    local castKey
    if eventArg.cast ~= nil then
        castKey = tostring(eventArg.cast)
    else
        --no cast to batch against: each damage application is its own batch.
        g_squadMinionDeathBatchSeq = g_squadMinionDeathBatchSeq + 1
        castKey = string.format("nocast-%d", g_squadMinionDeathBatchSeq)
    end

    local key = string.format("%s|%s", squadName, castKey)
    local batch = g_squadMinionDeathBatches[key]
    if batch == nil then
        --record the squad's live membership now, before any confirmation:
        --confirmations are counted strictly against this set.
        local members = {}
        for _,tok in ipairs(dmhub.GetTokens()) do
            if tok.valid and tok.properties ~= nil and tok.properties.minion
                and (not tok.properties.minionDead)
                and tok.properties:MinionSquad() == squadName then
                members[tok.charid] = true
            end
        end

        batch = {
            victim = victim,
            squadName = squadName,
            cast = eventArg.cast,
            groups = {},
            totalKills = 0,
            members = members,
            confirmed = {},
            confirmedCount = 0,
            expectedBands = 0,
            singleHealth = healthSingle,
        }
        g_squadMinionDeathBatches[key] = batch

        dmhub.Schedule(0.3, function()
            if mod.unloaded then
                return
            end
            PollSquadMinionDeathBatch(key)
        end)
    end

    batch.victim = victim
    batch.totalKills = batch.totalKills + minionsKilled
    batch.expectedBands = minionsAfter
    batch.singleHealth = healthSingle

    local damagetype = eventArg.damagetype or "none"
    local group = batch.groups[damagetype]
    if group == nil then
        group = { kills = 0, damage = 0, attacker = nil }
        batch.groups[damagetype] = group
    end
    group.kills = group.kills + minionsKilled
    group.damage = group.damage + (eventArg.damage or 0)
    if group.attacker == nil then
        group.attacker = eventArg.attacker
    end
end

--Confirmation wrapper: DrawSteelTokenHud's skull click calls MinionDeath()
--on the confirmed minion right after firing its creaturedeath trigger.
--Count the confirmation (possibly flushing a completed batch) BEFORE the
--base implementation runs, while the squad bookkeeping is still intact and
--the minion's token is still valid.
local g_baseMinionDeath = creature.MinionDeath
function creature:MinionDeath()
    --Logs the numbers this client used to decide the minion died.
    pcall(function()
        local squad = self:try_get("_tmp_minionSquad")
        local tok = dmhub.LookupToken(self)
        local summonerid = tok ~= nil and tok.summonerid or nil
        local summonerFound = summonerid ~= nil and dmhub.GetCharacterById(summonerid) ~= nil
        print(string.format("MINIONDEATH:: %s squad=%s healthSingle=%s singleNow=%s damage=%s live=%s summoner=%s found=%s",
            tostring(tok ~= nil and tok.charid or nil),
            tostring(squad ~= nil and squad.name or nil),
            tostring(squad ~= nil and squad.health_single or nil),
            tostring(self:SingleMinionMaxStamina()),
            tostring(squad ~= nil and squad.damage_taken or nil),
            tostring(squad ~= nil and squad.liveMinions or nil),
            tostring(summonerid), tostring(summonerFound)))
    end)
    NoteSquadMinionDeathConfirmed(self)
    g_baseMinionDeath(self)
end

--Running total of damage this creature has taken during the current combat turn
--(anyone's turn), counting what temporary Stamina absorbed. Take Damage triggers
--see it as Damage This Turn, e.g. the Elementalist's "5 x Reason in one turn" rule.
creature.damageTakenThisTurn = 0
creature.damageTakenThisTurnId = ""

--Adds amount to the per-turn total and returns the new total. Outside combat
--there is no turn to accumulate over, so it just returns amount.
local function AccumulateDamageThisTurn(self, amount)
    local q = dmhub.initiativeQueue
    local turnid = q ~= nil and q:GetTurnId() or nil
    if turnid == nil then
        return amount
    end
    if self.damageTakenThisTurnId ~= turnid then
        self.damageTakenThisTurnId = turnid
        self.damageTakenThisTurn = 0
    end
    self.damageTakenThisTurn = self.damageTakenThisTurn + amount
    return self.damageTakenThisTurn
end

--Damage taken from the most recent ability, shown to Take Damage triggers as Ability
--Damage. Saved on the creature so hits that resolve on different clients still add up.
--A hit from another ability starts a new total.
creature.abilityDamageCastId = ""
creature.abilityDamageTotal = 0

--- Adds this hit to the total for the ability that dealt it.
--- Collision damage carries the pushing cast's id (abilitydamagecastid, set by the
--- damage behavior from the collide event), so it counts toward the ability that
--- moved the creature. Any other ability damage is keyed by its own cast.
--- @param self creature the creature taking the damage
--- @param info table the TakeDamage info
--- @param amount number damage this hit dealt, including any absorbed by temporary Stamina
--- @return number total damage from that ability so far, or amount when no ability dealt it
local function AccumulateAbilityDamage(self, info, amount)
    local castid = info.abilitydamagecastid
    if (castid == nil or castid == "") and info.cast ~= nil then
        castid = info.cast:EnsureGuid()
    end
    if type(castid) ~= "string" or castid == "" then
        return amount
    end
    if self.abilityDamageCastId ~= castid then
        self.abilityDamageCastId = castid
        self.abilityDamageTotal = 0
    end
    self.abilityDamageTotal = self.abilityDamageTotal + amount
    return self.abilityDamageTotal
end

--True only on TargetableObject (a map object with a Targetable component). Lets the
--damage path skip creature-only outcomes such as the hero "dying" branch.
creature.isMapObject = false

function creature.TakeDamage(self, amount, note, info)
    info = info or {}
    if type(amount) == 'string' then
        amount = dmhub.RollInstant(amount)
    end

    if type(amount) ~= 'number' then
        return
    end

    if amount <= 0 and note == nil then
        return
    end

    if amount < 0 then
        amount = 0
    end

    local attackerid = nil
    if info.attacker ~= nil then
        attackerid = dmhub.LookupTokenId(info.attacker)
    end

    if attackerid ~= nil and attackerid == dmhub.LookupTokenId(self) then
        attackerid = nil

        print("ATTACKER:: pusher:", info.pusher)
        local pusher = info.pusher or
        (info.ability ~= nil and info.ability.name == "Fall Damage" and rawget(self, "_tmp_lastpusher"))
        --Truthy test, not ~= nil: the fallback expression above yields false (not nil)
        --when there is no pusher, which used to label all self-inflicted damage "push".
        if pusher then
            if type(pusher) == "function" then
                pusher = pusher("self")
            end

            attackerid = dmhub.LookupTokenId(pusher)
            info.damagetype = "push"
            if info.ability ~= nil then
                if info.ability.name == "Collision" then
                    info.damagetype = "collide"
                elseif info.ability.name == "Fall Damage" then
                    info.damagetype = "fall"
                end
            end
        end
    end

    print("ATTACKER:: attacker", dmhub.LookupTokenId(self), "vs", attackerid)
    self:RecordDamageEntry {
        damage = amount,
        damage_type = info.damagetype,
        attackerid = attackerid,
        sound = info.damagesound,
    }

    if info.damagetype == "collide" then
        local forcedMovementCast = self:try_get("_tmp_forcedMovementCast")
        if forcedMovementCast ~= nil then
            forcedMovementCast:CountForcedMovementDamage(amount, self)
        end
    end

    if self.minion then
        --The damage before the squad rules below reduce it. History must not count those reductions as immunity.
        local minionDamageBeforeSquadRules = amount
        if info ~= nil and info.cast ~= nil and info.keywords ~= nil and info.keywords:Has("Strike")
            and (self:CalculateNamedCustomAttribute("Minion Multi Target") or 0) > 0 then
            --"Strikes with Multiple Targets" rule: when a single Strike damages multiple minions in this squad,
            --the shared Stamina pool only takes the largest single instance.
            local squadName = self:MinionSquad()
            if squadName ~= nil then
                local strikesInCast = g_summonerSquadCastDamage[info.cast]
                if strikesInCast == nil then
                    strikesInCast = {}
                    g_summonerSquadCastDamage[info.cast] = strikesInCast
                end
                --Damage paths that pass no ability fall back to one entry for the whole cast.
                local strikeKey = info.ability or info.cast
                local strikeDamageBySquad = strikesInCast[strikeKey]
                if strikeDamageBySquad == nil then
                    strikeDamageBySquad = {}
                    strikesInCast[strikeKey] = strikeDamageBySquad
                end
                local prev = strikeDamageBySquad[squadName] or 0
                local preClampAmount = amount
                if amount <= prev then
                    amount = 0
                else
                    strikeDamageBySquad[squadName] = amount
                    amount = amount - prev
                end
                if amount < preClampAmount then
                    --Record the rule firing in this minion's stamina stat history so the player can see why the pool did not take the full damage.
                    local attackerid = nil
                    if info.attacker ~= nil then
                        attackerid = dmhub.LookupTokenId(info.attacker)
                    end
                    local sourceName = (info.ability ~= nil and info.ability.name) or "strike"
                    self:GetStatHistory("stamina"):Append{
                        attackerid = attackerid,
                        note = string.format("Squad pool ignored %d damage from %s (Strikes with Multiple Targets)", preClampAmount - amount, sourceName),
                        set = self:CurrentHitpoints(),
                        disposition = "good",
                    }
                end
            end
        end

        if info.keywords ~= nil and info.keywords:Has("area") then
            --area damage can't do more than a single minion's max hitpoints.
            amount = math.min(self:SingleMinionMaxStamina(), amount)
        end

        --Summoner "excess damage" rule: when an attack overkills the squad's shared Stamina pool
        --(there is leftover damage after the last minion in the squad dies), the summoner takes a
        --flat 2 + their level. currentHp is the pool remaining before this hit, so currentHp > 0 and
        --amount > currentHp means this blow both empties the pool and has excess. Gated by the
        --"Minion Summoner Overflow" custom attribute so only summoner squads use it.
        if (self:CalculateNamedCustomAttribute("Minion Summoner Overflow") or 0) > 0 then
            local currentHp = self:CurrentHitpoints()
            if currentHp > 0 and amount > currentHp then
                local selfToken = dmhub.LookupToken(self)
                if selfToken ~= nil and selfToken.summonerid then
                    local summonerToken = dmhub.GetTokenById(selfToken.summonerid)
                    if summonerToken ~= nil and summonerToken.valid
                        and (summonerToken.properties:CalculateNamedCustomAttribute("Prevent Overflow Damage") or 0) <= 0 then
                        --The "Prevent Overflow Damage" custom attribute on the summoner exempts them from this rule.
                        local overflowDamage = 2 + summonerToken.properties:CharacterLevel()
                        summonerToken:ModifyProperties {
                            description = "Squad destroyed (excess damage)",
                            combine = true,
                            execute = function()
                                summonerToken.properties:TakeDamage(overflowDamage, "Squad destroyed (excess damage)")
                            end,
                        }

                        --Announce the excess damage in the action log, reusing the damage
                        --behavior's chat message card (caster portrait + detail + "N damage").
                        chat.SendCustom(ActivatedAbilityDamageChatMessage.new{
                            amount = overflowDamage,
                            damageType = "",
                            chatMessage = "Squad destroyed (excess damage)",
                            casterid = summonerToken.charid,
                            targetids = {},
                        })
                    end
                end
            end
        end

        --Capture the squad pool before this hit so we can count how many minions
        --it kills (a single blow can empty several single-minion stamina bands).
        local minionKillHealthSingle = self:SingleMinionMaxStamina()
        local minionKillHpBefore = self:CurrentHitpoints()

        self:SetCurrentHitpoints(self:CurrentHitpoints() - amount, note)

        self.minionDamageTime = ServerTimestamp()

        --Tell History about the hit, as the regular path below does. History shows any gap
        --between raw and landed as immunity, so the squad rules' reductions come off raw too.
        local squadCut = minionDamageBeforeSquadRules - amount
        GameSystem.NotifyPlayObservers("damage", self, {
            landed = amount,
            lost = amount,
            raw = (info.rawdamage or minionDamageBeforeSquadRules) - squadCut,
            damagetype = info.damagetype or "untyped",
            source = info.sourcedescription or note,
            cast = info.cast,
            startofturn = info.startofturn,
        })

        local eventArg = shallow_copy_table(info)
        if eventArg.attacker == self then
            --we don't ever regard us as attacking ourselves. This would make conditions doing damage to us trigger an attack on ourselves.
            eventArg.attacker = nil
        end
        eventArg.damage = amount
        eventArg.abilitydamage = AccumulateAbilityDamage(self, info, amount)
        --the minion path never draws on temporary Stamina, so the two are equal.
        eventArg.fulldamage = amount
        eventArg.damagethisturn = AccumulateDamageThisTurn(self, math.max(0, amount))
        --rawdamage is only set by InflictDamageInstance; a direct TakeDamage had no
        --immunity applied, so its raw damage is just the amount.
        eventArg.rawdamage = info.rawdamage or amount
        eventArg.damageimmunity = info.damageImmunity and info.damageImmunity.dr ~= nil
        eventArg.damagetype = eventArg.damagetype or "none"
        eventArg.damagedice = eventArg.damagedice or StringSet.new{}
        eventArg.hasattacker = eventArg.attacker ~= nil
        eventArg.surges = info.surges or 0
        eventArg.edges = 0
        eventArg.banes = 0
        if info.cast then
            eventArg.edges = info.cast.boonsApplied
            eventArg.banes = info.cast.banesApplied
            for _, target in ipairs(info.cast.targets or {}) do
                if target.token ~= nil and target.token.properties == self then
                    --Number of Attackers counts creatures. A creature with extra free strikes
                    --(Sprite Dandeknight) lands several strikes but is still one attacker.
                    eventArg.numberofattackers = target.numAttackingCreatures or target.numAttackers or 1
                end
            end
        end

        if (not info.doesNotTrigger) and amount > 0 then
            print("LOSEHITPOINTS:: DO LOSE", info.doesNotTrigger)
            self:DispatchEvent("losehitpoints", eventArg)
        end

        --Forced movement can pass the pusher as an ability-symbols function. Unwrap it so
        --the death skull can call methods on whoever is stored here.
        if eventArg.attacker == nil or dmhub.LookupTokenId(eventArg.attacker) == dmhub.LookupTokenId(self) then
            self._tmp_lastattacker = Utils.ResolveGoblinScriptObject(eventArg.pusher)
            print("ATTACKER::", dmhub.LookupTokenId(self:try_get("_tmp_lastattacker")))
        else
            self._tmp_lastattacker = Utils.ResolveGoblinScriptObject(eventArg.attacker)
            print("ATTACKER::", dmhub.LookupTokenId(self:try_get("_tmp_lastattacker")))
        end
        self._tmp_lastdamagetype = eventArg.damagetype

        if eventArg.attacker ~= nil and (not info.doesNotTrigger) then
            local attacker = eventArg.attacker
            local args = {
                target = self,
                damage = amount,
                fulldamage = amount,
                rawdamage = eventArg.rawdamage,
                damagetype = eventArg.damagetype,
                keywords = eventArg.keywords,
                surges = eventArg.surges,
                edges = eventArg.edges,
                banes = eventArg.banes,
                hasability = eventArg.hasability,
                ability = eventArg.ability,
                usedability = eventArg.ability,
                hasrolleddamage = eventArg.hasrolleddamage,
                damagedice = eventArg.damagedice,
                --The ActivatedAbilityCast associated with this damage, if any.
                --hascast lets trigger formulas guard before reading Cast.Tier etc.
                cast = eventArg.cast,
                hascast = eventArg.cast ~= nil,
                --Acolyte patron damage marker. Top-level bare symbol PatronDamage
                --in trigger formulas (matches how gainresource exposes Quantity).
                patrondamage = eventArg.patrondamage,
                numberofattackers = eventArg.numberofattackers,
            }
            attacker:DispatchEvent("dealdamage", args)
        end

        --Count how many full single-minion stamina bands this hit emptied in
        --the squad's shared pool (hpBefore -> hpBefore - amount). This
        --naturally handles "multiple minions hit with one blow": area hits
        --reduce the pool once per minion (summed across calls), and the
        --Strikes-with-Multiple-Targets clamp leaves amount == 0 on the
        --redundant calls (killed == 0). Overkill is bounded by minionsBefore,
        --so the pool dropping below zero never over-counts. The count feeds
        --two consumers: the per-encounter hero kill stat (attacker only;
        --TrackHeroStats self-guards to heroes in the live encounter) and the
        --squadminiondeaths trigger batch (counted even with no attacker).
        --Minions return here and never reach the regular-monster "kills"
        --path below.
        if minionKillHealthSingle ~= nil and minionKillHealthSingle > 0 and amount > 0 then
            local minionsBefore = math.max(0, math.ceil(minionKillHpBefore / minionKillHealthSingle))
            local minionsAfter = math.max(0, math.ceil((minionKillHpBefore - amount) / minionKillHealthSingle))
            local minionsKilled = minionsBefore - minionsAfter
            if minionsKilled > 0 then
                --Cast.Kills / Cast.Killed: credit the cast now, so behaviors
                --later in the same ability see the kill.
                if info.cast ~= nil then
                    info.cast:RecordKill(self, minionsKilled)
                end

                if eventArg.attacker ~= nil then
                    local killerToken = dmhub.LookupToken(eventArg.attacker)
                    if killerToken ~= nil then
                        LiveEncounter.TrackHeroStats(killerToken.charid, "minionKills", minionsKilled)
                    end
                end

                --Monster Info: each minion death counts as a kill of its type for
                --what the players learn about it (self-guarding, never throws).
                MonsterKnowledge.RecordKill(self, eventArg.attacker, minionsKilled)

                --Victim-side: the squad records its own losses (round-bucketed, so
                --the victory screen can tell a squad wiped in round 1). Recorded
                --with or without an attacker so environmental deaths count; the
                --stat routes to the squad's initiative group.
                local victimToken = dmhub.LookupToken(self)
                if victimToken ~= nil then
                    LiveEncounter.TrackHeroStats(victimToken.charid, "deaths", minionsKilled)
                end

                --batch for the squadminiondeaths trigger; see the batching
                --machinery above TakeDamage. The batch flushes only once the
                --director confirms the deaths.
                if not info.doesNotTrigger then
                    AccumulateSquadMinionDeaths(self, eventArg, minionsKilled, minionsAfter, minionKillHealthSingle)
                end
            end
        end

        return
    end

    local isWindedAtStart = self:IsWinded()
    local isBelowZeroAtStart = self:CurrentHitpoints() <= 0
    local isDeadAtStart = self:IsDead()

    local original_amount = amount

    local instadeath = false

    if amount > 0 then
        if self:IsUnconsciousButStable() then
            self:ResetDeathSavingThrowStatus()
        elseif isDeadAtStart then
            if amount >= self:MaxHitpoints() then
                self:AddDeathSavingThrowFailure(3)
            else
                self:AddDeathSavingThrowFailure()
            end
        end

        --bypassTempStamina: damage originating "inside" a temporary-Stamina shield
        --(e.g. the Shambling Mound's sack poisoning the creature it engulfed) goes
        --straight to real Stamina instead of being absorbed by the shield.
        if not info.bypassTempStamina then
            amount = self:RemoveTemporaryHitpoints(amount, note or string.format("%d Damage", original_amount))
        end

        if amount >= self:MaxHitpoints() + self:CurrentHitpoints() then
            instadeath = true
        end
    end

    self.damage_taken = self.damage_taken + amount
    local damage_taken_maybe_negative = self.damage_taken
    self:CheckBelowZeroHitpoints()

    if amount > 0 then
        local attackerClassInfo = nil
        local attackerLabel = "unknown"
        if info.attacker ~= nil and info.attacker ~= self then
            attackerClassInfo = info.attacker:IsHero() and info.attacker:GetClass() or nil
            attackerLabel = attackerClassInfo and attackerClassInfo.name or info.attacker:try_get("monster_type", "monster")
        end
        --IsHero is true only for character, which is where GetClass lives.
        local targetClassInfo = self:IsHero() and (self --[[@as character]]):GetClass() or nil
        local abilityName = nil
        if info.ability ~= nil then
            abilityName = info.ability.name
        end
        local roundNumber = nil
        if dmhub.initiativeQueue ~= nil then
            roundNumber = dmhub.initiativeQueue.round
        end
        track("damage_dealt", {
            damage = amount,
            damageType = info.damagetype or "untyped",
            attacker = attackerLabel,
            target = targetClassInfo and targetClassInfo.name or self:try_get("monster_type", "monster"),
            targetIsHero = self:IsHero(),
            ability = abilityName,
            roundNumber = roundNumber,
            dailyLimit = 50,
        })
    end

    local eventArg = shallow_copy_table(info)
    if eventArg.attacker == self then
        --we don't ever regard us as attacking ourselves. This would make conditions doing damage to us trigger an attack on ourselves.
        eventArg.attacker = nil
    end
    eventArg.damage = amount
    --damage is the Stamina actually lost; fulldamage also counts what temporary
    --Stamina absorbed (the damage the creature took, by the rules).
    eventArg.fulldamage = original_amount
    --Counts the full damage, like Damage This Turn, so temporary Stamina does not
    --hide part of a hit from "10+ damage from one ability" triggers.
    eventArg.abilitydamage = AccumulateAbilityDamage(self, info, math.max(0, original_amount))
    eventArg.damagethisturn = AccumulateDamageThisTurn(self, math.max(0, original_amount))
    --rawdamage is only set by InflictDamageInstance; a direct TakeDamage had no
    --immunity applied, so its raw damage is just the amount.
    eventArg.rawdamage = info.rawdamage or original_amount
    eventArg.damageimmunity = info.damageImmunity and info.damageImmunity.dr ~= nil
    eventArg.damagetype = eventArg.damagetype or "untyped"
    eventArg.damagedice = eventArg.damagedice or StringSet.new{}
    eventArg.hasattacker = eventArg.attacker ~= nil
    eventArg.surges = info.surges or 0
    eventArg.edges = 0
    eventArg.banes = 0
    if info.cast then
        eventArg.edges = info.cast.boonsApplied
        eventArg.banes = info.cast.banesApplied
        for _, target in ipairs(info.cast.targets or {}) do
            if target.token ~= nil and target.token.properties == self then
                --Number of Attackers counts creatures. A creature with extra free strikes
                --(Sprite Dandeknight) lands several strikes but is still one attacker.
                eventArg.numberofattackers = target.numAttackingCreatures or target.numAttackers or 1
            end
        end
    end

    GameSystem.NotifyPlayObservers("damage", self, {
        landed = original_amount,
        lost = amount,
        raw = eventArg.rawdamage,
        damagetype = eventArg.damagetype,
        source = info.sourcedescription or note,
        cast = info.cast,
        startofturn = info.startofturn,
    })

    if (not info.doesNotTrigger) and original_amount > 0 then
        self:DispatchEvent("losehitpoints", eventArg)
    end

    --handle firing audio events.
    local isWindedNow = self:IsWinded()
    --the token the sound is about plus who caused it, so sound events can play
    --their "controlled" variant for the victim's or the attacker's controller.
    local soundArgs = {
        tokenid = dmhub.LookupTokenId(self),
        attackerid = eventArg.attacker ~= nil and dmhub.LookupTokenId(eventArg.attacker) or nil,
    }
    local isBelowZeroNow = self:CurrentHitpoints() <= 0
    local isDeadNow = self:IsDead()

    --Runaway Expansion (Gummy Ball L10): a creature reduced to 0 Stamina while grabbed
    --by a rampaging gummy ball that has Runaway Expansion swells the ball by 1 size
    --(max Draw Steel size 5 == creatureSize 8), at most once per round. The actual size
    --comes from the "Runaway Growth" ongoing effect's creatureSize modifier (gated on
    --Self.Rampaging, so size reverts the instant the rampage ends); this hook only
    --maintains the stack count on the grabbing ball.
    if isBelowZeroNow and (not isBelowZeroAtStart) then
        local grabberCharid = self:try_get("_tmp_grabbedby")
        if grabberCharid ~= nil then
            local grabberTok = dmhub.GetTokenById(grabberCharid)
            if grabberTok ~= nil and grabberTok.valid then
                local ball = grabberTok.properties
                if ball:CalculateNamedCustomAttribute("Runaway Expansion Active") > 0 then
                    local roundNum = (dmhub.initiativeQueue ~= nil) and dmhub.initiativeQueue.round or 0
                    if ball:try_get("_tmp_runawayGrewRound") ~= roundNum then
                        local current = ball:try_get("_tmp_runawayStacks", 0)
                        if current < 4 then
                            local newCount = current + 1
                            local GROWTH = "b2a7c1d4-0000-4c10-9d01-000000000002"
                            ball._tmp_runawayStacks = newCount
                            ball._tmp_runawayGrewRound = roundNum
                            ball:RemoveOngoingEffect(GROWTH)
                            ball:ApplyOngoingEffect(GROWTH, 999, {tokenid = grabberCharid}, {stacks = newCount})
                            ball:Invalidate()
                        end
                    end
                end
            end
        end
    end

    if isDeadNow then
        if not isDeadAtStart then
            if self:IsHero() then
                audio.DispatchSoundEvent("Notify.Status_Dead_Hero", soundArgs)

                --IsHero is true only for character, which is where GetClass lives.
                local heroClass = (self --[[@as character]]):GetClass()
                local attackerLabel = nil
                if eventArg.attacker ~= nil then
                    local aClassInfo = eventArg.attacker:IsHero() and eventArg.attacker:GetClass() or nil
                    attackerLabel = aClassInfo and aClassInfo.name or eventArg.attacker:try_get("monster_type", "monster")
                end
                local abilityName = nil
                if eventArg.ability ~= nil then
                    abilityName = eventArg.ability.name
                end
                local roundNumber = nil
                if dmhub.initiativeQueue ~= nil then
                    roundNumber = dmhub.initiativeQueue.round
                end

                track("hero_dead", {
                    class = heroClass and heroClass.name or "unknown",
                    level = self:try_get("level", 1),
                    ancestry = self:try_get("ancestry", "unknown"),
                    damage = eventArg.damage,
                    damageType = eventArg.damagetype or "untyped",
                    attacker = attackerLabel,
                    ability = abilityName,
                    roundNumber = roundNumber,
                    dailyLimit = 20,
                })
            else
                audio.DispatchSoundEvent("Notify.Status_Dead_Enemy", soundArgs)
            end
        end
    elseif isBelowZeroNow and not self.isMapObject then
        --Map objects never die (creature:IsDead is false for them), so without the
        --isMapObject gate a destroyed barrel played the hero-dying sting and fired
        --"dying". Objects get "objectdestroyed" from TargetableObject.TakeDamage instead.
        if not isBelowZeroAtStart then
            audio.DispatchSoundEvent("Notify.Status_Dying_Hero", soundArgs)

            if self:IsHero() then
                --IsHero is true only for character, which is where GetClass lives.
                local heroClass = (self --[[@as character]]):GetClass()
                local attackerLabel = nil
                if eventArg.attacker ~= nil then
                    local aClassInfo = eventArg.attacker:IsHero() and eventArg.attacker:GetClass() or nil
                    attackerLabel = aClassInfo and aClassInfo.name or eventArg.attacker:try_get("monster_type", "monster")
                end
                local abilityName = nil
                if eventArg.ability ~= nil then
                    abilityName = eventArg.ability.name
                end
                local roundNumber = nil
                if dmhub.initiativeQueue ~= nil then
                    roundNumber = dmhub.initiativeQueue.round
                end

                track("hero_down", {
                    class = heroClass and heroClass.name or "unknown",
                    level = self:try_get("level", 1),
                    ancestry = self:try_get("ancestry", "unknown"),
                    damage = eventArg.damage,
                    damageType = eventArg.damagetype or "untyped",
                    attacker = attackerLabel,
                    ability = abilityName,
                    roundNumber = roundNumber,
                    dailyLimit = 20,
                })

                --Per-encounter combat stat: the attacker drove a hero to dying.
                --Read by the victory screen's monster roles (Heartbreaker); the
                --routing in TrackHeroStats credits a monster attacker's
                --initiative group. Runs once here on the resolving client, at
                --the not-dying -> dying transition.
                if eventArg.attacker ~= nil then
                    local attackerToken = dmhub.LookupToken(eventArg.attacker)
                    if attackerToken ~= nil then
                        LiveEncounter.TrackHeroStats(attackerToken.charid, "heroesDowned")
                    end
                end
            end

            GameSystem.NotifyPlayObservers("threshold", self, "dying", {source = info.sourcedescription or note, cast = info.cast})
            self:DispatchEvent("dying", eventArg)
            print("DYING:: FIRED")
        end
    elseif isWindedNow and not isWindedAtStart then
        GameSystem.NotifyPlayObservers("threshold", self, "winded", {source = info.sourcedescription or note, cast = info.cast})
        self:DispatchEvent("winded", eventArg)
        audio.DispatchSoundEvent("Condition.Winded", soundArgs)
        print("DYING:: WINDED")
    end

    --Forced movement can pass the pusher as an ability-symbols function. Unwrap it so
    --the death skull can call methods on whoever is stored here.
    if eventArg.attacker == nil or dmhub.LookupTokenId(eventArg.attacker) == dmhub.LookupTokenId(self) then
        self._tmp_lastattacker = Utils.ResolveGoblinScriptObject(eventArg.pusher)
        print("ATTACKER::", dmhub.LookupTokenId(self:try_get("_tmp_lastattacker")))
    else
        self._tmp_lastattacker = Utils.ResolveGoblinScriptObject(eventArg.attacker)
        print("ATTACKER::", dmhub.LookupTokenId(self:try_get("_tmp_lastattacker")))
    end

    if eventArg.attacker ~= nil and not (info.doesNotTrigger) then
        local attacker = eventArg.attacker
        local args = {
            target = self,
            damage = amount,
            fulldamage = original_amount,
            rawdamage = eventArg.rawdamage,
            damagetype = eventArg.damagetype,
            keywords = eventArg.keywords,
            surges = eventArg.surges,
            edges = eventArg.edges,
            banes = eventArg.banes,
            hasability = eventArg.hasability,
            ability = eventArg.ability,
            usedability = eventArg.ability,
            hasrolleddamage = eventArg.hasrolleddamage,
            damagedice = eventArg.damagedice,
            --The ActivatedAbilityCast associated with this damage, if any.
            --hascast lets trigger formulas guard before reading Cast.Tier etc.
            cast = eventArg.cast,
            hascast = eventArg.cast ~= nil,
            --Acolyte patron damage marker. Top-level bare symbol PatronDamage
            --in trigger formulas (matches how gainresource exposes Quantity).
            patrondamage = eventArg.patrondamage,
            numberofattackers = eventArg.numberofattackers,
        }
        attacker:DispatchEvent("dealdamage", args)
    end



    --if this caused us to start dying we should set dying status.
    if (not isDeadAtStart) and self:IsDead() then
        --Cast.Kills / Cast.Killed: the same alive -> dead transition that fires
        --the "kill" event below (a hero going dying does not reach here).
        if info.cast ~= nil then
            info.cast:RecordKill(self, 1)
        end
        --Relentless: the creature strikes "before dying", so the rest of its death waits
        --for that trigger to resolve (see creature:DeferDeathForRelentless).
        if self:DefersDeathForRelentless() then
            self:DeferDeathForRelentless(eventArg, info, note, instadeath)
        else
            self:FinishDeathFromDamage(eventArg, info, note, instadeath, true)
        end
    end

    if (not isBelowZeroAtStart) and self:CurrentHitpoints() <= 0 then
        self:StartOnDying()
    end

    local attackerid = nil
    if info.attacker ~= nil then
        local attackerTok = dmhub.LookupToken(info.attacker)
        if attackerTok ~= nil then
            attackerid = attackerTok.charid
        end
    end

    local statHistory = self:GetStatHistory("stamina")
    self:GetStatHistory("stamina"):Append {
        attackerid = attackerid,
        note = note or string.format("%d Damage", original_amount),
        set = self:CurrentHitpoints(),
        disposition = "bad",
    }
end

--The part of a creature's death from damage that follows it reaching 0 Stamina: auras,
--the zerohitpoints/creaturedeath events, kill credit and stats, concentration.
--dispatchZero is false when zerohitpoints was already sent (a Relentless death).
--- @param eventArg table the damage event TakeDamage built
--- @param info table TakeDamage's info
--- @param note string|nil
--- @param instadeath boolean|nil
--- @param dispatchZero boolean
function creature:FinishDeathFromDamage(eventArg, info, note, instadeath, dispatchZero)
    GameSystem.NotifyPlayObservers("threshold", self, "killed", {source = info.sourcedescription or note, cast = info.cast})

    if self:IsDead() then
        self.killingDamageType = string.lower(tostring(eventArg.damagetype or "untyped"))
        self:RemoveAurasOnDeath()

        if self:IsDead() then
            self:ResetDeathSavingThrowStatus()
        end

        --A Relentless death already sent this event before waiting on it.
        if dispatchZero then
            self:DispatchEvent("zerohitpoints", eventArg)
        end

        eventArg.victim = self
        eventArg.usedability = eventArg.ability
        eventArg.hasattacker = eventArg.attacker ~= nil

        --Per-encounter combat stat: a dying monster records its own death for
        --its initiative group (round-bucketed, so the victory screen can tell
        --a group that fell entirely in round 1). Recorded with or without an
        --attacker so environmental deaths count; minions never reach this
        --path (their squad's losses are recorded in the minion branch above).
        if not self:IsHero() then
            local victimToken = dmhub.LookupToken(self)
            if victimToken ~= nil then
                LiveEncounter.TrackHeroStats(victimToken.charid, "deaths")
            end
        end

        if eventArg.attacker ~= nil then
            --NOTE: We have to TriggerEvent here not DispatchEvent because
            --DispatchEvent does not currently have support for dispatching
            --creature objects and other self-referential objects.
            eventArg.attacker:TriggerEvent("kill", eventArg)

            --Monster Info: players learn about a monster type as they kill it
            --(self-guarding, never throws; ignores hero victims itself).
            MonsterKnowledge.RecordKill(self, eventArg.attacker, 1)

            --Per-encounter combat stat: credit the killer. A non-hero victim
            --is a "kill" (for a hero killer this feeds the hero roles; for a
            --monster killer -- e.g. downing a hero's companion -- it routes to
            --the monster's initiative group). A HERO victim is instead a
            --"heroKill", the victory screen's Hero Slayer role. Minions are
            --counted separately as minionKills and never reach this path.
            --This runs once on the resolving client as the victim transitions
            --to dead.
            local killerToken = dmhub.LookupToken(eventArg.attacker)
            if killerToken ~= nil then
                if not self:IsHero() then
                    LiveEncounter.TrackHeroStats(killerToken.charid, "kills")
                else
                    LiveEncounter.TrackHeroStats(killerToken.charid, "heroKills")
                end
            end
        end

        if not self:IsHero() then
            local killerLabel = nil
            if eventArg.attacker ~= nil then
                local kClassInfo = eventArg.attacker:IsHero() and eventArg.attacker:GetClass() or nil
                killerLabel = kClassInfo and kClassInfo.name or eventArg.attacker:try_get("monster_type", "monster")
            end
            local killerAbility = nil
            if eventArg.ability ~= nil then
                killerAbility = eventArg.ability.name
            end
            local roundNumber = nil
            if dmhub.initiativeQueue ~= nil then
                roundNumber = dmhub.initiativeQueue.round
            end
            track("monster_killed", {
                monster = self:try_get("monster_type", "unknown"),
                role = self:try_get("role", ""),
                killer = killerLabel,
                killerAbility = killerAbility,
                damage = eventArg.damage,
                damageType = eventArg.damagetype or "untyped",
                roundNumber = roundNumber,
                dailyLimit = 50,
            })
        end

        eventArg.victim = nil
        eventArg.subject = nil

        self:DispatchEvent("creaturedeath", eventArg)
        
        eventArg.attacker = nil
        eventArg.hasattacker = nil

        self:CancelConcentration()

        if instadeath then
            self:AddDeathSavingThrowFailure(3)
        end
    end
end

--A wait on an event (DispatchEventAndWait, a Relentless death) sends it with a wait id
--and reads its progress from the token, since the triggers may run on another machine.
--These two say what to wait for and how far it has got; see creature:BeginEventWaitFire.

--The passes the event will run on this creature (creature:EventTriggerPasses), keyed as
--creature:RecordEventWaitPass records them when each pass is done.
--- @param self creature
--- @param eventName string
--- @param info table the event info
--- @param waitid string
--- @return table<string, boolean>
local function ExpectedEventWaitPasses(self, eventName, info, waitid)
    local hasLocal, hasMain = self:EventTriggerPasses(eventName, info)
    local passKeys = {}
    if hasLocal then
        passKeys[waitid .. ":local"] = true
    end
    if hasMain then
        passKeys[waitid .. ":main"] = true
    end
    return passKeys
end

--"done" once every expected pass has run and every trigger it fired has resolved; else
--"dispatching", "prompt open" or "resolving" (a cast still running). Pass the live
--properties: a synced write can replace the object the wait started from.
--- @param props creature
--- @param waitid string
--- @param passKeys table<string, boolean> from ExpectedEventWaitPasses
--- @return string
local function EventWaitProgress(props, waitid, passKeys)
    local passes = props:try_get("eventWaitPasses", {})
    for passKey in pairs(passKeys) do
        if passes[passKey] == nil then
            return "dispatching"
        end
    end

    local openCards = {}
    for _, card in pairs(props:GetAvailableTriggers() or {}) do
        local execSymbols = card:try_get("execSymbols")
        if type(execSymbols) == "table" and execSymbols.eventwaitfireid ~= nil then
            openCards[execSymbols.eventwaitfireid] = true
        end
    end

    local acks = props:try_get("eventWaitAcks", {})
    local progress = "done"
    for fireid, fire in pairs(props:try_get("eventWaitFires", {})) do
        if type(fire) == "table" and fire.waitid == waitid and acks[fireid] == nil then
            if openCards[fireid] then
                return "prompt open"
            end
            progress = "resolving"
        end
    end
    return progress
end

--Relentless ("If X is reduced to 0 Stamina, they can make a free strike before dying. If the
--target of the free strike is reduced to 0 Stamina, X is reduced to 1 Stamina instead.").
--The free strike comes from the creature's own zerohitpoints trigger named "Relentless", and
--its survive clause is a Set Stamina 1 on the caster in the trait's YAML. These functions make
--the death itself wait for that trigger: auras, kill credit, creaturedeath, concentration and
--the death stats happen only if the creature is still at 0 Stamina once it has resolved.

--Longest a Relentless death waits for its trigger, in seconds.
local RELENTLESS_DEATH_WAIT_LIMIT = 300

--- True when this creature has a live "Relentless" trigger on dropping to 0 Stamina.
--- @return boolean
function creature:DefersDeathForRelentless()
    if self:IsHero() then
        return false
    end
    for _, entry in ipairs(self:GetActiveModifiers()) do
        local m = entry.mod
        if m:HasTriggeredEvent(self, "zerohitpoints", false) and m.triggeredAbility.name == "Relentless" then
            return true
        end
    end
    return false
end

--- Sends zerohitpoints (which offers the Relentless strike), then finishes the death only
--- once this creature's triggers and casts have all resolved and it is still at 0 Stamina.
--- @param eventArg table the damage event TakeDamage built
--- @param info table TakeDamage's info
--- @param note string|nil
--- @param instadeath boolean|nil
function creature:DeferDeathForRelentless(eventArg, info, note, instadeath)
    local token = dmhub.LookupToken(self)
    if token == nil or not token.valid then
        self:FinishDeathFromDamage(eventArg, info, note, instadeath, true)
        return
    end

    local charid = token.charid
    local waitid = dmhub.GenerateGuid()

    --The rest of the death runs from a copy without the wait id, so the events it
    --sends later are not mistaken for answers to this wait.
    local deathArg = table.shallow_copy(eventArg)

    --Each trigger this fires registers on the token and is acknowledged there when it
    --resolves, on whichever machine runs it (see EventWaitProgress).
    eventArg.eventwaitid = waitid
    eventArg.eventwaitcharid = charid
    local passKeys = ExpectedEventWaitPasses(self, "zerohitpoints", eventArg, waitid)
    self:DispatchEvent("zerohitpoints", eventArg)

    dmhub.Coroutine(function()
        local startTime = dmhub.Time()
        local sawActivity = false
        local idleSince = nil
        local outcome = nil
        while outcome == nil do
            coroutine.yield(0.1)
            local tok = dmhub.GetTokenById(charid)
            if mod.unloaded or tok == nil or (not tok.valid) or tok.properties == nil then
                outcome = "gone"
            elseif not tok.properties:IsDead() then
                outcome = "survived"
            else
                local props = tok.properties
                local progress = EventWaitProgress(props, waitid, passKeys)

                --Busy: a prompt still up, an accepted trigger queued, or a cast by this creature.
                local busy = ActivatedAbility.TokenHasOtherActiveCasts(tok) or ActivatedAbility.HasDeferredCastFor(tok)
                if not busy then
                    for _, pending in pairs(props:GetAvailableTriggers() or {}) do
                        if not pending.hostile then
                            busy = true
                            break
                        end
                    end
                end
                sawActivity = sawActivity or busy

                local now = dmhub.Time()
                if busy then
                    idleSince = nil
                else
                    idleSince = idleSince or now
                    if progress == "done" and now - idleSince >= 0.5 then
                        outcome = "resolved"
                    elseif (not sawActivity) and progress == "dispatching" and now - startTime >= 3 then
                        --The pass that runs the triggers never reported back.
                        outcome = "nothing fired"
                    end
                end
                if outcome == nil and now - startTime >= RELENTLESS_DEATH_WAIT_LIMIT then
                    outcome = "timed out"
                end
            end
        end

        printf("RELENTLESS:: death of %s: %s", charid, outcome)
        if outcome == "gone" or outcome == "survived" then
            return
        end

        local tok = dmhub.GetTokenById(charid)
        if tok == nil or not tok.valid then
            return
        end
        tok:ModifyProperties{
            description = "Death",
            execute = function()
                local props = tok.properties
                if props:IsDead() then
                    props:FinishDeathFromDamage(deathArg, info, note, instadeath, false)
                end
            end,
        }
    end)
end

--The function above has several early returns, so the hook is called from this wrapper to cover all of them.
local g_creatureTakeDamageBeforeHooks = creature.TakeDamage
function creature.TakeDamage(self, amount, note, info)
    local staminaBefore = self:CurrentHitpoints()
    CallWithStaminaHooksMuted(g_creatureTakeDamageBeforeHooks, self, amount, note, info)
    RunCreatureHooks("staminaChanged", self, note, staminaBefore, self:CurrentHitpoints())
end

--Aura bonuses to Recovery Value (e.g. Blessing of Life) are folded into the heal silently,
--so post a record-only log card for each one, showing the aura's caster.
function creature:LogRecoveryBonuses()
    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end
    local mods = self:DescribeModifications("recoveryvalue", self:BaseRecoveryValue())
    for _, entry in ipairs(mods) do
        local bonus = (entry.current or 0) - (entry.previous or 0)
        if bonus > 0 and entry.modifier.source == "Aura" then
            local sourceToken = token
            for _, info in ipairs(token.properties:GetAurasAffecting(token) or {}) do
                if info.auraInstance.aura.name == entry.modifier.name and info.auraInstance.casterid then
                    sourceToken = dmhub.GetTokenById(info.auraInstance.casterid) or token
                    break
                end
            end
            ActionLogNoteChatMessage.Post(sourceToken, entry.modifier.name, string.format("+%d Stamina Recovered", bonus))
        end
    end
end

function creature.Heal(self, amount, note)
    local canHeal = (self:CalculateNamedCustomAttribute("Cannot Regain Stamina") == 0)
    if not canHeal then
        self:FloatLabel("Cannot Regain Stamina", "#ff0000")
        return
    end

    if type(amount) == 'string' then
        amount = dmhub.RollInstant(amount)
    end

    if type(amount) ~= 'number' then
        return
    end

    -- "Regain N less Stamina" effects (e.g. Myxovidan's Stench of Death aura) raise
    -- this custom attribute; every Stamina regain path goes through here.
    local reduction = self:CalculateNamedCustomAttribute("Stamina Regain Reduction")
    if reduction > 0 and amount > 0 then
        local reduced = math.max(0, amount - reduction)
        self:FloatLabel(string.format("%d less Stamina regained", math.floor(amount - reduced)), "#ff0000")
        amount = reduced
    end

    if amount <= 0 then
        return
    end

    if self.minion then
        self:SetCurrentHitpoints(math.min(self:MaxHitpoints(), self:CurrentHitpoints() + amount), note)
        if note == "Use Recovery" then
            self:LogRecoveryBonuses()
        end
        return
    end

    self:CheckBelowZeroHitpoints()

    self.damage_taken = self.damage_taken - amount
    if self.damage_taken < 0 then
        self.damage_taken = 0
    end

    self:ResetDeathSavingThrowStatus()

    self:GetStatHistory("stamina"):Append {
        note = note or string.format("%d Healing", amount),
        set = self:CurrentHitpoints(),
        disposition = "good",
    }

    self:RecordDamageEntry {
        heal = amount,
    }


    self:DispatchEvent("regainhitpoints", {healed = amount})

    if note == "Use Recovery" then
        self:LogRecoveryBonuses()
    end
end

--Every Stamina regain ends here, so this is where a record of play hears of it, with
--what actually changed: the amount can be cut or capped on the way in.
local g_creatureHeal = creature.Heal
function creature.Heal(self, amount, note)
    local before = self:CurrentHitpoints()
    local wasWinded = self:IsWinded()
    CallWithStaminaHooksMuted(g_creatureHeal, self, amount, note)
    local regained = self:CurrentHitpoints() - before
    if regained > 0 then
        local recovered = nil
        if before <= 0 and self:CurrentHitpoints() > 0 then
            recovered = "dying"
        elseif wasWinded and not self:IsWinded() then
            recovered = "winded"
        end
        GameSystem.NotifyPlayObservers("heal", self, regained, note, recovered)
    end
    RunCreatureHooks("staminaChanged", self, note, before, self:CurrentHitpoints())
end

function creature.SetStaminaDirect(self, amount, note)
    local isWindedAtStart = self:IsWinded()
    local isBelowZeroAtStart = self:CurrentHitpoints() <= 0
    local isDeadAtStart = self:IsDead()

    local before = self:CurrentHitpoints()
    self:SetCurrentHitpoints(amount, note)
    if self:CurrentHitpoints() ~= before then
        GameSystem.NotifyPlayObservers("staminaset", self, before, self:CurrentHitpoints(), note)
    end

    local isWindedNow = self:IsWinded()
    local isBelowZeroNow = self:CurrentHitpoints() <= 0
    local isDeadNow = self:IsDead()

    if isWindedNow and not isWindedAtStart then
        GameSystem.NotifyPlayObservers("threshold", self, "winded", {source = "Set by hand"})
        self:DispatchEvent("winded", {})
        audio.DispatchSoundEvent("Condition.Winded", { tokenid = dmhub.LookupTokenId(self) })
    end

    if isBelowZeroNow and not isBelowZeroAtStart and not self.isMapObject then
        if not isDeadNow then
            GameSystem.NotifyPlayObservers("threshold", self, "dying", {source = "Set by hand"})
        end
        audio.DispatchSoundEvent("Notify.Status_Dying_Hero", { tokenid = dmhub.LookupTokenId(self) })
        self:DispatchEvent("dying", {})
    end

    if (not isDeadAtStart) and isDeadNow then
        --set directly, not by a blow: never fire.
        self.killingDamageType = "untyped"
        GameSystem.NotifyPlayObservers("threshold", self, "killed", {source = "Set by hand"})
        self:RemoveAurasOnDeath()
        if self:IsDead() then
            self:ResetDeathSavingThrowStatus()
        end
        self:DispatchEvent("zerohitpoints", {})
        self:DispatchEvent("creaturedeath", {})
        self:CancelConcentration()
    end

    if (not isBelowZeroAtStart) and isBelowZeroNow then
        self:StartOnDying()
    end
end

--this is called by the engine to tell the 'cost' of moving through
--another token. We can return "difficult" to signal difficult terrain.
--return true to mean we can move through with no cost. false means
--we cannot move through.
function creature:CostToMoveThroughToken(otherToken)
    local ourToken = dmhub.LookupToken(self)
    if ourToken ~= nil and (not otherToken:IsFriend(ourToken)) then
        local enemyBlocks = otherToken.properties:CalculateNamedCustomAttribute("Block Enemy Movement")
        if enemyBlocks > 0 then
            --we cannot move through an enemy.
            return false
        end
        local freeMove = self:CalculateNamedCustomAttribute("Freely Move Through Enemies")
        if freeMove > 0 then
            --we can move through enemies freely.
            return true
        end
        --if the enemy is prone and we have the right attribute, we can move through them freely.
        if otherToken.properties:HasCondition("da6867b1-01e3-4570-8d1b-1b94ea1ea343") then
            local freeProneMove = self:CalculateNamedCustomAttribute("Can Move Through Prone Enemies Freely")
            if freeProneMove > 0 then
                return true
            end
        end
        --moving through an enemy is regarded as difficult terrain.
        return "difficult"
    end

    --moving through a friend is fine.
    return true
end

--One direction of the share-space traits: may the creature `subjectProps` (whose token is
--`subjectToken`) share a square with `otherToken`?
local function SharesSpaceByTrait(subjectProps, subjectToken, otherToken)
    if subjectProps:CalculateNamedCustomAttribute("Can Share Space With Any Creature") > 0 then
        return true
    end
    if otherToken:IsFriend(subjectToken) and subjectProps:CalculateNamedCustomAttribute("Can Share Space With Allies") > 0 then
        return true
    end
    if otherToken.properties:HasCondition("da6867b1-01e3-4570-8d1b-1b94ea1ea343") and subjectProps:CalculateNamedCustomAttribute("Can Share Space With Prone Creatures") > 0 then
        return true
    end
    return false
end

--Draw Steel: a creature can't end its movement in another creature's space. This says
--whether this creature may stop in a square `otherToken` occupies anyway. The engine calls
--it when placing creatures (summons, teleports, find-a-free-space), and the movement
--tooltip uses it to warn about an illegal stop. Either creature's trait is enough, so a
--creature with "Can Share Space With Any Creature" also lets others into its square.
--- @param otherToken CharacterToken
--- @return boolean
function creature:CanShareSpaceWith(otherToken)
    local ourToken = dmhub.LookupToken(self)
    if ourToken == nil or otherToken == nil or otherToken.properties == nil then
        return false
    end
    if self:IsPassthrough() or otherToken.properties:IsPassthrough() then
        return true
    end
    --creatures two or more sizes apart can share a space.
    if math.abs(ourToken.creatureSizeNumber - otherToken.creatureSizeNumber) >= 2 then
        return true
    end
    return SharesSpaceByTrait(self, ourToken, otherToken) or SharesSpaceByTrait(otherToken.properties, otherToken, ourToken)
end

--Cannot shift: shared by the token's red boot, the trigger prompt warning, the
--shift prompt and the movement tooltip, so they always agree. Display only.

--- True if the creature is in difficult terrain that affects it. A flying creature
--- is above ground terrain but can still be inside a difficult-terrain cloud (Swamp
--- Gas); burrowing creatures and creatures that ignore difficult terrain are not affected.
--- @return boolean
function creature:InDifficultTerrain()
    local moveType = self:CurrentMoveType()
    if moveType == "burrow" then
        return false
    end

    if self:IgnoreDifficultTerrain() then
        return false
    end

    local token = dmhub.LookupToken(self)
    if token == nil or not token.valid then
        return false
    end

    if moveType == "fly" then
        return self:InDifficultTerrainAura(token)
    end

    --Any occupied tile counts (tile rules and auras). Passing the token skips
    --terrain it ignores by keyword (e.g. Can't Take Hold vs Magic).
    for _, loc in ipairs(token.locsOccupying) do
        if dmhub.IsLocDifficultTerrain(loc, token) then
            return true
        end
    end

    return false
end

--- True if an aura that makes difficult terrain (a gas cloud) reaches this creature
--- where it is now. Unlike dmhub.IsLocDifficultTerrain this respects altitude: the
--- engine only lists auras whose height reaches the creature.
--- @param token CharacterToken this creature's token
--- @return boolean
function creature:InDifficultTerrainAura(token)
    --Terrain keywords this creature ignores, e.g. Magic for a Human's Can't Take Hold.
    local ignoredKeywords = self:DifficultTerrainIgnoreKeywords() or {}
    for _, aura in ipairs(self:GetAurasAffecting(token) or {}) do
        local instance = aura.auraInstance
        if instance:GetDifficultTerrain() then
            local ignored = false
            for keyword in pairs(instance:GetDifficultTerrainKeywords() or {}) do
                if ignoredKeywords[keyword] then
                    ignored = true
                end
            end
            if not ignored then
                return true
            end
        end
    end
    return false
end

--- True if difficult terrain is what stops this creature from shifting right now.
--- False when "Shift Disabled" (e.g. Slowed) already stops it, so callers that
--- report that separately do not report it twice.
--- @return boolean
function creature:CannotShiftBecauseOfDifficultTerrain()
    if (self:CalculateNamedCustomAttribute("Shift Disabled") or 0) > 0 then
        return false
    end
    if self:CanNavigateDifficultTerrain{shifting = true} then
        return false
    end
    return self:InDifficultTerrain()
end

local DIFFICULT_TERRAIN_REASON = "Difficult Terrain"

--- Why this creature can't shift right now, as a short phrase for the player,
--- or nil if it can. "Shift Disabled" names its source (e.g. "Slowed"), the way
--- the movement tooltip does; otherwise "Difficult Terrain".
--- @return string|nil
function creature:ShiftBlockedReason()
    if (self:CalculateNamedCustomAttribute("Shift Disabled") or 0) > 0 then
        local reason = nil
        for _,modification in ipairs(self:DescribeModificationsToNamedCustomAttribute("Shift Disabled")) do
            reason = modification.key
        end
        return reason or "an effect"
    end
    if self:CannotShiftBecauseOfDifficultTerrain() then
        return DIFFICULT_TERRAIN_REASON
    end
    return nil
end

--- The reason the token's red boot gives, or nil for no boot. A condition or
--- ongoing effect (e.g. Slowed) already shows its own icon saying it stops
--- shifting, so it gets no boot; other "Shift Disabled" sources (an aura) do.
--- @return string|nil
function creature:ShiftBlockedIconReason()
    if (self:CalculateNamedCustomAttribute("Shift Disabled") or 0) > 0 then
        local shownByIcon = {}
        for _,tableName in ipairs{CharacterCondition.tableName, CharacterOngoingEffect.tableName} do
            for _,entry in unhidden_pairs(dmhub.GetTable(tableName) or {}) do
                shownByIcon[entry.name] = true
            end
        end
        for _,modification in ipairs(self:DescribeModificationsToNamedCustomAttribute("Shift Disabled")) do
            if not shownByIcon[modification.key] then
                return modification.key
            end
        end
        return nil
    end
    if self:CannotShiftBecauseOfDifficultTerrain() then
        return DIFFICULT_TERRAIN_REASON
    end
    return nil
end

--- What the shift prompt and the movement tooltip say when this creature tries
--- to shift but can't, or nil if it can. Plain text: callers add the red styling.
--- @return string|nil
function creature:CannotShiftMessage()
    local reason = self:ShiftBlockedReason()
    if reason == nil then
        return nil
    end
    if reason == DIFFICULT_TERRAIN_REASON then
        return "You cannot shift currently due to difficult terrain."
    end
    return string.format("You cannot shift currently (%s).", reason)
end
--End cannot shift.

--- @param flags {shifting: boolean} if true, the creature is shifting.
--- @return boolean true if the creature can navigate difficult terrain, false if it cannot.
function creature:CanNavigateDifficultTerrain(flags)
    if flags.shifting then
        local canShift = self:CalculateNamedCustomAttribute("Can Shift In Difficult Terrain")
        return GoblinScriptTrue(canShift)
    end

    -- Charging creatures cannot move through difficult terrain.
    local chargingAttr = CustomAttribute.attributeInfoByLookupSymbol["charging"]
    if chargingAttr ~= nil and self:GetCustomAttribute(chargingAttr) > 0 then
        return false
    end

    return true
end

--- @param token CharacterToken
--- @param info {type: string, amount: number, instances: number, aura: AuraInstance, startofturn: nil|boolean}
function creature:AuraDamage(token, info)
    --Credit the damage to the aura's caster (e.g. Wall of Fire's elementalist), so
    --their "deal damage" triggers and damage stats count it.
    local attacker = nil
    local casterid = info.aura:try_get("casterid")
    local casterToken = casterid ~= nil and dmhub.GetTokenById(casterid) or nil
    if casterToken ~= nil and casterToken.valid then
        attacker = casterToken.properties
    end

    --Keywords of the ability that cast the aura (Fire, Magic, ...), if any.
    local keywords = info.aura:try_get("keywords") or {}

    token:ModifyProperties {
        description = info.aura.aura.name,
        execute = function()
            for i = 1, info.instances do
                self:InflictDamageInstance(info.amount, info.type, keywords, info.aura.aura.name, { damagesound = "Attack.Enviro", attacker = attacker, startofturn = info.startofturn })
            end
        end,
    }

    --A rider on the move damage (e.g. Poisonous Thorns: "bleeding (save ends)").
    local riderAbility = info.amount > 0 and info.aura.aura:GetMoveDamageRuleAbility() or nil
    if riderAbility ~= nil then
        local riderCasterToken = casterToken
        if riderCasterToken == nil or not riderCasterToken.valid or not riderCasterToken.uploadable then
            riderCasterToken = token
        end
        info.aura:FireTriggeredAbility(riderAbility, self, riderCasterToken)
    end
end

function creature:CanMoveThroughWalls()
    local customAttr = CustomAttribute.attributeInfoByLookupSymbol["canmovethroughwalls"]
    if customAttr == nil then
        return false
    end

    local result = self:GetCustomAttribute(customAttr) > 0
    return result
end

--True if this creature ignores ALL difficult terrain: the Ignore Difficult Terrain
--attribute, or an Ignore Difficult Terrain modifier with no keywords. Keyword-limited
--ignores (creature:DifficultTerrainIgnoreKeywords) are applied per area by the engine.
function creature:IgnoreDifficultTerrain()
    if self:HasBlanketDifficultTerrainIgnore() then
        return true
    end

    local customAttr = CustomAttribute.attributeInfoByLookupSymbol["ignoredifficultterrain"]
    if customAttr == nil then
        return false
    end

    local result = self:GetCustomAttribute(customAttr) > 0
    return result
end

--- @param eventName string
--- @param info table
--- @param opts? {ignoreTurn: boolean?} ignoreTurn: keep waiting even if the turn moves on or combat is not running (a destroyed map object waits for its trigger in or out of combat).
function creature:DispatchEventAndWait(eventName, info, opts)
    opts = opts or {}
    -- Check if there are any triggers for this event first
    local mods = self:GetActiveModifiers()
    local hasTrigger = false
    for i, mod in ipairs(mods) do
        if mod.mod:HasTriggeredEvent(self, eventName) then
            hasTrigger = true
            break
        end
    end

    -- If no triggers, just dispatch normally and return immediately
    if not hasTrigger then
        self:DispatchEvent(eventName, info)
        return
    end

    --The triggers may run on the machine of the player who controls this creature,
    --so the wait is read from the token, not from a local event. The event carries a
    --wait id; see creature:BeginEventWaitFire.
    local token = dmhub.LookupToken(self)
    local charid = token ~= nil and token.charid or nil
    if charid == nil then
        self:DispatchEvent(eventName, info)
        return
    end
    --charid is nil whenever token is.
    ---@cast token -nil

    local waitid = dmhub.GenerateGuid()
    info = info or {}
    info.eventwaitid = waitid
    info.eventwaitcharid = charid

    --The turn this wait belongs to. If the queue moves on (the turn is ended or
    --another one is started) there is nothing left to wait for.
    local startQueue = dmhub.initiativeQueue
    local startTurn = startQueue ~= nil and startQueue:try_get("currentTurn") or nil
    local startRound = startQueue ~= nil and startQueue.round or nil
    local function TurnStillCurrent()
        if opts.ignoreTurn then
            return true
        end
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return false
        end
        return q:try_get("currentTurn") == startTurn and q.round == startRound
    end

    --Always read the live properties: a synced write can replace the object
    --this method was called on.
    local function Props()
        local tok = dmhub.GetTokenById(charid)
        if tok ~= nil and tok.valid and tok.properties ~= nil then
            return tok.properties
        end
        return nil
    end

    --Every trigger must resolve, not just the first card to close. Heroes used to gain
    --Heroic Resource before a "forgo it" effect such as Gloom Squad's landed: its card
    --is cleared before its cast runs, and its automatic clean-up of old clones finished first.
    local passKeys = ExpectedEventWaitPasses(self, eventName, info, waitid)

    self:DispatchEvent(eventName, info)

    --A prompt the player is still looking at is waited on indefinitely, as
    --before. Otherwise give up after this long, so a lost acknowledgement costs a
    --delay rather than the whole turn.
    local maxWaitWithoutPrompt = 180
    local waitingSince = dmhub.Time()

    local outcome = nil
    while outcome == nil do
        local props = Props()
        local progress = props ~= nil and EventWaitProgress(props, waitid, passKeys) or nil
        if props == nil or mod.unloaded then
            outcome = "creature gone"
        elseif progress == "done" then
            outcome = "done"
        elseif not TurnStillCurrent() then
            outcome = "turn moved on"
        elseif progress == "prompt open" then
            waitingSince = dmhub.Time()
        elseif dmhub.Time() - waitingSince > maxWaitWithoutPrompt then
            outcome = "timed out while " .. tostring(progress)
        end

        if outcome == nil then
            coroutine.yield(0.1)
        end
    end

    if outcome ~= "done" then
        printf("EVENTWAIT:: %s on %s stopped waiting: %s", eventName, tostring(token.name), outcome)
    end
end

function creature:PersistentAbilities()
    local result = {}

    for i, a in ipairs(self:try_get("persistentAbilities", {})) do
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            break
        elseif (q.round or 0) > (a.round or 0) or ((q.round or 0) == (a.round or 0) and (q.turn or 0) > (a.turn or 0)) then
            if a.ability == nil or type(a.ability) ~= "table" or getmetatable(a.ability) == nil then
                goto continue
            end
            local ability = a.ability:MakeTemporaryClone()

            local persistence = ability:Persistence()
            local persistenceMode = persistence.mode

            if persistenceMode == "none" then
                goto continue
            end

            if persistenceMode == "recast_new" and a.ability:try_get("recastNewAbility") then
                local recastAbility = a.ability.recastNewAbility
                if recastAbility ~= nil and type(recastAbility) == "table" and getmetatable(recastAbility) ~= nil then
                    ability = recastAbility:MakeTemporaryClone()
                end
            end

            local newAbility = TriggeredAbility.Create()
            newAbility.trigger = "beginturn"
            newAbility.guid = dmhub.GenerateGuid()
            newAbility.name = ability.name
            newAbility.resourceNumber = 0
            newAbility.targetType = "self"
            newAbility.iconid = ability.iconid
            newAbility.mandatory = false
            newAbility.abilityType = "none"
            newAbility.repeatTargets = false
            newAbility.whenActive = "combat"
            newAbility.castImmediately = true
            newAbility.allowDuplicateTriggers = true

            ability.persistence = nil
            ability.actionResourceId = cond(persistenceMode == "recast_maneuver", CharacterResource.maneuverResourceId,
                "none")
            --spendOnRecast: charge the persist cost from the heroic resource on the recast trigger itself.
            if persistence.spendOnRecast == true then
                newAbility.resourceNumber = persistence.cost or 1
                newAbility.resourceCost = ability.resourceCost
            end
            ability.resourceNumber = "0"

            --[[ if a.filter ~= nil then
                    ability.abilityFilter = {a.filter}
                end ]]

            local targeting = "prompt"

            local targets = nil

            --Set when a recast_target persistence has nobody left to recast on
            --(every original target is dead, removed from the map, or -- with the
            --"Target Must Be In Range" option -- out of range). The trigger is
            --not offered at all in that case: previously it still prompted and
            --opened a targeting flow whose filter matched no token, leaving the
            --player with nothing to do but Skip.
            local noValidTargets = false

            local filterstr = ""
            if persistenceMode == "recast_target" then
                targeting = "inherit"
                targets = {}
                local selfToken = dmhub.LookupToken(self)
                local filterParts = {}
                for _, targetid in ipairs(a.targets or {}) do
                    local targetToken = dmhub.GetTokenById(targetid)
                    local usable = targetToken ~= nil and targetToken.valid and targetToken.properties ~= nil
                        and (not targetToken.properties:IsDead())
                    if usable and targetToken ~= nil and persistence.inrange == true and selfToken ~= nil then
                        local range = ability:GetRange(self)
                        if type(range) == "number" then
                            --Distance is nil when either token is off the map (a
                            --hero who died and was despawned); that is out of range.
                            local dist = selfToken:Distance(targetToken)
                            if dist == nil or dist > range then
                                usable = false
                            end
                        end
                    end
                    if usable then
                        targets[#targets + 1] = {
                            token = targetToken,
                        }
                        filterParts[#filterParts + 1] = string.format("self.id = %s", Utils.HashGuidToNumber(targetid))
                    end
                end
                if #filterParts == 0 then
                    noValidTargets = true
                else
                    filterstr = table.concat(filterParts, " or ")
                end
                ability.targetFilter = filterstr
            elseif persistenceMode == "recast_with_one_target" then
                ability.numTargets = 1
            end

            ability.OnFinishCast = function(ability)
                local q = dmhub.initiativeQueue
                if q == nil or q.hidden then
                    return
                end
                local m_token = dmhub.LookupToken(self)
                if m_token == nil then
                    --the token was removed during the cast, or a synced write replaced self.
                    return
                end
                local persistentAbilities = self:try_get("persistentAbilities", {})
                for _, entry in ipairs(persistentAbilities) do
                    if entry.name == ability.name then
                        m_token:ModifyProperties {
                            description = "Update Persistent Ability",
                            undoable = false,
                            execute = function()
                                entry.turn = q.turn
                                entry.round = q.round
                            end,
                        }
                    end
                end
            end

            --Prompt shown at the bottom of the screen while the recast is being
            --targeted. An ability can supply its own wording through
            --persistence.promptText (authored in the ability data); it is
            --appended after the ability name so the player sees what the recast
            --lets them do. Conditions the engine has already checked before
            --offering the trigger (start of turn, target alive) should not be
            --restated there.
            local promptText
            local customPrompt = persistence.promptText
            if type(customPrompt) == "string" and trim(customPrompt) ~= "" then
                promptText = string.format("%s: %s; %s", tr("Persistence"), ability.name, customPrompt)
                --The "!" trigger card shows triggerPrompt as its rules text.
                newAbility.triggerPrompt = customPrompt
            else
                promptText = string.format(tr("Persistence: Recast %s"), ability.name)
            end

            local invoke = ActivatedAbilityInvokeAbilityBehavior.new {
                customAbility = ability,
                promptText = promptText,
                targeting = "prompt",
                --targetingFormula = filterstr,
                --targets = targets,
            }

            local persistCast = ActivatedAbilityPersistenceCastBehavior.new {
                token = dmhub.LookupToken(self),
                ability = ability,
                targets = targets,
            }

            local behavior = newAbility:get_or_add("behaviors", {})
            behavior[#behavior + 1] = invoke

            local mod = CharacterModifier.new {
                guid = dmhub.GenerateGuid(),
                source = "Persistent Ability",
                name = string.format("Persistent: %s", newAbility.name),
                behavior = "trigger",
                triggeredAbility = newAbility,
                description = "",
                domains = {},
            }

            if not noValidTargets then
                result[#result + 1] = mod
            end
        end
        ::continue::
    end

    return result
end

function creature:MostRecentPersistentAbility()
    local persistentAbilities = self:try_get("persistentAbilities", {})
    if #persistentAbilities == 0 then
        return nil
    end

    return persistentAbilities[#persistentAbilities]
end

function creature:MostRecentPersistentAbilityId()
    local persistentAbility = self:MostRecentPersistentAbility()
    if persistentAbility == nil then
        return nil
    end

    return persistentAbility.guid
end

--- Stops maintaining a persistent ability.
--- @param guid string
--- @param reason nil|string Why, for a record of play: "chose" or "targetsgone". Nil when
--- combat is ending, which says so itself.
function creature:EndPersistentAbilityById(guid, reason)
    local token = dmhub.LookupToken(self)
    if token == nil then
        return false
    end

    local persistentAbilities = self:try_get("persistentAbilities", {})
    local persistentIndex = nil
    local targets = {}
    local persistentName = nil
    for i, entry in ipairs(persistentAbilities) do
        if entry.guid == guid then
            persistentIndex = i
            targets = entry.targets or {}
            persistentName = entry.abilityName
            break
        end
    end
    if persistentName ~= nil and reason ~= nil then
        GameSystem.NotifyPlayObservers("persistenceended", self, persistentName, reason)
    end

    for _, targetid in ipairs(targets) do
        local targetToken = dmhub.GetTokenById(targetid)
        if targetToken ~= nil then
            local target = targetToken.properties
            --collect first: removing while looping would skip effects.
            --try_get, since not every effect has casterInfo.
            local removeIds = {}
            for _, effect in ipairs(target:try_get("ongoingEffects", {})) do
                local casterInfo = effect and effect:try_get("casterInfo")
                if casterInfo ~= nil and casterInfo.persistenceId == guid then
                    removeIds[#removeIds + 1] = effect.ongoingEffectid
                end
            end
            if #removeIds > 0 then
                targetToken:ModifyProperties {
                    description = "End Persistent Ability Target",
                    undoable = false,
                    execute = function()
                        target:EndingEffects(persistentName, function()
                            for _, effectid in ipairs(removeIds) do
                                target:RemoveOngoingEffect(effectid)
                            end
                        end)
                    end,
                }
            end
        end
    end

    --No entry with this guid (e.g. already ended): still sweep up auras stamped with it below.
    local entryObjects = persistentIndex ~= nil and persistentAbilities[persistentIndex]:try_get("objects") or {}
    local entryObjectIds = {}
    for _, objref in ipairs(entryObjects) do
        entryObjectIds[objref.objid] = true
        local obj = game.LookupObject(objref.floorid, objref.objid)
        if obj ~= nil then
            obj:Destroy()
        end
    end

    --Remove any gameplay auras linked to this persistent ability (duration "While
    --Persisting"). RemoveAura destroys the aura and drops it from self.auras.
    local linkedAuras = {}
    for _, aura in ipairs(self:try_get("auras", {})) do
        --Also match by object, for auras saved before they were stamped with
        --persistenceId. Their object was destroyed above, so otherwise they would
        --stay as invisible auras that still deal damage.
        local auraObject = aura:try_get("object")
        if aura:try_get("persistenceId") == guid or (auraObject ~= nil and entryObjectIds[auraObject.objid]) then
            linkedAuras[#linkedAuras + 1] = aura.guid
        end
    end

    for _, auraid in ipairs(linkedAuras) do
        token:ModifyProperties {
            description = "End Persistent Ability Aura",
            undoable = false,
            execute = function()
                self:RemoveAura(auraid)
            end,
        }
    end

    token:ModifyProperties {
        description = "End Persistent Ability",
        undoable = false,
        execute = function()
            if persistentIndex ~= nil then
                table.remove(persistentAbilities, persistentIndex)
            end
        end,
    }

    return false
end

--- True when this persistent entry exists only to recast on specific targets
--- (mode recast_target) and EVERY one of those targets is dead or gone from
--- the map, so there is nothing left to maintain it for. Conservative on
--- purpose:
---  * one surviving target out of several keeps the entry alive;
---  * an out-of-range target is not "gone" (it can come back into range);
---  * an entry that is also keeping something else alive -- a linked aura or
---    object, or a behavior with a "persistence" duration (e.g. the area of
---    Web of All That's Come Before) -- is never reported, since ending it
---    would drop that effect too;
---  * an entry with no recorded targets is never reported.
--- @param entry Persistence
--- @return boolean
function creature:PersistentAbilityTargetsAllDead(entry)
    if type(entry) ~= "table" then
        return false
    end

    --Entries are normally Persistence instances, but tolerate a plain table
    --(older/partial data) rather than raising on a missing field.
    local function field(key)
        if entry.try_get ~= nil then
            return entry:try_get(key)
        end
        return rawget(entry, key)
    end

    local ability = field("ability")
    if ability == nil or type(ability) ~= "table" or getmetatable(ability) == nil then
        return false
    end

    local persistence = ability:Persistence()
    if persistence == nil or persistence.mode ~= "recast_target" then
        return false
    end

    local targets = field("targets") or {}
    if #targets == 0 then
        return false
    end

    if #(field("objects") or {}) > 0 then
        return false
    end

    for _, aura in ipairs(self:try_get("auras", {})) do
        if aura:try_get("persistenceId") == entry.guid then
            return false
        end
    end

    for _, behavior in ipairs(ability:try_get("behaviors") or {}) do
        if type(behavior) == "table" and behavior:try_get("duration") == "persistence" then
            return false
        end
    end

    for _, targetid in ipairs(targets) do
        local targetToken = dmhub.GetTokenById(targetid)
        if targetToken ~= nil and targetToken.valid and targetToken.properties ~= nil
            and (not targetToken.properties:IsDead()) then
            return false
        end
    end

    return true
end

--- Ends every persistent ability whose recast targets are all dead or gone
--- (see PersistentAbilityTargetsAllDead), so the caster is no longer charged
--- for maintaining it. Returns the names of the abilities that were ended.
--- Intended to run at the start of the caster's turn, before the persistence
--- cost is settled.
--- @return string[]
function creature:AutoEndPersistentAbilitiesWithDeadTargets()
    local ended = {}
    local persistentAbilities = self:try_get("persistentAbilities", {})
    for i = #persistentAbilities, 1, -1 do
        local entry = persistentAbilities[i]
        if self:PersistentAbilityTargetsAllDead(entry) then
            local name = nil
            if entry.try_get ~= nil then
                name = entry:try_get("abilityName")
            else
                name = rawget(entry, "abilityName")
            end
            ended[#ended + 1] = name or "Persistent Ability"
            self:EndPersistentAbilityById(entry.guid, "targetsgone")
        end
    end
    return ended
end

creature.RegisterSymbol {
    symbol = "keywords",
    lookup = function(c)
        local keywords = table.keys(c:Keywords())

        --add any keywords from the object.
        local token = dmhub.LookupToken(c)
        if token ~= nil and token.valid and token.isObject then
            local component = token.objectComponent
            if component ~= nil then
                local levelObject = component.levelObject
                if levelObject ~= nil then
                    local otherKeywords = levelObject.keywords
                    if otherKeywords then
                        for k, _ in pairs(otherKeywords) do
                            if not table.contains(keywords, k) then
                                keywords[#keywords + 1] = k
                            end
                        end
                    end
                end
            end
        end

        return StringSet.new {
            strings = keywords,
        }
    end,
    help = {
        name = "Keywords",
        type = "set",
        desc = "The keywords associated with this creature.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "gamemode",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        if q == nil then
            return "exploration"
        end

        return q:GameModeId()
    end,
    help = {
        name = "Game Mode",
        type = "string",
        desc = "The id of the game mode the game is currently in. Can be 'exploration', 'combat', or 'respite'.",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "takenturn",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return true
        end

        local tok = dmhub.LookupToken(c)
        if tok == nil then
            return true
        end

        local id = q.GetInitiativeId(tok)
        if not q:HasInitiative(id) then
            return true
        end

        return q:HasHadTurn(id)
    end,
    help = {
        name = "Taken Turn",
        type = "boolean",
        desc = "Has this creature taken its turn this round?",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "turnbeingchosen",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden then
            return false
        end

        local tok = dmhub.LookupToken(c)
        if tok == nil then
            return false
        end

        return q:ChoosingTurn()
    end,
    help = {
        name = "Turn Being Chosen",
        type = "boolean",
        desc = "Is the next turn for initiative currently being chosen?",
        seealso = {},
    }
}

function creature:Role()
    return "none"
end

--[==[ DEAD_CODE - overridden by Draw Steel Core Rules\MCDMMonster.lua:920
function monster:Role()
    return self:try_get("role", "none")
end
--]==]

function character:Role()
    return "hero"
end

creature.RegisterSymbol {
    symbol = "role",
    lookup = function(c)
        return c:Role()
    end,
    help = {
        name = "Role",
        type = "string",
        desc = "The role of the creature.",
        seealso = { "leader", "solo" },
    }
}

creature.RegisterSymbol {
    symbol = "inwater",

    lookup = function(c)
        return c:CurrentMoveType() == "swim"
    end,
    help = {
        name = "InWater",
        type = "boolean",
        desc = "Is this creature in water?",
        seealso = {},
    }
}

--Below the water's surface (diving), not just in water: the map water level's
--deep water or painted water. Submerged creatures have cover, and others have
--cover from them (globalrulemods/cover.yaml).
creature.RegisterSymbol {
    symbol = "underwater",

    lookup = function(c)
        if c:CurrentMoveType() ~= "swim" then
            return false
        end
        local token = dmhub.LookupToken(c)
        return token ~= nil and token.distanceBelowGround >= 1
    end,
    help = {
        name = "Underwater",
        type = "boolean",
        desc = "True if this creature is swimming below the water's surface (at least 1 square under it). A creature floating on the surface is In Water but not Underwater.",
        seealso = {"InWater", "Distance Below Ground"},
    }
}

--How deep the map water level's water is where this creature stands (shallow or
--deep), in squares; 0 with no water there. Painted water tiles do not count.
creature.RegisterSymbol {
    symbol = "waterdepth",

    lookup = function(c)
        local token = dmhub.LookupToken(c)
        if token == nil or not token.valid then
            return 0
        end
        local floor = game.GetFloor(token.floorid)
        if floor == nil then
            return 0
        end
        local ok, water = pcall(function() return floor:GetWaterAtLoc(token.loc) end)
        if ok and water ~= nil and type(water.depth) == "number" then
            return water.depth
        end
        return 0
    end,
    help = {
        name = "Water Depth",
        type = "number",
        desc = "How deep the map's water is where this creature stands, in squares. 0 if there is no water there.",
        seealso = {"InWater", "Underwater"},
    }
}

creature.RegisterSymbol {
    symbol = "onground",

    lookup = function(c)
        local moveType = c:CurrentMoveType()
        return moveType ~= "fly" and moveType ~= "burrow" and moveType ~= "climb"
    end,
    help = {
        name = "OnGround",
        type = "boolean",
        desc = "True if this creature is on the ground (not flying, burrowing, or climbing).",
        seealso = {},
    }
}

creature.RegisterSymbol {
    symbol = "boundcreatures",
    lookup = function(c)
        return function(effectName)
            effectName = string.lower(effectName)
            local ongoingEffects = c:try_get("ongoingEffects", {})
            local effectEntry = nil
            local t = dmhub.GetTable("characterOngoingEffects")
            for _, ongoingEffect in ipairs(ongoingEffects) do
                local effectInfo = t[ongoingEffect.ongoingEffectid]
                if effectInfo ~= nil and string.lower(effectInfo.name) == effectName then
                    effectEntry = ongoingEffect
                    break
                end
            end

            if effectEntry ~= nil and effectEntry.bondid then
                local tokens = creature.GetTokensWithBoundOngoingEffect(effectEntry.bondid)
                local tokenids = {}
                for _, token in ipairs(tokens) do
                    tokenids[#tokenids + 1] = token.charid
                end
                local set = CreatureSet.new { creatures = tokenids }
                return set
            end

            return CreatureSet.new {}
        end
    end,

    help = {
        name = "BoundCreatures",
        type = "function",
        desc = "All of the creatures bound to this creature by the given ongoing effect",
        seealso = {},
        examples = {
            'BoundCreatures("Bloodbound")',
        },
    },
}

creature.RegisterSymbol {
    symbol = "boundongoingeffect",
    lookup = function(c)
        return function(other, effectName)
            other = Utils.ResolveGoblinScriptObject(other)
            if other == nil or type(other) ~= "table" then
                return false
            end
            effectName = string.lower(effectName)
            local ongoingEffects = c:try_get("ongoingEffects", {})
            local effectEntry = nil
            local t = dmhub.GetTable("characterOngoingEffects")
            for _, ongoingEffect in ipairs(ongoingEffects) do
                local effectInfo = t[ongoingEffect.ongoingEffectid]
                if effectInfo ~= nil and string.lower(effectInfo.name) == effectName then
                    effectEntry = ongoingEffect
                    break
                end
            end

            if effectEntry ~= nil and effectEntry.bondid then
                local otherEffects = other:try_get("ongoingEffects", {})
                for _, otherEffect in ipairs(otherEffects) do
                    if otherEffect.bondid == effectEntry.bondid then
                        return true
                    end
                end
            end

            return false
        end
    end,
    help = {
        name = "BoundOngoingEffect",
        type = "function",
        desc = "Is this creature bound by a named ongoing effect to another creature.",
        seealso = {},
        examples = {
            'Caster.BoundOngoingEffect(Target, "Bloodbound")',
        },
    }
}

creature.RegisterSymbol {
    symbol = "distancetoboundcreature",
    lookup = function(c)
        return function(effectName)
            effectName = string.lower(effectName)
            local selfToken = dmhub.LookupToken(c)
            if selfToken == nil or (not selfToken.valid) then
                return 9999
            end

            local result = 9999
            local ongoingEffects = c:try_get("ongoingEffects", {})
            local t = dmhub.GetTable("characterOngoingEffects")
            for _, ongoingEffect in ipairs(ongoingEffects) do
                local effectInfo = t[ongoingEffect.ongoingEffectid]
                if effectInfo ~= nil and string.lower(effectInfo.name) == effectName and ongoingEffect.bondid then
                    local tokens = creature.GetTokensWithBoundOngoingEffect(ongoingEffect.bondid)
                    for _, token in ipairs(tokens) do
                        if token.charid ~= selfToken.charid then
                            local dist = selfToken:Distance(token)
                            if dist ~= nil and dist < result then
                                result = dist
                            end
                        end
                    end
                end
            end

            return result
        end
    end,
    help = {
        name = "DistanceToBoundCreature",
        type = "function",
        desc = "The distance in squares to the nearest other creature bound to this creature by the given ongoing effect. 9999 if there is no such creature.",
        seealso = {},
        examples = {
            'DistanceToBoundCreature("Repelling Psihander") <= 1',
        },
    }
}

creature.RegisterSymbol {
    symbol = "complications",
    lookup = function(c)
        local results = {}

        local complications = c:Complications()

        for _, complication in ipairs(complications) do
            results[#results + 1] = complication.name
        end

        return StringSet.new {
            strings = results,
        }
    end,
    help = {
        name = "Complications",
        type = "set",
        desc = "Complications the creature has.",
        seealso = {},
        examples = {
            'Complications has "Coward"',
        },
    }
}

creature.RegisterSymbol {
    symbol = "numberofplayers",
    lookup = function(c)
        local partyid = GetDefaultPartyID()
        local charids = dmhub.GetCharacterIdsInParty(partyid) or {}
        local count = 0
        for _, charid in ipairs(charids) do
            local ch = dmhub.GetCharacterById(charid)
            if ch ~= nil and not (ch.properties ~= nil and ch.properties:IsFollower()) then
                count = count + 1
            end
        end
        return count
    end,
    help = {
        name = "NumberOfPlayers",
        type = "number",
        desc = "The number of players in the game, not counting followers.",
        seealso = {},
    }
}

--"For each hero in the encounter": live heroes on the map, and in initiative when
--combat is running. Unlike NumberOfPlayers this counts what is actually present.
creature.RegisterSymbol {
    symbol = "heroesinencounter",
    lookup = function(c)
        local q = dmhub.initiativeQueue
        local entries = (q ~= nil and not q.hidden) and q.entries or nil
        local count = 0
        for _, tok in ipairs(dmhub.allTokens) do
            local props = tok.properties
            if tok.valid and props ~= nil and props:IsHero() and not props:IsDead() then
                if entries == nil or entries[InitiativeQueue.GetInitiativeId(tok)] ~= nil then
                    count = count + 1
                end
            end
        end
        return count
    end,
    help = {
        name = "HeroesInEncounter",
        type = "number",
        desc = "The number of live heroes on the map; while combat runs, only those in initiative.",
        seealso = {"NumberOfPlayers"},
    }
}

creature.RegisterSymbol {
    symbol = "shortname",
    lookup = function(c)
        local name = c:GetMonsterType()
        if name == nil or name == "" then
            return ""
        end

        -- Collect prefixes to try stripping: keywords and band name.
        local prefixes = {}

        local keywords = c:Keywords()
        if keywords ~= nil then
            for k, _ in pairs(keywords) do
                if k ~= nil and k ~= "" then
                    prefixes[#prefixes+1] = k
                end
            end
        end

        local group = c:MonsterGroup()
        if group ~= nil and group.name ~= nil and group.name ~= "" then
            prefixes[#prefixes+1] = group.name
        end

        -- Sort longest first so we strip the longest matching prefix.
        table.sort(prefixes, function(a, b) return #a > #b end)

        local lowerName = string.lower(name)
        for _, prefix in ipairs(prefixes) do
            local lowerPrefix = string.lower(prefix)
            -- Check if name starts with this prefix followed by a space.
            if string.sub(lowerName, 1, #lowerPrefix + 1) == lowerPrefix .. " " then
                return string.sub(name, #lowerPrefix + 2)
            end
        end

        return name
    end,
    help = {
        name = "Short Name",
        type = "string",
        desc = "The creature's name with its band or keyword prefix removed. For example, 'Goblin Warrior' becomes 'Warrior' if 'Goblin' is a keyword or the band name.",
        seealso = { "keywords" },
    }
}

function creature:StartOnDying()
    self:RemoveMatchingOngoingEffects(function(ongoingEffect)
        return ongoingEffect.removeOnEoEOrDying
    end, "dying")
end

function creature:EndCombat()
    GameSystem.NotifyPlayObservers("encounterended", self)

    local persistentAbilities = self:try_get("persistentAbilities", {})
    for i = #persistentAbilities, 1, -1 do
        self:EndPersistentAbilityById(persistentAbilities[i].guid)
    end

    self:RemoveMatchingOngoingEffects(function(ongoingEffect)
        return ongoingEffect.removeOnEoEOrDying or ongoingEffect.removeOnEoE
    end, "endofencounter")

    --the combat's round timers are over now the queue is hidden.
    self:ClearLapsedOngoingEffects("endofencounter")

    self:RemoveMatchingCondition(function(condition)
        return condition.duration == "eoe"
    end, "endofencounter")

    if self:has_key("auras") then
        local expires = false
        for i, aura in ipairs(self.auras) do
            if aura:HasExpired() then
                expires = true
            end
        end

        if expires then
            local newAuras = {}
            for i, aura in ipairs(self.auras) do
                if aura:HasExpired() then
                    aura:DestroyAura(self)
                else
                    newAuras[#newAuras + 1] = aura
                end
            end
            self.auras = newAuras
        end
    end

    local token = dmhub.LookupToken(self)
    if token == nil then
        return
    end

    if not self:has_key("temporary_hitpoints_effect") and self:TemporaryHitpoints() > 0 then
        token:ModifyProperties {
            description = "Remove Temporary Hit Points",
            execute = function()
                self.temporary_hitpoints = nil
            end,
        }
    end

    if self:try_get("routinesSelected") ~= nil then
        token:ModifyProperties {
            description = "End Routines",
            execute = function()
                self.routinesSelected = nil
            end,
        }
    end

    token:ModifyProperties {
        description = "Reset Heroic Resource",
        execute = function()
            local resources = self:try_get("resources")
            if resources ~= nil then
                local heroicResource = resources[CharacterResource.heroicResourceId]
                if heroicResource ~= nil then
                    heroicResource.unbounded = 0
                end
            end
        end,
    }
end

--- @param predicate fun(effect: CharacterOngoingEffectInstance): boolean
--- @param cause nil|string Why they end, as for EndingEffects.
function creature:RemoveMatchingOngoingEffects(predicate, cause)
    local removes = nil
    local ongoingEffects = self:try_get("ongoingEffects", {})
    for i = #ongoingEffects, 1, -1 do
        local ongoingEffect = ongoingEffects[i]
        if ongoingEffect.typeName == "CharacterOngoingEffectInstance" and predicate(ongoingEffect) then
            removes = removes or {}
            removes[#removes + 1] = i
        end
    end

    if removes ~= nil then
        local newOngoingEffects = {}
        for i = 1, #ongoingEffects do
            if not table.contains(removes, i) then
                newOngoingEffects[#newOngoingEffects + 1] = ongoingEffects[i]
            end
        end

        local token = dmhub.LookupToken(self)
        if token ~= nil then
            token:ModifyProperties {
                description = "End combat",
                execute = function()
                    self:EndingEffects(cause, function()
                        self.ongoingEffects = newOngoingEffects
                    end)
                end,
            }
        end
    end
end

--- @param predicate fun(condition: table): boolean
--- @param cause nil|string Why they end, as for EndingEffects.
function creature:RemoveMatchingCondition(predicate, cause)
    local removes = nil
    local conditions = self:try_get("inflictedConditions", {})
    for condid, condition in pairs(conditions) do
        if predicate(condition) then
            removes = removes or {}
            removes[#removes + 1] = condid
        end
    end

    if removes ~= nil then
        local newConditions = {}
        for condid, condition in pairs(conditions) do
            if not table.contains(removes, condid) then
                newConditions[condid] = condition
            end
        end

        local token = dmhub.LookupToken(self)
        if token ~= nil then
            token:ModifyProperties {
                description = "Remove matching conditions",
                execute = function()
                    self:EndingEffects(cause, function()
                        self.inflictedConditions = newConditions
                    end)
                end,
            }
        end
    end
end

function creature.ScoreTokenImportance(tok)
    local score = -tok.properties:CharacterLevel()

    if tok.playerControlledAndPrimary then
        score = score - 1000
    end

    if tok.properties:IsHero() then
        score = score - 100
    end

    if tok.playerControlled then
        score = score - 50
    end

    if tok.properties.minion then
        score = score + 100
    end

    return score
end

local g_tileSize = 100
local g_initiativeGroupings = {}

local function GroupingHud(groupid)
    local floorid = dmhub.floorid
    local sheetParent = dmhub.GetWorldSpacePanel(floorid, "grouping-" .. groupid)

    if sheetParent ~= nil and sheetParent.sheet == nil then
        local m_lines = {}
        local m_sheet = gui.Panel {
            width = 1,
            height = 1,
            halign = "center",
            valign = "center",
            blocksGameInteraction = false,
            thinkTime = 0.01,
            think = function(element)
                local removes = nil
                local count = 0
                for charid, token in pairs(g_initiativeGroupings[groupid].tokens) do
                    if token ~= nil and token.valid and token.floorid == floorid and token.properties.initiativeGrouping == groupid then
                        count = count + 1
                    else
                        removes = removes or {}
                        removes[#removes + 1] = charid
                    end
                end

                if removes ~= nil then
                    for _, charid in ipairs(removes) do
                        g_initiativeGroupings[groupid].tokens[charid] = nil
                    end
                end

                if count <= 1 then
                    sheetParent:DestroySelf()
                    return
                end

                local selectedTokens = dmhub.selectedOrPrimaryTokens

                local floor = game.GetFloor(floorid)
                --at least two valid tokens are on floorid (count > 1 above), so the floor exists.
                ---@cast floor -nil

                local center = { x = 0, y = 0 }
                local count = 0
                local tokenSelected = false
                for _, token in pairs(g_initiativeGroupings[groupid].tokens) do
                    if not tokenSelected then
                        for _, tok in ipairs(selectedTokens) do
                            if tok == token then
                                tokenSelected = true
                                break
                            end
                        end
                    end
                    local tokenPos = token.pos
                    tokenPos = floor:AdjustParallaxPositionOnGround(tokenPos.x, tokenPos.y)
                    center.x = center.x + tokenPos.x
                    center.y = center.y + tokenPos.y
                    count = count + 1
                end

                if not tokenSelected then
                    --no tokens selected.
                    element.children = {}
                    m_lines = {}
                    return
                end

                center.x = center.x / count
                center.y = center.y / count

                local changes = false

                for key, token in pairs(g_initiativeGroupings[groupid].tokens) do
                    local tokenPos = token.pos
                    tokenPos = floor:AdjustParallaxPositionOnGround(tokenPos.x, tokenPos.y)

                    local dir = core.Vector2(center.x - tokenPos.x, center.y - tokenPos.y).unit

                    --get the position on the edge.
                    tokenPos = {
                        x = tokenPos.x + dir.x * token.radiusInTiles,
                        y = tokenPos.y + dir.y * token.radiusInTiles,
                    }


                    local line = m_lines[key]

                    if line == nil then
                        changes = true
                        line = gui.Panel {
                            bgimage = true,
                            bgcolor = "white",
                            halign = "center",
                            valign = "center",
                            opacity = 0.2,
                            width = 2,
                            height = 1,
                            blocksGameInteraction = false,
                        }
                        m_lines[key] = line
                    end

                    local dx = tokenPos.x - center.x
                    local dy = tokenPos.y - center.y
                    local angle = math.atan(dy, dx)
                    line.selfStyle.rotate = math.deg(angle) + 90
                    line.selfStyle.height = g_tileSize * math.sqrt(dx * dx + dy * dy)

                    line.selfStyle.x = (tokenPos.x + center.x) * g_tileSize * 0.5
                    line.selfStyle.y = -(tokenPos.y + center.y) * g_tileSize * 0.5
                end

                for key, line in pairs(m_lines) do
                    if g_initiativeGroupings[groupid].tokens[key] == nil then
                        changes = true
                        line:DestroySelf()
                        m_lines[key] = nil
                    end
                end

                if changes then
                    local children = {}
                    for _, line in pairs(m_lines) do
                        children[#children + 1] = line
                    end
                    element.children = children
                end
            end,
        }

        sheetParent.sheet = m_sheet

        m_sheet:FireEvent("think")
    end
end

function creature:RefreshInitiativeGrouping(token)
    if not token.canControl then
        return
    end
    local grouping = g_initiativeGroupings[self.initiativeGrouping] or { tokens = {} }
    g_initiativeGroupings[self.initiativeGrouping] = grouping

    local curFloor = dmhub.floorid
    if token.floorid ~= curFloor then
        return
    end

    local count = 0
    local removes = nil
    for charid, token in pairs(grouping.tokens) do
        if token == nil or not token.valid or (token.floorid ~= curFloor) then
            removes = removes or {}
            removes[#removes + 1] = charid
        else
            count = count + 1
        end
    end

    if removes ~= nil then
        for _, charid in ipairs(removes) do
            grouping.tokens[charid] = nil
        end
    end

    if grouping.tokens[token.charid] == nil then
        grouping.tokens[token.charid] = token
        count = count + 1
    end

    if count > 1 then
        GroupingHud(self.initiativeGrouping)
    end
end

function creature:GetTitles()
    return self:get_or_add("titles", {})
end

function creature:AddTitle(titleid)
    local titles = self:GetTitles()
    titles[titleid] = true
end

function creature:SetTitles(titles)
    self.titles = titles
end

function creature:Titles()
    local results = {}
    local titles = self:GetTitles()
    local t = dmhub.GetTable(Title.tableName) or {}
    for titleid, _ in pairs(titles) do
        local titleInfo = t[titleid]
        if titleInfo ~= nil then
            results[#results + 1] = titleInfo
        end
    end
    return results
end

function creature:GetMovementRestrictionFilter(token)
    if token == nil then
        return nil
    end

    local startLoc = token.loc

    local calculation = nil
    local modifiers = self:GetActiveModifiers()
    for _, modContext in ipairs(modifiers) do
        local typeInfo = CharacterModifier.TypeInfo[modContext.mod.behavior] or {}
        if typeInfo.MoveToLocPermitted ~= nil then
            calculation = calculation or {}
            calculation[#calculation+1] = function(loc, fromLoc, flags)
                if not typeInfo.MoveToLocPermitted(modContext.mod, modContext, self, startLoc, loc, fromLoc, flags) then
                    return false
                end

                return true
            end
        end
    end

    if calculation == nil then
        return nil
    end

    return function(loc, fromLoc, flags)
        for _,calc in ipairs(calculation) do
            if not calc(loc, fromLoc, flags) then
                return false
            end
        end

        return true
    end
end

--The filter built from this creature's movement-restricting modifiers, or false
--when none restricts where it may step. Kept until temporary state is cleared.
local function MovementRestrictionCalculation(self)
    local calculation = rawget(self, "_tmp_movementRestrictionCalculation")
    if calculation == nil then
        calculation = self:GetMovementRestrictionFilter(dmhub.LookupToken(self))
        if calculation == nil then
            calculation = false
        end

        self._tmp_movementRestrictionCalculation = calculation
    end
    return calculation
end

--- The engine's pathfinder asks this on every step: loc is the square being entered,
--- fromLoc the square being left and flags its move flags (flags.shifting). Other
--- callers pass only loc.
--- @param loc Loc
--- @param fromLoc? Loc
--- @param flags? table
--- @return boolean
function creature:MoveToLocPermitted(loc, fromLoc, flags)
    local calculation = MovementRestrictionCalculation(self)
    if calculation then
        return calculation(loc, fromLoc, flags)
    end

    return true
end

--- False when MoveToLocPermitted would permit every square right now. The
--- engine asks once per path search and then skips the per-step call. Code that
--- wraps MoveToLocPermitted must wrap this too, returning true whenever its
--- wrapper might refuse a square.
--- @return boolean
function creature:HasMoveToLocRestrictions()
    return MovementRestrictionCalculation(self) ~= false
end

dmhub.RegisterEventHandler("ClearTemporaryState", function()
    print("CLEARSTATE:: CLEARING STATE", #dmhub.allTokens)
end)


----------------------------------------------------------------------
-- Battlefield adjacency symbols
----------------------------------------------------------------------

local function GetDeployedCreatureToken(c)
    local token = dmhub.LookupToken(c)
    if token == nil or not token.valid or not token.hasTokenOnThisMap then
        return nil
    end

    return token
end

local function GetTokenActualFloor(token)
    if game.currentMap == nil or token.loc == nil then
        return nil
    end

    local floor = game.currentMap:GetFloorFromLoc(token.loc)
    if floor == nil or not floor.valid then
        return nil
    end

    return floor.actualFloor
end

GameSystem.RegisterGoblinScriptField{
    target = creature,
    name = "AdjacentToWall",
    type = "boolean",
    desc = "True if this creature is adjacent to wall collision on its current floor and at its current altitude.",
    seealso = {"AdjacentToTargetableObject"},
    examples = {"Target.AdjacentToWall"},
    calculate = function(c)
        local token = GetDeployedCreatureToken(c)
        if token == nil then
            return false
        end

        local ok, result = pcall(function()
            return token:IsAdjacentToWall()
        end)
        return ok and result == true
    end,
}

GameSystem.RegisterGoblinScriptField{
    target = creature,
    name = "AdjacentToTargetableObject",
    type = "boolean",
    desc = "True if this creature is within 1 square of a live, attackable map object with a Targetable component on the same actual floor. Uses the engine's footprint distance; it does not add a separate elevation check.",
    seealso = {"AdjacentToWall"},
    examples = {"Target.AdjacentToTargetableObject"},
    calculate = function(c)
        local token = GetDeployedCreatureToken(c)
        if token == nil then
            return false
        end

        local actualFloor = GetTokenActualFloor(token)
        if actualFloor == nil then
            return false
        end

        for _,other in ipairs(dmhub.allTokensIncludingObjects or {}) do
            if other ~= token and other.valid and other.hasTokenOnThisMap and
                other.charid ~= token.charid and other.isObject and
                GetTokenActualFloor(other) == actualFloor then
                local component = other.objectComponent
                local props = other.properties
                if component ~= nil and component.componentType == "LuaTargetableObject" and
                    other.isAttackableObject and props ~= nil then
                    local alive = false
                    pcall(function()
                        alive = props:CurrentHitpoints() > 0
                    end)
                    if alive and token:Distance(other) <= 1 then
                        return true
                    end
                end
            end
        end

        return false
    end,
}

--Corpses are object tokens with isCorpse set (the same test Rise, My Minions uses).
--War Dog Thanatite's Snaking Entrails reads this for its "adjacent to any corpse" rider.
GameSystem.RegisterGoblinScriptField{
    target = creature,
    name = "AdjacentToCorpse",
    type = "boolean",
    desc = "True if this creature is within 1 square of a corpse on the same actual floor. Uses the engine's footprint distance, like AdjacentToTargetableObject.",
    seealso = {"AdjacentToTargetableObject"},
    examples = {"Target.AdjacentToCorpse"},
    calculate = function(c)
        local token = GetDeployedCreatureToken(c)
        if token == nil then
            return false
        end

        local actualFloor = GetTokenActualFloor(token)
        if actualFloor == nil then
            return false
        end

        for _,other in ipairs(dmhub.allObjectTokens or {}) do
            if other.valid and other.isCorpse and GetTokenActualFloor(other) == actualFloor and token:Distance(other) <= 1 then
                return true
            end
        end

        return false
    end,
}

--The objects with each keyword, found once per frame: a target filter asks
--for every square in range, and each search walks every token on the map.
local g_objectsWithKeywordFrame = nil
local g_objectsWithKeyword = {}

local function ObjectsWithKeyword(keyword)
    local frame = dmhub.FrameCount()
    if frame ~= g_objectsWithKeywordFrame then
        g_objectsWithKeywordFrame = frame
        g_objectsWithKeyword = {}
    end
    local list = g_objectsWithKeyword[keyword]
    if list == nil then
        --GetTargetableObjectsWithKeyword only returns objects on the current map
        --(object tokens report hasTokenOnThisMap = false, so it can't be used here).
        list = Encounter.GetTargetableObjectsWithKeyword(keyword)
        g_objectsWithKeyword[keyword] = list
    end
    return list
end

--Distance in squares to the nearest live Targetable object with this object
--keyword on the same actual floor, from a token (fromToken, which never
--counts itself) or from a square (fromLoc). 999 if there is none.
local function DistanceToObjectWithKeyword(fromToken, fromLoc, actualFloor, keyword)
    if keyword == nil or keyword == "" then
        return 999
    end
    local best = 999
    for _,other in ipairs(ObjectsWithKeyword(string.lower(tostring(keyword)))) do
        if (fromToken == nil or other.charid ~= fromToken.charid) and GetTokenActualFloor(other) == actualFloor then
            local alive = true
            pcall(function()
                alive = other.properties:CurrentHitpoints() > 0
            end)
            if alive then
                local distance
                if fromToken ~= nil then
                    distance = tonumber(fromToken:Distance(other)) or 999
                else
                    distance = tonumber(other:Distance(fromLoc)) or 999
                end
                if distance < best then
                    best = distance
                end
            end
        end
    end
    return best
end

--Distance in squares from this creature to the nearest live Targetable object whose
--object keywords include the given keyword, on the same actual floor. Footprint to
--footprint, like token:Distance. 999 when there is no such object, so a "within N"
--test simply fails. Topaz Dragon spikes use it: "each enemy within 2 squares of a spike".
creature.RegisterSymbol {
    symbol = "distancetoobjectwithkeyword",
    lookup = function(c)
        return function(keyword)
            local token = GetDeployedCreatureToken(c)
            if token == nil then
                return 999
            end
            return DistanceToObjectWithKeyword(token, nil, GetTokenActualFloor(token), keyword)
        end
    end,
    help = {
        name = "DistanceToObjectWithKeyword",
        type = "function",
        desc = "Given an object keyword, the distance in squares to the nearest live targetable object with that keyword on this creature's floor. 999 if there is none.",
        examples = { 'DistanceToObjectWithKeyword("topaz spike") <= 2' },
    },
}

--The same for a square, so a teleport or placement target filter can keep
--its destination near an object: target.DistanceToObjectWithKeyword("phylactery") <= 1.
GameSystem.RegisterGoblinScriptField{
    target = Loc,
    name = "DistanceToObjectWithKeyword",
    type = "function",
    desc = "Given an object keyword, the distance in squares from this location to the nearest live targetable object with that keyword on the same floor. 999 if there is none.",
    examples = { 'target.DistanceToObjectWithKeyword("phylactery") <= 1' },
    calculate = function(c)
        return function(keyword)
            local engineLoc = rawget(c, "_tmp_loc")
            if engineLoc == nil or game.currentMap == nil then
                return 999
            end
            local floor = game.currentMap:GetFloorFromLoc(engineLoc)
            if floor == nil or not floor.valid then
                return 999
            end
            return DistanceToObjectWithKeyword(nil, engineLoc, floor.actualFloor, keyword)
        end
    end,
}


----------------------------------------------------------------------
-- Monster Modes
----------------------------------------------------------------------
-- A monster can have multiple "monster modes" (e.g. a devil before/after its
-- True Name is spoken). Modes are declared by a "monstermodes" CharacterModifier
-- on the monster which lists the mode names. The current mode is stored on the
-- creature as monsterMode (1-based; 1 is the default). Other modifiers gate
-- themselves on the mode with a filterCondition like "Monster Mode = 2".
--
-- The symbol is deliberately named "Monster Mode", NOT "Mode": "Mode" already
-- exists in ability contexts (an ability's multi-mode selection) and the two
-- must not be conflated.
--
-- The Director switches modes from the MONSTER MODE section of the character
-- panel (TacPanel.MonsterMode in MCDMCharacterPanel.lua), which only shows for
-- creatures that have a monstermodes modifier.
--
-- Squad rule (designer-specified): changing the mode on a minion in a minion
-- squad changes the mode of every minion in that squad -- a squad acts as a
-- single unit. Only that squad is affected (not other squads of the same
-- monster type), and never the captain, who changes modes independently. See
-- creature.GetMonsterModeChangeTokens.
--
-- Limitation (by design): one mode dimension per monster. A monster cannot have
-- e.g. tactical stances AND true-name modes at the same time; the first active
-- monstermodes modifier wins.

creature.monsterMode = 1

--- The list of modes declared by this creature's monstermodes modifier, each
--- a {name, description} table, or nil if the creature has no modes (the
--- normal case). The description is optional and shows as a tooltip on the
--- mode's chip in the character panel.
--- Second return: the player-facing section title -- the modifier's name (by
--- convention the granting trait's name, e.g. "True Name"), so the panel
--- header echoes the statblock language. Falls back to "Modes" when the
--- modifier is unnamed or still has the default type name.
--- @return {name: string, description: nil|string}[]|nil, string|nil
function creature:GetMonsterModes()
    local mods = self:GetActiveModifiers()
    for _,mod in ipairs(mods) do
        if mod.mod.behavior == "monstermodes" then
            local modes = mod.mod:try_get("modes")
            if modes ~= nil and #modes >= 2 then
                local title = mod.mod:try_get("name")
                if title == nil or title == "" or title == "Monster Modes" then
                    title = "Modes"
                end
                return modes, title
            end
        end
    end

    return nil
end

--- The creature's current monster mode (1-based). Always at least 1; clamped to
--- the declared mode count when the creature has modes.
--- @return number
function creature:GetMonsterMode()
    local mode = self.monsterMode
    if type(mode) ~= "number" or mode < 1 then
        return 1
    end

    return math.floor(mode)
end

--- Set the current monster mode. Callers outside the character sheet must wrap
--- this in token:ModifyProperties{}.
--- @param mode number
function creature:SetMonsterMode(mode)
    self.monsterMode = mode
end

--- The tokens whose monster mode changes together when tok's mode is set.
--- Mode changes on a minion in a squad are squad-wide by design (a squad acts
--- as a single unit), so for a squad minion this is the minion plus every
--- other minion in its squad. The captain is a non-minion and is never
--- included; a captain's own mode changes independently. Squadmates that do
--- not declare a mode at the target index are skipped. For a non-minion, or a
--- minion with no squad, this is just tok.
--- @param tok CharacterToken
--- @param mode number The target mode (1-based).
--- @return CharacterToken[]
function creature.GetMonsterModeChangeTokens(tok, mode)
    local result = {tok}

    local props = tok.properties
    if props == nil or (not props.minion) then
        return result
    end

    local squad = props:MinionSquad()
    if squad == nil then
        return result
    end

    for _,other in ipairs(dmhub.allTokens) do
        if other.charid ~= tok.charid and other.properties ~= nil and other.properties.minion and other.properties:MinionSquad() == squad then
            local modes = other.properties:GetMonsterModes()
            if modes ~= nil and mode <= #modes then
                result[#result+1] = other
            end
        end
    end

    return result
end

GameSystem.RegisterGoblinScriptField{
    target = creature,
    name = "Monster Mode",
    type = "number",
    desc = "The monster's current mode (1-based) as chosen in the MONSTER MODE panel. 1 is the default mode. Only meaningful for monsters with a Monster Modes modifier; always 1 otherwise. Distinct from an ability's Mode.",
    seealso = {},
    examples = {"Monster Mode = 1", "Monster Mode = 2"},
    calculate = function(c)
        return c:GetMonsterMode()
    end,
}

CharacterModifier.RegisterType("monstermodes", "Monster Modes")

--a "monstermodes" modifier has the following properties:
--  - modes: a list of {name, description} tables (at least 2 to be meaningful).
--    The description is optional; it shows as a tooltip on the mode's chip in
--    the MONSTER MODE panel.
--The modifier declares that its bearer has multiple monster modes; it has no
--direct mechanical effect itself. Do not put a filterCondition on this modifier
--that references Monster Mode (the mode picker must exist in every mode).
CharacterModifier.TypeInfo.monstermodes = {
    init = function(modifier)
        modifier.modes = {
            { name = "Mode 1" },
            { name = "Mode 2" },
        }
    end,

    autoDescribe = function(modifier)
        local modes = modifier:try_get("modes", {})
        if #modes == 0 then
            return nil
        end

        local names = {}
        for _,mode in ipairs(modes) do
            names[#names+1] = mode.name or "?"
        end

        return string.format("Monster Modes: %s", pretty_join_list(names))
    end,

    createEditor = function(modifier, element)
        local Refresh
        local firstRefresh = true
        Refresh = function()
            if firstRefresh then
                firstRefresh = false
            else
                element:FireEvent("refreshModifier")
            end

            local children = {}

            local modes = modifier:try_get("modes", {})

            for i,mode in ipairs(modes) do
                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = {"formLabel"},
                        text = string.format("Mode %d:", i),
                    },
                    gui.Input{
                        classes = {"formInput"},
                        characterLimit = 40,
                        text = mode.name or "",
                        change = function(element)
                            mode.name = element.text
                            Refresh()
                        end,
                    },
                    gui.DeleteItemButton{
                        width = 16,
                        height = 16,
                        halign = "right",
                        valign = "center",
                        click = function()
                            table.remove(modifier.modes, i)
                            Refresh()
                        end,
                    },
                }

                children[#children+1] = gui.Panel{
                    classes = {"formPanel"},
                    gui.Label{
                        classes = {"formLabel"},
                        text = "Description:",
                    },
                    gui.Input{
                        classes = {"formInput"},
                        multiline = true,
                        characterLimit = 256,
                        width = 320,
                        height = "auto",
                        minHeight = 40,
                        maxHeight = 100,
                        textAlignment = "topleft",
                        text = mode.description or "",
                        change = function(element)
                            if element.text == "" then
                                mode.description = nil
                            else
                                mode.description = element.text
                            end
                        end,
                    },
                }
            end

            children[#children+1] = gui.PrettyButton{
                text = "Add Mode",
                width = 140,
                height = 30,
                fontSize = 16,
                halign = "left",
                click = function()
                    modifier.modes = modifier:try_get("modes", {})
                    modifier.modes[#modifier.modes+1] = { name = string.format("Mode %d", #modifier.modes+1) }
                    Refresh()
                end,
            }

            element.children = children
        end

        Refresh()
    end,
}

--An opportunity attack is a free strike, so it needs line of effect like any other strike.
--Only effect-driven denial counts here, not cover or walls: gating every opportunity attack
--in the game on geometry would be a far larger rules change.
local g_baseCanOpportunityAttack = creature.CanOpportunityAttack
function creature:CanOpportunityAttack(observerToken, moverToken)
    if not g_baseCanOpportunityAttack(self, observerToken, moverToken) then
        return false
    end

    return RuleUtils.LineOfEffectDenialReason(observerToken, moverToken) == nil
end
