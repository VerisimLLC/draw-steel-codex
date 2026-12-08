local mod = dmhub.GetModLoading()

--Hero AI: the Monster AI playing heroes.
--
--It runs inside the Monster AI's background thread (Start AI), through hooks
--the Monster AI exposes (see "Hero AI hooks" in MonsterAI.lua):
--  * MonsterAI.IsAIHero: which heroes the AI plays (the control document).
--  * MonsterAI.heroSide: the thread asks it which AI hero takes the next
--    heroes' turn, and plays that turn with the normal move search.
--  * SynthesizedTargetScorer / SynthesizedAreaUtility / SynthesizedPlanScore:
--    hero abilities are planned by the synthesized planner, scored here.
--  * HeroTriggerFallback / HeroPromptFallback: answers for a hero's cards and
--    prompts that no registered handler covers.
--
--How a hero thinks: neutralize as many monster threats as fast as possible.
--A monster's threat is the damage it deals in a turn. A monster that has not
--acted yet this round is worth far more to kill now (it loses its turn) than
--one that already acted. Hero moves and triggers are in HeroAIMoves.lua, the
--panel in HeroAIPanel.lua.

---@class HeroAI
HeroAI = {}

--The shared document holding which heroes the AI plays: data.heroes[charid] = true.
HeroAI.controlDocId = "heroAIControl"

--How much a monster that already acted this round counts against one still to
--act. Killing it still removes its next turn, but nothing this round.
HeroAI.actedUrgency = 0.35

--Score of a hero ability plan: base by action, plus valueWeight per unit of
--threat neutralized (1 = killing the most dangerous monster still to act), less
--resourcePenalty per Heroic Resource spent.
HeroAI.mainActionBase = 0.85
HeroAI.maneuverBase = 0.45
HeroAI.freeActionBase = 0.35
HeroAI.valueWeight = 0.6
--score added per point of Heroic Resource an ability spends (see ResourcePenalty).
HeroAI.heroicSpendBonus = 0.01

--An area ability that costs Heroic Resource earns its full value only when it
--catches this many enemies; with fewer, its value and spend bonus shrink in
--proportion, so a heroic area is not spent on one target.
HeroAI.areaFullTargets = 3

--Persistent abilities. A cast is also worth one discounted future recast
--(persistentRecastWeight of what the targets still standing would take), less
--persistentManeuverFactor when the recast costs a maneuver, less the upkeep
--(see PersistenceUpkeepShare). persistentOngoingValue is what keeping up a
--persistent effect with no recast (a wall, a zone) is taken to be worth.
HeroAI.persistentRecastWeight = 0.6
HeroAI.persistentManeuverFactor = 0.6
HeroAI.persistentOngoingValue = 0.1
--lowest chance PersistenceKeepChance gives of still maintaining at the next turn.
HeroAI.persistentKeepFloor = 0.1

