local mod = dmhub.GetModLoading()

--High Elf band AI (Draw Steel Monsters, High Elves).
--
--Malice: Gift From an Accursed Tome (a line that spends a high elf's main
--action, cast by whichever acting high elf catches the most enemies) and In
--Defiance of Time (speed and adjacent free strikes for every high elf this
--round). Chaincast is not automated in the rules data, so the AI never buys it.
--
--High Elf Ordinator: its three villain actions and Summon Elemental. High Elf
--Wyrd: Summon Elemental. High Elf Zephyr: Windwalk (a flying move used to close
--in) and the Sweeping Blade free strike prompt. High Elf Bloodletter: the
--"may hide" prompt Blood Haze raises. Otherworldly Grace / Blessing: taken
--whenever a save-ends effect is on the elf (see the trigger below).
--
--Not handled: Wyrd Warp (raises or lowers a contiguous run of 8 squares; the AI
--has no planner for shaping terrain).

local abilityPause = 0.9
local movementPause = 0.6

local highElfMonsters = {
    "High Elf Bloodletter",
    "High Elf Dawn Mage",
    "High Elf Deathtouch",
    "High Elf Orbweaver",
    "High Elf Ordinator",
    "High Elf Palinode",
    "High Elf Quiver",
    "High Elf Scribe",
    "High Elf Weatherwise",
    "High Elf Wyrd",
    "High Elf Zephyr",
    "Brambleguard",
    "Ceramic Horse",
}

local inDefianceEffect = "e7948297-1906-4281-b852-af81fe2a3b8b"

--Gift From an Accursed Tome's modes, in mode order: the condition each one
--inflicts. Ties go to the later mode (frightened, then weakened).
local giftConditions = {"Slowed", "Weakened", "Frightened"}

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

