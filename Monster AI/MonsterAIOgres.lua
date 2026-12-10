local mod = dmhub.GetModLoading()

--------------------------------------------------------------------------------
-- Ogre band: Malice (Shockwave, Bully, Rampage), the juggernauts'
-- Hrraaaaaagh! trigger, and the Ogre Juggernaut's Earth-Breaking Jump.
--------------------------------------------------------------------------------

local ogreGroup = {"Ogre"}
local ogreMonsters = {"Ogre Goon", "Ogre Juggernaut", "Ogre Blue Blood", "Ogre Royal", "Ogre Tantrum"}

local abilityPause = 0.6
local movementPause = 0.5

-- Rampage's ongoing effect (damage immunity 5, extra damage) lasts to the end
-- of the round; casting it twice in a round is wasted Malice.
local rampageEffectId = "12798e7a-3f18-447a-983e-e54b5f692ef0"

local function LiveCreature(token)
    return token ~= nil and token.valid and not token.isObject
        and token.properties ~= nil and not token.properties:IsDead()
end

local function LocKey(loc)
    return loc.xyfloorOnly.str
end

local function HasOngoingEffect(token, effectid)
    local effects = nil
    pcall(function()
        effects = token.properties:ActiveOngoingEffects()
    end)
    for _,effect in ipairs(effects or {}) do
        if effect.ongoingEffectid == effectid then
            return true
        end
    end
    return false
end

local function CanSee(token, target)
    return token:GetLineOfSight(target, token.properties:GetPierceWalls()) > 0
end

