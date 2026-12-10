local mod = dmhub.GetModLoading()

--Lightbender band AI (Draw Steel Monsters, Lightbenders).
--
--Lightbenders are ambushers: teleport, hide, strike from hiding. The group's
--Malice features are Silent Prowl (each acting lightbender gains a teleport
--move that ends in a hide), Duplicate (a 1 Stamina decoy next to each acting
--lightbender) and Everything the Light Touches (enemies near a lightbender lose
--line of effect to them).
--
--Prompts are qualified by the stat block ("Lightbender:Teleport"). The
--Lightbender companion retainer shares the "Lightbender" type; every prompt
--here leaves player-controlled creatures to their player.
--
--Not handled: Trade Places (Duplicate's once-a-round swap with a duplicate);
--the AI never swaps.

local abilityPause = 0.9

local lightbenderMonsters = {"Lightbender", "Lightbender Pouncer"}

local lightTouchesEffect = "2ab76a97-6627-4e53-a7b9-42c33de59885"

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

local function LocKey(loc)
    return loc.xyfloorOnly.str
end

local function InCombat(token)
    local queue = dmhub.initiativeQueue
    if queue == nil or queue.hidden then
        return true
    end
    local initiativeid = InitiativeQueue.GetInitiativeId(token)
    return initiativeid ~= nil and queue.entries[initiativeid] ~= nil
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

--A real lightbender: the Lightbender keyword and not a duplicate.
local function IsLightbender(token)
    return LiveCreature(token) and HasKeyword(token, "Lightbender") and not HasKeyword(token, "Duplicate")
        and MonsterType(token) ~= "Lightbender Duplicate"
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

local function ExecuteMapAbility(ai, token, ability)
    local area = BuildMapArea(token)
    local targets = TokensInArea(token, ability, area, {})
    ai:ExecuteAbility(token, DeepCopy(ability), targets, {
        sleep = abilityPause,
        symbols = {targetArea = area},
        targetArea = area,
    })
    DestroyArea(area)
end

local function SquareIsEmptyFor(token, loc)
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        for _,other in ipairs(dmhub.GetTokensAtLoc(occupied) or {}) do
            if other.charid ~= token.charid then
                return false
            end
        end
    end
    return true
end

local function TeleportSquares(token, range)
    return token:CalculatePathfindingArea(range*10,
        {"IgnoreWalls", "IgnoreMovementType", "IgnoreOtherCreatures"})
end

--Longest reach of the creature's strikes (Flash Swipe and Piercing Tails reach 2).
local function StrikeReach(token)
    local reach = 1
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability:HasKeyword("Strike") and ability:HasKeyword("Melee") then
            local ok, r = pcall(function() return ability:GetRange(token.properties) end)
            if ok and type(r) == "number" and r > reach then
                reach = r
            end
        end
    end
    return reach
end

--Whether the creature could hide standing on loc: no enemy next to it, and
--concealment or cover from every enemy. loc = nil means where it stands.
local function CanHideAt(ai, token, loc, enemies)
    enemies = enemies or LiveEnemiesOf(token)
    for _,enemy in ipairs(enemies) do
        local d
        if loc == nil then
            d = MonsterAI.TargetDistance(token, enemy)
        else
            d = ai:TargetDistanceFromLoc(token, enemy, loc)
        end
        if d ~= nil and d <= 1 then
            return false
        end
    end
    local c = token.properties
    local cached = c:try_get("_tmp_coverFromEnemies")
    local result = false
    local function Check()
        pcall(function()
            result = c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
        end)
    end
    if loc == nil then
        Check()
    else
        ai:ExecuteWithTheoreticalMovementLoc(token, loc, Check)
    end
    c._tmp_coverFromEnemies = cached
    return result == true
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(lightbenderMonsters) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
end

--------------------------------------------------------------------------------
-- Silent Prowl: teleport into a hiding square within strike reach of an enemy.
--------------------------------------------------------------------------------

--The square a lightbender should teleport to with Silent Prowl: within its
--speed, not next to an enemy, within reach of a strike, and somewhere it can
--hide. Cheapest such square first. nil when there is none.
local function PlanProwl(ai, token)
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    local reach = StrikeReach(token)
    local candidates = {}
    for _,info in pairs(TeleportSquares(token, speed) or {}) do
        local loc = info.loc
        if LocKey(loc) ~= LocKey(token.loc) and SquareIsEmptyFor(token, loc) then
            local nearest = 999
            for _,enemy in ipairs(enemies) do
                nearest = math.min(nearest, ai:TargetDistanceFromLoc(token, enemy, loc) or 999)
            end
            if nearest > 1 and nearest <= reach then
                candidates[#candidates+1] = {loc = loc, cost = info.cost or 0}
            end
        end
    end
    table.sort(candidates, function(a, b) return a.cost < b.cost end)
    for i=1,math.min(#candidates, 25) do
        if CanHideAt(ai, token, candidates[i].loc, enemies) then
            return candidates[i].loc
        end
    end
    return nil
end

local function ActingLightbenders(context)
    local result = {}
    for _,tok in ipairs(context.actingTokens or {}) do
        if IsLightbender(tok) and not tok.playerControlled then
            result[#result+1] = tok
        end
    end
    return result
end

MonsterAI:RegisterMaliceAbility{
    id = "Lightbender Malice: Silent Prowl",
    monsterGroups = {"Lightbender"},
    abilities = {"Silent Prowl"},
    description = "Spend 3 Malice when an acting lightbender can teleport to a hiding square within reach of an enemy.",
    score = function(self, ai, token, ability, context)
        local count = 0
        for _,tok in ipairs(ActingLightbenders(context)) do
            if PlanProwl(ai, tok) ~= nil then
                count = count + 1
            end
        end
        if count == 0 then
            return nil, "no acting lightbender has a hiding square within reach of an enemy"
        end
        return {score = math.min(0.85, 0.68 + (count - 1)*0.08), prowlers = count}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--The Silent Prowl move the Malice effect grants (categorized Move). Looked up
--here rather than listed in `abilities`: the Malice feature has the same name.
local function GrantedProwl(token)
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability.name == "Silent Prowl" and ability.categorization == "Move" then
            return ability
        end
    end
    return nil
end

--The move Silent Prowl grants: teleport (it spends the move action) and then
--hide. Scored above a strike so it happens first; the strike then comes from
--hiding with its edge.
MonsterAI:RegisterMove{
    id = "Lightbender: Silent Prowl",
    category = "Maneuvers",
    monsters = lightbenderMonsters,
    description = "Teleport to a square in strike reach where the lightbender can hide, and hide there.",
    score = function(self, ai, token)
        local ability = GrantedProwl(token)
        if ability == nil or not ability:CanAfford(token) then
            return nil, "no usable Silent Prowl move"
        end
        if MonsterAI.ActorIsHidden(token) then
            return nil, "already hidden"
        end
        local loc = PlanProwl(ai, token)
        if loc == nil then
            return nil, "no hiding square within reach of an enemy"
        end
        return {score = 1.15, loc = loc}
    end,
    execute = function(self, ai, token, scoringInfo)
        local ability = GrantedProwl(token)
        if ability == nil then
            return
        end
        ai:ExecuteAbility(token, ability, {{loc = scoringInfo.loc}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Duplicate.
--------------------------------------------------------------------------------

local function DuplicateOnMap()
    for _,tok in ipairs(dmhub.allTokens) do
        if LiveCreature(tok) and MonsterType(tok) == "Lightbender Duplicate" then
            return true
        end
    end
    return false
end

MonsterAI:RegisterMaliceAbility{
    id = "Lightbender Malice: Duplicate",
    monsterGroups = {"Lightbender"},
    abilities = {"Duplicate"},
    description = "Spend 5 Malice for a decoy next to each acting lightbender when none is on the map and enemies are near.",
    score = function(self, ai, token, ability, context)
        if DuplicateOnMap() then
            return nil, "a duplicate is already on the map"
        end
        local acting = ActingLightbenders(context)
        if #acting == 0 then
            return nil, "no lightbender is acting"
        end
        local near = false
        for _,tok in ipairs(acting) do
            for _,enemy in ipairs(LiveEnemiesOf(tok)) do
                if MonsterAI.TargetDistance(tok, enemy) <= 15 then
                    near = true
                end
            end
        end
        if not near then
            return nil, "no enemy near an acting lightbender"
        end
        return {score = math.min(0.78, 0.66 + (#acting - 1)*0.06), lightbenders = #acting}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--Where the duplicate appears: the empty square next to the lightbender that is
--closest to the enemies, so the decoy stands in their way. The outer burst
--("Summon Lightbender Duplicate", every acting lightbender) is left to the
--burst auto-fill.
local function DuplicateSquare(casterToken)
    local shape = dmhub.CalculateShape{
        shape = "RadiusFromCreature",
        token = casterToken,
        range = 1,
        radius = 1,
        checklos = true,
    }
    local enemies = LiveEnemiesOf(casterToken)
    local best = nil
    local bestScore = nil
    for _,loc in ipairs(shape.locations or {}) do
        if #(dmhub.GetTokensAtLoc(loc) or {}) == 0 then
            local nearest = 999
            for _,enemy in ipairs(enemies) do
                nearest = math.min(nearest, enemy:Distance(loc))
            end
            if bestScore == nil or -nearest > bestScore then
                best = loc
                bestScore = -nearest
            end
        end
    end
    DestroyArea(shape)
    return best
end

MonsterAI:RegisterPrompt{
    id = "Lightbender: Summon Lightbender Duplicate",
    prompts = QualifiedPrompts({"Summon Lightbender Duplicate"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if abilityClone.targetType ~= "emptyspace" then
            return nil
        end
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        local loc = DuplicateSquare(casterToken)
        if loc == nil then
            return {decline = true, reason = "no empty square next to the lightbender"}
        end
        return {targets = {{loc = loc}}}
    end,
}

--------------------------------------------------------------------------------
-- Everything the Light Touches.
--------------------------------------------------------------------------------

local function LightTouchesTargets(token, ability)
    local area = BuildMapArea(token)
    local targets = TokensInArea(token, ability, area, {})
    DestroyArea(area)
    local fresh = 0
    for _,targetInfo in ipairs(targets) do
        if LiveCreature(targetInfo.token) and not targetInfo.token:IsFriend(token)
            and not HasOngoingEffect(targetInfo.token, lightTouchesEffect) then
            fresh = fresh + 1
        end
    end
    return fresh
end

MonsterAI:RegisterMaliceAbility{
    id = "Lightbender Malice: Everything the Light Touches",
    monsterGroups = {"Lightbender"},
    abilities = {"Everything the Light Touches"},
    description = "Spend 7 Malice when two or more enemies within 5 of a lightbender can lose line of effect to them.",
    score = function(self, ai, token, ability, context)
        local count = LightTouchesTargets(token, ability)
        if count < 2 then
            return nil, "fewer than two enemies near a lightbender"
        end
        return {score = math.min(0.92, 0.72 + (count - 2)*0.05), enemies = count}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ExecuteMapAbility(ai, token, ability)
    end,
}

--------------------------------------------------------------------------------
-- Hypnotic Mane.
--------------------------------------------------------------------------------

--5 Malice burst 3 that dazes (speed 0) enemies; damage ends it. Scored under a
--strike so the lightbender strikes first, then dazes the rest.
MonsterAI:RegisterMove{
    id = "Lightbender: Hypnotic Mane",
    category = "Maneuvers",
    monsters = {"Lightbender"},
    abilities = {"Hypnotic Mane"},
    description = "Spend 5 Malice to daze two or more enemies within 3 that are not already dazed.",
    score = function(self, ai, token, ability)
        local range = ability:GetRange(token.properties)
        local count = 0
        for _,enemy in ipairs(LiveEnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range and CanSee(token, enemy)
                and ability:TargetPassesFilter(token, enemy, {}) and not HasCondition(enemy, "Dazed") then
                count = count + 1
            end
        end
        if count < 2 then
            return nil, "fewer than two enemies to daze"
        end
        return {score = math.min(0.9, 0.78 + (count - 2)*0.04)}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Prompts: hiding and the afterimage teleport.
--------------------------------------------------------------------------------

--"Caster May Hide" (and Silent Prowl's named Hide) apply Hidden with no check.
--Take it only where the lightbender could really hide.
MonsterAI:RegisterPrompt{
    id = "Lightbender: Caster May Hide",
    prompts = QualifiedPrompts({"Caster May Hide", "Hide"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        if MonsterAI.ActorIsHidden(casterToken) then
            return {decline = true, reason = "already hidden"}
        end
        if not CanHideAt(ai, casterToken, nil) then
            return {decline = true, reason = "no cover or concealment, or an enemy is adjacent"}
        end
        return {targets = {{token = casterToken}}}
    end,
}

--Stalker's Afterimage teleport (up to 5): a square where the lightbender can
--hide, nearest to the fight; else the square farthest from adjacent enemies
--that keeps an enemy within a move and a strike.
MonsterAI:RegisterPrompt{
    id = "Lightbender: Teleport",
    prompts = QualifiedPrompts({"Teleport"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        local enemies = LiveEnemiesOf(casterToken)
        if #enemies == 0 then
            return {targets = {}}
        end
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local speed = 5
        pcall(function() speed = casterToken.properties:CurrentMovementSpeed() end)
        local reach = StrikeReach(casterToken)
        local candidates = {}
        for _,info in pairs(TeleportSquares(casterToken, range) or {}) do
            local loc = info.loc
            if LocKey(loc) ~= LocKey(casterToken.loc) and SquareIsEmptyFor(casterToken, loc) then
                local nearest = 999
                local adjacent = 0
                for _,enemy in ipairs(enemies) do
                    local d = ai:TargetDistanceFromLoc(casterToken, enemy, loc) or 999
                    nearest = math.min(nearest, d)
                    if d <= 1 then
                        adjacent = adjacent + 1
                    end
                end
                local score = -adjacent*2
                if nearest > speed + reach then
                    score = score - (nearest - speed - reach)*0.5
                end
                candidates[#candidates+1] = {loc = loc, score = score, adjacent = adjacent, nearest = nearest}
            end
        end
        if #candidates == 0 then
            return {targets = {}}
        end
        table.sort(candidates, function(a, b)
            if a.score ~= b.score then
                return a.score > b.score
            end
            return a.nearest < b.nearest
        end)
        for i=1,math.min(#candidates, 25) do
            local candidate = candidates[i]
            if candidate.adjacent == 0 and CanHideAt(ai, casterToken, candidate.loc, enemies) then
                return {targets = {{loc = candidate.loc}}}
            end
        end
        return {targets = {{loc = candidates[1].loc}}}
    end,
}
