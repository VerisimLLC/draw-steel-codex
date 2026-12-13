local mod = dmhub.GetModLoading()

--Monster AI for the Rival band (echelon 1 stat blocks): its Malice (with
--Coordinated Takedown's moves and actions), the Rivalry choice, the Shadow's
--Poison the Blade and the Tactician's Dual Targeting Shot with its allies'
--free strikes. The rivals' other prompts (Thunder of Heavens' heal, the
--Tactician's heal, the teleports and shifts) and their free triggers go to
--the generic monster fallbacks.

local rivalGroup = {"Rival"}
local rivalMonsters = {
    "Rival Conduit", "Rival Elementalist", "Rival Fury", "Rival Null",
    "Rival Shadow", "Rival Tactician", "Rival Talent",
}

local abilityPause = 1.0

local rivalryEffectId = "e349e64f-4422-4fa9-995b-130c492a473a"
local nextStrikeEdgeEffectId = "fab3c9a5-f7c1-488c-98a7-79dc269a5e3b"

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject and token.properties ~= nil
        and not token.properties:IsDead()
end

local function EnemyTokens(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) then
            result[#result+1] = other
        end
    end
    return result
end

local function HasOngoingEffect(token, effectid)
    if not LiveCreature(token) then
        return false
    end
    local effects = nil
    pcall(function()
        effects = token.properties:ActiveOngoingEffects(true)
    end)
    for _,effect in ipairs(effects or {}) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function HasCreatureKeyword(token, keyword)
    local keywords = nil
    if LiveCreature(token) then
        pcall(function()
            keywords = token.properties:Keywords()
        end)
    end
    if type(keywords) ~= "table" then
        return false
    end
    keyword = string.lower(keyword)
    for name,value in pairs(keywords) do
        if value and string.lower(tostring(name)) == keyword then
            return true
        end
    end
    return false
end

--Live rivals on the given creature's side, itself included.
local function Rivals(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and (other.charid == token.charid or other:IsFriend(token))
            and HasCreatureKeyword(other, "Rival") then
            result[#result+1] = other
        end
    end
    return result
end

local function EnemiesWithin(token, range)
    local count = 0
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range then
            count = count + 1
        end
    end
    return count
end

local function CurrentStamina(token)
    local current, maximum = 0, 1
    pcall(function()
        current = tonumber(token.properties:CurrentHitpoints()) or 0
        maximum = math.max(1, tonumber(token.properties:MaxHitpoints()) or 1)
    end)
    return current, maximum
end

local function TokensInArea(casterToken, ability, area)
    local result = {}
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if LiveCreature(target) and ability:TargetPassesFilter(casterToken, target, {targetArea = area}) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function ExecuteMapAbility(ai, token, ability)
    local area = dmhub.CalculateShape{shape = "map", token = token}
    local targets = TokensInArea(token, ability, area)
    if #targets == 0 then
        return
    end
    ai:ExecuteAbility(token, ability, targets, {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    })
end

local function CountByAllegiance(token, targets)
    local enemies, allies = 0, 0
    for _,info in ipairs(targets) do
        local target = info.token
        if LiveCreature(target) and target.charid ~= token.charid then
            if target:IsFriend(token) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

--------------------------------------------------------------------------------
-- Malice: the round buffs.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Work as One",
    monsterGroups = rivalGroup,
    abilities = {"Work as One"},
    description = "Spend 3 Malice so rivals can impose banes for each other when two or more stand together near enemies.",
    score = function(self, ai, token, ability, context)
        local rivals = Rivals(token)
        local paired = 0
        for _,rival in ipairs(rivals) do
            local partner = false
            for _,other in ipairs(rivals) do
                if other.charid ~= rival.charid and MonsterAI.TargetDistance(rival, other) <= 1 then
                    partner = true
                    break
                end
            end
            if partner and EnemiesWithin(rival, 2) > 0 then
                paired = paired + 1
            end
        end
        if paired < 2 then
            return nil, "fewer than two rivals stand together near enemies"
        end
        return {score = math.min(0.8, 0.58 + paired*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--Rivals within 5 of an enemy marked by a Rivalry: they can reach the rival's
--mark this round and roll the extra d3.
MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: We Just Do It Better",
    monsterGroups = rivalGroup,
    abilities = {"We Just Do It Better"},
    description = "Spend 3 Malice for +d3 on rolls against Rivalry targets when two or more rivals are close to one.",
    score = function(self, ai, token, ability, context)
        local marked = {}
        for _,enemy in ipairs(EnemyTokens(token)) do
            if HasOngoingEffect(enemy, rivalryEffectId) then
                marked[#marked+1] = enemy
            end
        end
        if #marked == 0 then
            return nil, "no enemy is anyone's Rivalry target"
        end
        local close = 0
        for _,rival in ipairs(Rivals(token)) do
            for _,enemy in ipairs(marked) do
                if MonsterAI.TargetDistance(rival, enemy) <= 5 then
                    close = close + 1
                    break
                end
            end
        end
        if close < 2 then
            return nil, "fewer than two rivals near a Rivalry target"
        end
        return {score = math.min(0.8, 0.6 + close*0.05)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Calling the Shots",
    monsterGroups = rivalGroup,
    abilities = {"Calling the Shots"},
    description = "Spend 7 Malice to heal every rival 10 and set up free strikes when two or more rivals are hurt.",
    score = function(self, ai, token, ability, context)
        local rivals = Rivals(token)
        if #rivals < 2 then
            return nil, "fewer than two rivals"
        end
        local healing, hurt = 0, 0
        for _,rival in ipairs(rivals) do
            local current, maximum = CurrentStamina(rival)
            local missing = math.min(10, maximum - current)
            if missing > 0 then
                healing = healing + missing
            end
            if missing >= 5 then
                hurt = hurt + 1
            end
        end
        if hurt < 2 then
            return nil, "fewer than two rivals need the healing"
        end
        return {score = math.min(0.9, 0.55 + healing*0.008 + hurt*0.03)}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--------------------------------------------------------------------------------
-- Malice: Coordinated Takedown (10). Each rival moves up to its speed and uses
-- a main action or maneuver with no Malice cost. The AI answers both prompts
-- for each rival: the move goes where its best strike reaches the best enemy,
-- and the action is its best single-target strike from there.
--------------------------------------------------------------------------------

local movementPause = 0.6
--Worth 10 Malice only when this many rivals (minions count half) can strike after the move.
local takedownMinimumStrikers = 2

local function TargetValue(target)
    if target.isObject or target.properties == nil then
        return 0.1
    end
    return 1 + MonsterAI.TargetStaminaBias(target)
end

local function IsMinion(token)
    return token.properties:try_get("minion", false) == true
end

local function CanSee(token, enemy)
    return token:GetLineOfSight(enemy, token.properties:GetPierceWalls()) > 0
end

--Chains a prompt handler in front of whatever is registered under name, once.
--The handler returns nil to pass the prompt on.
local function InstallChainedPrompt(name, marker, handler)
    local existing = MonsterAI.prompts[name]
    if existing ~= nil and existing[marker] then
        return
    end
    local args = {
        id = existing ~= nil and existing.id or marker,
        prompts = {name},
        handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
            local result = handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
            if result == nil and existing ~= nil then
                return existing.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
            end
            return result
        end,
    }
    args[marker] = true
    MonsterAI:RegisterPrompt(args)
end

--Installs the handler under the plain prompt name and under each creature's
--monster type: these prompts may name either the caster or the acting rival.
local function InstallPromptsFor(names, marker, handler, tokens)
    for _,name in ipairs(names) do
        InstallChainedPrompt(name, marker, handler)
        for _,tok in ipairs(tokens) do
            for _,monsterType in ipairs(MonsterAI.AIMonsterTypes(tok.properties)) do
                if monsterType ~= "" then
                    InstallChainedPrompt(monsterType .. ":" .. name, marker, handler)
                end
            end
        end
    end
end

--Runs fn while the AI also answers prompts for each of these creatures.
local function WithControlOf(ai, tokens, fn)
    local controls = {}
    for _,tok in ipairs(tokens) do
        if LiveCreature(tok) then
            controls[#controls+1] = {token = tok, info = ai:BeginTokenControl(tok)}
        end
    end
    local ok, err = ai:RunYieldingFunction(fn)
    for _,control in ipairs(controls) do
        pcall(function()
            ai:EndTokenControl(control.token, control.info)
        end)
    end
    if not ok then
        error(err, 0)
    end
end

--Malice an ability costs to cast.
local function MaliceCostOf(token, ability)
    local total = 0
    pcall(function()
        for _,detail in ipairs(ability:GetCost(token).details or {}) do
            if detail.cost == CharacterResource.maliceResourceId then
                total = total + (tonumber(detail.quantity) or 0)
            end
        end
    end)
    return total
end

--A single-target strike the AI can aim on its own: no modes to pick, no Malice.
local function IsPlainStrike(token, ability)
    return ability.targetType == "target" and ability:HasKeyword("Strike")
        and not MonsterAI.HasCastModes(ability) and MaliceCostOf(token, ability) == 0
end

--The reach of the creature's best main-action strike, and whether it is ranged.
local function MainStrikeReach(token)
    local reach, ranged = nil, false
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability:ActionResource() == CharacterResource.actionResourceId and IsPlainStrike(token, ability) then
            local range = ability:GetRange(token.properties)
            if ability.meleeAndRanged then
                range = math.max(range, ability.rangedVariation:GetRange(token.properties))
            end
            if reach == nil or range > reach then
                reach, ranged = range, ability:HasKeyword("Ranged") and range > 1
            end
        end
    end
    return reach, ranged
end

--The best targets for a strike from where the creature stands now.
local function StrikeTargetsNow(token, ability, enemies, symbols)
    local range = ability:GetRange(token.properties)
    local source = ability:GetRangeSource(token)
    local inReach = {}
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(source, enemy) <= range and CanSee(token, enemy)
            and ability:TargetPassesFilter(token, enemy, symbols or {}) then
            inReach[#inReach+1] = enemy
        end
    end
    table.sort(inReach, function(a, b) return TargetValue(a) > TargetValue(b) end)
    local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 1)
    local targets, value = {}, 0
    for i=1,math.min(count, #inReach) do
        targets[#targets+1] = {token = inReach[i]}
        value = value + TargetValue(inReach[i])
    end
    return targets, value
end

--Rivals moving and acting for the takedown: charid -> true while it is cast.
local g_takedownActors = {}

--The takedown's move: the cheapest square from which the rival's best strike
--reaches the best enemy. Standing still when it already can; nil (the generic
--relocation answer, which closes in) when no square is in reach.
local function TakedownMovePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if not g_takedownActors[casterToken.charid] or abilityClone.targetType ~= "emptyspace" then
        return nil
    end
    local reach, ranged = MainStrikeReach(casterToken)
    if reach == nil then
        return nil
    end
    local enemies = EnemyTokens(casterToken)
    local adjacentHere = 0
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(casterToken, enemy) <= 1 then
            adjacentHere = adjacentHere + 1
        end
    end
    for _,enemy in ipairs(enemies) do
        if MonsterAI.TargetDistance(casterToken, enemy) <= reach and CanSee(casterToken, enemy)
            and not (ranged and adjacentHere > 0) then
            return {targets = {}}
        end
    end
    local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 0
    local candidates = {}
    for _,info in pairs(casterToken:CalculatePathfindingArea(range*10, {}) or {}) do
        local loc = info.loc
        if loc ~= nil and not ai:MovementLocOverlapsCreature(casterToken, loc) then
            local best, adjacent = nil, 0
            for _,enemy in ipairs(enemies) do
                local distance = ai:TargetDistanceFromLoc(casterToken, enemy, loc)
                if distance ~= nil then
                    if distance <= 1 then
                        adjacent = adjacent + 1
                    end
                    if distance <= reach and (best == nil or TargetValue(enemy) > best) then
                        best = TargetValue(enemy)
                    end
                end
            end
            if best ~= nil then
                local value = best - (info.cost or 0)*0.002
                if ranged then
                    value = value - adjacent*0.5
                end
                candidates[#candidates+1] = {loc = loc, value = value}
            end
        end
    end
    table.sort(candidates, function(a, b) return a.value > b.value end)
    for i=1,math.min(6, #candidates) do
        local loc = candidates[i].loc
        local sees = not ranged
        if ranged then
            ai:ExecuteWithTheoreticalMovementLoc(casterToken, loc, function()
                for _,enemy in ipairs(enemies) do
                    if not sees and MonsterAI.TargetDistance(casterToken, enemy) <= reach and CanSee(casterToken, enemy) then
                        sees = true
                    end
                end
            end)
        end
        if sees then
            casterToken:MarkMovementArrow(loc, {straightline = false, ignorecreatures = false})
            MonsterAI.Sleep(movementPause)
            casterToken:ClearMovementArrow()
            return {targets = {{loc = loc}}}
        end
    end
    return nil
end

--The takedown's action: the rival's best plain strike from where it now
--stands (signatures preferred), declined when nothing is in reach.
local function TakedownActionPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if not g_takedownActors[casterToken.charid] then
        return nil
    end
    local enemies = EnemyTokens(casterToken)
    local best = nil
    for _,choice in ipairs(abilityClone:SynthesizeAbilities(casterToken.properties) or {}) do
        if IsPlainStrike(casterToken, choice) then
            local targets, value = StrikeTargetsNow(casterToken, choice, enemies, symbols)
            if #targets > 0 then
                if choice.categorization == "Signature Ability" then
                    value = value + 0.5
                end
                if best == nil or value > best.value then
                    best = {ability = choice, targets = targets, value = value}
                end
            end
        end
    end
    if best == nil then
        return {decline = true, reason = "no strike reaches an enemy"}
    end
    return {abilityOverride = best.ability, targets = best.targets}
end

--The AI-run rivals the takedown moves, closest to an enemy first so the front
--line steps up before the others path around it, and how many of them (minions
--half) can strike an enemy after moving.
local function TakedownPlan(token, ability)
    local area = dmhub.CalculateShape{shape = "map", token = token}
    local rivals = {}
    local strikers = 0
    for _,info in ipairs(TokensInArea(token, ability, area)) do
        local rival = info.token
        if rival:IsFriend(token) and not rival.playerControlled then
            local enemies = EnemyTokens(rival)
            local nearest = nil
            for _,enemy in ipairs(enemies) do
                local distance = MonsterAI.TargetDistance(rival, enemy)
                if nearest == nil or distance < nearest then
                    nearest = distance
                end
            end
            local reach = MainStrikeReach(rival)
            local speed = rival.properties:CurrentMovementSpeed() or 0
            if reach ~= nil and nearest ~= nil and nearest <= speed + reach then
                strikers = strikers + cond(IsMinion(rival), 0.5, 1)
            end
            rivals[#rivals+1] = {token = rival, nearest = nearest or 999}
        end
    end
    table.sort(rivals, function(a, b) return a.nearest < b.nearest end)
    return {rivals = rivals, strikers = strikers, area = area}
end

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Coordinated Takedown",
    monsterGroups = rivalGroup,
    abilities = {"Coordinated Takedown"},
    description = "Spend 10 Malice so every rival moves and strikes when two or more of them can reach an enemy.",
    score = function(self, ai, token, ability, context)
        local plan = TakedownPlan(token, ability)
        if plan.strikers < takedownMinimumStrikers then
            return nil, string.format("only %.1f rivals could strike after moving", plan.strikers)
        end
        return {score = math.min(0.95, 0.7 + plan.strikers*0.05), strikers = plan.strikers}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = TakedownPlan(token, ability)
        if #plan.rivals == 0 then
            return
        end
        local targets = {}
        local tokens = {token}
        for _,entry in ipairs(plan.rivals) do
            targets[#targets+1] = {token = entry.token}
            tokens[#tokens+1] = entry.token
            g_takedownActors[entry.token.charid] = true
        end
        InstallPromptsFor({"Move Speed"}, "rivalTakedown", TakedownMovePrompt, tokens)
        InstallPromptsFor({"Coordinated Takedown"}, "rivalTakedown", TakedownActionPrompt, tokens)
        local ok, err = pcall(WithControlOf, ai, tokens, function()
            ai:ExecuteAbility(token, DeepCopy(ability), targets, {
                sleep = abilityPause,
                symbols = {targetArea = plan.area},
                targetArea = plan.area,
            })
            ai:WaitForAbilityIdle(180)
        end)
        for _,entry in ipairs(plan.rivals) do
            g_takedownActors[entry.token.charid] = nil
        end
        if not ok then
            error(err, 0)
        end
    end,
}

--------------------------------------------------------------------------------
-- Malice: Check Out Our Loot.
--------------------------------------------------------------------------------

--Sonic and dazed costs a hero the most, so the rival always throws that one.
local LOOT_MODE = 1

local function BuildCubeArea(token, ability, anchor, radius)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(anchor),
        token = token,
        range = ability:GetRange(token.properties),
        radius = radius or ability:GetRadius(token.properties),
        checklos = false,
        altitude = anchor.altitude * dmhub.unitsPerSquare,
    }
end

local function FindLootCubePlan(token, ability)
    local range = ability:GetRange(token.properties)
    local radius = math.max(1, tonumber(ability:GetRadius(token.properties)) or 1)
    local best = nil
    local checked = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        for dx = 1 - radius, 0 do
            for dy = 1 - radius, 0 do
                local anchor = enemy.loc:dir(dx, dy)
                local key = string.format("%d,%d", anchor.x, anchor.y)
                if not checked[key] and token:Distance(anchor) <= range then
                    checked[key] = true
                    local area = BuildCubeArea(token, ability, anchor, radius)
                    local enemies, allies = 0, 0
                    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
                        if LiveCreature(target) then
                            if target:IsFriend(token) then
                                allies = allies + 1
                            else
                                enemies = enemies + 1
                            end
                        end
                    end
                    local value = enemies - allies*2
                    if enemies > 0 and (best == nil or value > best.value) then
                        best = {anchor = anchor, enemies = enemies, allies = allies, value = value}
                    end
                end
            end
        end
    end
    return best
end

local function ExecuteLoot(ai, token, ability, area)
    local cast = ability:SwitchModes(LOOT_MODE)
    ai:ExecuteAbility(token, cast, TokensInArea(token, cast, area), {
        sleep = abilityPause,
        symbols = {mode = LOOT_MODE, targetArea = area},
        targetArea = area,
    })
end

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Check Out Our Loot 3 Cube",
    monsterGroups = rivalGroup,
    abilities = {"Check Out Our Loot 3 Cube"},
    description = "Spend 5 Malice to hurl a sonic consumable into a 3 cube within 10 that catches two or more enemies.",
    score = function(self, ai, token, ability, context)
        local plan = FindLootCubePlan(token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no cube catches two enemies"
        end
        return {
            score = math.min(0.92, 0.6 + plan.enemies*0.08 - plan.allies*0.12),
            anchor = plan.anchor,
            enemies = plan.enemies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteLoot(ai, token, ability, BuildCubeArea(token, ability, scoringInfo.anchor))
    end,
}

local function BuildLineArea(token, ability, targetLoc)
    return dmhub.CalculateShape{
        shape = "line",
        targetPoint = token:PosAtLoc(targetLoc),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        locOverride = token.loc,
        checklos = true,
        altitude = token.loc.altitude * dmhub.unitsPerSquare,
    }
end

--The 5 x 1 line from where the rival stands (Malice comes before it moves).
local function FindLootLinePlan(ai, token, ability)
    local candidates = {}
    for _,enemy in ipairs(EnemyTokens(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= ability:GetRange(token.properties) + 1 then
            candidates[#candidates+1] = {targetLoc = enemy.loc, locOverride = token.loc, cost = 0}
        end
    end
    if #candidates == 0 then
        return nil
    end
    local plan = ai:FindBestLinePlan(token, ability, {
        candidates = candidates,
        logPlan = false,
        scorefn = function(target, candidate)
            if not LiveCreature(target) or target.charid == token.charid then
                return 0
            end
            return cond(target:IsFriend(token), -2, 1)
        end,
    })
    if plan == nil then
        return nil
    end
    local enemies, allies = CountByAllegiance(token, plan.targets or {})
    return {targetLoc = plan.targetLoc, enemies = enemies, allies = allies}
end

MonsterAI:RegisterMaliceAbility{
    id = "Rival Malice: Check Out Our Loot 5x1",
    monsterGroups = rivalGroup,
    abilities = {"Check Out Our Loot 5x1"},
    description = "Spend 5 Malice to hurl a sonic consumable along a 5 x 1 line that catches two or more enemies.",
    score = function(self, ai, token, ability, context)
        local plan = FindLootLinePlan(ai, token, ability)
        if plan == nil or plan.enemies < 2 then
            return nil, "no line catches two enemies"
        end
        --a little below the cube, which reaches further for the same Malice.
        return {
            score = math.min(0.9, 0.58 + plan.enemies*0.08 - plan.allies*0.12),
            targetLoc = plan.targetLoc,
            enemies = plan.enemies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteLoot(ai, token, ability, BuildLineArea(token, ability, scoringInfo.targetLoc))
    end,
}

--------------------------------------------------------------------------------
-- Rivalry: each rival picks its own hero at the start of the encounter.
--------------------------------------------------------------------------------

--The hero classes each rival prefers as its mark (the Elementalist's text asks
--for "another magic-wielder").
local rivalryClasses = {
    ["Rival Conduit"] = {Conduit = true},
    ["Rival Elementalist"] = {Elementalist = true, Conduit = true, Talent = true, Summoner = true},
    ["Rival Fury"] = {Fury = true},
    ["Rival Null"] = {Null = true},
    ["Rival Shadow"] = {Shadow = true},
    ["Rival Tactician"] = {Tactician = true},
    ["Rival Talent"] = {Talent = true},
}

--Heroes picked in the last minute, before their Rivalry effect has landed:
--charid -> dmhub.Time() of the pick.
local g_rivalryPicks = {}

local function HeroClassName(token)
    local name = nil
    pcall(function()
        local class = token.properties:GetClass()
        if class ~= nil then
            name = class.name
        end
    end)
    return name
end

local function RivalryClaimed(token)
    local picked = g_rivalryPicks[token.charid]
    if picked ~= nil and dmhub.Time() - picked < 60 then
        return true
    end
    return HasOngoingEffect(token, rivalryEffectId)
end

MonsterAI:RegisterTrigger{
    id = "Rival: Rivalry",
    monsters = rivalMonsters,
    abilities = {"Rivalry"},
    description = "Always choose a Rivalry target at the start of the encounter.",
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}

local rivalryPrompts = {}
for _,monsterType in ipairs(rivalMonsters) do
    rivalryPrompts[#rivalryPrompts+1] = monsterType .. ":Rivalry"
end

--A hero of the rival's own class nobody else has marked; else any unmarked
--hero; else anyone. Nearer first within each.
MonsterAI:RegisterPrompt{
    prompts = rivalryPrompts,
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or abilityClone.targetType ~= "target" then
            return nil
        end
        local wanted = rivalryClasses[MonsterAI.AIMonsterType(casterToken.properties)] or {}
        local range = tonumber(abilityClone:GetRange(casterToken.properties, symbols)) or 50
        local best = nil
        for _,enemy in ipairs(EnemyTokens(casterToken)) do
            if MonsterAI.TargetDistance(casterToken, enemy) <= range
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols or {}) then
                local className = HeroClassName(enemy)
                local value = -MonsterAI.TargetDistance(casterToken, enemy)*0.01
                if not RivalryClaimed(enemy) then
                    value = value + 10
                    if className ~= nil and wanted[className] then
                        value = value + 10
                    end
                end
                if not enemy.properties.minion then
                    value = value + 1
                end
                if best == nil or value > best.value then
                    best = {value = value, token = enemy}
                end
            end
        end
        if best == nil then
            return nil
        end
        g_rivalryPicks[best.token.charid] = dmhub.Time()
        return {targets = {{token = best.token}}}
    end,
}

--------------------------------------------------------------------------------
-- Rival Shadow: Poison the Blade before its strike.
--------------------------------------------------------------------------------

--Swift Serration is looked up, not listed in `abilities`: a listed ability is
--claimed by this move, and the generic AI would stop using the strike itself.
local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

MonsterAI:RegisterMove{
    id = "Rival Shadow: Poison the Blade",
    category = "Maneuvers",
    monsters = {"Rival Shadow"},
    abilities = {"Poison the Blade"},
    description = "Coat the blade (edge and +1 potency on the next strike) when Swift Serration can reach an enemy this turn.",
    score = function(self, ai, token, ability)
        if HasOngoingEffect(token, nextStrikeEdgeEffectId) then
            return nil, "the blade is already poisoned"
        end
        local strike = FindAbility(token, "Swift Serration")
        if strike == nil or not strike:CanAfford(token) then
            return nil, "Swift Serration is not available this turn"
        end
        local loc = ai:FindBestMoveToUseStrike(token, strike)
        if loc == nil then
            return nil, "Swift Serration cannot reach an enemy this turn"
        end
        --above the strike itself, so the maneuver comes first.
        return {score = 1.15}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Rival Tactician: Dual Targeting Shot. Strikes two targets; when 2 Malice is
-- there the cast offers "2 Allies Free Strike vs Targets": two allies within 10
-- free strike one of the struck targets. The AI pays only when two allies
-- can reach a struck target, and aims each free strike at one of them.
--------------------------------------------------------------------------------

local tacticianMonsters = {"Rival Tactician", "Rival Tactician E2", "Rival Tactician E3", "Rival Tactician E4"}
local dualTargetingMarkerId = "a03d9297-ff99-4604-b463-a1edb88861e5"
--Plans older than this are left over from a cast that ended badly.
local dualTargetingPlanSeconds = 60

local function StrikeTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return 0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

--Strike targets from loc, best first, without charges.
local function RankedTargets(ai, token, ability, loc)
    local result = {}
    for _,info in ipairs(ai:FindValidTargetsOfStrike(token, ability, loc)) do
        if info.charge == nil then
            result[#result+1] = info
        end
    end
    table.sort(result, function(a, b)
        return StrikeTargetScore(a.token, a.edges) > StrikeTargetScore(b.token, b.edges)
    end)
    return result
end

--Tactician charid -> {struck = {charid = token}, assigned = {allyCharid = target}, time}.
local g_dualTargetingPlans = {}

--The enemies the tactician's current shot struck: the planned ones, else
--those carrying the shot's marker.
local function StruckTargets(tactician)
    local plan = g_dualTargetingPlans[tactician.charid]
    local result = {}
    if plan ~= nil and dmhub.Time() - plan.time < dualTargetingPlanSeconds then
        for _,target in pairs(plan.struck) do
            if LiveCreature(target) then
                result[#result+1] = target
            end
        end
    end
    if #result == 0 then
        for _,enemy in ipairs(EnemyTokens(tactician)) do
            if HasOngoingEffect(enemy, dualTargetingMarkerId) then
                result[#result+1] = enemy
            end
        end
    end
    return result
end

--The ally's free strikes (melee and ranged) and the struck target it can hit, best first.
local function FreeStrikeTargetFor(ally, struck)
    local best = nil
    for _,ability in ipairs(ally.properties:GetActivatedAbilities()) do
        if ability.name == "Melee Free Strike" or ability.name == "Ranged Free Strike" then
            local range = ability:GetRange(ally.properties)
            for _,target in ipairs(struck) do
                if MonsterAI.TargetDistance(ally, target) <= range and CanSee(ally, target)
                    and (best == nil or TargetValue(target) > TargetValue(best)) then
                    best = target
                end
            end
        end
    end
    return best
end

--A Free Strike chooser raised for an ally the tactician picked: the free
--strike that reaches its assigned target (or another struck one).
local function DualTargetingFreeStrikePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    local plan = nil
    for _,candidate in pairs(g_dualTargetingPlans) do
        if candidate.assigned[casterToken.charid] ~= nil and dmhub.Time() - candidate.time < dualTargetingPlanSeconds then
            plan = candidate
        end
    end
    if plan == nil or casterToken.playerControlled then
        return nil
    end
    local wanted = {plan.assigned[casterToken.charid]}
    for _,target in pairs(plan.struck) do
        wanted[#wanted+1] = target
    end
    plan.assigned[casterToken.charid] = nil
    for _,target in ipairs(wanted) do
        if LiveCreature(target) and CanSee(casterToken, target) then
            for _,choice in ipairs(abilityClone:SynthesizeAbilities(casterToken.properties) or {}) do
                if choice.targetType == "target"
                    and MonsterAI.TargetDistance(choice:GetRangeSource(casterToken), target) <= choice:GetRange(casterToken.properties, symbols)
                    and choice:TargetPassesFilter(casterToken, target, symbols or {}) then
                    return {abilityOverride = choice, targets = {{token = target}}}
                end
            end
        end
    end
    return {decline = true, reason = "no struck target in free strike reach"}
end

--"Select 2 allies": the two AI-run allies within range (non-minions first)
--that can free strike a struck target. Declined, keeping the 2 Malice, when
--fewer than two can.
MonsterAI:RegisterPrompt{
    id = "Rival Tactician: Dual Targeting Shot Allies",
    prompts = (function()
        local result = {}
        for _,monsterType in ipairs(tacticianMonsters) do
            result[#result+1] = monsterType .. ":2 Allies Free Strike vs Targets"
        end
        return result
    end)(),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled or abilityClone.targetType ~= "target" then
            return nil
        end
        local struck = StruckTargets(casterToken)
        if #struck == 0 then
            return {decline = true, reason = "no struck target to free strike"}
        end
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local candidates = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= casterToken.charid and ally:IsFriend(casterToken)
                and not ally.playerControlled
                and MonsterAI.TargetDistance(casterToken, ally) <= range
                and abilityClone:TargetPassesFilter(casterToken, ally, symbols or {}) then
                local target = FreeStrikeTargetFor(ally, struck)
                if target ~= nil then
                    candidates[#candidates+1] = {token = ally, target = target,
                        value = cond(IsMinion(ally), 0.5, 1) + TargetValue(target)*0.1}
                end
            end
        end
        local count = math.max(1, tonumber(abilityClone:GetNumTargets(casterToken, symbols)) or 2)
        if #candidates < count then
            return {decline = true, reason = "fewer than two allies can free strike a struck target"}
        end
        table.sort(candidates, function(a, b) return a.value > b.value end)
        local plan = g_dualTargetingPlans[casterToken.charid]
        if plan == nil or dmhub.Time() - plan.time >= dualTargetingPlanSeconds then
            plan = {struck = {}, assigned = {}, time = dmhub.Time()}
            for _,target in ipairs(struck) do
                plan.struck[target.charid] = target
            end
            g_dualTargetingPlans[casterToken.charid] = plan
        end
        local targets = {}
        local tokens = {casterToken}
        for i=1,count do
            local entry = candidates[i]
            plan.assigned[entry.token.charid] = entry.target
            targets[#targets+1] = {token = entry.token}
            tokens[#tokens+1] = entry.token
        end
        --the free strike prompts may name the tactician or the ally as invoker.
        InstallPromptsFor({"Free Strike"}, "rivalDualTargeting", DualTargetingFreeStrikePrompt, tokens)
        return {targets = targets}
    end,
}

MonsterAI:RegisterMove{
    id = "Rival Tactician: Dual Targeting Shot",
    category = "Main Actions",
    monsters = tacticianMonsters,
    abilities = {"Dual Targeting Shot"},
    description = "The tactician's signature strike on its two best targets; it pays 2 Malice for the allies' free strikes when two allies can reach a target.",
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc == nil then
            return nil, "no enemy is within reach of a move"
        end
        return {score = 1.0, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        if scoringInfo.loc ~= nil and not ai:MovementTokenIsAtLoc(token, scoringInfo.loc) then
            ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
            ai.Sleep(movementPause)
        end
        local ranked = RankedTargets(ai, token, ability, ai:GetMovementToken(token).loc)
        if #ranked == 0 then
            return false
        end
        local count = math.max(1, tonumber(ability:GetNumTargets(token)) or 2)
        local targets = {}
        local plan = {struck = {}, assigned = {}, time = dmhub.Time()}
        for i=1,math.min(count, #ranked) do
            targets[#targets+1] = {token = ranked[i].token}
            plan.struck[ranked[i].token.charid] = ranked[i].token
        end
        g_dualTargetingPlans[token.charid] = plan
        --The allies' free strikes are their prompts, so the AI answers for them too.
        local helpers = {}
        for _,ally in ipairs(dmhub.allTokens) do
            if LiveCreature(ally) and ally.charid ~= token.charid and ally:IsFriend(token)
                and not ally.playerControlled and MonsterAI.TargetDistance(token, ally) <= ability:GetRange(token.properties) then
                helpers[#helpers+1] = ally
            end
        end
        local options = {sleep = abilityPause}
        if MonsterAI.HasCastModes(ability) then
            --the free-strike rider is part of the first mode in the data.
            options.symbols = {mode = 1}
        end
        local ok, err = pcall(WithControlOf, ai, helpers, function()
            ai:ExecuteAbility(token, ability, targets, options)
            ai:WaitForAbilityIdle(60)
        end)
        g_dualTargetingPlans[token.charid] = nil
        if not ok then
            error(err, 0)
        end
    end,
}