--Squares within which a monster still to act counts as a danger to a hero
--(a typical monster's move plus a melee or short ranged strike).
HeroAI.dangerReach = 8

--What one provoked opportunity attack costs an AI hero's plan: the base, plus
--up to opportunityAttackRisk as the free strike nears the hero's Stamina.
--Heroes mostly shrug free strikes off, so both are small.
HeroAI.opportunityAttackBase = 0.05
HeroAI.opportunityAttackRisk = 0.3

--Damage that does not kill neutralizes no firepower this round; it only sets
--up a later kill. It counts for this fraction of its share of the Stamina.
HeroAI.partialDamageWeight = 0.3

--Added (times the kill chance) to an attack on a marked monster: its death lets
--the Tactician move the mark to the next target for free.
HeroAI.markRotationValue = 0.15

--Weight of where a hero ends up (HeroAI.PositionValue) against what its
--attack neutralizes, in a plan's score.
HeroAI.positionWeight = 0.5

--A healer whose healing can wait is held back (its turn choice score less
--healerDeferPenalty) while another AI hero still to act can neutralize at
--least healerDeferMinimumAttack of the monsters' firepower.
HeroAI.healerDeferPenalty = 1.0
HeroAI.healerDeferMinimumAttack = 0.25
--turn-order bonus for each dying ally a hero can heal on its turn.
HeroAI.dyingRescueBonus = 1.5
--turn-order penalty for a dying hero while a healer still to act can reach it.
HeroAI.dyingWaitPenalty = 1.0

--Seconds a computed threat table stays valid. A kill changes it; a turn's
--next move search is always more than this far off.
local g_threatCacheSeconds = 1.0

--Control document -------------------------------------------------------------

--The document has two modes. Normally data.heroes[charid] = true lists the
--heroes the AI plays. With data.all = true ("Play all") it plays every hero,
--including ones created later (the encounter test makes new hero copies each
--run), except those in data.off[charid].
local g_controlFrame = -1
local g_controlCache = {all = false, heroes = {}, off = {}}

local function ControlState()
    local frame = dmhub.FrameCount()
    if frame ~= g_controlFrame then
        g_controlFrame = frame
        local data = mod:GetDocumentSnapshot(HeroAI.controlDocId).data or {}
        g_controlCache = {
            all = data.all == true,
            heroes = type(data.heroes) == "table" and data.heroes or {},
            off = type(data.off) == "table" and data.off or {},
        }
    end
    return g_controlCache
end

--- True when the AI is set to play this hero (whether or not the AI is running).
--- Cached for the frame: the Monster AI asks it for every token it looks at.
--- @param charid string|nil
--- @return boolean
function HeroAI.IsControlled(charid)
    if charid == nil then
        return false
    end
    local state = ControlState()
    if state.all then
        return state.off[charid] ~= true
    end
    return state.heroes[charid] == true
end

--- True when "Play all" is on: every hero, present and future, is AI-played.
--- @return boolean
function HeroAI.PlaysAll()
    return ControlState().all
end

--- True when the AI is set to play at least one hero.
--- @return boolean
function HeroAI.AnyControlled()
    local state = ControlState()
    return state.all or next(state.heroes) ~= nil
end

--- Turn the AI on or off for one hero.
--- @param charid string
--- @param on boolean
function HeroAI.SetControlled(charid, on)
    local doc = mod:GetDocumentSnapshot(HeroAI.controlDocId)
    doc:BeginChange()
    if doc.data.all == true then
        if type(doc.data.off) ~= "table" then
            doc.data.off = {}
        end
        doc.data.off[charid] = (not on) and true or nil
    else
        if type(doc.data.heroes) ~= "table" then
            doc.data.heroes = {}
        end
        doc.data.heroes[charid] = on and true or nil
    end
    doc:CompleteChange("Hero AI control", {undoable = false})
    g_controlFrame = -1
end

--- "Play all" (true): the AI plays every hero, including heroes created later.
--- "Play none" (false): it plays no hero.
--- @param on boolean
function HeroAI.SetPlayAll(on)
    local doc = mod:GetDocumentSnapshot(HeroAI.controlDocId)
    doc:BeginChange()
    doc.data.all = on and true or nil
    doc.data.heroes = {}
    doc.data.off = {}
    doc:CompleteChange("Hero AI control", {undoable = false})
    g_controlFrame = -1
end

--- True when the token is a hero (not a monster, retainer or object).
--- @param token CharacterToken|nil
--- @return boolean
function HeroAI.IsHeroToken(token)
    if token == nil or not token.valid or token.properties == nil or token.isObject then
        return false
    end
    local ok, isHero = pcall(function() return token.properties:IsHero() end)
    return ok and isHero == true
end

local function AIRunning()
    return MonsterAI.active == true and MonsterAI.IsAIRunning ~= nil and MonsterAI.IsAIRunning() == true
end

--- True when the AI plays this hero now: it is flagged and the AI runs here.
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsAIHero(token)
    if token == nil or not HeroAI.IsControlled(token.charid) then
        return false
    end
    return AIRunning() and HeroAI.IsHeroToken(token)
end

--- True when the AI is set to play this hero, whether or not it runs yet.
--- @param token CharacterToken|nil
--- @return boolean
function MonsterAI.IsAIHeroAssigned(token)
    return token ~= nil and HeroAI.IsControlled(token.charid) and HeroAI.IsHeroToken(token)
end

--Dice --------------------------------------------------------------------------

--Probability of each tier for 2d10 + bonus with net edges (+1 edge: +2, +2:
--tier up; banes likewise). A natural 19 or 20 is always tier 3. Memoized.
local g_tierOdds = {}

--- @param bonus number
--- @param edges number net edges (negative for banes)
--- @return number[] {p1, p2, p3}
function HeroAI.TierOdds(bonus, edges)
    edges = math.max(-2, math.min(2, math.floor(edges or 0)))
    bonus = math.floor(bonus or 0)
    local key = bonus*10 + edges
    local cached = g_tierOdds[key]
    if cached ~= nil then
        return cached
    end
    local counts = {0, 0, 0}
    local flat = bonus + (edges == 1 and 2 or 0) + (edges == -1 and -2 or 0)
    for a=1,10 do
        for b=1,10 do
            local total = a + b + flat
            local tier = total <= 11 and 1 or (total <= 16 and 2 or 3)
            if edges >= 2 then
                tier = math.min(3, tier + 1)
            elseif edges <= -2 then
                tier = math.max(1, tier - 1)
            end
            if a + b >= 19 then
                tier = 3
            end
            counts[tier] = counts[tier] + 1
        end
    end
    local result = {counts[1]/100, counts[2]/100, counts[3]/100}
    g_tierOdds[key] = result
    return result
end

local g_characteristicNames = {
    might = "mgt", agility = "agl", reason = "rea", intuition = "inu", presence = "prs",
}
local g_characteristicLetters = {M = "mgt", A = "agl", R = "rea", I = "inu", P = "prs"}

local function CharacteristicValue(props, attrid)
    local value = 0
    pcall(function() value = props:GetAttribute(attrid):Modifier() end)
    return tonumber(value) or 0
end

--- The ability's power roll behavior, or nil.
--- @param ability ActivatedAbility
--- @return table|nil
function HeroAI.PowerRollBehavior(ability)
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            return behavior
        end
    end
    return nil
end

--- The flat bonus a power roll adds to 2d10: the best characteristic its roll
--- names ("2d10 + Might or Agility"), else a plain number ("2d10 + 2").
--- @param props creature
--- @param behavior table
--- @return number
function HeroAI.RollBonus(props, behavior)
    local roll = string.lower(tostring(behavior:try_get("roll", "")))
    local best = nil
    for word in string.gmatch(roll, "%a+") do
        local attrid = g_characteristicNames[word]
        if attrid ~= nil then
            local value = CharacteristicValue(props, attrid)
            if best == nil or value > best then
                best = value
            end
        end
    end
    if best ~= nil then
        return best
    end
    return tonumber(string.match(roll, "2d10%s*%+%s*(%d+)")) or 0
end

--- Damage a tier text deals: "9 + A damage" (the characteristic added),
--- "7 + M or A damage" (the best one named), "3 fire damage". 0 when none.
--- @param props creature
--- @param text any
--- @return number
function HeroAI.TierTextDamage(props, text)
    if type(text) ~= "string" then
        return 0
    end
    local damagePart = string.match(text, "^(.-)damage")
    if damagePart == nil then
        return 0
    end
    --only the clause that deals the damage ("push 2; 5 damage").
    damagePart = string.match(damagePart, "([^;]*)$") or damagePart
    local total = 0
    for number in string.gmatch(damagePart, "%d+") do
        total = total + (tonumber(number) or 0)
    end
    local best = nil
    for letter in string.gmatch(damagePart, "%f[%a](%u)%f[%A]") do
        local attrid = g_characteristicLetters[letter]
        if attrid ~= nil then
            local value = CharacteristicValue(props, attrid)
            if best == nil or value > best then
                best = value
            end
        end
    end
    return total + (best or 0)
end

--- Damage per tier of an ability for this caster, {d1, d2, d3}, or nil when
--- its power roll deals no damage.
--- @param props creature
--- @param ability ActivatedAbility
--- @return number[]|nil, table|nil behavior
function HeroAI.TierDamages(props, ability)
    local behavior = HeroAI.PowerRollBehavior(ability)
    if behavior == nil then
        return nil, nil
    end
    local tiers = behavior:try_get("tiers", {})
    local result = {}
    local any = false
    for i=1,3 do
        result[i] = HeroAI.TierTextDamage(props, tiers[i])
        if result[i] > 0 then
            any = true
        end
    end
    if not any then
        return nil, behavior
    end
    return result, behavior
end

--Threat ----------------------------------------------------------------------

--- True when the creature's initiative entry has already taken its turn this
--- round (or it is not in initiative).
--- @param token CharacterToken
--- @return boolean
function HeroAI.HasActed(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return false
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    local entry = initiativeid ~= nil and queue.entries[initiativeid] or nil
    if entry == nil then
        return true
    end
    return entry.round > queue.round
end

--- Turns this creature's initiative entry takes each round (a solo takes 2).
--- @param token CharacterToken
--- @return number
local function TurnsPerRound(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return 1
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    local entry = initiativeid ~= nil and queue.entries[initiativeid] or nil
    if entry == nil then
        return 1
    end
    local turns = 1
    pcall(function() turns = tonumber(entry:try_get("turnsPerRound", 1)) or 1 end)
    return math.max(1, turns)
end

--- A monster's firepower: the damage it can deal in one round. Its best
--- main-action power roll weighted by typical tier odds, times the targets it
--- hits (up to 3) and the turns it takes a round. Never less than 2. Also
--- returns how far that attack reaches (squares), for the danger maps.
--- @param token CharacterToken
--- @return number firepower, number range
function HeroAI.RawThreat(token)
    local props = token.properties
    local best, bestRange = 0, 1
    for _,ability in ipairs(props:GetActivatedAbilities() or {}) do
        local resource = ability:ActionResource()
        if resource == CharacterResource.actionResourceId or ability.categorization == "Signature Ability" then
            local damages = HeroAI.TierDamages(props, ability)
            if damages ~= nil then
                local expected = damages[1]*0.3 + damages[2]*0.45 + damages[3]*0.25
                expected = expected * math.max(1, math.min(3, tonumber(ability:GetNumTargets(token)) or 1))
                if expected > best then
                    best = expected
                    local range = 1
                    pcall(function() range = tonumber(ability:GetRange(props)) or 1 end)
                    bestRange = math.max(1, range)
                end
            end
        end
    end
    if best <= 0 then
        best = 5
    end
    return math.max(2, best)*TurnsPerRound(token), bestRange
end

local g_threatCache = nil

--- The live enemies of the heroes with their firepower (threat) and urgency.
--- Cached. urgency is firepower relative to the most dangerous monster, times
--- actedUrgency for one that already acted this round: a monster still to act
--- has its firepower live this round, so killing it now is worth far more.
--- reach is how far from where it stands it can strike next turn (move + range).
--- @return {byid: table<string, {token: CharacterToken, threat: number, urgency: number, acted: boolean, reach: number}>, list: table[], maxThreat: number}
function HeroAI.Threats()
    local now = dmhub.Time()
    if g_threatCache ~= nil and now - g_threatCache.time < g_threatCacheSeconds then
        return g_threatCache
    end
    local result = {byid = {}, list = {}, maxThreat = 1, time = now}
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(token) and not HeroAI.IsHeroToken(token)
            and not token.playerControlled then
            local threat, range = HeroAI.RawThreat(token)
            local speed = 5
            pcall(function() speed = tonumber(token.properties:CurrentMovementSpeed()) or 5 end)
            local entry = {
                token = token,
                threat = threat,
                acted = HeroAI.HasActed(token),
                reach = speed + range,
            }
            result.byid[token.charid] = entry
            result.list[#result.list+1] = entry
            if entry.threat > result.maxThreat then
                result.maxThreat = entry.threat
            end
        end
    end
    for _,entry in ipairs(result.list) do
        entry.urgency = entry.threat/result.maxThreat * (entry.acted and HeroAI.actedUrgency or 1)
    end
    g_threatCache = result
    return result
end

--- Forget the threat table (after a kill or a turn change).
function HeroAI.InvalidateThreats()
    g_threatCache = nil
end

--Value of an attack --------------------------------------------------------------

local function CurrentStamina(props)
    local stamina = 0
    pcall(function() stamina = props:CurrentHitpoints() end)
    local temp = 0
    pcall(function() temp = props:TemporaryHitpoints() end)
    return math.max(0, (tonumber(stamina) or 0) + (tonumber(temp) or 0))
end

--- How many squares this hero can cover this turn (its speed).
--- @param token CharacterToken
--- @return number
local function MoveReach(token)
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    return math.max(0, tonumber(speed) or 5)
end

local function MaxStamina(props)
    local value = 1
    pcall(function() value = props:MaxHitpoints() end)
    return math.max(1, tonumber(value) or 1)
end

--- One minion's Stamina. MaxHitpoints on a minion is its squad's whole pool
--- (4 Goblin Runners: 16), which once made the AI think a minion needed 16
--- damage to kill and value every strike on one at 0 (2026-12-05).
--- @param props creature
--- @param alive number live members of its squad
--- @return number
local function SingleMinionStamina(props, alive)
    local value = nil
    pcall(function() value = props:SingleMinionMaxStamina() end)
    value = tonumber(value)
    if value == nil or value <= 0 then
        value = MaxStamina(props)/math.max(1, alive)
    end
    return math.max(1, value)
end

--- Live members of a minion's squad (itself included).
local function SquadSize(token)
    local squad = token.properties:MinionSquad()
    if squad == nil then
        return 1
    end
    local count = 0
    for _,other in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(other) and other.properties.minion
            and other.properties:MinionSquad() == squad then
            count = count + 1
        end
    end
    return math.max(1, count)
end

--- How much monster firepower dealing this damage neutralizes, in units where 1
--- is killing the most dangerous monster still to act. damages are per tier
--- and odds the chance of each tier ({0, 0, 1} for damage with no roll). A kill
--- counts in full; damage that does not kill counts for partialDamageWeight of
--- its share of the Stamina. Minion damage spills over the squad.
--- @param target CharacterToken
--- @param damages number[]
--- @param odds number[]
--- @return number value, number killChance
function HeroAI.DamageValue(target, damages, odds)
    if target == nil or not target.valid or target.properties == nil then
        return 0, 0
    end
    if target.isObject then
        return 0.02, 0
    end
    local threat = HeroAI.Threats().byid[target.charid]
    if threat == nil then
        return 0, 0
    end
    local stamina = CurrentStamina(target.properties)

    if target.properties.minion then
        --The squad shares one Stamina pool (stamina here); a minion dies for each
        --minion's worth of Stamina the pool loses, so damage spills over the squad.
        local alive = SquadSize(target)
        local each = SingleMinionStamina(target.properties, alive)
        local kills = 0
        local killChance = 0
        for i=1,3 do
            local after = stamina - damages[i]
            local left = after <= 0 and 0 or math.ceil(after/each - 0.0001)
            local killed = math.max(0, math.min(alive, alive - left))
            kills = kills + odds[i]*killed
            if killed > 0 then
                killChance = killChance + odds[i]
            end
        end
        return kills*threat.urgency, killChance
    end

    local killChance = 0
    local expected = 0
    for i=1,3 do
        expected = expected + odds[i]*damages[i]
        if damages[i] >= stamina then
            killChance = killChance + odds[i]
        end
    end
    local partial = math.min(1, expected/math.max(1, stamina))
    return threat.urgency*(killChance + (1 - killChance)*partial*HeroAI.partialDamageWeight), killChance
end

local g_damageTypeWords = {acid = true, cold = true, corruption = true, fire = true, holy = true,
    lightning = true, poison = true, psychic = true, sonic = true}

--- The damage type a tier text deals ("3 + M fire damage" -> "fire"), or
--- "untyped".
--- @param text any
--- @return string
function HeroAI.TierDamageType(text)
    if type(text) ~= "string" then
        return "untyped"
    end
    local damagePart = string.match(string.lower(text), "^(.-)damage")
    if damagePart == nil then
        return "untyped"
    end
    damagePart = string.match(damagePart, "([^;]*)$") or damagePart
    local found = "untyped"
    for word in string.gmatch(damagePart, "%a+") do
        if g_damageTypeWords[word] then
            found = word
        end
    end
    return found
end

--- damages ({d1, d2, d3}) after the target's damage immunity or weakness to
--- each tier's damage type.
--- @param target CharacterToken
--- @param tiers string[] the power roll's tier texts
--- @param damages number[]
--- @return number[]
function HeroAI.ResistedDamages(target, tiers, damages)
    local props = target.properties
    if props == nil or props.DamageResistanceEntry == nil then
        return damages
    end
    tiers = tiers or {}
    local result = {damages[1], damages[2], damages[3]}
    for i=1,3 do
        if result[i] > 0 then
            local damageType = HeroAI.TierDamageType(tiers[i])
            pcall(function()
                local immunity = props:DamageResistanceEntry(damageType, true)
                local weakness = props:DamageResistanceEntry(damageType, false)
                local dr = (immunity ~= nil and immunity:try_get("dr", 0) or 0)
                    + (weakness ~= nil and weakness:try_get("dr", 0) or 0)
                result[i] = math.max(0, result[i] - dr)
            end)
        end
    end
    return result
end

--- How much of the monsters' firepower this attack neutralizes (see
--- DamageValue), from its power roll's tier damage and the odds edges give.
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @param target CharacterToken
--- @param edges number|nil net edges against this target
--- @param bonusDamage number|nil damage added to every tier (Devastating Rush's run-up)
--- @param oddsTransform nil|fun(odds: number[]): number[] changes the tier odds (a forced tier 3)
--- @return number value, number killChance
function HeroAI.AttackValue(caster, ability, target, edges, bonusDamage, oddsTransform)
    if target == nil or not target.valid or target.properties == nil then
        return 0, 0
    end
    if target.isObject then
        return 0.02, 0
    end
    local threat = HeroAI.Threats().byid[target.charid]
    if threat == nil then
        return 0, 0
    end
    local damages, behavior = HeroAI.TierDamages(caster.properties, ability)
    if damages == nil or behavior == nil then
        --no damage roll (a condition or forced movement): worth a little.
        return threat.urgency*0.15, 0
    end
    damages = HeroAI.ResistedDamages(target, behavior:try_get("tiers", {}), damages)
    if (bonusDamage or 0) > 0 then
        damages = {damages[1] + bonusDamage, damages[2] + bonusDamage, damages[3] + bonusDamage}
    end
    local odds = HeroAI.TierOdds(HeroAI.RollBonus(caster.properties, behavior), edges or 0)
    if oddsTransform ~= nil then
        odds = oddsTransform(odds)
    end
    local value, killChance = HeroAI.DamageValue(target, damages, odds)
    --Killing the marked monster lets the Tactician move the mark for free, so the
    --next target gets the edge too (Mark's own edge is already in edges).
    if killChance > 0 and HeroAI.ConditionCaster(target, "Mark") ~= false then
        value = value + killChance*HeroAI.markRotationValue
    end
    return value, killChance
end

--- Heroic Resource the ability costs this caster.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return number
function HeroAI.HeroicCost(token, ability)
    local result = 0
    local ok = pcall(function()
        local cost = ability:GetCost(token)
        for _,detail in ipairs(cost.details or {}) do
            if detail.cost == CharacterResource.heroicResourceId then
                result = result + (tonumber(detail.quantity) or 0)
            end
        end
    end)
    if not ok then
        return 0
    end
    return result
end

--- Heroic Resource this hero has to spend.
--- @param token CharacterToken
--- @return number
function HeroAI.HeroicAvailable(token)
    local value = 0
    pcall(function() value = token.properties:GetHeroicOrMaliceResourcesAvailableToSpend() end)
    return tonumber(value) or 0
end

--- What spending an ability's Heroic Resource does to its plan's score. Heroic
--- Resources are lost when the combat ends, so a hero never saves them: the
--- question is what to spend them on, not whether. Each point spent adds a small
--- bonus, so a heroic ability wins over a basic one that removes about as much
--- threat. Returned negated (a penalty below zero) so callers subtract it.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return number
function HeroAI.ResourcePenalty(token, ability)
    local cost = HeroAI.HeroicCost(token, ability)
    if cost <= 0 then
        return 0
    end
    return -cost*HeroAI.heroicSpendBonus
end

--- Heroic Resource beyond what the hero's dearest ability costs: spare points
--- a trigger can spend without keeping the hero from its best ability.
--- @param token CharacterToken
--- @return number
function HeroAI.HeroicSurplus(token)
    local dearest = 0
    for _,ability in ipairs(HeroAI.ExpandModes(token, token.properties:GetActivatedAbilities() or {})) do
        dearest = math.max(dearest, HeroAI.HeroicCost(token, ability))
    end
    return HeroAI.HeroicAvailable(token) - dearest
end

--- True when the hero may use the ability now: it can pay for it and the
--- ability's own filters pass. CanAfford alone misses the filters, so a dying
--- hero once planned Catch Breath ("not (Conditions has "dying")").
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return boolean
function HeroAI.CanUse(token, ability)
    if not ability:CanAfford(token) then
        return false
    end
    local message = nil
    pcall(function() message = ability:AbilityFilterFailureMessage(token.properties) end)
    return message == nil
end

--Bleeding ------------------------------------------------------------------------
--A bleeding creature (every dying hero is) loses 1d6 + level Stamina after each
--main action, triggered action, or power roll using Might or Agility. A dying
--hero dies at minus its winded value, so a bleed can kill it. Its cost, in
--SupportValue units: the Stamina it loses over its maximum times bleedWeight,
--plus bleedDeathValue times the chance the loss kills it.
HeroAI.bleedWeight = 1.3
HeroAI.bleedDeathValue = 3.0

--- True when the hero is bleeding (dying counts).
--- @param token CharacterToken
--- @return boolean
function HeroAI.IsBleeding(token)
    local result = false
    pcall(function()
        result = token.properties:IsDying() or token.properties:HasNamedCondition("Bleeding")
    end)
    return result == true
end

--- True when using the ability makes a bleeding hero bleed: it takes the main
--- action, is a triggered action, or rolls Might or Agility.
--- @param ability ActivatedAbility
--- @param triggered boolean|nil
--- @return boolean
function HeroAI.AbilityBleeds(ability, triggered)
    if triggered or ability:ActionResource() == CharacterResource.actionResourceId then
        return true
    end
    local behavior = HeroAI.PowerRollBehavior(ability)
    if behavior == nil then
        return false
    end
    local roll = string.lower(tostring(behavior:try_get("roll", "")))
    return string.find(roll, "might") ~= nil or string.find(roll, "agility") ~= nil
end

--- What one bleed costs this hero now (0 when it is not bleeding).
--- @param token CharacterToken
--- @return number
function HeroAI.BleedCost(token)
    if not HeroAI.IsBleeding(token) then
        return 0
    end
    local current, maxStamina, level, winded = 0, 1, 1, 1
    pcall(function()
        local props = token.properties
        current = tonumber(props:CurrentHitpoints()) or 0
        maxStamina = math.max(1, tonumber(props:MaxHitpoints()) or 1)
        level = tonumber(props:CharacterLevel()) or 1
        winded = tonumber(props:BloodiedThreshold()) or math.floor(maxStamina/2)
    end)
    local deaths = 0
    for roll=1,6 do
        if current - roll - level <= -winded then
            deaths = deaths + 1
        end
    end
    return (3.5 + level)/maxStamina*HeroAI.bleedWeight + deaths/6*HeroAI.bleedDeathValue
end

--- The bleed cost of using this ability now, or 0 when it does not bleed.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param triggered boolean|nil
--- @return number
function HeroAI.BleedPenalty(token, ability, triggered)
    if not HeroAI.AbilityBleeds(ability, triggered) then
        return 0
    end
    return HeroAI.BleedCost(token)
end

--- Best value the attack's targets add through Mark: Benefit's Recovery for the
--- attacker (HeroAIMoves.lua, loaded after this file). 0 when none.
--- @param caster CharacterToken
--- @param targets CharacterToken[]
--- @return number
local function MarkHealOnTargets(caster, targets)
    if HeroAI.MarkHealValue == nil then
        return 0
    end
    local best = 0
    for _,target in ipairs(targets) do
        best = math.max(best, HeroAI.MarkHealValue(caster, target))
    end
    return best
end

--Silver abilities ----------------------------------------------------------------
--The synthesized planner only plays Gold (fully automated) abilities. Heroes'
--Silver abilities (Concussive Strike, Now!) work apart from small details, and
--leaving them out means a hero never spends its Heroic Resource on them, so an
--AI hero plays them too.

local g_baseSynthesizedProfile = MonsterAI.GetSynthesizedAbilityProfile
function MonsterAI:GetSynthesizedAbilityProfile(token, ability, options)
    if options == nil and token ~= nil and MonsterAI.IsAIHero(token)
        and ability:try_get("implementation", gui.ImplementationStatus.Unimplemented) >= gui.ImplementationStatus.Silver then
        return g_baseSynthesizedProfile(self, token, ability, {ignoreImplementation = true})
    end
    return g_baseSynthesizedProfile(self, token, ability, options)
end

--Modes -----------------------------------------------------------------------------
--An ability with modes (Hurl Element's seven damage types, Ray of Wrath's holy
--option, Minor Telekinesis's vertical slide) asks the caster for a mode when cast,
--so the synthesized planner refuses it. For an AI hero each available mode becomes
--its own planning view: a copy with only that mode's behaviors (or the mode's own
--variation ability), its cost worked out for that mode, and no mode prompt. The
--planner scores the views like any other ability, and MonsterAI:ExecuteAbility
--casts a view as its source ability in that mode (symbols.mode).

--- Planning views of an ability's modes, cached per source ability. Rebuilt when
--- the source changes (a new GetActivatedAbilities list).
local g_modeViews = setmetatable({}, {__mode = "k"})

--- The planning view of one mode of a multi-mode ability.
--- @param token CharacterToken
--- @param source ActivatedAbility
--- @param mode integer
--- @return ActivatedAbility
local function BuildModeView(token, source, mode)
    local entry = source.modeList[mode]
    local view
    if entry.hasAbility and entry.variation ~= nil then
        view = DeepCopy(source:SwitchModes(mode))
    else
        view = DeepCopy(source)
    end
    view._tmp_temporaryClone = true
    view.multipleModes = false
    view.modeList = nil
    --only the behaviors the cast runs in this mode (ActivatedAbilityBehavior:SkippedInMode).
    local behaviors = {}
    for _,behavior in ipairs(view:try_get("behaviors", {})) do
        local selected = behavior:try_get("modesSelected")
        if selected == nil or #selected == 0 or table.contains(selected, mode) then
            behaviors[#behaviors+1] = behavior
        end
    end
    view.behaviors = behaviors
    --a cost written per mode ("3 when Mode = 2 else 0") is fixed to this mode's.
    if type(source:try_get("resourceNumber")) == "string" then
        local ok, n = pcall(function()
            return ExecuteGoblinScript(source.resourceNumber, token.properties:LookupSymbol{mode = mode}, 0,
                "Hero AI mode cost for " .. source.name)
        end)
        if ok and tonumber(n) ~= nil then
            view.resourceNumber = tostring(n)
        end
    end
    view._tmp_aiMode = mode
    view._tmp_aiModeSource = source
    view._tmp_aiModeName = entry.text
    return view
end

--- abilities with every multi-mode ability replaced by a planning view per mode
--- the hero can use now (the mode's caster condition passes and it can pay for
--- it). Others pass through unchanged.
--- @param token CharacterToken
--- @param abilities ActivatedAbility[]
--- @return ActivatedAbility[]
function HeroAI.ExpandModes(token, abilities)
    local result = {}
    for _,ability in ipairs(abilities) do
        local modeList = ability.multipleModes == true and ability:try_get("modeList") or nil
        if modeList == nil or #modeList < 2 or ability:try_get("_tmp_aiModeSource") ~= nil then
            result[#result+1] = ability
        else
            local views = g_modeViews[ability]
            if views == nil then
                views = {}
                for mode=1,#modeList do
                    local ok, view = pcall(BuildModeView, token, ability, mode)
                    if ok then
                        views[mode] = view
                    end
                end
                g_modeViews[ability] = views
            end
            for mode=1,#modeList do
                local view = views[mode]
                if view ~= nil then
                    local available = false
                    pcall(function()
                        available = ability:ModeAvailableForTarget(token, nil, mode)
                            and ability:CanAfford(token, {mode = mode})
                    end)
                    if available then
                        result[#result+1] = view
                    end
                end
            end
        end
    end
    return result
end

local g_baseFindBestSynthesized = MonsterAI.FindBestSynthesizedAbilityMove
function MonsterAI:FindBestSynthesizedAbilityMove(token, abilities, claimedAbilities)
    if MonsterAI.IsAIHero(token) then
        abilities = HeroAI.ExpandModes(token, abilities)
    end
    return g_baseFindBestSynthesized(self, token, abilities, claimedAbilities)
end

--Free strikes ------------------------------------------------------------------

--- The best free strike this creature can make right now, from where it stands:
--- {ability, target, value, mode}, or nil. abilities defaults to its Basic Attacks
--- (Melee and Ranged Free Strike); an ability chooser passes its own list.
--- @param actor CharacterToken
--- @param abilities ActivatedAbility[]|nil
--- @return {ability: ActivatedAbility, target: CharacterToken, value: number, mode: integer}|nil
function HeroAI.BestFreeStrike(actor, abilities)
    if abilities == nil then
        abilities = {}
        for _,ability in ipairs(actor.properties:GetActivatedAbilities() or {}) do
            if ability.categorization == "Basic Attack" then
                if ability:try_get("meleeAndRanged", false) and ability:try_get("meleeVariation") ~= nil then
                    abilities[#abilities+1] = ability.meleeVariation
                    abilities[#abilities+1] = ability:try_get("rangedVariation") or ability
                else
                    abilities[#abilities+1] = ability
                end
            end
        end
    end
    local best = nil
    for _,ability in ipairs(abilities) do
        if ability.targetType == "target" then
            local range = tonumber(ability:GetRange(actor.properties)) or 1
            for _,entry in ipairs(HeroAI.Threats().list) do
                local enemy = entry.token
                local ok, legal = pcall(function()
                    return MonsterAI.TargetDistance(actor, enemy) <= range
                        and ability:TargetPassesFilter(actor, enemy, {})
                        and actor:GetLineOfSight(enemy, actor.properties:GetPierceWalls()) > 0
                end)
                if ok and legal then
                    local value = HeroAI.AttackValue(actor, ability, enemy, HeroAI.TargetEdges(actor, enemy, ability))
                    if best == nil or value > best.value then
                        --mode: which of the strike's modes to cast it in (Ray of Wrath:
                        --Normal or Holy). Always the first for now.
                        best = {ability = ability, target = enemy, value = value, mode = 1}
                    end
                end
            end
        end
    end
    return best
end

--Marks and judgments --------------------------------------------------------------

local g_conditionIds = {}

--- The id of the condition with this name (case-insensitive), or nil. Cached.
--- @param name string
--- @return string|nil
function HeroAI.ConditionId(name)
    local key = string.lower(name)
    if g_conditionIds[key] == nil then
        g_conditionIds[key] = false
        for id,condition in unhidden_pairs(dmhub.GetTable(CharacterCondition.tableName) or {}) do
            if string.lower(condition.name or "") == key then
                g_conditionIds[key] = id
                break
            end
        end
    end
    return g_conditionIds[key] or nil
end

--- Who inflicted a condition on this creature: a token id, true when the caster
--- is unknown, or false when it does not have it.
--- @param target CharacterToken
--- @param conditionName string
--- @return string|boolean
function HeroAI.ConditionCaster(target, conditionName)
    local id = HeroAI.ConditionId(conditionName)
    if id == nil or target == nil or not target.valid or target.properties == nil then
        return false
    end
    ---@type boolean|string
    local result = false
    pcall(function() result = target.properties:HasCondition(id) end)
    return result
end

--- True when the caster inflicted the named condition on the target.
--- @param caster CharacterToken
--- @param target CharacterToken
--- @param conditionName string
--- @return boolean
function HeroAI.InflictedBy(caster, target, conditionName)
    local by = HeroAI.ConditionCaster(target, conditionName)
    return by ~= false and by == caster.charid
end

--Power-roll modifiers that depend on where the attacker stands. The Monster AI
--already counts these for the square being planned (obstruction, the High
--Ground and Flanking tactics), so the rules count below leaves them out.
local g_positionalModifiers = {
    ["cover"] = true,
    ["high ground"] = true,
    ["flanking"] = true,
    ["flanked"] = true,
}

local g_edgeFrame = -1
local g_edgeCache = {}

--- Net edges (+) or banes (-) the rules give this power roll against this
--- target, as the roll card works them out: every power-roll modifier on the
--- attacker (Weakened, Mark's edge, a Censor's Judgment) and on the target
--- (Prone, Restrained, Taunted), applied to "2d10" and counted. Positional
--- modifiers are left to the planner. Two edges, or two banes, count as 2;
--- edges and banes together cancel to one of whichever has more. Cached for
--- the frame.
--- @param caster CharacterToken
--- @param ability ActivatedAbility
--- @param target CharacterToken
--- @return number
function HeroAI.RulesEdges(caster, ability, target)
    if caster == nil or target == nil or ability == nil or caster.properties == nil
        or target.properties == nil or target.isObject then
        return 0
    end
    local frame = dmhub.FrameCount()
    if frame ~= g_edgeFrame then
        g_edgeFrame = frame
        g_edgeCache = {}
    end
    local key = string.format("%s|%s|%s", tostring(caster.charid), tostring(ability.name), tostring(target.charid))
    local cached = g_edgeCache[key]
    if cached ~= nil then
        return cached
    end
    local result = 0
    pcall(function()
        local c = caster.properties
        local t = target.properties
        local roll = "2d10"
        local function Apply(owner, rollType, mod)
            local context = {ability = ability, caster = c, target = t}
            local m = mod.mod:DescribeModifyPowerRoll(mod, owner, rollType, context)
            if m == nil or g_positionalModifiers[string.lower(m.modifier.name or "")] then
                return
            end
            local hint = m.modifier:HintModifyPowerRolls(mod, owner, rollType, context)
            if hint ~= nil and hint.result then
                roll = m.modifier:ModifyPowerRolls(mod, owner, rollType, roll, context)
            end
        end
        for _,mod in ipairs(c:GetActiveModifiers()) do
            Apply(c, "ability_power_roll", mod)
        end
        for _,mod in ipairs(t:GetActiveModifiers()) do
            Apply(t, "enemy_ability_power_roll", mod)
        end
        local info = dmhub.ParseRoll(roll)
        local edges, banes = tonumber(info.boons) or 0, tonumber(info.banes) or 0
        if edges > 0 and banes > 0 then
            result = edges > banes and 1 or (banes > edges and -1 or 0)
        else
            result = math.min(2, edges) - math.min(2, banes)
        end
    end)
    g_edgeCache[key] = result
    return result
end

--- Edges a hero has against a target that the Monster AI's tactics do not
--- count: the rules' own edges and banes for this ability (RulesEdges). With
--- no ability, only a Tactician's Mark (an edge for every hero) is known.
--- @param caster CharacterToken
--- @param target CharacterToken
--- @param ability ActivatedAbility|nil
--- @return number
function HeroAI.TargetEdges(caster, target, ability)
    if ability ~= nil then
        return HeroAI.RulesEdges(caster, ability, target)
    end
    if HeroAI.ConditionCaster(target, "Mark") ~= false then
        return 1
    end
    return 0
end

--Synthesized planner hooks ----------------------------------------------------------

local g_baseTargetScorer = MonsterAI.SynthesizedTargetScorer
local g_baseAreaUtility = MonsterAI.SynthesizedAreaUtility
local g_basePlanScore = MonsterAI.SynthesizedPlanScore

--A hero focuses fire: each target is ranked by the threat the attack removes.
function MonsterAI:SynthesizedTargetScorer(token, ability)
    if not MonsterAI.IsAIHero(token) then
        return g_baseTargetScorer(self, token, ability)
    end
    return function(targetInfo)
        local target = targetInfo.token
        if target == nil then
            return 0
        end
        if not target.isObject and target:IsFriend(token) then
            return -3
        end
        local value = HeroAI.AttackValue(token, ability, target, targetInfo.edges)
        return value + (targetInfo.edges or 0)*0.02
    end
end

function MonsterAI:SynthesizedAreaUtility(token, ability, targets, enemies, allies, pathCost)
    if not MonsterAI.IsAIHero(token) then
        return g_baseAreaUtility(self, token, ability, targets, enemies, allies, pathCost)
    end
    local value = 0
    for _,targetInfo in ipairs(targets or {}) do
        local target = targetInfo.token
        if target ~= nil and target.valid and not target.isObject then
            if target:IsFriend(token) then
                value = value - 3
            else
                value = value + HeroAI.AttackValue(token, ability, target, targetInfo.edges)
            end
        end
    end
    return value - (pathCost or 0)*0.001
end

--- The value a synthesized plan neutralizes: the sum over its enemy targets.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param plan table
--- @return number
function HeroAI.PlanValue(token, ability, plan)
    local value = 0
    --what a recast next turn would be worth: the value on targets this cast leaves standing.
    local survivorValue = 0
    local hit = {}
    for _,targetInfo in ipairs(plan.targets or {}) do
        local target = targetInfo.token
        if target ~= nil and target.valid and not target.isObject and not target:IsFriend(token) then
            local attack, killChance = HeroAI.AttackValue(token, ability, target, targetInfo.edges)
            value = value + attack
            survivorValue = survivorValue + attack*(1 - killChance)
            hit[#hit+1] = target
        end
    end
    local areaFactor = HeroAI.AreaTargetFactor(token, ability, #hit)
    plan.heroAreaFactor = areaFactor
    value = value*areaFactor
    if HeroAI.TierDamages(token.properties, ability) ~= nil then
        value = value + MarkHealOnTargets(token, hit)
    end
    local persistValue = HeroAI.PersistentCastValue(token, ability, survivorValue*areaFactor)
    plan.heroPersistValue = persistValue
    return value + persistValue
end

--Area target types: the ability hits whoever is in a shape, not chosen creatures.
local g_areaTargetTypes = {cube = true, line = true, cone = true, sphere = true, cylinder = true}

--- How much of its value a heroic area ability keeps when it catches
--- enemyCount enemies: enemyCount / areaFullTargets, up to 1. 1 for an ability
--- that targets creatures or costs no Heroic Resource.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param enemyCount number
--- @return number
function HeroAI.AreaTargetFactor(token, ability, enemyCount)
    if not g_areaTargetTypes[ability.targetType] or HeroAI.HeroicCost(token, ability) <= 0 then
        return 1
    end
    return math.min(1, enemyCount/math.max(1, HeroAI.areaFullTargets))
end

--- Heroic Resource the hero pays each turn to keep its persistent abilities up.
--- @param token CharacterToken
--- @return number
function HeroAI.PersistenceUpkeep(token)
    local total = 0
    for _,entry in ipairs(token.properties:try_get("persistentAbilities") or {}) do
        total = total + (tonumber(entry.cost) or 1)
    end
    return total
end

--- Heroic Resource the hero's class grants at the start of each turn, before
--- persistence upkeep comes off.
--- @param token CharacterToken
--- @return number
function HeroAI.StartOfTurnGain(token)
    local gain = 0
    pcall(function() gain = ActivatedAbilityPersistenceControlBehavior.StartOfTurnGain(token.properties) end)
    return tonumber(gain) or 0
end

--- The chance the hero is still maintaining its persistent abilities at its
--- next turn. Persistent Magic (Elementalist) ends them all when the hero takes
--- 5 x Reason damage in one turn: compared against the damage the monsters that
--- can reach it are expected to deal before then (HeroAI.DangerAt). 1 when that
--- is at most half the threshold, 0.5 at the threshold, persistentKeepFloor at
--- 1.4 times it or more.
--- @param token CharacterToken
--- @return number
function HeroAI.PersistenceKeepChance(token)
    local reason = 0
    pcall(function() reason = token.properties:GetAttribute("rea"):Value() end)
    local threshold = 5*math.max(1, tonumber(reason) or 1)
    local incoming = HeroAI.DangerAt(token, token.loc)*math.max(1, CurrentStamina(token.properties))
    return math.max(HeroAI.persistentKeepFloor, math.min(1, 1.5 - incoming/threshold))
end

--- What casting a persistent ability is worth on top of the cast itself: one
--- discounted recast next turn (see persistentRecastWeight), less the upkeep.
--- 0 for an ability that does not persist or recast, or when the hero could not
--- keep it up without ending another (the start-of-turn gain cannot cover it).
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param recastValue number what the recast would neutralize now
--- @return number
function HeroAI.PersistentCastValue(token, ability, recastValue)
    local persistent = false
    pcall(function() persistent = ability:IsPersistent() end)
    if not persistent then
        return 0
    end
    local persistence = ability:Persistence()
    local mode = persistence.mode or "recast"
    if mode == "none" then
        return 0
    end
    local cost = tonumber(persistence.cost) or 1
    if HeroAI.PersistenceUpkeep(token) + cost > HeroAI.StartOfTurnGain(token) then
        return 0
    end
    local future = recastValue*HeroAI.persistentRecastWeight*HeroAI.PersistenceKeepChance(token)
    if mode == "recast_maneuver" then
        future = future*HeroAI.persistentManeuverFactor
    end
    return math.max(0, future*(1 - HeroAI.PersistenceUpkeepShare(token, ability, cost)))
end

--- The share of a recast's value its upkeep costs: the upkeep over what the
--- ability costs to cast fresh, since that is what the essence would otherwise
--- buy (The Flesh, a Crucible: 1 upkeep for a roll that costs 3, so a third).
--- 1 when the ability costs no more than its upkeep.
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @param cost number the upkeep
--- @return number
function HeroAI.PersistenceUpkeepShare(token, ability, cost)
    local castCost = HeroAI.HeroicCost(token, ability)
    if castCost <= cost then
        return 1
    end
    return cost/castCost
end

--- What keeping one of the hero's persistent abilities up this turn is worth,
--- for the start-of-turn persistence choice: what its recast would neutralize
--- (on its own targets for a same-target recast, otherwise on the best enemies
--- in range), less the upkeep. An effect with no recast counts as
--- persistentOngoingValue.
--- @param token CharacterToken
--- @param entry Persistence
--- @return number
function HeroAI.PersistentKeepValue(token, entry)
    local ability = entry:try_get("ability")
    if type(ability) ~= "table" or getmetatable(ability) == nil then
        ability = nil
        for _,candidate in ipairs(token.properties:GetActivatedAbilities() or {}) do
            if candidate.name == entry.abilityName then
                ability = candidate
                break
            end
        end
    end
    local cost = tonumber(entry.cost) or 1
    --an effect with no recast to compare against: its upkeep at the spend bonus rate.
    local upkeep = cost*HeroAI.heroicSpendBonus
    if ability == nil then
        return HeroAI.persistentOngoingValue - upkeep
    end
    ---@cast ability ActivatedAbility
    local persistence = ability:Persistence()
    local mode = persistence.mode or "recast"
    if mode == "none" then
        return HeroAI.persistentOngoingValue - upkeep
    end
    local upkeepShare = HeroAI.PersistenceUpkeepShare(token, ability, cost)
    if mode == "recast_new" then
        local recast = ability:try_get("recastNewAbility")
        if type(recast) == "table" and getmetatable(recast) ~= nil then
            ability = recast
        end
    end

    local value = 0
    local range = tonumber(ability:GetRange(token.properties)) or 1
    if mode == "recast_target" then
        for _,targetid in ipairs(entry.targets or {}) do
            local target = dmhub.GetTokenById(targetid)
            if target ~= nil and target.valid and target.properties ~= nil and not target.properties:IsDead()
                and not target:IsFriend(token)
                and (persistence.inrange ~= true or MonsterAI.TargetDistance(token, target) <= range) then
                value = value + HeroAI.AttackValue(token, ability, target, HeroAI.TargetEdges(token, target, ability))
            end
        end
    else
        local values = {}
        for _,threat in ipairs(HeroAI.Threats().list) do
            if MonsterAI.TargetDistance(token, threat.token) <= range then
                values[#values+1] = HeroAI.AttackValue(token, ability, threat.token, HeroAI.TargetEdges(token, threat.token, ability))
            end
        end
        table.sort(values, function(a, b) return a > b end)
        local count = 1
        if ability.targetType == "target" then
            count = math.max(1, tonumber(ability:GetNumTargets(token)) or 1)
        elseif g_areaTargetTypes[ability.targetType] then
            --an area: assume it catches two of the best when it can.
            count = 2
        end
        for i=1,math.min(count, #values) do
            value = value + values[i]
        end
        if mode == "recast_maneuver" then
            value = value*HeroAI.persistentManeuverFactor
        end
    end
    return value*(1 - upkeepShare)
end

ActivatedAbilityPersistenceControlBehavior.aiPlays = function(casterToken)
    return MonsterAI.IsAIHero(casterToken)
end

--Start-of-turn persistence choice for an AI hero: keep what is worth its upkeep,
--then, if the upkeep is more than the turn's gain, end the least valuable per
--point until it fits (a hero never loses Heroic Resource to persistence).
ActivatedAbilityPersistenceControlBehavior.aiChooser = function(behavior, ability, casterToken, entries, startOfTurnGain, keep)
    local rated = {}
    for _,entry in ipairs(entries) do
        local value = 0
        if MonsterAI.IsAIHero(casterToken) then
            local ok, result = pcall(HeroAI.PersistentKeepValue, casterToken, entry)
            value = ok and tonumber(result) or 0
        else
            value = 1
        end
        local cost = tonumber(entry.cost) or 1
        rated[#rated+1] = {entry = entry, value = value, cost = cost}
        if value > 0 then
            keep[entry.guid] = true
        end
    end
    table.sort(rated, function(a, b) return a.value/math.max(1, a.cost) < b.value/math.max(1, b.cost) end)
    local upkeep = 0
    for _,r in ipairs(rated) do
        if keep[r.entry.guid] then
            upkeep = upkeep + r.cost
        end
    end
    for _,r in ipairs(rated) do
        if upkeep <= startOfTurnGain then
            break
        end
        if keep[r.entry.guid] then
            keep[r.entry.guid] = nil
            upkeep = upkeep - r.cost
        end
    end
    for _,r in ipairs(rated) do
        printf("AI:: HERO PERSISTENCE actor=%s ability=%s value=%.3f cost=%s keep=%s",
            tostring(casterToken.name), tostring(r.entry.abilityName), r.value, r.cost, tostring(keep[r.entry.guid] == true))
    end
end

function MonsterAI:SynthesizedPlanScore(token, ability, profile, plan, defaultScore)
    if not MonsterAI.IsAIHero(token) then
        return g_basePlanScore(self, token, ability, profile, plan, defaultScore)
    end
    local base = HeroAI.mainActionBase
    if profile.actionResource == CharacterResource.maneuverResourceId
        or profile.actionResource == CharacterResource.freeManeuverResourceId then
        base = HeroAI.maneuverBase
    elseif profile.actionResource ~= CharacterResource.actionResourceId then
        base = HeroAI.freeActionBase
    end
    local value = HeroAI.PlanValue(token, ability, plan)
    plan.heroValue = value
    local locValue = tonumber(plan.locValue) or 0
    --a bleeding hero acts only when the plan is worth more than the bleed.
    local bleed = HeroAI.BleedPenalty(token, ability)
    if bleed > 0 and value + locValue <= bleed then
        return 0
    end
    --a heroic area on too few enemies earns only part of the spend bonus too.
    local spend = HeroAI.ResourcePenalty(token, ability)*(tonumber(plan.heroAreaFactor) or 1)
    --To the Death!: each target may make a free strike against the hero.
    local freeStrikes = 0
    if HeroAI.GrantsTargetsFreeStrike(ability) then
        for _,targetInfo in ipairs(plan.targets or {}) do
            if targetInfo.token ~= nil and not targetInfo.token:IsFriend(token) then
                freeStrikes = freeStrikes + MonsterAI.OpportunityAttackPenaltyFor(token)
            end
        end
    end
    return math.max(0.05, base + HeroAI.valueWeight*(value + locValue - bleed) - spend - freeStrikes)
end

--- True when the ability lets its targets make a free strike against the caster
--- (To the Death!): an invoked free strike their own controller makes.
--- @param ability ActivatedAbility
--- @return boolean
function HeroAI.GrantsTargetsFreeStrike(ability)
    local standard = dmhub.GetTable("standardAbilities") or {}
    for _,behavior in ipairs(ability:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior"
            and behavior:try_get("runOnController", false)
            and behavior:try_get("abilityType") == "standard"
            and behavior:try_get("targeting", "prompt") ~= "self" then
            local invoked = standard[behavior:try_get("standardAbility", "")]
            if invoked ~= nil and string.find(string.lower(invoked.name), "free strike", 1, true) ~= nil then
                return true
            end
        end
    end
    return false
end

--A bleeding hero pays for a registered move that uses its main action (or
--rolls Might or Agility): the bleed comes off a hero move's value, and a move
--worth no more than the bleed, or a generic monster move (a free strike charge
--that knows nothing of heroes), scores 0. Moves that price it themselves set
--accountsForBleeding on their registration.
local g_baseAdjustMoveScore = MonsterAI.AdjustMoveScore
function MonsterAI:AdjustMoveScore(token, move, abilities, scoringInfo)
    if not MonsterAI.IsAIHero(token) or move.accountsForBleeding then
        return g_baseAdjustMoveScore(self, token, move, abilities, scoringInfo)
    end
    local bleed = HeroAI.BleedCost(token)
    if bleed <= 0 then
        return scoringInfo
    end
    local list = {}
    for _,ability in ipairs(abilities or {}) do
        list[#list+1] = ability
    end
    if scoringInfo.ability ~= nil then
        list[#list+1] = scoringInfo.ability
    end
    local bleeds = false
    for _,ability in ipairs(list) do
        local ok, result = pcall(HeroAI.AbilityBleeds, ability)
        bleeds = bleeds or (ok and result == true)
    end
    if #list == 0 then
        bleeds = move.category == "Main Actions" or move.category == "Basic Strikes"
    end
    if not bleeds then
        return scoringInfo
    end
    local result = {}
    for key,value in pairs(scoringInfo) do
        result[key] = value
    end
    local heroValue = tonumber(scoringInfo.heroValue)
    if not move.heroes or heroValue == nil or heroValue <= bleed then
        result.score = 0
    else
        result.score = scoringInfo.score - HeroAI.valueWeight*bleed
    end
    result.bleedCost = bleed
    return result
end

function MonsterAI:AvoidsMainAction(token)
    return MonsterAI.IsAIHero(token) and HeroAI.BleedCost(token) > 0
end

--Positioning -----------------------------------------------------------------
--Where a hero stands matters as much as what it hits. A tough melee hero wants
--to be in the monsters' faces, soaking their attacks; a fragile or ranged one
--wants distance from the monsters still to act. Everyone likes high ground
--(an edge on power rolls against creatures below). HeroAI.PositionValue scores
--a square that way; the strike planner adds it for the square it casts from
--(SynthesizedLocValue), and the Reposition and teleport moves use it directly.

local g_roleCache = {}

--- The live heroes on the map.
--- @return CharacterToken[]
local function LiveHeroes()
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if HeroAI.IsHeroToken(other) and MonsterAI.TokenIsLiveCombatant(other) then
            result[#result+1] = other
        end
    end
    return result
end

--- How this hero fights: {frontline = 0..1, ranged = bool, range = n,
--- sturdiness = n}. ranged: its best damaging main action has no Melee keyword
--- and reaches 3+ squares. sturdiness: its maximum Stamina over the party's
--- average. frontline is 1 for a sturdy melee hero (Fury, Censor, Tactician),
--- 0 for a ranged one, and in between for a fragile melee one (Shadow).
--- Cached for a few seconds.
--- @param token CharacterToken
--- @return {frontline: number, ranged: boolean, range: number, sturdiness: number}
function HeroAI.Role(token)
    local now = dmhub.Time()
    local cached = g_roleCache[token.charid]
    if cached ~= nil and now - cached.time < 5 then
        return cached
    end
    local props = token.properties
    local bestDamage, bestRange, bestMelee = 0, 1, true
    for _,ability in ipairs(props:GetActivatedAbilities() or {}) do
        if ability:ActionResource() == CharacterResource.actionResourceId then
            local damages = HeroAI.TierDamages(props, ability)
            if damages ~= nil then
                local average = damages[1]*0.3 + damages[2]*0.45 + damages[3]*0.25
                if average > bestDamage then
                    bestDamage = average
                    local range = 1
                    pcall(function() range = tonumber(ability:GetRange(props)) or 1 end)
                    bestRange = math.max(1, range)
                    bestMelee = ability:HasKeyword("Melee") or range <= 2
                end
            end
        end
    end
    local heroes = LiveHeroes()
    local total = 0
    for _,hero in ipairs(heroes) do
        total = total + MaxStamina(hero.properties)
    end
    local average = #heroes > 0 and total/#heroes or MaxStamina(props)
    local sturdiness = MaxStamina(props)/math.max(1, average)
    local frontline = 0
    if bestMelee then
        frontline = math.max(0, math.min(1, (sturdiness - 0.8)/0.4))
    end
    local result = {
        frontline = frontline,
        ranged = not bestMelee,
        range = bestRange,
        sturdiness = sturdiness,
        time = now,
    }
    g_roleCache[token.charid] = result
    return result
end

--- Squares between two locations on the grid (the larger of the x and y gaps).
--- @param a Loc
--- @param b Loc
--- @return number
local function GridDistance(a, b)
    return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

--- Squares from loc to the nearest square of a creature's space.
--- @param loc Loc
--- @param other CharacterToken
--- @return number
local function DistanceToCreature(loc, other)
    local size = math.max(1, math.floor(tonumber(other.tileSize) or 1))
    local ox, oy = other.loc.x, other.loc.y
    local dx = 0
    if loc.x < ox then dx = ox - loc.x elseif loc.x > ox + size - 1 then dx = loc.x - (ox + size - 1) end
    local dy = 0
    if loc.y < oy then dy = oy - loc.y elseif loc.y > oy + size - 1 then dy = loc.y - (oy + size - 1) end
    return math.max(dx, dy)
end

local g_dangerFrame = -1
local g_dangerChoices = {}

--- How much danger the hero would be in standing at loc: the firepower of
--- the monsters that could reach it there next, each split over the heroes it
--- could choose from, over the hero's Stamina. Monsters that already acted
--- this round count half (they come again only next round). 1 or more means
--- it can expect to drop there.
--- @param token CharacterToken
--- @param loc Loc
--- @return number
function HeroAI.DangerAt(token, loc)
    local frame = dmhub.FrameCount()
    if frame ~= g_dangerFrame then
        g_dangerFrame = frame
        g_dangerChoices = {}
    end
    local choices = g_dangerChoices[token.charid]
    if choices == nil then
        --per monster: the other heroes it could reach where they stand now.
        choices = {}
        local heroes = LiveHeroes()
        for _,entry in ipairs(HeroAI.Threats().list) do
            local count = 0
            for _,hero in ipairs(heroes) do
                if hero.charid ~= token.charid and DistanceToCreature(hero.loc, entry.token) <= entry.reach then
                    count = count + 1
                end
            end
            choices[entry.token.charid] = count
        end
        g_dangerChoices[token.charid] = choices
    end
    local incoming = 0
    for _,entry in ipairs(HeroAI.Threats().list) do
        if DistanceToCreature(loc, entry.token) <= entry.reach then
            local share = entry.threat/(1 + (choices[entry.token.charid] or 0))
            incoming = incoming + share*(entry.acted and 0.5 or 1)
        end
    end
    return incoming/math.max(1, CurrentStamina(token.properties))
end

local g_positionFrame = -1
local g_positionCache = {}

--- What standing at loc is worth to this hero, by its role (HeroAI.Role), in
--- attack-value units. Danger costs a fragile hero far more than a sturdy one;
--- a frontline hero gains for monsters it is next to (it keeps them busy); a
--- ranged hero pays for an adjacent monster (a bane on its strikes); everyone
--- gains for monsters in reach below it (high ground) and loses a little for
--- standing out of the fight. Cached for the frame.
--- @param token CharacterToken
--- @param loc Loc
--- @return number
function HeroAI.PositionValue(token, loc)
    local frame = dmhub.FrameCount()
    if frame ~= g_positionFrame then
        g_positionFrame = frame
        g_positionCache = {}
    end
    local key = token.charid .. "@" .. loc.str
    local cached = g_positionCache[key]
    if cached ~= nil then
        return cached
    end
    local role = HeroAI.Role(token)
    local value = 0
    local danger = math.min(2, HeroAI.DangerAt(token, loc))
    value = value - danger*(0.15 + 0.45*(1 - role.frontline))

    local speed = MoveReach(token)
    local groundAltitude = nil
    pcall(function() groundAltitude = game.currentFloor:GetAltitudeAtLoc(loc) end)
    local adjacent, below, nearest = 0, 0, 999
    for _,entry in ipairs(HeroAI.Threats().list) do
        local distance = DistanceToCreature(loc, entry.token)
        nearest = math.min(nearest, distance)
        if distance <= 1 then
            adjacent = adjacent + 1
        end
        if groundAltitude ~= nil and distance <= speed + role.range then
            local height = math.max(1, tonumber(entry.token.tileSize) or 1)
            if groundAltitude >= (tonumber(entry.token.altitude) or 0) + height then
                below = below + 1
            end
        end
    end
    value = value + math.min(2, adjacent)*0.06*role.frontline
    if role.ranged and adjacent > 0 then
        value = value - 0.1
    end
    value = value + math.min(3, below)*0.04
    local fightReach = speed + role.range
    if nearest > fightReach then
        value = value - 0.05*math.min(3, (nearest - fightReach)/5)
    end
    g_positionCache[key] = value
    return value
end

local g_baseLocValue = MonsterAI.SynthesizedLocValue
function MonsterAI:SynthesizedLocValue(token, ability, loc)
    if not MonsterAI.IsAIHero(token) then
        return g_baseLocValue(self, token, ability, loc)
    end
    return HeroAI.positionWeight*HeroAI.PositionValue(token, loc)
end

--Turn order ------------------------------------------------------------------

--- True when the Monster AI's synthesized planner will use this ability, so a
--- turn is never valued on an ability the hero will not actually play (one
--- that is not fully automated, say).
--- @param token CharacterToken
--- @param ability ActivatedAbility
--- @return boolean
function HeroAI.PlannerPlays(token, ability)
    local profile = nil
    pcall(function() profile = MonsterAI.GetSynthesizedAbilityProfile(MonsterAI, token, ability) end)
    return profile ~= nil
end

--- How much threat this hero can remove on its turn, roughly: its best
--- affordable damaging main action against the enemies it can reach, with
--- the most valuable targets the ability can take. onlyUnacted counts only
--- monsters still to act this round (Hesitation Is Weakness).
--- boost, when given, is a buff cast first: {spend = Heroic Resource it costs,
--- bonusDamage = damage added to every tier on every target, surgeDamage = damage
--- from surges (added to the one target where it is worth most, as surges are
--- spent per target), oddsTransform = changed tier odds, speed = extra squares of
--- movement}.
--- @param token CharacterToken
--- @param onlyUnacted boolean|nil
--- @param boost nil|{spend: number|nil, bonusDamage: number|nil, surgeDamage: number|nil, oddsTransform: nil|(fun(odds: number[]): number[]), speed: number|nil}
--- @return number value, string|nil abilityName
function HeroAI.TurnValue(token, onlyUnacted, boost)
    local threats = HeroAI.Threats()
    local reach = MoveReach(token) + (boost ~= nil and boost.speed or 0)
    local best, bestName = 0, nil
    local available = boost ~= nil and HeroAI.HeroicAvailable(token) - (boost.spend or 0) or nil
    for _,ability in ipairs(HeroAI.ExpandModes(token, token.properties:GetActivatedAbilities() or {})) do
        if ability:ActionResource() == CharacterResource.actionResourceId
            and HeroAI.TierDamages(token.properties, ability) ~= nil
            and HeroAI.CanUse(token, ability)
            and (available == nil or HeroAI.HeroicCost(token, ability) <= available)
            and HeroAI.PlannerPlays(token, ability) then
            local range = tonumber(ability:GetRange(token.properties)) or 1
            local values = {}
            --extra value surges add on each target, by its place in values.
            local surgeGains = {}
            local markHeal = 0
            local surgeDamage = boost ~= nil and boost.surgeDamage or nil
            for _,entry in ipairs(threats.list) do
                if (not onlyUnacted or not entry.acted)
                    and MonsterAI.TargetDistance(token, entry.token) <= reach + range then
                    local bonus = boost ~= nil and boost.bonusDamage or nil
                    local odds = boost ~= nil and boost.oddsTransform or nil
                    local value = HeroAI.AttackValue(token, ability, entry.token, 0, bonus, odds)
                    local gain = 0
                    if surgeDamage ~= nil and surgeDamage > 0 then
                        gain = HeroAI.AttackValue(token, ability, entry.token, 0, (bonus or 0) + surgeDamage, odds) - value
                    end
                    values[#values+1] = {value = value, gain = gain}
                    markHeal = math.max(markHeal, MarkHealOnTargets(token, {entry.token}))
                end
            end
            table.sort(values, function(a, b) return a.value > b.value end)
            local count = 1
            if ability.targetType == "target" then
                count = math.max(1, tonumber(ability:GetNumTargets(token)) or 1)
            elseif ability.targetType ~= "self" then
                --an area: assume it catches two of the best when it can.
                count = 2
            end
            local hitValue, bestGain = 0, 0
            for i=1,math.min(count, #values) do
                hitValue = hitValue + values[i].value
                bestGain = math.max(bestGain, values[i].gain)
            end
            hitValue = hitValue + bestGain
            local areaFactor = HeroAI.AreaTargetFactor(token, ability, math.min(count, #values))
            local value = markHeal + hitValue*areaFactor
            value = value - HeroAI.ResourcePenalty(token, ability)*areaFactor - HeroAI.BleedPenalty(token, ability)
            if value > best then
                best, bestName = value, ability.name
            end
        end
    end
    return best, bestName
end

--- How much danger a hero is in before the monsters still to act this round
--- go: their threat within reach of it, over its Stamina. 1 or more means it
--- can expect to drop.
--- @param token CharacterToken
--- @return number
function HeroAI.Danger(token)
    local heroes = {}
    for _,other in ipairs(dmhub.allTokens) do
        if HeroAI.IsHeroToken(other) and MonsterAI.TokenIsLiveCombatant(other) then
            heroes[#heroes+1] = other
        end
    end
    local incoming = 0
    for _,entry in ipairs(HeroAI.Threats().list) do
        if not entry.acted and MonsterAI.TargetDistance(token, entry.token) <= HeroAI.dangerReach then
            --a monster attacks one of the heroes it can reach, not all of them:
            --this hero's share is its threat over how many it could pick from.
            local choices = 0
            for _,other in ipairs(heroes) do
                if MonsterAI.TargetDistance(other, entry.token) <= HeroAI.dangerReach then
                    choices = choices + 1
                end
            end
            incoming = incoming + entry.threat/math.max(1, choices)
        end
    end
    return incoming/math.max(1, CurrentStamina(token.properties))
end

local function EntryTokens(initiativeid)
    return InitiativeQueue.GetTokensForInitiativeId(initiativeid, dmhub.allTokens) or {}
end

--- True when every live creature of this initiative entry is a hero the AI plays.
--- @param initiativeid string
--- @return boolean
function HeroAI.PlaysEntry(initiativeid)
    local any = false
    for _,token in ipairs(EntryTokens(initiativeid)) do
        if MonsterAI.TokenIsLiveCombatant(token) then
            if not MonsterAI.IsAIHero(token) then
                return false
            end
            any = true
        end
    end
    return any
end

local g_lastChoiceLog = nil

--- Which AI hero's entry goes next, or nil to wait. Heroes a person plays go
--- first; then the AI hero that neutralizes the most monster firepower, with a
--- hero in danger going early so it can heal or get clear. A healer whose
--- healing can wait (nobody needs it now) goes after the heroes who can
--- neutralize firepower: by then the monsters have hit, so the heal is worth
--- its full amount and goes where it is needed.
--- @param queue InitiativeQueue
--- @return string|nil
function HeroAI.ChooseTurn(queue)
    HeroAI.InvalidateThreats()
    local logger = MonsterAI.new{}
    logger:SetLogContext(nil, {round = queue.round})

    --Pass 1: every AI hero entry still to act, with what its turn is worth.
    local candidates = {}
    for initiativeid,_ in pairs(queue:EntriesUnmoved()) do
        if queue:IsEntryPlayer(initiativeid) then
            local hasLive = false
            for _,token in ipairs(EntryTokens(initiativeid)) do
                if MonsterAI.TokenIsLiveCombatant(token) then
                    hasLive = true
                end
            end
            if hasLive then
                if not HeroAI.PlaysEntry(initiativeid) then
                    if g_lastChoiceLog ~= "human" .. initiativeid then
                        g_lastChoiceLog = "human" .. initiativeid
                        logger:LogDecision("HERO TURN WAITING", {
                            turn = initiativeid,
                            reason = "a hero played by a person has not acted yet",
                        })
                    end
                    return nil
                end
                local candidate = {id = initiativeid, score = 0, attack = 0, reasons = {}, healer = false, urgentHeal = false}
                for _,token in ipairs(EntryTokens(initiativeid)) do
                    if MonsterAI.TokenIsLiveCombatant(token) then
                        local value, abilityName = HeroAI.TurnValue(token)
                        local danger = HeroAI.Danger(token)
                        local urgent = danger >= 0.8 and 0.3 or 0
                        --HeroAIMoves.lua loads after this file, so look these up at call time.
                        local selfSupport, supportName = 0, nil
                        if HeroAI.BestSelfSupport ~= nil and (danger >= 0.8 or HeroAI.IsLowStamina(token)) then
                            selfSupport, supportName = HeroAI.BestSelfSupport(token)
                        end
                        local allySupport = nil
                        if HeroAI.BestAllySupport ~= nil then
                            allySupport = HeroAI.BestAllySupport(token)
                        end
                        local supportNote = ""
                        if allySupport ~= nil then
                            candidate.healer = candidate.healer or allySupport.healer
                            local lifted = allySupport.value >= 0.1 and (allySupport.dyingLifted or 0) or 0
                            if allySupport.urgent then
                                candidate.urgentHeal = true
                                candidate.score = candidate.score + allySupport.value
                            end
                            --each dying ally it gets back up comes before nearly anything,
                            --so a heal that lifts several (Healing Grace's extra targets) goes first.
                            candidate.score = candidate.score + HeroAI.dyingRescueBonus*lifted
                            supportNote = string.format(", heal %.2f on %s%s%s", allySupport.value,
                                allySupport.target ~= nil and MonsterAI.TokenLogName(allySupport.target) or "nobody",
                                (allySupport.others or 0) > 0 and string.format(" +%d more", allySupport.others) or "",
                                lifted > 0 and string.format(" (%d dying)", lifted)
                                    or allySupport.urgent and " (needed now)" or " (can wait)")
                        end
                        --a dying hero waits for a healer still to act: lifted first,
                        --its own actions no longer bleed it.
                        local healerComing = HeroAI.IsBleeding(token) and HeroAI.HealerComing ~= nil
                            and HeroAI.HealerComing(token) or nil
                        if healerComing ~= nil then
                            candidate.score = candidate.score - HeroAI.dyingWaitPenalty
                            supportNote = supportNote .. string.format(", dying: waits for %s", healerComing)
                        end
                        candidate.attack = candidate.attack + value
                        candidate.score = candidate.score + value + urgent + selfSupport
                        candidate.reasons[#candidate.reasons+1] = string.format("%s: %.2f with %s, self %.2f with %s, danger %.2f%s",
                            MonsterAI.TokenLogName(token), value, tostring(abilityName),
                            selfSupport, tostring(supportName), danger, supportNote)
                    end
                end
                candidates[#candidates+1] = candidate
            end
        end
    end

    --Pass 2: hold back a healer whose healing can wait while another hero can
    --neutralize firepower now.
    local bestid, bestScore = nil, nil
    for _,candidate in ipairs(candidates) do
        if candidate.healer and not candidate.urgentHeal then
            local othersCan = false
            for _,other in ipairs(candidates) do
                if other ~= candidate and other.attack >= HeroAI.healerDeferMinimumAttack then
                    othersCan = true
                    break
                end
            end
            if othersCan then
                candidate.score = candidate.score - HeroAI.healerDeferPenalty
                candidate.reasons[#candidate.reasons+1] = "healing can wait: held back while others strike"
            end
        end
        logger:LogDecision("HERO TURN CANDIDATE", {
            turn = candidate.id,
            score = candidate.score,
            reason = table.concat(candidate.reasons, "; "),
        })
        if bestScore == nil or candidate.score > bestScore
            or (candidate.score == bestScore and tostring(candidate.id) < tostring(bestid)) then
            bestid, bestScore = candidate.id, candidate.score
        end
    end
    if bestid ~= nil then
        g_lastChoiceLog = nil
        logger:LogDecision("HERO TURN CHOSEN", {
            turn = bestid,
            score = bestScore,
            reason = "best turn now: firepower it removes, its danger, healing",
        })
    end
    return bestid
end

--- True when any hero is set to be played by the AI.
local function AnyHeroControlled()
    return HeroAI.AnyControlled()
end

MonsterAI.heroSide = {
    Enabled = AnyHeroControlled,
    PlaysEntry = HeroAI.PlaysEntry,
    ChooseTurn = HeroAI.ChooseTurn,
}

--- A provoked opportunity attack is one free strike: cheap for a healthy hero,
--- a real risk for one close to dying. Monsters pay a flat 0.8.
local g_baseOpportunityAttackPenalty = MonsterAI.OpportunityAttackPenaltyFor
function MonsterAI.OpportunityAttackPenaltyFor(token)
    if not MonsterAI.IsAIHero(token) then
        return g_baseOpportunityAttackPenalty(token)
    end
    local list = HeroAI.Threats().list
    local total = 0
    for _,entry in ipairs(list) do
        total = total + entry.threat
    end
    --a free strike is worth well under a monster's best main action.
    local freeStrike = #list > 0 and total/#list*0.6 or 3
    local share = freeStrike/math.max(1, CurrentStamina(token.properties))
    return HeroAI.opportunityAttackBase + HeroAI.opportunityAttackRisk*math.min(1, share)
end

--- With every hero on the map played by the AI, no person is there to click
--- the skulls of a squad whose attacker the engine forgot, so the AI chooses.
function MonsterAI.ChoosesUnattributedMinionDeaths()
    if not AnyHeroControlled() then
        return false
    end
    for _,token in ipairs(dmhub.allTokens) do
        if HeroAI.IsHeroToken(token) and MonsterAI.TokenIsLiveCombatant(token)
            and not MonsterAI.IsAIHero(token) then
            return false
        end
    end
    return true
end

--Choice tables ----------------------------------------------------------------

--- Fraction of its Stamina a Conduit keeps after the worst prayer backlash
--- before it will pray.
--- The Conduit's start-of-turn prayer: praying gains more Piety (and a domain
--- effect on a 3) but a 1 deals 1d6 + level psychic damage. Conduits prefer to
--- pray (David, 2026-12-05): they pray unless the worst backlash would drop
--- them to 0 Stamina or below.
--- @param props creature
--- @param rollTable RollTable
--- @return integer|nil
local function ChoosePrayer(props, rollTable)
    local prayIndex, skipIndex = nil, nil
    for i, row in ipairs(rollTable.rows) do
        --the text the dialog shows on the choice's tab ("Pray", "Do Not Pray")
        local text = rollTable:RowName(i)
        pcall(function() text = row.value.items[1]:ToString() end)
        local name = string.lower(tostring(text))
        if string.find(name, "not") ~= nil then
            skipIndex = i
        elseif string.find(name, "pray") ~= nil then
            prayIndex = i
        end
    end
    if prayIndex == nil or skipIndex == nil then
        return nil
    end
    local token = dmhub.LookupToken(props)
    ---@type any, any, any, any
    local rawCurrent, rawMax, rawTemp, rawLevel = 0, 1, 0, 1
    pcall(function() rawCurrent = props:CurrentHitpoints() end)
    pcall(function() rawMax = props:MaxHitpoints() end)
    pcall(function() rawTemp = props:TemporaryHitpoints() end)
    pcall(function() rawLevel = props:CharacterLevel() end)
    local current = (tonumber(rawCurrent) or 0) + (tonumber(rawTemp) or 0)
    local maxStamina = math.max(1, tonumber(rawMax) or 1)
    local worst = 6 + (tonumber(rawLevel) or 1)
    local pray = current - worst > 0
    printf("AI:: HERO PRAYER actor=%s pray=%s stamina=%d/%d worst=%d",
        token ~= nil and tostring(token.name) or "?", tostring(pray), current, maxStamina, worst)
    return pray and prayIndex or skipIndex
end

local g_baseChooseTableRow = MonsterAI.ChooseTableRow
function MonsterAI.ChooseTableRow(props, rollTable)
    local token = props ~= nil and dmhub.LookupToken(props) or nil
    if props == nil or token == nil or not MonsterAI.IsAIHero(token) then
        return g_baseChooseTableRow(props, rollTable)
    end
    if string.find(string.lower(rollTable.name or ""), "prayer") ~= nil then
        return ChoosePrayer(props, rollTable)
    end
    return g_baseChooseTableRow(props, rollTable)
end

--Prompts ---------------------------------------------------------------------

--- Answer an AI hero's prompt that no handler took: aim harmful choices at the
--- enemies worth most, helpful ones at the allies most hurt. Self and burst
--- prompts accept as they are; anything else is declined.
function MonsterAI:HeroPromptFallback(invokerToken, casterToken, abilityClone, symbols, options)
    --An ability chooser ("make a free strike", Now!): pick the option and target
    --that remove the most threat from where the hero stands.
    local choices = nil
    pcall(function() choices = abilityClone:SynthesizeAbilities(casterToken.properties) end)
    if choices ~= nil and #choices > 0 then
        local plan = HeroAI.BestFreeStrike(casterToken, choices)
        if plan == nil then
            self:LogDecision("PROMPT DECLINED", {ability = abilityClone.name, prompt = "hero ability choice", reason = "no option reaches an enemy"})
            return "skip"
        end
        MonsterAI.ApplyPromptAnswer(options, {targets = {{token = plan.target}}, abilityOverride = plan.ability, abilityOverrideMode = plan.mode})
        self:LogDecision("PROMPT RESOLVED", {
            ability = abilityClone.name,
            prompt = "hero ability choice",
            targets = self.TokenLogName(plan.target),
            result = string.format("automatic with ability %s", plan.ability.name),
        })
        return "inherit"
    end

    local targetType = abilityClone.targetType
    if targetType == "self" then
        self:LogDecision("PROMPT RESOLVED", {ability = abilityClone.name, prompt = "hero self", result = "automatic"})
        return "inherit"
    end
    local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 1
    local source = abilityClone:GetRangeSource(casterToken)
    local enemies, allies = {}, {}
    for _,token in ipairs(dmhub.allTokens) do
        if MonsterAI.TokenIsLiveCombatant(token)
            and MonsterAI.TargetDistance(source, token) <= range
            and abilityClone:TargetPassesFilter(casterToken, token, symbols) then
            if token:IsFriend(casterToken) then
                local props = token.properties
                allies[#allies+1] = {token = token, need = 1 - CurrentStamina(props)/MaxStamina(props)}
            else
                local value = HeroAI.AttackValue(casterToken, abilityClone, token, 0)
                enemies[#enemies+1] = {token = token, value = value}
            end
        end
    end
    local picks = nil
    if #enemies > 0 then
        table.sort(enemies, function(a, b) return a.value > b.value end)
        picks = enemies
    elseif #allies > 0 then
        table.sort(allies, function(a, b) return a.need > b.need end)
        picks = allies
    end
    if picks == nil then
        self:LogDecision("PROMPT DECLINED", {ability = abilityClone.name, prompt = "hero fallback", reason = "no creature in range passes its filter"})
        return "skip"
    end

    if targetType == "target" then
        local count = math.max(1, tonumber(abilityClone:GetNumTargets(casterToken, symbols)) or 1)
        local targets = {}
        for i=1,math.min(count, #picks) do
            targets[#targets+1] = {token = picks[i].token}
        end
        MonsterAI.ApplyPromptAnswer(options, {targets = targets})
        self:LogDecision("PROMPT RESOLVED", {
            ability = abilityClone.name,
            prompt = "hero fallback",
            targets = self.TargetsLogName(targets),
            result = "automatic",
        })
        return "inherit"
    end

    --a placed area: aim it at the best pick's square.
    local answer = self:CompletePromptAreaAnswer(casterToken, abilityClone, symbols, {targets = {{loc = picks[1].token.loc}}})
    if answer == nil or answer.decline == true or answer.targets == nil or answer.targets[1] == nil
        or answer.targets[1].token == nil then
        self:LogDecision("PROMPT DECLINED", {ability = abilityClone.name, prompt = "hero fallback", reason = "could not aim the area"})
        return "skip"
    end
    MonsterAI.ApplyPromptAnswer(options, answer)
    self:LogDecision("PROMPT RESOLVED", {
        ability = abilityClone.name,
        prompt = "hero fallback area",
        targets = self.TargetsLogName(answer.targets),
        result = "automatic",
    })
    return "inherit"
end

--Surges -----------------------------------------------------------------------

--- Surges for an AI hero's power roll, asked by the roll dialog once the dice
--- and triggers have settled (EmbeddedRollDialog's SpendAISurges). Surges go
--- where their extra damage removes the most threat (HeroAI.DamageValue): onto
--- a monster the roll leaves standing, into a kill they complete, or into more
--- minions of a squad. None go on a monster the roll already kills, since the
--- extra damage would be wasted. A few surges may be needed together to reach
--- the next minion, so each step takes the best gain per surge over every count.
--- @param caster creature
--- @param rows {key: integer|nil, token: CharacterToken, tierText: string|nil}[]
--- @param info {available: number, maxPerTarget: number, surgeDamage: number}
--- @return table<integer, integer> surges by row key (0 for a single-target roll)
CharacterPanel.aiSurgeChooser = function(caster, rows, info)
    local result = {}
    local casterToken = dmhub.LookupToken(caster)
    if casterToken == nil or not MonsterAI.IsAIHero(casterToken) then
        return result
    end
    local perSurge = tonumber(info.surgeDamage) or 0
    local left = math.floor(tonumber(info.available) or 0)
    local cap = math.floor(tonumber(info.maxPerTarget) or 3)
    if perSurge <= 0 or left <= 0 then
        return result
    end
    local base, counts = {}, {}
    for i,row in ipairs(rows) do
        base[i] = HeroAI.TierTextDamage(caster, row.tierText)
        counts[i] = 0
    end
    local function Value(i, n)
        local damage = base[i] + n*perSurge
        local value = HeroAI.DamageValue(rows[i].token, {damage, damage, damage}, {0, 0, 1})
        return value
    end
    while left > 0 do
        local best, bestCount, bestRate = nil, 0, 0
        for i,row in ipairs(rows) do
            local token = row.token
            if token.valid and not token.isObject and not token:IsFriend(casterToken) and base[i] > 0 then
                local now = Value(i, counts[i])
                for k=1,math.min(cap - counts[i], left) do
                    local rate = (Value(i, counts[i] + k) - now)/k
                    if rate > bestRate + 0.0001 then
                        best, bestCount, bestRate = i, k, rate
                    end
                end
            end
        end
        if best == nil then
            break
        end
        counts[best] = counts[best] + bestCount
        left = left - bestCount
    end
    for i,row in ipairs(rows) do
        if counts[i] > 0 then
            result[row.key or 0] = counts[i]
        end
        printf("AI:: HERO SURGES actor=%s target=%s damage=%s surges=%d (+%s each)",
            tostring(casterToken.name), tostring(row.token.name), tostring(base[i]), counts[i], tostring(perSurge))
    end
    return result
end

--Triggers ---------------------------------------------------------------------

--- The default decision on an AI hero's trigger card no handler covers.
--- Power-roll triggers are valued by HeroAI.PowerRollReaction; when it cannot
--- judge one: against an enemy's roll, accept a free one, or a paid
--- one when the hero (or the ally hit) is in danger; on an ally's roll, accept
--- when it costs at most 1. Other cards are valued by HeroAI.CardReaction.
local g_fallbackTriggerHandler = {
    id = "Hero AI Default",
    handler = function(ai, token, triggerInfo)
        local cost = tonumber(triggerInfo.heroicResourceCost) or 0
        if cost > HeroAI.HeroicAvailable(token) then
            return {dismiss = true}
        end
        if triggerInfo.powerRollModifier then
            --valued from the card's effect on the live roll (HeroAIReactions.lua);
            --nil while it waits for the dice, or for an effect it does not model.
            if HeroAI.PowerRollReaction ~= nil then
                local decision, waiting = HeroAI.PowerRollReaction(token, triggerInfo)
                if decision ~= nil then
                    return decision
                elseif waiting then
                    return nil
                end
            end
            local caster = triggerInfo.casterid and dmhub.GetCharacterById(triggerInfo.casterid) or nil
            local enemyRoll = caster ~= nil and caster.valid and not caster:IsFriend(token)
            if enemyRoll then
                if cost == 0 then
                    return {activate = true}
                end
                local danger = HeroAI.Danger(token)
                local targetid = triggerInfo:GetTargetId()
                local target = targetid and dmhub.GetCharacterById(targetid) or nil
                if target ~= nil and target.valid and target.properties ~= nil then
                    danger = math.max(danger, HeroAI.Danger(target))
                end
                if danger >= 0.6 or HeroAI.HeroicSurplus(token) >= cost then
                    return {activate = true}
                end
                return {dismiss = true}
            end
            if cost <= 1 or HeroAI.HeroicSurplus(token) >= cost then
                return {activate = true}
            end
            return {dismiss = true}
        end
        --other cards: valued from the card's triggered ability (HeroAIReactions.lua).
        if HeroAI.CardReaction ~= nil then
            return HeroAI.CardReaction(token, triggerInfo)
        end
        if cost <= 1 or HeroAI.HeroicSurplus(token) >= cost then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

function MonsterAI:HeroTriggerFallback(token, triggerInfo)
    return g_fallbackTriggerHandler
end

--Reaction responder ---------------------------------------------------------------
--The Monster AI thread answers cards while it waits, but not while it is busy
--inside a monster's cast. That is exactly when a hero's power-roll triggers come
--up (Parry against the monster's strike), and the roll waits for them. So this
--coroutine answers AI heroes' cards on its own, all the time Hero AI is on.
--HandleAvailableTrigger's guard keeps the two from answering the same card.

local g_responderRunning = false
--"charid:triggerid" -> true while an answer is running.
local g_answering = {}

local function AnswerCard(token, trigger)
    local key = string.format("%s:%s", tostring(token.charid), tostring(trigger.id))
    if g_answering[key] then
        return
    end
    g_answering[key] = true
    dmhub.Coroutine(function()
        ElevateToHostPermissions()
        local ai = MonsterAI.new{token = token}
        local ok, err = ai:RunYieldingFunction(function()
            ai:HandleAvailableTrigger(token, trigger)
        end)
        if not ok then
            pcall(function()
                ai:LogDecision("TRIGGER ERROR", {
                    category = "Triggered Action",
                    ability = trigger.abilityName,
                    reason = tostring(err),
                    result = "Hero AI responder",
                })
            end)
        end
        g_answering[key] = nil
    end)
end

local function ResponderLoop()
    g_responderRunning = true
    while not mod.unloaded and AnyHeroControlled() and AIRunning() do
        for _,token in ipairs(dmhub.allTokens) do
            if MonsterAI.IsAIHero(token) and token.properties ~= nil then
                for _,trigger in pairs(token.properties:GetAvailableTriggers(true) or {}) do
                    if not trigger.triggered and not trigger.dismissed
                        and trigger:try_get("mergedInto", false) == false then
                        AnswerCard(token, trigger)
                    end
                end
            end
        end
        coroutine.yield(0.2)
    end
    g_responderRunning = false
end

--- Start the responder if Hero AI is on and it is not running. Called from the
--- Monster AI thread's hero-side checks and the panel.
function HeroAI.EnsureResponder()
    --AnyHeroControlled, not heroSide.Enabled: Enabled calls this function.
    if g_responderRunning or mod.unloaded or not AnyHeroControlled() or not AIRunning() then
        return
    end
    g_responderRunning = true
    dmhub.Coroutine(ResponderLoop)
end

MonsterAI.heroSide.Enabled = function()
    local on = AnyHeroControlled()
    if on then
        HeroAI.EnsureResponder()
    end
    return on
end