-- True when the creature is part of the running combat (not a prop or a bystander).
local function InCombat(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
end

-- Live creatures hostile to this one, read from the map so it also works out of turn.
local function HostileCreatures(token)
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and not other:IsFriend(token) and InCombat(other) then
            result[#result+1] = other
        end
    end
    return result
end

-- The creature still has its turn to come this round (or is taking it now).
local function StillToActThisRound(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    if initiativeid == nil then
        return false
    end
    if initiativeid == queue:CurrentInitiativeId() then
        return true
    end
    local entry = queue.entries[initiativeid]
    return entry ~= nil and (tonumber(entry.round) or 0) <= queue.round
end

-- Reach of the creature's melee free strike.
local function MeleeReach(token)
    local reach = 1
    for _,ability in ipairs(token.properties:GetActivatedAbilities()) do
        if ability.name == "Melee Free Strike" then
            reach = math.max(reach, ability:GetRange(token.properties))
        end
    end
    return reach
end

-- True when nothing but objects stands where the token would land.
local function LandingIsFree(token, loc, reserved)
    if loc == nil or not loc.valid then
        return false
    end
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        if reserved ~= nil and reserved[LocKey(occupied)] then
            return false
        end
        for _,other in ipairs(dmhub.GetTokensAtLoc(occupied) or {}) do
            if other.valid and other.charid ~= token.charid and not other.isObject then
                return false
            end
        end
    end
    return true
end

local function ReserveLanding(token, loc, reserved)
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        reserved[LocKey(occupied)] = true
    end
end

local function TargetValue(target)
    return 1 + MonsterAI.TargetStaminaBias(target)
end

-- Runs fn while the AI also answers prompts for each of these creatures.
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
        error(err)
    end
end

-- Casts a targetType "map" group ability at these creatures.
local function ExecuteMapAbility(ai, caster, ability, targetTokens)
    local area = dmhub.CalculateShape{
        shape = "map",
        token = caster,
    }
    local targets = {}
    for _,target in ipairs(targetTokens) do
        if LiveCreature(target) then
            targets[#targets+1] = {token = target}
        end
    end
    ai:ExecuteAbility(caster, DeepCopy(ability), targets, {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    })
end

-- The ogres a "map" Malice feature with an ogre-only filter reaches.
local function OgresForMapAbility(caster, ability)
    local area = dmhub.CalculateShape{
        shape = "map",
        token = caster,
    }
    local symbols = {targetArea = area}
    local result = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other:IsFriend(caster) and InCombat(other)
            and ability:TargetPassesFilter(caster, other, symbols) then
            result[#result+1] = other
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Shockwave: the acting ogre hops and every creature within 3 smaller than it
-- is hurt and thrown, allies included.
--------------------------------------------------------------------------------

-- Each ally caught costs this much of the score (5 damage and a vertical push).
local shockwaveAllyPenalty = 0.2

MonsterAI:RegisterMaliceAbility{
    id = "Ogre Malice: Shockwave",
    monsterGroups = ogreGroup,
    abilities = {"Shockwave"},
    description = "Spend 3 Malice on Shockwave when at least two enemies are within 3 of the acting ogre; each ally caught lowers the score.",
    score = function(self, ai, token, ability, context)
        local range = ability:GetRange(token.properties)
        local enemies, allies = 0, 0
        for _,other in ipairs(dmhub.allTokens) do
            if LiveCreature(other) and other.charid ~= token.charid and InCombat(other)
                and MonsterAI.TargetDistance(token, other) <= range
                and ability:TargetPassesFilter(token, other, {}) then
                if other:IsFriend(token) then
                    allies = allies + 1
                else
                    enemies = enemies + 1
                end
            end
        end
        if enemies < 2 then
            return nil, string.format("only %d enemies within %d", enemies, range)
        end
        return {
            score = math.min(0.95, 0.72 + (enemies - 2)*0.08 - allies*shockwaveAllyPenalty),
            enemies = enemies,
            allies = allies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Bully: every ogre shifts up to its speed and makes a free strike. The ogres
-- gang up: all of them shift next to one chosen enemy and strike it.
--------------------------------------------------------------------------------

-- While a Bully is resolving: the chosen enemy, and the ogres taking part.
local g_bully = nil

-- For one ogre, the cheapest free square within its speed (as a shift) from
-- which its melee free strike reaches the enemy. {loc = token.loc} when it
-- already does.
local function BullyApproach(ai, ogre, enemy, reserved)
    local reach = MeleeReach(ogre)
    if MonsterAI.TargetDistance(ogre, enemy) <= reach then
        return {loc = ogre.loc, cost = 0}
    end
    local speed = ogre.properties:CurrentMovementSpeed() or 0
    if speed <= 0 then
        return nil
    end
    local best = nil
    for _,info in pairs(ogre:CalculatePathfindingArea(speed*10, {"shift"}) or {}) do
        local loc = info.loc
        if loc ~= nil and LandingIsFree(ogre, loc, reserved) then
            local distance = ai:TargetDistanceFromLoc(ogre, enemy, loc)
            if distance ~= nil and distance <= reach and (best == nil or (info.cost or 0) < best.cost) then
                best = {loc = loc, cost = info.cost or 0}
            end
        end
    end
    return best
end

-- The enemy the most ogres can reach, and where each of them goes.
local function BullyPlan(ai, caster, ability)
    local ogres = OgresForMapAbility(caster, ability)
    local best = nil
    for _,enemy in ipairs(HostileCreatures(caster)) do
        local reserved = {}
        local moves = {}
        local count = 0
        for _,ogre in ipairs(ogres) do
            local approach = BullyApproach(ai, ogre, enemy, reserved)
            if approach ~= nil then
                ReserveLanding(ogre, approach.loc, reserved)
                moves[ogre.charid] = approach.loc
                count = count + 1
            end
        end
        local value = count + TargetValue(enemy)*0.1
        if count > 0 and (best == nil or value > best.value) then
            best = {enemy = enemy, moves = moves, count = count, ogres = ogres, value = value}
        end
    end
    return best
end

MonsterAI:RegisterMaliceAbility{
    id = "Ogre Malice: Bully",
    monsterGroups = ogreGroup,
    abilities = {"Bully"},
    description = "Spend 5 Malice on Bully when two or more ogres can shift next to the same enemy; they all shift to it and free strike it.",
    score = function(self, ai, token, ability, context)
        local plan = BullyPlan(ai, token, ability)
        if plan == nil or plan.count < 2 then
            return nil, "fewer than two ogres can reach the same enemy"
        end
        return {score = math.min(0.92, 0.7 + (plan.count - 2)*0.1), ogres = plan.count}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local plan = BullyPlan(ai, token, ability)
        if plan == nil then
            return
        end
        -- The generic Shift prompt takes these squares. An ogre with no route
        -- to the chosen enemy stays where it is rather than wandering off.
        for _,ogre in ipairs(plan.ogres) do
            MonsterAI.plannedShiftDestinations[ogre.charid] = plan.moves[ogre.charid] or ogre.loc
        end
        g_bully = {enemy = plan.enemy}
        local ok, err = pcall(WithControlOf, ai, plan.ogres, function()
            ExecuteMapAbility(ai, token, ability, plan.ogres)
            ai:WaitForAbilityIdle(60)
        end)
        g_bully = nil
        for _,ogre in ipairs(plan.ogres) do
            MonsterAI.plannedShiftDestinations[ogre.charid] = nil
        end
        if not ok then
            error(err)
        end
    end,
}

-- Bully's free strike goes to the chosen enemy when it is in reach, else to
-- the shared free strike chooser's pick.
local function BullyFreeStrikePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if casterToken.playerControlled then
        return nil
    end
    local focus = g_bully ~= nil and g_bully.enemy or nil
    if LiveCreature(focus) then
        for _,strike in ipairs(abilityClone:SynthesizeAbilities(casterToken.properties) or {}) do
            if strike.targetType == "target"
                and MonsterAI.TargetDistance(strike:GetRangeSource(casterToken), focus) <= strike:GetRange(casterToken.properties)
                and strike:TargetPassesFilter(casterToken, focus, symbols or {}) and CanSee(casterToken, focus) then
                return {abilityOverride = strike, targets = {{token = focus}}}
            end
        end
    end
    local generic = MonsterAI.prompts["Free Strike"]
    local result = nil
    if generic ~= nil then
        result = generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
    end
    return result or {targets = {}}
end

local bullyPromptNames = {}
for _,monsterType in ipairs(ogreMonsters) do
    bullyPromptNames[#bullyPromptNames+1] = monsterType .. ":Make Free Strike"
end

MonsterAI:RegisterPrompt{
    id = "Ogre: Make Free Strike",
    prompts = bullyPromptNames,
    handler = BullyFreeStrikePrompt,
}

--------------------------------------------------------------------------------
-- Rampage: every ogre gets damage immunity and extra damage to the end of the
-- round. Worth it when several ogres still attack this round.
--------------------------------------------------------------------------------

MonsterAI:RegisterMaliceAbility{
    id = "Ogre Malice: Rampage",
    monsterGroups = ogreGroup,
    abilities = {"Rampage"},
    description = "Spend 7 Malice on Rampage when two or more ogres still to act this round can reach an enemy; never twice in a round.",
    score = function(self, ai, token, ability, context)
        local ogres = OgresForMapAbility(token, ability)
        local attackers = 0
        for _,ogre in ipairs(ogres) do
            if HasOngoingEffect(ogre, rampageEffectId) then
                return nil, "Rampage is already running this round"
            end
            if StillToActThisRound(ogre) then
                local reach = (ogre.properties:CurrentMovementSpeed() or 0) + MeleeReach(ogre)
                for _,enemy in ipairs(context.enemyTokens or {}) do
                    if LiveCreature(enemy) and MonsterAI.TargetDistance(ogre, enemy) <= reach then
                        attackers = attackers + 1
                        break
                    end
                end
            end
        end
        if attackers < 2 then
            return nil, string.format("only %d ogres can still attack this round", attackers)
        end
        return {score = math.min(0.9, 0.5 + attackers*0.12), attackers = attackers}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability, OgresForMapAbility(token, ability))
    end,
}

--------------------------------------------------------------------------------
-- Hrraaaaaagh!: when hurt, spend 1 Malice to move up to speed and free strike.
-- The move and strike prompts are answered by the shared handlers.
--------------------------------------------------------------------------------

-- Worth the Malice only when an enemy is within this many squares beyond the
-- juggernaut's speed and melee reach.
local hrraaaghSlack = 0

local function HrraaaghWorthIt(token)
    if (CharacterResource.GetMalice() or 0) < 1 then
        return false
    end
    local reach = (token.properties:CurrentMovementSpeed() or 0) + MeleeReach(token) + hrraaaghSlack
    for _,enemy in ipairs(HostileCreatures(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= reach then
            return true
        end
    end
    return false
end

MonsterAI:RegisterTrigger{
    id = "Ogre Juggernaut: Hrraaaaaagh!",
    monsters = {"Ogre Juggernaut"},
    abilities = {"Hrraaaaaagh!"},
    triggers = {"Hrraaaaaagh!"},
    description = "Pay 1 Malice for Hrraaaaaagh! when an enemy is within the juggernaut's speed plus reach.",
    handler = function(ai, token, triggerInfo)
        if not HrraaaghWorthIt(token) then
            return {dismiss = true}
        end
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Ogre Juggernaut: Earth-Breaking Jump. Jump up to 6 squares, then a 3 burst
-- that hits every creature, allies included.
--------------------------------------------------------------------------------

local earthBreakingJumpDistance = 6
local earthBreakingJumpHeight = 1
local earthBreakingAllyPenalty = 1.25

-- Where to land: the square whose 3 burst catches the most enemies and fewest allies.
local function EarthBreakingJumpPlan(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local candidates = nil
    pcall(function()
        candidates = token:CalculateJumpReachable(earthBreakingJumpDistance, earthBreakingJumpHeight)
    end)
    if candidates == nil then
        candidates = token:GetLocsWithinRadius(earthBreakingJumpDistance) or {}
    end

    local creatures = {}
    for _,other in ipairs(dmhub.allTokens) do
        if LiveCreature(other) and other.charid ~= token.charid and InCombat(other) then
            creatures[#creatures+1] = other
        end
    end

    local best = nil
    for _,loc in ipairs(candidates) do
        -- The jump must land somewhere new: staying put would leave the jump
        -- prompt to the generic relocation answer.
        if loc.valid and LocKey(loc) ~= LocKey(token.loc) and not ai:MovementLocOverlapsCreature(token, loc) then
            local enemies, allies = 0, 0
            for _,other in ipairs(creatures) do
                local distance = ai:TargetDistanceFromLoc(token, other, loc)
                if distance ~= nil and distance <= range then
                    if other:IsFriend(token) then
                        allies = allies + 1
                    else
                        enemies = enemies + 1
                    end
                end
            end
            local value = enemies - allies*earthBreakingAllyPenalty - token.loc:DistanceInTiles(loc)*0.001
            if enemies > 0 and (best == nil or value > best.value) then
                best = {loc = loc, value = value, enemies = enemies, allies = allies}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Ogre Juggernaut: Earth-Breaking Jump",
    monsters = {"Ogre Juggernaut"},
    abilities = {"Earth-Breaking Jump"},
    description = "Jump to the square whose 3 burst catches two or more enemies and no allies; outranks Pitchfork Catapult from three enemies.",
    score = function(self, ai, token, ability)
        local plan = EarthBreakingJumpPlan(ai, token, ability)
        if plan == nil or plan.enemies < 2 or plan.allies > 0 then
            return nil, "no landing square catches two or more enemies without allies"
        end
        return {
            score = math.min(1.4, 1 + (plan.enemies - 2)*0.2),
            loc = plan.loc,
            enemies = plan.enemies,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = {{loc = scoringInfo.loc}},
            sleep = movementPause,
            abilityName = "Jump",
        }
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
        ai._tmp_expectedPromptTarget = nil
    end,
}
