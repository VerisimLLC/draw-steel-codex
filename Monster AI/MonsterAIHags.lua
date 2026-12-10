local mod = dmhub.GetModLoading()

--Hag band AI (Draw Steel Monsters, Hags): the Hag group's Malice features and
--the Wode Hag (level 3 solo).
--
--Malice: Casting Curses and Bodies (free burst push), Hag Wyrd (a line that
--spends the hag's main action, so only for three or more enemies) and House
--Call (the hut, once per encounter). Solo Action keeps the shared generic
--registration in MonsterAIMonsters.lua.
--
--The Wode Hag: its three villain actions, Shapeshifter's 5 Malice size 2 form
--(and Return to Original Form), the "may hide" prompt Shapeshifter raises, the
--forced-movement prompts its abilities invoke, and the Malice-costing Turned
--Upside Down trigger.

local abilityPause = 0.9

local hagMonsters = {"Wode Hag"}

local shapeshifterSize1Effect = "4f835472-60a6-4be5-9c4f-4ea86752ec28"
local shapeshifterSize2Effect = "7c3e5a1d-9b42-4f8e-a6d1-2e8f4c0b9a57"
local pastryEffect = "1e2bde2c-9ec6-4eee-8667-bc08086ff396"

--------------------------------------------------------------------------------
-- Shared helpers.
--------------------------------------------------------------------------------

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject
        and token.properties ~= nil and not token.properties:IsDead()
end

local function MonsterType(token)
    if token == nil or token.properties == nil then
        return ""
    end
    return MonsterAI.AIMonsterType(token.properties)
end

local function Malice()
    return CharacterResource.GetMalice() or 0
end

local function InCombat(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
end

--Read from the board so it works outside the AI's own turn (prompts, triggers).
local function LiveEnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

local function CanSee(token, target)
    return token:GetLineOfSight(target, token.properties:GetPierceWalls()) > 0
end

local function HasOngoingEffect(token, effectid)
    local result = false
    pcall(function()
        for _,effect in ipairs(token.properties:ActiveOngoingEffects()) do
            if effect.ongoingEffectid == effectid then
                result = true
                return
            end
        end
    end)
    return result
end

local function Agility(token)
    local value = 0
    local ok = pcall(function() value = token.properties:GetAttribute("agl"):Value() end)
    if not ok then
        pcall(function() value = token.properties:GetAttribute("agl"):Modifier() end)
    end
    return value or 0
end

local function EnemiesWithin(token, range, needSight)
    local result = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and (not needSight or CanSee(token, enemy)) then
            result[#result+1] = enemy
        end
    end
    return result
end

local function NearestEnemyDistance(token)
    local nearest = 999
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        nearest = math.min(nearest, MonsterAI.TargetDistance(token, enemy))
    end
    return nearest
end

local function DestroyArea(area)
    if area ~= nil and type(area.Destroy) == "function" then
        pcall(function() area:Destroy() end)
    end
end

--Squares within radius of the creature it can see (a "within N" placement).
local function SquaresAround(token, radius)
    local shape = dmhub.CalculateShape{
        shape = "RadiusFromCreature",
        token = token,
        range = radius,
        radius = radius,
        checklos = true,
    }
    local result = {}
    for _,loc in ipairs(shape.locations or {}) do
        result[#result+1] = loc
    end
    DestroyArea(shape)
    return result
end

local function LocIsEmpty(loc)
    return #(dmhub.GetTokensAtLoc(loc) or {}) == 0
end

local function BuildCubeArea(token, ability, center)
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(center),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        checklos = true,
        altitude = center.withGroundAltitude.altitude * dmhub.unitsPerSquare,
    }
end

local function BuildLineArea(token, ability, targetLoc)
    return dmhub.CalculateShape{
        shape = "line",
        targetPoint = token:PosAtLoc(targetLoc),
        token = token,
        range = ability:GetRange(token.properties),
        radius = ability:GetRadius(token.properties),
        checklos = true,
        altitude = token.loc.altitude * dmhub.unitsPerSquare,
    }
end

local function TokensInArea(casterToken, ability, area, symbols)
    local result = {}
    symbols = symbols or {}
    symbols.targetArea = area
    for _,target in pairs(dmhub.tokenInfo.TokensInShape(area)) do
        if target.valid and ability:TargetPassesFilter(casterToken, target, symbols) then
            result[#result+1] = {token = target}
        end
    end
    return result
end

local function CountByAllegiance(casterToken, targets)
    local enemies = 0
    local allies = 0
    for _,targetInfo in ipairs(targets or {}) do
        local target = targetInfo.token
        if LiveCreature(target) and target.charid ~= casterToken.charid then
            if target:IsFriend(casterToken) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

local function ExecuteAreaAbility(ai, token, ability, area, targets)
    ai:ExecuteAbility(token, DeepCopy(ability), targets, {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    })
    DestroyArea(area)
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(hagMonsters) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Malice (Hag group).
--------------------------------------------------------------------------------

--Casting Curses and Bodies: no action, so it is pure tempo. Worth 3 Malice
--when it shoves two or more enemies out of the hag's face.
MonsterAI:RegisterMaliceAbility{
    id = "Hag Malice: Casting Curses and Bodies",
    monsterGroups = {"Hag"},
    abilities = {"Casting Curses and Bodies"},
    description = "Spend 3 Malice to push every enemy within 2 when two or more are that close.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local count = 0
        for _,enemy in ipairs(EnemiesWithin(token, range, true)) do
            if ability:TargetPassesFilter(token, enemy, {}) then
                count = count + 1
            end
        end
        if count < 2 then
            return nil, "fewer than two enemies within reach of the push"
        end
        return {score = math.min(0.85, 0.68 + (count - 2)*0.05), enemies = count}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--Hag Wyrd costs the hag's main action, and Corrosive Claws already hits two
--targets harder, so the line is only worth it through three or more enemies.
local function HagWyrdPlan(ai, token, ability)
    local candidates = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= ability:GetRange(token.properties) + 1 then
            candidates[#candidates+1] = enemy
        end
    end
    if #candidates == 0 then
        return nil
    end
    local plan = ai:FindBestLinePlan(token, ability, {
        candidates = candidates,
        logPlan = false,
        scorefn = function(target)
            if target.isObject then
                return 0
            end
            return cond(target:IsFriend(token), -3, 1)
        end,
    })
    if plan == nil then
        return nil
    end
    local enemies, allies = CountByAllegiance(token, plan.targets)
    return {targetLoc = plan.targetLoc, enemies = enemies, allies = allies}
end

MonsterAI:RegisterMaliceAbility{
    id = "Hag Malice: Hag Wyrd",
    monsterGroups = {"Hag"},
    abilities = {"Hag Wyrd"},
    description = "Spend 5 Malice and the main action on a fire line through three or more enemies and no allies.",
    score = function(self, ai, token, ability, context)
        local plan = HagWyrdPlan(ai, token, ability)
        if plan == nil or plan.enemies < 3 or plan.allies > 0 then
            return nil, "no line holds three enemies and no allies"
        end
        return {score = math.min(0.9, 0.7 + (plan.enemies - 3)*0.06), targetLoc = plan.targetLoc, enemies = plan.enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = HagWyrdPlan(ai, token, ability) or scoringInfo
        local area = BuildLineArea(token, ability, plan.targetLoc)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--House Call: the hut comes once ("if it isn't already there"), so at most once
--per encounter, keyed by initiative queue guid.
local g_houseCallUsed = {}

local function HutOnMap()
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.properties ~= nil and MonsterType(tok) == "Hag Hut" then
            return true
        end
    end
    return false
end

--An empty square within range, as close to the enemies as possible, so the hut
--lands in their way. The summon fits the size 4 hut around it.
local function HouseCallSquare(token, range)
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local best = nil
    local bestScore = nil
    for _,loc in ipairs(SquaresAround(token, range)) do
        if LocIsEmpty(loc) then
            local total = 0
            for _,enemy in ipairs(enemies) do
                total = total + enemy:Distance(loc)
            end
            local score = -total/#enemies
            if bestScore == nil or score > bestScore then
                best = loc
                bestScore = score
            end
        end
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "Hag Malice: House Call",
    monsterGroups = {"Hag"},
    abilities = {"House Call"},
    description = "Spend 10 Malice once per encounter to bring the hut into the fight next to the enemies.",
    score = function(self, ai, token, ability, context)
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden and g_houseCallUsed[q.guid] then
            return nil, "the hut has already been called this encounter"
        end
        if HutOnMap() then
            return nil, "the hut is already on the map"
        end
        if #EnemiesWithin(token, ability:GetRange(token.properties) + 2, false) < 2 then
            return nil, "fewer than two enemies near enough for the hut"
        end
        return {score = 0.66}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local loc = HouseCallSquare(token, ability:GetRange(token.properties))
        if loc == nil then
            return
        end
        ai:ExecuteAbility(token, ability, {{loc = loc}}, {sleep = abilityPause})
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            g_houseCallUsed[q.guid] = true
        end
    end,
}

--------------------------------------------------------------------------------
-- Wode Hag: prompts.
--------------------------------------------------------------------------------

--Shapeshifter: the hag may become hidden only if no enemy has line of effect
--to it. The standard "Caster May Hide" applies Hidden with no check, so the AI
--checks for the rules here.
local function HagMayHide(casterToken)
    for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
        if MonsterAI.TargetDistance(casterToken, enemy) <= 1 then
            return false
        end
        if enemy:GetLineOfSight(casterToken, enemy.properties:GetPierceWalls()) > 0 then
            return false
        end
    end
    return true
end

MonsterAI:RegisterPrompt{
    id = "Wode Hag: Caster May Hide",
    prompts = QualifiedPrompts({"Caster May Hide"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        if MonsterAI.ActorIsHidden(casterToken) then
            return {decline = true, reason = "already hidden"}
        end
        if not HagMayHide(casterToken) then
            return {decline = true, reason = "an enemy has line of effect to the hag"}
        end
        return {targets = {{token = casterToken}}}
    end,
}

--The hag's pushes and slides (Casting Curses and Bodies, Predator's Alacrity,
--Turned Upside Down) use the standard forced-movement abilities, whose names the
--generic handler does not cover. Hand them to it, looked up when the prompt
--comes up so the registration order of the files does not matter.
local function DelegateForcedMovement(genericName)
    return function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local generic = MonsterAI.prompts[genericName]
        if generic == nil then
            return nil
        end
        return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
    end
end

MonsterAI:RegisterPrompt{
    id = "Wode Hag: Forced Movement: Push",
    prompts = QualifiedPrompts({"Forced Movement: Push"}),
    handler = DelegateForcedMovement("Push!"),
}

MonsterAI:RegisterPrompt{
    id = "Wode Hag: Forced Movement: Slide",
    prompts = QualifiedPrompts({"Forced Movement: Slide", "Forced Movement: Vertical Slide"}),
    handler = DelegateForcedMovement("Slide!"),
}

--------------------------------------------------------------------------------
-- Wode Hag: triggers.
--------------------------------------------------------------------------------

--Turned Upside Down costs 2 Malice; the generic policy never pays Malice for a
--trigger. A solo's triggered action is worth it whenever the Malice is there.
MonsterAI:RegisterTrigger{
    id = "Wode Hag: Turned Upside Down",
    monsters = hagMonsters,
    abilities = {"Turned Upside Down"},
    triggers = {"Turned Upside Down"},
    description = "Spend 2 Malice to slide a creature that targets the hag with a melee strike.",
    handler = function(ai, token, triggerInfo)
        if LiveCreature(token) and Malice() >= 2 then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- Wode Hag: moves.
--------------------------------------------------------------------------------

--Shapeshifter's 5 Malice size 2 form gives the hag's melee abilities +1
--distance and +4 damage for the rest of the fight. Take it before striking,
--when an enemy is within reach this turn. The size 1 form (hide, no combat
--benefit) is left to a Director.
MonsterAI:RegisterMove{
    id = "Wode Hag: Shapeshifter (Size 2)",
    category = "Maneuvers",
    monsters = hagMonsters,
    abilities = {"Shapeshifter "},
    description = "Spend 5 Malice on the size 2 form (+1 melee distance, +4 melee damage) before striking.",
    score = function(self, ai, token, ability)
        if HasOngoingEffect(token, shapeshifterSize2Effect) then
            return nil, "already in the size 2 form"
        end
        if not ability:CanAfford(token, {mode = 2}) then
            return nil, "cannot afford the 5 Malice form"
        end
        local speed = 5
        pcall(function() speed = token.properties:CurrentMovementSpeed() end)
        if NearestEnemyDistance(token) > speed + 2 then
            return nil, "no enemy within reach this turn"
        end
        --Above a synthesized strike (at most 0.94), so the form comes first.
        return {score = 0.97}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability:SwitchModes(2), {{token = token}}, {
            sleep = abilityPause,
            symbols = {mode = 2},
        })
    end,
}

--Return to Original Form (free maneuver): the size 1 form fights at the hag's
--normal reach but loses its size, so drop it once an enemy is close enough to
--fight. The size 2 form is kept: it is strictly better in melee.
MonsterAI:RegisterMove{
    id = "Wode Hag: Return to Original Form",
    category = "Maneuvers",
    monsters = hagMonsters,
    abilities = {"Return to Original Form"},
    description = "End the size 1 form once an enemy is within reach of a move and a strike.",
    score = function(self, ai, token, ability)
        if not HasOngoingEffect(token, shapeshifterSize1Effect) then
            return nil, "not in the size 1 form"
        end
        local speed = 5
        pcall(function() speed = token.properties:CurrentMovementSpeed() end)
        if NearestEnemyDistance(token) > speed + 1 then
            return nil, "no enemy close enough to fight"
        end
        return {score = 0.98}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Wode Hag: villain actions.
--------------------------------------------------------------------------------

--Snackies for Sweeties: a pastry on each creature within 5 with Agility under 2,
--exploding at the end of the round. The ability names no allegiance, so the AI
--hands it only enemies.
local function SnackiesTargets(token, ability)
    local all = {}
    local fragile = 0
    for _,enemy in ipairs(EnemiesWithin(token, ability:GetRange(token.properties), true)) do
        if ability:TargetPassesFilter(token, enemy, {}) then
            all[#all+1] = {token = enemy}
            if Agility(enemy) < 2 and not HasOngoingEffect(enemy, pastryEffect) then
                fragile = fragile + 1
            end
        end
    end
    return all, fragile
end

MonsterAI:RegisterVillainAction{
    id = "Wode Hag: Snackies for Sweeties",
    monsters = hagMonsters,
    abilities = {"Snackies for Sweeties"},
    description = "Attach pastries to every enemy within 5 with Agility under 2.",
    score = function(self, ai, token, ability, context)
        local _, fragile = SnackiesTargets(token, ability)
        if fragile == 0 then
            return nil, "no enemy within 5 has Agility under 2"
        end
        return {score = math.min(1, 0.35 + fragile*0.2), pastries = fragile}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local targets = SnackiesTargets(token, ability)
        if #targets == 0 then
            return
        end
        --A burst keeps one target when handed a list; the override keeps them all.
        ai:ExecuteAbility(token, ability, targets, {
            sleep = abilityPause,
            symbols = {numtargetsoverride = #targets},
        })
    end,
}

--Predator's Alacrity: shift, Corrosive Claws every enemy within 1, push them,
--shift again. Plan the first shift onto the square next to the most enemies;
--the generic shift handles the second one.
local function AlacrityPlan(ai, token)
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local paths = token:CalculatePathfindingArea(speed*10, {"shift"})
    local best = nil
    local function Consider(loc, cost)
        local count = 0
        for _,enemy in ipairs(enemies) do
            local d = ai:TargetDistanceFromLoc(token, enemy, loc)
            if d ~= nil and d <= 1 then
                count = count + 1
            end
        end
        if count > 0 and (best == nil or count > best.count or (count == best.count and cost < best.cost)) then
            best = {loc = loc, count = count, cost = cost}
        end
    end
    Consider(token.loc, 0)
    for _,info in pairs(paths or {}) do
        Consider(info.loc, info.cost or 0)
    end
    return best
end

MonsterAI:RegisterVillainAction{
    id = "Wode Hag: Predator's Alacrity",
    monsters = hagMonsters,
    abilities = {"Predator's Alacrity"},
    description = "Shift next to the most enemies, claw and push each of them, then shift away.",
    score = function(self, ai, token, ability, context)
        local plan = AlacrityPlan(ai, token)
        if plan == nil then
            return nil, "no enemy within a shift of the hag"
        end
        return {score = math.min(1, 0.45 + plan.count*0.18), enemies = plan.count}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = AlacrityPlan(ai, token)
        if plan ~= nil then
            MonsterAI.plannedShiftDestinations[token.charid] = plan.loc
        end
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
        MonsterAI.plannedShiftDestinations[token.charid] = nil
    end,
}

--Open the Oven: a 5 cube within 1 that hits everyone inside (allies too) and
--makes them take 5 more damage from the hag for the rest of the encounter.
--Centres are the squares within 1 of the hag, which are always legal.
local function OvenPlan(token, ability)
    local best = nil
    for _,center in ipairs(SquaresAround(token, ability:GetRange(token.properties))) do
        local area = BuildCubeArea(token, ability, center)
        local targets = TokensInArea(token, ability, area, {})
        local enemies, allies = CountByAllegiance(token, targets)
        DestroyArea(area)
        local value = enemies - allies*1.5
        if enemies > 0 and (best == nil or value > best.value) then
            best = {center = center, enemies = enemies, allies = allies, value = value}
        end
    end
    return best
end

MonsterAI:RegisterVillainAction{
    id = "Wode Hag: Open the Oven",
    monsters = hagMonsters,
    abilities = {"Open the Oven"},
    description = "Burn the cube next to the hag that holds the most enemies and fewest allies.",
    score = function(self, ai, token, ability, context)
        local plan = OvenPlan(token, ability)
        if plan == nil or plan.value <= 0 then
            return nil, "no cube holds more enemies than allies"
        end
        return {score = math.min(1, 0.4 + plan.value*0.15), center = plan.center, enemies = plan.enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = OvenPlan(token, ability)
        if plan == nil then
            return
        end
        local area = BuildCubeArea(token, ability, plan.center)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}