local function HasTakenTurn(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return false
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue:HasInitiative(initiativeid) and queue:HasHadTurn(initiativeid) == true
end

local function LiveEnemiesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

local function LiveAlliesOf(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= token.charid and other:IsFriend(token) then
            result[#result+1] = other
        end
    end
    return result
end

local function CanSee(token, target)
    return token:GetLineOfSight(target, token.properties:GetPierceWalls()) > 0
end

local function HasCondition(token, name)
    local result = false
    pcall(function() result = token.properties:HasNamedCondition(name) == true end)
    return result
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

--pcall: hero properties raise on a read of the monster-only keywords field.
local function HasKeyword(token, keyword)
    local result = false
    pcall(function() result = token.properties:Keywords()[keyword] == true end)
    return result
end

local function IsHighElf(token)
    return LiveCreature(token) and HasKeyword(token, "High Elf")
end

local function IsMinion(token)
    local result = false
    pcall(function() result = token.properties.minion == true end)
    return result
end

local function NearestEnemyDistance(token)
    local nearest = 999
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        nearest = math.min(nearest, MonsterAI.TargetDistance(token, enemy))
    end
    return nearest
end

local function StrikeTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return 0.1 + (edges or 0)*0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

local function DestroyArea(area)
    if area ~= nil and type(area.Destroy) == "function" then
        pcall(function() area:Destroy() end)
    end
end

local function BuildMapArea(token)
    return dmhub.CalculateShape{
        shape = "map",
        token = token,
    }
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

local function ExecuteAreaAbility(ai, token, ability, area, targets, mode)
    local symbols = {targetArea = area}
    if mode ~= nil then
        symbols.mode = mode
    end
    ai:ExecuteAbility(token, DeepCopy(ability), targets, {
        sleep = abilityPause,
        symbols = symbols,
        targetArea = area,
    })
    DestroyArea(area)
end

local function FindMaliceAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability.name == name and ability.categorization == "Malice" then
            return ability
        end
    end
    return nil
end

local function FindAbility(token, name)
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability.name == name then
            return ability
        end
    end
    return nil
end

--Live creatures this token summoned (Elemental Motes, Soot Crows, ...).
local function LiveSummons(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        local summonerid = nil
        pcall(function() summonerid = other.summonerid end)
        if summonerid == token.charid and LiveCreature(other) then
            result[#result+1] = other
        end
    end
    return result
end

--An empty square within range of the caster for summons to appear on: the one
--whose nearest enemy is closest to idealDistance, then nearest the caster.
local function SummonSquare(token, range, idealDistance)
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local shape = dmhub.CalculateShape{
        shape = "RadiusFromCreature",
        token = token,
        range = range,
        radius = range,
        checklos = true,
    }
    local best = nil
    local bestScore = nil
    for _,loc in ipairs(shape.locations or {}) do
        if #(dmhub.GetTokensAtLoc(loc) or {}) == 0 then
            local nearest = 999
            for _,enemy in ipairs(enemies) do
                nearest = math.min(nearest, enemy:Distance(loc))
            end
            local score = -math.abs(nearest - idealDistance) - token:Distance(loc)*0.01
            if bestScore == nil or score > bestScore then
                best = loc
                bestScore = score
            end
        end
    end
    DestroyArea(shape)
    return best
end

local function QualifiedPrompts(monsterTypes, names)
    local result = {}
    for _,monsterType in ipairs(monsterTypes) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Malice.
--------------------------------------------------------------------------------

--Gift From an Accursed Tome: a 5 x 1 line of enemies. It spends the caster's
--main action, so it is cast by the acting non-minion high elf whose line from
--where it stands holds the most enemies, and only through two or more.
local function GiftPlanFor(ai, actor, ability)
    local candidates = {}
    for _,enemy in ipairs(LiveEnemiesOf(actor)) do
        if MonsterAI.TargetDistance(actor, enemy) <= ability:GetRange(actor.properties) + 1 then
            candidates[#candidates+1] = enemy
        end
    end
    if #candidates == 0 then
        return nil
    end
    local plan = ai:FindBestLinePlan(actor, ability, {
        candidates = candidates,
        logPlan = false,
        scorefn = function(target)
            if target.isObject or target:IsFriend(actor) then
                return 0
            end
            return 1
        end,
    })
    if plan == nil then
        return nil
    end
    local enemies = {}
    for _,targetInfo in ipairs(plan.targets) do
        if LiveCreature(targetInfo.token) and not targetInfo.token:IsFriend(actor) then
            enemies[#enemies+1] = targetInfo.token
        end
    end
    --The mode whose condition the most of them lack.
    local bestMode = 3
    local bestCount = -1
    for mode=3,1,-1 do
        local count = 0
        for _,enemy in ipairs(enemies) do
            if not HasCondition(enemy, giftConditions[mode]) then
                count = count + 1
            end
        end
        if count > bestCount then
            bestMode = mode
            bestCount = count
        end
    end
    return {targetLoc = plan.targetLoc, enemies = #enemies, mode = bestMode}
end

local function BestGiftPlan(ai, context)
    local best = nil
    for _,actor in ipairs(context.actingTokens or {}) do
        if IsHighElf(actor) and not IsMinion(actor) and not actor.playerControlled then
            local actorAbility = FindMaliceAbility(actor, "Gift From an Accursed Tome")
            if actorAbility ~= nil and actorAbility:CanAfford(actor) then
                local plan = GiftPlanFor(ai, actor, actorAbility)
                if plan ~= nil and (best == nil or plan.enemies > best.enemies) then
                    plan.actor = actor
                    best = plan
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "High Elf Malice: Gift From an Accursed Tome",
    monsterGroups = {"High Elf"},
    abilities = {"Gift From an Accursed Tome"},
    description = "Spend 5 Malice and a high elf's main action on a line through two or more enemies.",
    score = function(self, ai, token, ability, context)
        local plan = BestGiftPlan(ai, context)
        if plan == nil or plan.enemies < 2 then
            return nil, "no acting high elf has a line through two enemies"
        end
        return {
            score = math.min(0.9, 0.7 + (plan.enemies - 2)*0.06),
            actor = plan.actor,
            enemies = plan.enemies,
            mode = plan.mode,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = BestGiftPlan(ai, context)
        if plan == nil then
            return
        end
        local actor = plan.actor
        local actorAbility = FindMaliceAbility(actor, "Gift From an Accursed Tome") or ability
        local cast = actorAbility:SwitchModes(plan.mode)
        ai:RunWithTokenControl(actor, function()
            local area = BuildLineArea(actor, cast, plan.targetLoc)
            local targets = TokensInArea(actor, cast, area, {mode = plan.mode})
            ExecuteAreaAbility(ai, actor, cast, area, targets, plan.mode)
        end)
    end,
}

--In Defiance of Time: every high elf gets +4 speed and adjacent free strikes
--until the end of the round, so buy it early in a round when three or more
--high elves have yet to act.
MonsterAI:RegisterMaliceAbility{
    id = "High Elf Malice: In Defiance of Time",
    monsterGroups = {"High Elf"},
    abilities = {"In Defiance of Time"},
    description = "Spend 7 Malice when three or more high elves have yet to act this round.",
    score = function(self, ai, token, ability, context)
        if #(context.enemyTokens or {}) == 0 then
            return nil, "no enemies"
        end
        local yetToAct = 0
        local seen = {}
        local list = {}
        for _,tok in ipairs(context.allyTokens or {}) do
            list[#list+1] = tok
        end
        list[#list+1] = token
        for _,tok in ipairs(list) do
            if not seen[tok.charid] and IsHighElf(tok) and InCombat(tok) then
                seen[tok.charid] = true
                if HasOngoingEffect(tok, inDefianceEffect) then
                    return nil, "already active this round"
                end
                if not HasTakenTurn(tok) then
                    yetToAct = yetToAct + 1
                end
            end
        end
        if yetToAct < 3 then
            return nil, "fewer than three high elves have yet to act"
        end
        return {score = math.min(0.82, 0.66 + (yetToAct - 3)*0.04), yetToAct = yetToAct}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = BuildMapArea(token)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--------------------------------------------------------------------------------
-- Otherworldly Grace / Blessing.
--------------------------------------------------------------------------------

--Turns a save-ends effect into end-of-turn. With more than one such effect the
--rules ask which; the AI's save-ends chooser (MonsterAIPrompts.lua) picks the
--worst one, so the picker dialog never opens.
MonsterAI:RegisterTrigger{
    id = "High Elf: Otherworldly Grace",
    monsters = highElfMonsters,
    abilities = {"Otherworldly Grace", "Otherworldly Blessing"},
    description = "End a save-ends effect at the end of the turn.",
    handler = function(ai, token, triggerInfo)
        if not LiveCreature(token) then
            return {dismiss = true}
        end
        local count = 0
        pcall(function()
            count = #ActivatedAbilitySaveEndsToEotBehavior.GetSaveEndsItems(token.properties)
        end)
        if count >= 1 then
            return {activate = true}
        end
        ai:LogDecision("TRIGGER DECLINED", {
            category = "Triggered Action",
            ability = triggerInfo.abilityName,
            reason = "no save-ends effect to change",
        })
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- High Elf Ordinator: villain actions.
--------------------------------------------------------------------------------

local function AlliesWithin(token, range)
    local result = {}
    for _,ally in ipairs(LiveAlliesOf(token)) do
        if InCombat(ally) and MonsterAI.TargetDistance(token, ally) <= range then
            result[#result+1] = ally
        end
    end
    return result
end

local function HasAnyCondition(token)
    local result = false
    pcall(function()
        result = next(token.properties:try_get("inflictedConditions", {})) ~= nil
    end)
    return result
end

--Fountains Roar: each ally within 10 ends one effect and moves its speed. Worth
--more the more allies it reaches and the more of them are suffering conditions.
MonsterAI:RegisterVillainAction{
    id = "High Elf Ordinator: Fountains Roar, Now Free From The Earth",
    monsters = {"High Elf Ordinator"},
    abilities = {"Fountains Roar, Now Free From The Earth"},
    description = "Free allies within 10 of an effect each and move them, when several benefit.",
    score = function(self, ai, token, ability, context)
        local allies = AlliesWithin(token, ability:GetRange(token.properties))
        if #allies == 0 then
            return nil, "no ally within range"
        end
        local afflicted = 0
        for _,ally in ipairs(allies) do
            if HasAnyCondition(ally) then
                afflicted = afflicted + 1
            end
        end
        if HasAnyCondition(token) then
            afflicted = afflicted + 1
        end
        return {score = math.min(0.95, 0.35 + #allies*0.08 + afflicted*0.12), allies = #allies, afflicted = afflicted}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--And the Sun Forsook Her Children: a 5 cube within 10 of enemies, pulled to its
--centre and slowed by difficult terrain. Centred on the enemy that gathers the
--most enemies.
local function SunForsookPlan(token, ability)
    local range = ability:GetRange(token.properties)
    local pierceWalls = token.properties:GetPierceWalls()
    local best = nil
    local checked = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and not checked[enemy.loc.str]
            and MonsterAI.HasLineOfEffectToSquare(token, enemy.loc, pierceWalls) then
            checked[enemy.loc.str] = true
            local area = BuildCubeArea(token, ability, enemy.loc)
            local targets = TokensInArea(token, ability, area, {})
            DestroyArea(area)
            local count = 0
            for _,targetInfo in ipairs(targets) do
                if LiveCreature(targetInfo.token) and not targetInfo.token:IsFriend(token) then
                    count = count + 1
                end
            end
            if count > 0 and (best == nil or count > best.enemies) then
                best = {center = enemy.loc, enemies = count}
            end
        end
    end
    return best
end

MonsterAI:RegisterVillainAction{
    id = "High Elf Ordinator: And The Sun Forsook Her Children",
    monsters = {"High Elf Ordinator"},
    abilities = {"And The Sun Forsook Her Children"},
    description = "Drop the cube on the enemy that gathers the most enemies within 10.",
    score = function(self, ai, token, ability, context)
        local plan = SunForsookPlan(token, ability)
        if plan == nil then
            return nil, "no enemy within range"
        end
        return {score = math.min(1, 0.4 + plan.enemies*0.15), center = plan.center, enemies = plan.enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = SunForsookPlan(token, ability)
        if plan == nil then
            return
        end
        local area = BuildCubeArea(token, ability, plan.center)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--But We Will Change Her Mind: every ally within 10 (the ordinator too) gets
--Magic free strikes against two targets for the encounter.
MonsterAI:RegisterVillainAction{
    id = "High Elf Ordinator: But We Will Change Her Mind",
    monsters = {"High Elf Ordinator"},
    abilities = {"But We Will Change Her Mind"},
    description = "Upgrade the free strikes of every ally within 10.",
    score = function(self, ai, token, ability, context)
        if #LiveEnemiesOf(token) == 0 then
            return nil, "no enemies"
        end
        local allies = AlliesWithin(token, ability:GetRange(token.properties))
        return {score = math.min(0.95, 0.35 + (#allies + 1)*0.1), allies = #allies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Summon Elemental (Ordinator, Wyrd).
--------------------------------------------------------------------------------

--The Ordinator's Summon Elemental asks a person to place each summon. For the
--AI, cast a copy that auto-places them around a square the AI picks (the From
--the Shadows recipe in shadow-elves.lua).
local function AutoPlacedSummonCopy(ability)
    local copy = DeepCopy(ability)
    copy.behaviors = {}
    for _,behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilitySummonBehavior" then
            local summonBehavior = DeepCopy(behavior)
            summonBehavior.choosePlacement = false
            --Auto-placement reads the target's square.
            summonBehavior.applyto = "targets"
            copy.behaviors[#copy.behaviors+1] = summonBehavior
        else
            copy.behaviors[#copy.behaviors+1] = behavior
        end
    end
    return copy
end

local function LiveOfType(monsterType)
    for _,tok in ipairs(dmhub.allTokens) do
        if LiveCreature(tok) and MonsterType(tok) == monsterType then
            return true
        end
    end
    return false
end

--Ordinator: four Elemental Motes for 2 Malice (mode 1); with Malice to spare
--and none on the map, a winded brambleguard for 5 (mode 4), which blocks the
--enemies' line of effect. Used while fewer than four of its summons are alive.
MonsterAI:RegisterMove{
    id = "High Elf Ordinator: Summon Elemental",
    category = "Maneuvers",
    monsters = {"High Elf Ordinator"},
    abilities = {"Summon Elemental"},
    description = "Spend Malice to summon elementals near the enemies while fewer than four of its summons live.",
    score = function(self, ai, token, ability)
        if #LiveSummons(token) >= 4 then
            return nil, "four or more of its summons are still alive"
        end
        local range = ability:GetRange(token.properties)
        if NearestEnemyDistance(token) > range + 5 then
            return nil, "no enemy near enough"
        end
        local mode = 1
        if Malice() >= 8 and not LiveOfType("Brambleguard") and ability:CanAfford(token, {mode = 4})
            and ability:ModeAvailableForTarget(token, nil, 4) then
            mode = 4
        end
        if not ability:CanAfford(token, {mode = mode}) then
            return nil, "cannot afford the summon"
        end
        return {score = 0.78, mode = mode}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local loc = SummonSquare(token, ability:GetRange(token.properties), 2)
        if loc == nil then
            return
        end
        local mode = scoringInfo.mode or 1
        ai:ExecuteAbility(token, AutoPlacedSummonCopy(ability), {{loc = loc}}, {
            sleep = abilityPause,
            symbols = {mode = mode},
        })
    end,
}

--Wyrd: two Elemental Motes (mode 1) on an empty square within 5, while fewer
--than two of its summons are alive.
MonsterAI:RegisterMove{
    id = "High Elf Wyrd: Summon Elemental",
    category = "Maneuvers",
    monsters = {"High Elf Wyrd"},
    abilities = {"Summon Elemental"},
    description = "Spend 2 Malice to summon two elemental motes near the enemies while fewer than two of its summons live.",
    score = function(self, ai, token, ability)
        if #LiveSummons(token) >= 2 then
            return nil, "two or more of its summons are still alive"
        end
        if not ability:CanAfford(token, {mode = 1}) then
            return nil, "cannot afford the summon"
        end
        local range = ability:GetRange(token.properties)
        if NearestEnemyDistance(token) > range + 5 then
            return nil, "no enemy near enough"
        end
        return {score = 0.76}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local loc = SummonSquare(token, ability:GetRange(token.properties), 2)
        if loc == nil then
            return
        end
        ai:ExecuteAbility(token, ability:SwitchModes(1), {{loc = loc}}, {
            sleep = abilityPause,
            symbols = {mode = 1},
        })
    end,
}

--------------------------------------------------------------------------------
-- High Elf Zephyr.
--------------------------------------------------------------------------------

--Windwalk (maneuver): fly up to speed, prone if it ends off the ground. Used as
--extra movement when no enemy is in reach of Sweeping Blade this turn: fly to
--the walkable (so grounded) square closest to an enemy, then the normal move and
--strike follow.
local function WindwalkPlan(ai, token)
    local sweep = FindAbility(token, "Sweeping Blade")
    if sweep == nil then
        return nil, "no Sweeping Blade"
    end
    local loc, value = ai:FindBestMoveToUseStrike(token, sweep, StrikeTargetScore)
    if loc ~= nil and (value == nil or value > 0) then
        return nil, "an enemy is already in reach"
    end
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil, "no enemies"
    end
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    local reach = sweep:GetRange(token.properties)
    local here = NearestEnemyDistance(token)
    if here > speed*2 + reach + 2 then
        return nil, "no enemy within two moves"
    end
    local best = nil
    for _,info in pairs(token:CalculatePathfindingArea(speed*10, {}) or {}) do
        local nearest = 999
        for _,enemy in ipairs(enemies) do
            nearest = math.min(nearest, ai:TargetDistanceFromLoc(token, enemy, info.loc) or 999)
        end
        if nearest > 1 and nearest < here
            and (best == nil or nearest < best.nearest or (nearest == best.nearest and (info.cost or 0) < best.cost)) then
            best = {loc = info.loc, nearest = nearest, cost = info.cost or 0}
        end
    end
    if best == nil then
        return nil, "no square closer to the enemies"
    end
    return best
end

MonsterAI:RegisterMove{
    id = "High Elf Zephyr: Windwalk",
    category = "Maneuvers",
    monsters = {"High Elf Zephyr"},
    abilities = {"Windwalk"},
    description = "Fly toward the enemies when none is in reach of Sweeping Blade this turn.",
    score = function(self, ai, token, ability)
        local plan, reason = WindwalkPlan(ai, token)
        if plan == nil then
            return nil, reason
        end
        return {score = 0.6, loc = plan.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = {{loc = scoringInfo.loc}},
            sleep = movementPause,
            abilityName = "Move Speed",
        }
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--Sweeping Blade's tier 3 free strike: an enemy next to the struck target (the
--range is measured from the target), other than the target. Prefer one the
--zephyr can reach, then one that falls prone with the target (both A<2).
MonsterAI:RegisterPrompt{
    id = "High Elf Zephyr: Sweeping Blade Free Strike",
    prompts = {"High Elf Zephyr:Sweeping Blade Free Strike"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        local source = abilityClone:GetRangeSource(casterToken)
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local best = nil
        local bestScore = nil
        for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
            if MonsterAI.TargetDistance(source, enemy) <= range
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols or {}) then
                local score = StrikeTargetScore(enemy, 0)
                if MonsterAI.TargetDistance(casterToken, enemy) <= 1 then
                    score = score + 2
                end
                local agility = 9
                pcall(function() agility = enemy.properties:GetAttribute("agl"):Value() end)
                local primary = tonumber(symbols ~= nil and symbols.primaryagility or nil)
                if agility < 2 and primary ~= nil and primary < 2 then
                    score = score + 0.5
                end
                if bestScore == nil or score > bestScore then
                    best = enemy
                    bestScore = score
                end
            end
        end
        if best == nil then
            return {decline = true, reason = "no other enemy next to the target"}
        end
        return {targets = {{token = best}}}
    end,
}

--------------------------------------------------------------------------------
-- High Elf Bloodletter.
--------------------------------------------------------------------------------

--Blood Haze's hide applies Hidden with no check beyond concealment; also need
--no enemy adjacent, as the rules for hiding do.
MonsterAI:RegisterPrompt{
    id = "High Elf Bloodletter: Caster May Hide",
    prompts = QualifiedPrompts({"High Elf Bloodletter"}, {"Caster May Hide"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        if MonsterAI.ActorIsHidden(casterToken) then
            return {decline = true, reason = "already hidden"}
        end
        for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
            if MonsterAI.TargetDistance(casterToken, enemy) <= 1 then
                return {decline = true, reason = "an enemy is adjacent"}
            end
        end
        local concealed = false
        pcall(function()
            local c = casterToken.properties
            concealed = c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
        end)
        if not concealed then
            return {decline = true, reason = "no concealment"}
        end
        return {targets = {{token = casterToken}}}
    end,
}
