local mod = dmhub.GetModLoading()

--Wode Elf band AI (Draw Steel Monsters, Wode Elves).
--
--The band fights from cover: strike, then shift or teleport into cover or
--concealment, and hide at the end of the turn. The helpers below score squares
--for that (PositionScore) and every "can shift" / "can teleport" prompt the band
--raises goes through them.
--
--Prompts are qualified by the invoking stat block ("Wode Elf Warleader:Teleport"),
--so other bands' abilities with the same prompt names are untouched.
--
--Not handled here on purpose: the Punishing Regrowth slide trigger (the
--recursive slide is unsupported), which is dismissed. Forest Network is bought
--when hiders are acting, and its end-of-turn shift waits for their hides (see
--"Forest Network" in the Malice section).

local movementPause = 0.6
local stationaryPause = 0.35
local abilityPause = 0.9
local speechPause = 0.45

--Wraps a speech line that is said to the heroes, so it is spoken in a language
--they share (see "Speech audiences" in MonsterAI.lua).
local H = MonsterAI.ToHeroes

--Lines for the band's big moments, keyed by registration id; one is picked at
--random. Hiding, the Wodenelg (a beast) and routine strikes stay silent.
local wodeElfSpeech = {
    ["Wode Elf Warleader: Fairness is a Human Concept"] = {
        "Strike, then vanish!",
        "Hit them and fade!",
        H"Fairness is a human idea.",
    },
    ["Wode Elf Warleader: You Will All Witness my Blade"] = {
        H"Watch closely. You'll see it only once.",
        H"Look upon my blade.",
        "Witness!",
    },
    ["Wode Elf Warleader: Is it Now or is it Then?"] = {
        H"Is it now? Or is it then?",
        H"You'll never see it coming.",
        "Into the green, all of you!",
    },
    ["Wode Elf Malice: Punishing Regrowth"] = {
        "Wode, take them!",
        "Let the roots rise!",
        H"The forest remembers what you did.",
    },
    ["Wode Elf Malice: Vines Everywhere"] = {
        "Vines, bind them!",
        "Let the wode hold them!",
        H"You're tangled in our home now.",
    },
    ["Wode Elf Sentry: Death Blossom"] = {
        "Loose!",
        "Let them bloom!",
        H"Count the arrows, if you can.",
    },
    ["Wode Elf Gweiadur: You Activated My Trap!"] = {
        H"You walked right into it.",
        "Snared one!",
        H"Mind your feet.",
    },
    ["Wode Elf Green Seer: Foreseen Punishment"] = {
        H"I saw this coming.",
        H"I knew you would do that.",
        "As foretold.",
    },
    ["Wode Elf Greenskeeper: Overgrowth"] = {
        "Grow!",
        "Rise, bramble!",
        H"The wode is closing in.",
    },
}

--Says a line for the move and pauses so the bubble is read before the cast.
local function Speak(ai, token, moveid)
    local lines = wodeElfSpeech[moveid]
    if lines ~= nil then
        ai:Speech(token, lines)
        ai.Sleep(speechPause)
    end
end

local wodeElfMonsters = {
    "Wode Elf Lookout",
    "Wode Elf Scout",
    "Wode Elf Yeoman",
    "Wode Elf Runner",
    "Wode Elf Chirugeon",
    "Wode Elf Druid",
    "Wode Elf Greenskeeper",
    "Wode Elf Green Seer",
    "Wode Elf Guerilla",
    "Wode Elf Gweiadur",
    "Wode Elf Sentry",
    "Wode Elf Warleader",
    "Wodenelg",
    "Wode Elf Arrowswift",
}

local wodeElfSet = {}
for _,name in ipairs(wodeElfMonsters) do
    wodeElfSet[name] = true
end

--Plans made when a move is scored and read back by the prompts its cast raises.
--Keyed by the charid of the creature that will answer the prompt.
local g_teleportPlans = {}
local g_wodebladePlans = {}
local g_sicknessTargets = {}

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

local function IsWodeElf(token)
    return LiveCreature(token) and wodeElfSet[MonsterType(token)] == true
end

local function LocKey(loc)
    return loc.xyfloorOnly.str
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

--Enemies of token, read from the board so it also works outside the AI's own
--turn (triggers, prompts on allies).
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

local function StrikeTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return 0.1 + (edges or 0)*0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

local function MoveCinematically(ai, token, loc)
    local moving = loc ~= nil and not ai:MovementTokenIsAtLoc(token, loc)
    if moving then
        ai:MoveToken(token, loc, {maxCost = 10000, ignoreFalling = false})
    end
    ai.Sleep(moving and movementPause or stationaryPause)
end

local function SortedStrikeTargets(ai, token, ability, loc)
    local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
    table.sort(targets, function(a, b)
        return StrikeTargetScore(a.token, a.edges) > StrikeTargetScore(b.token, b.edges)
    end)
    return targets
end

local function StandardStrikeScore(score)
    return function(self, ai, token, ability)
        local loc, value = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc ~= nil and (value == nil or value > 0) then
            return {score = score, loc = loc}
        end
        return nil, "no enemy can be struck this turn"
    end
end

local function StandardStrikeExecute()
    return function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local targets = SortedStrikeTargets(ai, token, ability, scoringInfo.loc)
        table.resize_array(targets, ability:GetNumTargets(token))
        ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
    end
end

--Enemies in reach right now (no movement), best first. For the strikes a prompt
--asks for in the middle of another ability.
local function ImmediateStrikeTargets(token, ability, symbols)
    local range = ability:GetRange(token.properties, symbols)
    local candidates = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(ability:GetRangeSource(token), enemy) <= range
            and ability:TargetPassesFilter(token, enemy, symbols or {}) and CanSee(token, enemy) then
            candidates[#candidates+1] = enemy
        end
    end
    table.sort(candidates, function(a, b)
        return StrikeTargetScore(a, 0) > StrikeTargetScore(b, 0)
    end)
    local result = {}
    for i=1,math.min(#candidates, ability:GetNumTargets(token)) do
        result[#result+1] = {token = candidates[i]}
    end
    return result
end

local function QualifiedPrompts(names)
    local result = {}
    for _,monsterType in ipairs(wodeElfMonsters) do
        for _,name in ipairs(names) do
            result[#result+1] = monsterType .. ":" .. name
        end
    end
    return result
end

--True when one of the ability's behaviors spends a resource only in `mode`
--(Growing Longsword, Splinter Dagger, Entangling Vines, Witness my Blade).
--Older copies of a stat block lack the spend; the AI then sticks to mode 1
--rather than use the stronger mode for free.
local function HasModeExpend(ability, mode)
    for _,behavior in ipairs(ability.behaviors or {}) do
        if behavior:try_get("mode") == "expend" then
            for _,selected in ipairs(behavior:try_get("modesSelected", {})) do
                if selected == mode then
                    return true
                end
            end
        end
    end
    return false
end

local function BuildCubeArea(token, range, radius, center, fromLoc)
    local altitude = (fromLoc or token.loc).altitude
    return dmhub.CalculateShape{
        shape = "cube",
        targetPoint = token:PosAtLoc(center),
        token = token,
        range = range,
        radius = radius,
        checklos = true,
        altitude = altitude * dmhub.unitsPerSquare,
    }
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

local function CountByAllegiance(casterToken, targets)
    local enemies = 0
    local allies = 0
    for _,targetInfo in ipairs(targets or {}) do
        local target = targetInfo.token
        if LiveCreature(target) then
            if target:IsFriend(casterToken) then
                allies = allies + 1
            else
                enemies = enemies + 1
            end
        end
    end
    return enemies, allies
end

local function ExecuteAreaAbility(ai, token, ability, area, targets, mode)
    local abilityClone = DeepCopy(ability)
    local symbols = {targetArea = area}
    if mode ~= nil then
        symbols.mode = mode
    end
    ai:ExecuteAbility(token, abilityClone, targets, {
        sleep = abilityPause,
        symbols = symbols,
        targetArea = area,
    })
    if type(area.Destroy) == "function" then
        area:Destroy()
    end
end

--Takes control of each listed creature while fn runs, so the prompts its
--abilities raise on them (free strikes, shifts, teleports) are answered here.
local function WithTokenControl(ai, tokens, fn)
    local controls = {}
    for _,tok in ipairs(tokens) do
        if LiveCreature(tok) and not tok.playerControlled then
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

--------------------------------------------------------------------------------
-- Positioning: cover, concealment and hiding.
--------------------------------------------------------------------------------

--How far this creature can threaten from a square: its longest signature
--strike plus its speed. Cached, it does not change during a fight.
local g_reachCache = {}
local function ThreatReach(token)
    local cached = g_reachCache[token.charid]
    if cached ~= nil then
        return cached
    end
    local range = 1
    for _,ability in ipairs(token.properties:GetActivatedAbilities() or {}) do
        if ability:HasKeyword("Strike") and ability.categorization == "Signature Ability" then
            local ok, r = pcall(function() return ability:GetRange(token.properties) end)
            if ok and type(r) == "number" and r > range then
                range = r
            end
        end
    end
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    cached = {range = range, speed = speed}
    g_reachCache[token.charid] = cached
    return cached
end

--Concealment beats cover from every enemy, which beats partial cover. Masking
--Glamor doubles the bane from either, and Into the Green hides from both.
local function CoverScoreAt(ai, token, loc)
    local c = token.properties
    local cachedCover = c:try_get("_tmp_coverFromEnemies")
    local score = 0
    ai:ExecuteWithTheoreticalMovementLoc(token, loc, function()
        pcall(function()
            if c:IsConcealed() then
                score = 2
            else
                local cover = c:CalculateCoverFromEnemies(true)
                if cover.all then
                    score = 1.5
                elseif cover.any then
                    score = 0.5
                end
            end
        end)
    end)
    c._tmp_coverFromEnemies = cachedCover
    return score
end

--Cheap part of a square's score: enemies next to it and how far the nearest one
--is from where this creature could still strike next turn.
local function DistanceScoreAt(ai, token, loc, enemies)
    local nearest = 999
    local adjacent = 0
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(token, enemy, loc) or 999
        nearest = math.min(nearest, distance)
        if distance <= 1 then
            adjacent = adjacent + 1
        end
    end
    local reach = ThreatReach(token)
    local score = -adjacent*1.2
    local threat = reach.range + reach.speed
    if nearest > threat then
        score = score - (nearest - threat)*0.25
    end
    if loc.altitude < token.loc.altitude - 1 then
        score = score - 0.5
    end
    return score, adjacent, nearest
end

local function PositionScore(ai, token, loc, enemies)
    local distanceScore, adjacent, nearest = DistanceScoreAt(ai, token, loc, enemies)
    return CoverScoreAt(ai, token, loc) + distanceScore, adjacent, nearest
end

local function LocationReserved(token, loc, reserved)
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        if reserved[LocKey(occupied)] then
            return true
        end
    end
    return false
end

local function ReserveLocation(token, loc, reserved)
    for _,occupied in ipairs(token:LocsOccupyingWhenAt(loc)) do
        reserved[LocKey(occupied)] = true
    end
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

--Best square to move to from `infos` (pathfinding results). Only the
--maxCandidates squares with the best cheap score get the (slower) cover test.
--Returns {loc, score, benefit} or nil when nothing beats staying by minBenefit.
local function BestPositionAmong(ai, token, infos, options)
    options = options or {}
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local here = PositionScore(ai, token, token.loc, enemies)
    local hereKey = LocKey(token.loc)
    local predicate = options.predicate
    local reserved = options.reserved or {}

    local candidates = {}
    for _,info in pairs(infos) do
        local loc = info.loc
        if LocKey(loc) ~= hereKey and (predicate == nil or predicate(loc))
            and not LocationReserved(token, loc, reserved)
            and (not options.requireEmpty or SquareIsEmptyFor(token, loc)) then
            local cheap = DistanceScoreAt(ai, token, loc, enemies)
            candidates[#candidates+1] = {loc = loc, cheap = cheap, cost = info.cost or 0}
        end
    end
    table.sort(candidates, function(a, b)
        if a.cheap ~= b.cheap then
            return a.cheap > b.cheap
        end
        return a.cost < b.cost
    end)

    local best = nil
    for i=1,math.min(#candidates, options.maxCandidates or 40) do
        local candidate = candidates[i]
        local cover = CoverScoreAt(ai, token, candidate.loc)
        if not (options.requireCover and cover <= 0) then
            local score = candidate.cheap + cover - candidate.cost*0.001
            if best == nil or score > best.score then
                best = {loc = candidate.loc, score = score}
            end
        end
    end
    if best == nil then
        return nil
    end
    best.benefit = best.score - here
    if best.benefit < (options.minBenefit or 0.4) then
        return nil
    end
    return best
end

local function TeleportSquares(token, range)
    return token:CalculatePathfindingArea(range*10,
        {"IgnoreWalls", "IgnoreMovementType", "IgnoreOtherCreatures"})
end

--Whether the creature could hide right now: concealment, or cover from every
--enemy, and no enemy next to it. Read from the board, so it works at the end
--of any creature's turn (Into the Green, Fairness is a Human Concept).
local function CanHideNow(token)
    if MonsterAI.ActorIsHidden(token) then
        return false
    end
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= 1 then
            return false
        end
    end
    local result = false
    pcall(function()
        local c = token.properties
        result = c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
    end)
    return result == true
end

--------------------------------------------------------------------------------
-- Shared prompts: the band's shifts and teleports.
--------------------------------------------------------------------------------

--Every "can shift up to N" the band raises (Growing Longsword, Snare Bow,
--Fairness is a Human Concept): shift into cover, away from adjacent enemies,
--or skip the shift when nowhere is better.
local function WodeShiftPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if not LiveCreature(casterToken) or casterToken.playerControlled then
        return nil
    end
    local planned = MonsterAI.plannedShiftDestinations[casterToken.charid]
    if planned ~= nil then
        MonsterAI.plannedShiftDestinations[casterToken.charid] = nil
        if ai:MovementTokenIsAtLoc(casterToken, planned) then
            return {targets = {}}
        end
        return {targets = {{loc = planned}}}
    end
    local range = abilityClone:GetRange(casterToken.properties, symbols)
    local paths = casterToken:CalculatePathfindingArea(range*10, {"shift"})
    local best = BestPositionAmong(ai, casterToken, paths, {maxCandidates = 30, minBenefit = 0.4})
    if best == nil then
        return {targets = {}}
    end
    ai:LogDecision("WODE ELF SHIFT", {
        actor = ai.TokenLogName(casterToken),
        loc = MonsterAI.LocLogName(best.loc),
        benefit = best.benefit,
    })
    return {targets = {{loc = best.loc}}}
end

MonsterAI:RegisterPrompt{
    id = "Wode Elf: Shift",
    prompts = QualifiedPrompts({"Shift"}),
    handler = WodeShiftPrompt,
}

--Plans the Guerrilla's Splinter Dagger teleport: a square within 3 where it
--stays hidden, else the best covered square.
local function GuerrillaTeleportLoc(ai, casterToken, abilityClone, symbols)
    local range = abilityClone:GetRange(casterToken.properties, symbols)
    local predicate = abilityClone:TargetLocPassesFilterPredicate(casterToken, symbols or {})
    local squares = TeleportSquares(casterToken, range)
    local bestHidden = nil
    for _,info in pairs(squares) do
        local loc = info.loc
        if LocKey(loc) ~= LocKey(casterToken.loc) and (predicate == nil or predicate(loc))
            and SquareIsEmptyFor(casterToken, loc) and ai:StaysHiddenAt(casterToken, loc) then
            local score = DistanceScoreAt(ai, casterToken, loc, LiveEnemiesOf(casterToken))
            if bestHidden == nil or score > bestHidden.score then
                bestHidden = {loc = loc, score = score}
            end
        end
    end
    if bestHidden ~= nil and not ai:StaysHiddenAt(casterToken, casterToken.loc) then
        return bestHidden.loc
    end
    local best = BestPositionAmong(ai, casterToken, squares, {
        predicate = predicate,
        requireEmpty = true,
        minBenefit = 0.5,
    })
    return best ~= nil and best.loc or nil
end

local function WarleaderTeleportLoc(ai, casterToken)
    local plan = g_wodebladePlans[casterToken.charid]
    if plan ~= nil and plan.teleportLoc ~= nil and not plan.teleported then
        plan.teleported = true
        return plan.teleportLoc
    end
    return nil
end

--Teleports the band raises: The Wode Protects Us (planned per ally), Splinter
--Dagger's 3 squares, Wodeblade's 3 squares between strikes.
MonsterAI:RegisterPrompt{
    id = "Wode Elf: Teleport",
    prompts = QualifiedPrompts({"Teleport"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if not LiveCreature(casterToken) or casterToken.playerControlled then
            return nil
        end
        local planned = g_teleportPlans[casterToken.charid]
        if planned ~= nil then
            g_teleportPlans[casterToken.charid] = nil
            return {targets = {{loc = planned}}}
        end
        local invokerType = MonsterType(invokerToken)
        local loc = nil
        if invokerType == "Wode Elf Warleader" then
            loc = WarleaderTeleportLoc(ai, casterToken)
        elseif invokerType == "Wode Elf Guerilla" then
            loc = GuerrillaTeleportLoc(ai, casterToken, abilityClone, symbols)
        end
        if loc == nil then
            return {targets = {}}
        end
        return {targets = {{loc = loc}}}
    end,
}

--Granted free strikes (Fairness is a Human Concept, Suppressing Volley, the
--wodenelg's rider) arrive as the standard "Make Free Strike" wrapper. Reuse
--the shared free strike chooser; skip when nothing is in reach.
MonsterAI:RegisterPrompt{
    id = "Wode Elf: Make Free Strike",
    prompts = QualifiedPrompts({"Make Free Strike"}),
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        if abilityClone.targetType == "target" then
            return {targets = ImmediateStrikeTargets(casterToken, abilityClone, symbols)}
        end
        local generic = MonsterAI.prompts["Free Strike"]
        local result = nil
        if generic ~= nil then
            result = generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
        end
        return result or {targets = {}}
    end,
}

--------------------------------------------------------------------------------
-- Triggers.
--------------------------------------------------------------------------------

--Into the Green (Scout, Guerrilla, Warleader) applies Hidden with no check, and
--Fairness is a Human Concept's end-of-turn hide only applies in cover or
--concealment. Take either only where the creature could really hide.
MonsterAI:RegisterTrigger{
    id = "Wode Elf: Into the Green",
    monsters = wodeElfMonsters,
    abilities = {"Into the Green", "Hide at End of Turn"},
    description = "Hide at the end of the turn only while in cover or concealment with no enemy adjacent.",
    handler = function(ai, token, triggerInfo)
        if LiveCreature(token) and CanHideNow(token) then
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

--The slide Punishing Regrowth adds to strikes is a recursive step-by-step slide
--the AI cannot steer; leave it unused rather than wait for a Director.
MonsterAI:RegisterTrigger{
    id = "Wode Elf: Punishing Regrowth Slide",
    monsters = wodeElfMonsters,
    abilities = {"Punishing Regrowth"},
    description = "Skip the extra 2-square slide; the AI cannot aim it.",
    handler = function(ai, token, triggerInfo)
        return {dismiss = true}
    end,
}

local function TriggerSubjectId(triggerInfo)
    local saved = triggerInfo:try_get("execSymbols")
    local subject = type(saved) == "table" and saved.subject or nil
    if type(subject) == "string" then
        local id = string.match(subject, "^charid:(.+)$") or string.match(subject, "^tokenid:(.+)$")
        if id ~= nil then
            return id
        end
    end
    local targets = triggerInfo:try_get("targets")
    if type(targets) == "table" and type(targets[1]) == "string" then
        return targets[1]
    end
    return nil
end

--Foreseen Punishment: free strike the creature that used a triggered action on
--the seer or an ally. Older copies of the stat block let an ally be the
--subject, so only strike an enemy.
MonsterAI:RegisterTrigger{
    id = "Wode Elf Green Seer: Foreseen Punishment",
    monsters = {"Wode Elf Green Seer"},
    abilities = {"Foreseen Punishment"},
    description = "Free strike an enemy who used a triggered action against the seer or a nearby ally.",
    handler = function(ai, token, triggerInfo)
        local subjectId = TriggerSubjectId(triggerInfo)
        local subject = subjectId ~= nil and dmhub.GetTokenById(subjectId) or nil
        if subject ~= nil and LiveCreature(token) and LiveCreature(subject) and not subject:IsFriend(token)
            and MonsterAI.TargetDistance(token, subject) <= 5 then
            --SpeakNow does not cast or yield, so it is safe in a trigger handler.
            ai:SpeakNow(token, wodeElfSpeech["Wode Elf Green Seer: Foreseen Punishment"])
            return {activate = true}
        end
        return {dismiss = true}
    end,
}

local function Presence(token)
    local value = 0
    pcall(function() value = token.properties:GetAttribute("prs"):Modifier() end)
    return value
end

--Wode Sickness: an enemy within 10 who has not acted takes their turn now and,
--with Presence under 2, bleeds and takes a bane on strikes. Only worth it when
--the debuff can land.
local function WodeSicknessPick(token)
    local best = nil
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= 10 and not HasTakenTurn(enemy)
            and Presence(enemy) < 2 then
            local score = StrikeTargetScore(enemy, 0) - Presence(enemy)*0.1
            if best == nil or score > best.score then
                best = {token = enemy, score = score}
            end
        end
    end
    return best ~= nil and best.token or nil
end

MonsterAI:RegisterTrigger{
    id = "Wode Elf Warleader: Wode Sickness",
    monsters = {"Wode Elf Warleader"},
    abilities = {"Wode Sickness"},
    description = "Make an enemy with Presence under 2 who has not acted take their turn now, bleeding and baned.",
    handler = function(ai, token, triggerInfo)
        local pick = LiveCreature(token) and WodeSicknessPick(token) or nil
        if pick == nil then
            return {dismiss = true}
        end
        g_sicknessTargets[token.charid] = pick.charid
        return {activate = true}
    end,
}

MonsterAI:RegisterPrompt{
    id = "Wode Elf Warleader: Wode Sickness Target",
    prompts = {"Wode Elf Warleader:Wode Sickness"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        local id = g_sicknessTargets[invokerToken.charid]
        g_sicknessTargets[invokerToken.charid] = nil
        local target = id ~= nil and dmhub.GetTokenById(id) or nil
        if target == nil or not LiveCreature(target) or HasTakenTurn(target)
            or not abilityClone:TargetPassesFilter(casterToken, target, symbols or {}) then
            target = WodeSicknessPick(invokerToken)
        end
        if target == nil then
            return {targets = {}}
        end
        return {targets = {{token = target}}}
    end,
}

--Do Not Hesitate in the Wode: when an ally ends their turn, the captain
--guerrilla and its squad act at once. Take it when an enemy is in reach.
MonsterAI:RegisterTrigger{
    id = "Wode Elf Guerilla: Do Not Hesitate in the Wode",
    monsters = {"Wode Elf Guerilla"},
    abilities = {"Do Not Hesitate in the Wode"},
    description = "Act right after an ally when Malice allows and an enemy is within reach of a move and a strike.",
    handler = function(ai, token, triggerInfo)
        if not LiveCreature(token) or HasTakenTurn(token) or Malice() < 3 then
            return {dismiss = true}
        end
        local reach = ThreatReach(token)
        for _,enemy in ipairs(LiveEnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= reach.range + reach.speed + 3 then
                return {activate = true}
            end
        end
        return {dismiss = true}
    end,
}

--------------------------------------------------------------------------------
-- Tactics.
--------------------------------------------------------------------------------

--Allies have an edge against a creature a wode elf marked (Tracer Longbow, You
--Activated My Trap!), so the band piles onto marked enemies.
MonsterAI:RegisterTactic{
    id = "Wode Elf: Focus Marked Enemies",
    monsters = wodeElfMonsters,
    description = "Prefer enemies a wode elf has marked: the band has an edge against them.",
    score = function(self, token, tokenLoc, enemy, ability)
        if enemy ~= nil and LiveCreature(enemy) and HasCondition(enemy, "Mark") then
            return 0.3
        end
    end,
}

--------------------------------------------------------------------------------
-- Malice.
--------------------------------------------------------------------------------

--Counts each creature once: context.allyTokens already holds the acting token,
--so extraToken is only added when it is missing from the list.
local function WodeElvesYetToAct(tokens, extraToken)
    local count = 0
    local seen = {}
    local list = {}
    for _,tok in ipairs(tokens or {}) do
        list[#list+1] = tok
    end
    if extraToken ~= nil then
        list[#list+1] = extraToken
    end
    for _,tok in ipairs(list) do
        if not seen[tok.charid] then
            seen[tok.charid] = true
            if IsWodeElf(tok) and InCombat(tok) and not HasTakenTurn(tok) then
                count = count + 1
            end
        end
    end
    return count
end

--Punishing Regrowth lasts until the end of the round, so a second cast in the
--same round only wastes Malice. Keyed by initiative queue guid, value = round.
local g_regrowthRound = {}

local function RegrowthCastThisRound()
    local q = dmhub.initiativeQueue
    return q ~= nil and not q.hidden and g_regrowthRound[q.guid] == q.round
end

MonsterAI:RegisterMaliceAbility{
    id = "Wode Elf Malice: Punishing Regrowth",
    monsterGroups = {"Wode Elf"},
    abilities = {"Punishing Regrowth"},
    description = "Spend 5 Malice early in the round so four or more wode elves strike with an edge.",
    score = function(self, ai, token, ability, context)
        if RegrowthCastThisRound() then
            return nil, "already cast this round"
        end
        local yetToAct = WodeElvesYetToAct(context.allyTokens or {}, token)
        if yetToAct >= 4 and #(context.enemyTokens or {}) > 0 then
            return {score = math.min(0.9, 0.66 + (yetToAct - 4)*0.04), yetToAct = yetToAct}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, self.id)
        local area = BuildMapArea(token)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
        local q = dmhub.initiativeQueue
        if q ~= nil and not q.hidden then
            g_regrowthRound[q.guid] = q.round
        end
    end,
}

MonsterAI:RegisterMaliceAbility{
    id = "Wode Elf Malice: Vines Everywhere",
    monsterGroups = {"Wode Elf"},
    abilities = {"Vines Everywhere"},
    description = "Spend 7 Malice to test every enemy on the map when three or more are in the fight.",
    score = function(self, ai, token, ability, context)
        local enemies = 0
        for _,enemy in ipairs(context.enemyTokens or {}) do
            if LiveCreature(enemy) then
                enemies = enemies + 1
            end
        end
        if enemies >= 3 then
            return {score = math.min(0.95, 0.7 + (enemies - 3)*0.05), enemies = enemies}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, self.id)
        local area = BuildMapArea(token)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--Forest Network: each wode elf who ends this turn hidden can shift up to their
--speed and stay hidden. The rules data puts an end-of-turn trigger on every
--wode elf; the first one taken shifts every hidden elf and then ends the effect.
--Only the scout, guerilla and warleader hide at the end of their turn by
--themselves (Into the Green), so buy it when two or more of them are acting.
local forestNetworkHiders = {
    ["Wode Elf Scout"] = true,
    ["Wode Elf Guerilla"] = true,
    ["Wode Elf Warleader"] = true,
}

MonsterAI:RegisterMaliceAbility{
    id = "Wode Elf Malice: Forest Network",
    monsterGroups = {"Wode Elf"},
    abilities = {"Forest Network"},
    description = "Spend 3 Malice when two or more acting wode elves will hide at the end of the turn.",
    score = function(self, ai, token, ability, context)
        if #(context.enemyTokens or {}) == 0 then
            return nil, "no enemies"
        end
        local hiders = 0
        for _,tok in ipairs(context.actingTokens or {}) do
            if IsWodeElf(tok) and forestNetworkHiders[MonsterType(tok)] then
                hiders = hiders + 1
            end
        end
        if hiders < 2 then
            return nil, "fewer than two acting wode elves hide at the end of the turn"
        end
        return {score = math.min(0.8, 0.66 + (hiders - 2)*0.05), hiders = hiders}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local area = BuildMapArea(token)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--Whether the creature stays hidden on loc: no enemy next to it, and
--concealment or cover from every enemy (the hiding rules).
local function StaysHiddenAt(ai, token, loc, enemies)
    for _,enemy in ipairs(enemies) do
        local distance = ai:TargetDistanceFromLoc(token, enemy, loc)
        if distance ~= nil and distance <= 1 then
            return false
        end
    end
    local c = token.properties
    local cachedCover = c:try_get("_tmp_coverFromEnemies")
    local result = false
    ai:ExecuteWithTheoreticalMovementLoc(token, loc, function()
        pcall(function()
            result = c:IsConcealed() or c:CalculateCoverFromEnemies(true).all
        end)
    end)
    c._tmp_coverFromEnemies = cachedCover
    return result == true
end

--A square within the elf's speed where it stays hidden and stands better (the
--band's PositionScore), or nil to stay put.
local function ForestNetworkSquare(ai, token)
    local enemies = LiveEnemiesOf(token)
    if #enemies == 0 then
        return nil
    end
    local speed = 5
    pcall(function() speed = token.properties:CurrentMovementSpeed() end)
    local here = PositionScore(ai, token, token.loc, enemies)
    local hereKey = LocKey(token.loc)
    local candidates = {}
    for _,info in pairs(token:CalculatePathfindingArea(speed*10, {"shift"}) or {}) do
        if LocKey(info.loc) ~= hereKey and SquareIsEmptyFor(token, info.loc) then
            candidates[#candidates+1] = {loc = info.loc, cheap = DistanceScoreAt(ai, token, info.loc, enemies)}
        end
    end
    table.sort(candidates, function(a, b) return a.cheap > b.cheap end)
    for i=1,math.min(#candidates, 25) do
        local candidate = candidates[i]
        local score = candidate.cheap + CoverScoreAt(ai, token, candidate.loc)
        if score >= here + 0.4 and StaysHiddenAt(ai, token, candidate.loc, enemies) then
            return candidate.loc
        end
    end
    return nil
end

--Wode elves with Forest Network that are still waiting on their own
--end-of-turn hide (Into the Green, Fairness is a Human Concept).
local function PendingWodeHide(elves)
    for _,elf in ipairs(elves) do
        for _,trigger in pairs(elf.properties:GetAvailableTriggers() or {}) do
            if not trigger.triggered and not trigger.dismissed
                and (trigger.abilityName == "Into the Green" or trigger.abilityName == "Hide at End of Turn") then
                return true
            end
        end
    end
    return false
end

--When each Forest Network card was first deferred, by trigger id, so a hide
--that never resolves cannot hold the card forever.
local g_forestNetworkWaitSince = {}
local forestNetworkMaxWait = 8

MonsterAI:RegisterTrigger{
    id = "Wode Elf: Forest Network",
    monsters = wodeElfMonsters,
    abilities = {"Forest Network"},
    description = "Wait for the band's end-of-turn hides, then shift each hidden wode elf to a better hiding square.",
    handler = function(ai, token, triggerInfo)
        if not LiveCreature(token) then
            return {dismiss = true}
        end
        local elves = {token}
        for _,ally in ipairs(LiveAlliesOf(token)) do
            if IsWodeElf(ally) then
                elves[#elves+1] = ally
            end
        end

        --The shift only moves elves hidden when the card resolves.
        local key = tostring(triggerInfo:try_get("id"))
        if PendingWodeHide(elves) then
            local since = g_forestNetworkWaitSince[key]
            if since == nil then
                g_forestNetworkWaitSince[key] = dmhub.Time()
                return nil
            elseif dmhub.Time() - since < forestNetworkMaxWait then
                return nil
            end
        end
        g_forestNetworkWaitSince[key] = nil

        local moving = 0
        local plans = {}
        for _,elf in ipairs(elves) do
            if MonsterAI.ActorIsHidden(elf) and not elf.playerControlled then
                --Plan every hidden elf, its own square when nothing is better:
                --the band's shift prompt then answers with no move.
                local loc = ForestNetworkSquare(ai, elf)
                plans[elf.charid] = loc or elf.loc
                if loc ~= nil then
                    moving = moving + 1
                end
            end
        end
        if moving == 0 then
            return {dismiss = true}
        end
        for charid,loc in pairs(plans) do
            MonsterAI.plannedShiftDestinations[charid] = loc
        end
        --A plan whose shift never came up (the elf stopped being hidden) must
        --not answer some later shift.
        dmhub.Schedule(15, function()
            if mod.unloaded then
                return
            end
            for charid,loc in pairs(plans) do
                if MonsterAI.plannedShiftDestinations[charid] == loc then
                    MonsterAI.plannedShiftDestinations[charid] = nil
                end
            end
        end)
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- The Wode Protects Us (Chirurgeon, Druid).
--------------------------------------------------------------------------------

--Plans a teleport into cover for the caster and the allies within 5 who gain
--the most from one, reserving squares so two creatures never pick the same one.
local function PlanWodeProtectsUs(ai, token, ability)
    local range = ability:GetRange(token.properties)
    local teleportRange = 10
    local candidates = {token}
    for _,ally in ipairs(LiveAlliesOf(token)) do
        if InCombat(ally) and MonsterAI.TargetDistance(token, ally) <= range
            and ability:TargetPassesFilter(token, ally, {}) then
            candidates[#candidates+1] = ally
        end
    end

    local plans = {}
    for _,candidate in ipairs(candidates) do
        local best = BestPositionAmong(ai, candidate, TeleportSquares(candidate, teleportRange), {
            requireEmpty = true,
            requireCover = true,
            minBenefit = 1,
            maxCandidates = 30,
        })
        if best ~= nil then
            --An exposed creature, one next to an enemy, gains the most.
            plans[#plans+1] = {token = candidate, loc = best.loc, benefit = best.benefit}
        end
    end
    table.sort(plans, function(a, b) return a.benefit > b.benefit end)

    --Re-plan in order with reservations so destinations do not collide.
    local reserved = {}
    local result = {}
    local maxAllies = ability:GetNumTargets(token)
    local allies = 0
    for _,plan in ipairs(plans) do
        local isCaster = plan.token.charid == token.charid
        if isCaster or allies < maxAllies then
            local best = plan
            if LocationReserved(plan.token, plan.loc, reserved) then
                best = BestPositionAmong(ai, plan.token, TeleportSquares(plan.token, teleportRange), {
                    requireEmpty = true,
                    requireCover = true,
                    minBenefit = 1,
                    maxCandidates = 30,
                    reserved = reserved,
                })
                if best ~= nil then
                    best.token = plan.token
                end
            end
            if best ~= nil then
                ReserveLocation(plan.token, best.loc, reserved)
                result[#result+1] = {token = plan.token, loc = best.loc, benefit = best.benefit}
                if not isCaster then
                    allies = allies + 1
                end
            end
        end
    end
    return result
end

MonsterAI:RegisterMove{
    id = "Wode Elf: The Wode Protects Us",
    category = "Maneuvers",
    monsters = {"Wode Elf Chirugeon", "Wode Elf Druid"},
    abilities = {"The Wode Protects Us"},
    description = "Spend 3 Malice to teleport two or more exposed wode elves into cover.",
    score = function(self, ai, token, ability)
        if Malice() < 3 then
            return nil, "not enough Malice"
        end
        local plans = PlanWodeProtectsUs(ai, token, ability)
        if #plans < 2 then
            return nil, "fewer than two creatures gain cover from a teleport"
        end
        local benefit = 0
        for _,plan in ipairs(plans) do
            benefit = benefit + plan.benefit
        end
        return {score = math.min(0.9, 0.55 + #plans*0.08 + benefit*0.02), count = #plans}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local plans = PlanWodeProtectsUs(ai, token, ability)
        if #plans == 0 then
            return
        end
        local targets = {}
        local tokens = {}
        local casterIncluded = false
        for _,plan in ipairs(plans) do
            g_teleportPlans[plan.token.charid] = plan.loc
            targets[#targets+1] = {token = plan.token}
            tokens[#tokens+1] = plan.token
            if plan.token.charid == token.charid then
                casterIncluded = true
            end
        end
        if not casterIncluded then
            table.insert(targets, 1, {token = token})
        end
        WithTokenControl(ai, tokens, function()
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
        end)
        for _,plan in ipairs(plans) do
            g_teleportPlans[plan.token.charid] = nil
        end
    end,
}

--------------------------------------------------------------------------------
-- Chirurgeon.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Chirugeon: Wild Ax",
    category = "Main Actions",
    monsters = {"Wode Elf Chirugeon"},
    abilities = {"Wild Ax"},
    description = "Charge or throw Wild Ax at the best enemy, with a ranged free strike first.",
    score = StandardStrikeScore(1),
    execute = StandardStrikeExecute(),
}

--The ranged free strike before Wild Ax, and Wild Ax's own 5-Malice reuse (an
--"Invoked Ability" strike). Reuse only with Malice to spare.
local function ChirurgeonStrikePrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if casterToken.playerControlled then
        return nil
    end
    if abilityClone.name == "Invoked Ability" then
        if not abilityClone:HasKeyword("Strike") then
            local generic = MonsterAI.prompts["Invoked Ability"]
            if generic ~= nil then
                return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
            end
            return nil
        end
        if Malice() < 9 then
            return {targets = {}}
        end
    end
    if abilityClone.targetType ~= "target" then
        local generic = MonsterAI.prompts["Free Strike"]
        if generic ~= nil then
            return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options) or {targets = {}}
        end
        return {targets = {}}
    end
    return {targets = ImmediateStrikeTargets(casterToken, abilityClone, symbols)}
end

MonsterAI:RegisterPrompt{
    id = "Wode Elf Chirugeon: Wild Ax Prompts",
    prompts = {"Wode Elf Chirugeon:Ranged Free Strike", "Wode Elf Chirugeon:Invoked Ability"},
    handler = ChirurgeonStrikePrompt,
}

--------------------------------------------------------------------------------
-- Druid.
--------------------------------------------------------------------------------

local function PlanEntanglingVines(ai, token, ability)
    local plan = ai:FindSynthesizedCubePlan(token, ability)
    if plan ~= nil then
        plan.mode = 1
        plan.radius = ability:GetRadius(token.properties)
    end
    if Malice() >= 3 and HasModeExpend(ability, 2) then
        local wide = DeepCopy(ability)
        wide.radius = 4
        local widePlan = ai:FindSynthesizedCubePlan(token, wide)
        if widePlan ~= nil and (plan == nil or widePlan.enemies > plan.enemies or widePlan.enemies >= 3) then
            widePlan.mode = 2
            widePlan.radius = 4
            plan = widePlan
        end
    end
    return plan
end

MonsterAI:RegisterMove{
    id = "Wode Elf Druid: Entangling Vines",
    category = "Main Actions",
    monsters = {"Wode Elf Druid"},
    abilities = {"Entangling Vines"},
    description = "Drop the vine cube on the most enemies; spend 3 Malice for the larger cube when it catches more or three.",
    score = function(self, ai, token, ability)
        local plan = PlanEntanglingVines(ai, token, ability)
        if plan == nil then
            return nil, "no cube catches an enemy without an ally"
        end
        plan.score = 1 + math.min(0.4, (plan.enemies - 1)*0.15)
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local mode = scoringInfo.mode or 1
        if mode == 2 and Malice() < 3 then
            mode = 1
        end
        local cast = ability:SwitchModes(mode)
        local radius = mode == 2 and 4 or ability:GetRadius(token.properties)
        local area = BuildCubeArea(token, ability:GetRange(token.properties), radius, scoringInfo.center)
        local targets = TokensInArea(token, cast, area, {mode = mode})
        ExecuteAreaAbility(ai, token, cast, area, targets, mode)
    end,
}

--------------------------------------------------------------------------------
-- Greenskeeper.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Greenskeeper: Growing Longsword",
    category = "Main Actions",
    monsters = {"Wode Elf Greenskeeper"},
    abilities = {"Growing Longsword"},
    description = "Taunt the best enemy in reach; spend 2 Malice for Melee 5 only when nothing is in reach otherwise.",
    score = function(self, ai, token, ability)
        local loc, value = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc ~= nil and (value == nil or value > 0) then
            return {score = 1, loc = loc, mode = 1}
        end
        if Malice() >= 2 and HasModeExpend(ability, 2) then
            local long = DeepCopy(ability)
            long.range = 5
            loc, value = ai:FindBestMoveToUseStrike(token, long, StrikeTargetScore)
            if loc ~= nil and (value == nil or value > 0) then
                return {score = 1.05, loc = loc, mode = 2}
            end
        end
        return nil, "no enemy can be struck this turn"
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local mode = scoringInfo.mode or 1
        local planning = ability
        if mode == 2 then
            planning = DeepCopy(ability)
            planning.range = 5
        end
        local targets = SortedStrikeTargets(ai, token, planning, scoringInfo.loc)
        table.resize_array(targets, 1)
        ai:ExecuteAbility(token, ability:SwitchModes(mode), targets, {
            sleep = abilityPause,
            symbols = {mode = mode},
        })
    end,
}

local function AbilityAuraActive(ability)
    local guid = ability:try_get("guid")
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and tok.properties ~= nil then
            for _,aura in ipairs(tok.properties:try_get("auras", {})) do
                local source = aura:try_get("sourceAbilityId")
                if (guid ~= nil and source == guid) or aura:try_get("name") == ability.name then
                    return true
                end
            end
        end
    end
    return false
end

--Best cube from where the creature stands. utility(enemies, allies) rates a
--cube; minEnemies is the least worth casting on.
local function BestStandingCube(token, ability, utility, minEnemies)
    local range = ability:GetRange(token.properties)
    local radius = ability:GetRadius(token.properties)
    local pierceWalls = token.properties:GetPierceWalls()
    local best = nil
    local checked = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range and not checked[enemy.loc.str]
            and MonsterAI.HasLineOfEffectToSquare(token, enemy.loc, pierceWalls) then
            checked[enemy.loc.str] = true
            local area = BuildCubeArea(token, range, radius, enemy.loc)
            local targets = TokensInArea(token, ability, area, {})
            local enemies, allies = CountByAllegiance(token, targets)
            local value = utility(enemies, allies)
            if enemies >= minEnemies and value ~= nil and (best == nil or value > best.value) then
                best = {center = enemy.loc, enemies = enemies, allies = allies, value = value}
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Wode Elf Greenskeeper: Overgrowth",
    category = "Maneuvers",
    monsters = {"Wode Elf Greenskeeper"},
    abilities = {"Overgrowth"},
    description = "Spend 3 Malice once to overgrow a cube holding two or more enemies, ideally around allies too.",
    score = function(self, ai, token, ability)
        if Malice() < 3 then
            return nil, "not enough Malice"
        end
        if AbilityAuraActive(ability) then
            return nil, "Overgrowth is already on the map"
        end
        local plan = BestStandingCube(token, ability, function(enemies, allies)
            return enemies + allies*0.5
        end, 2)
        if plan == nil then
            return nil, "no cube holds two enemies"
        end
        plan.score = math.min(0.9, 0.7 + plan.value*0.04)
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        Speak(ai, token, self.id)
        local area = BuildCubeArea(token, ability:GetRange(token.properties),
            ability:GetRadius(token.properties), scoringInfo.center)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--------------------------------------------------------------------------------
-- Green Seer.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Green Seer: The Forest's Embrace",
    category = "Main Actions",
    monsters = {"Wode Elf Green Seer"},
    abilities = {"The Forest's Embrace"},
    description = "Restrain the best enemy in range from cover.",
    score = StandardStrikeScore(1),
    execute = StandardStrikeExecute(),
}

MonsterAI:RegisterMove{
    id = "Wode Elf Green Seer: The Natural Cycle",
    category = "Maneuvers",
    monsters = {"Wode Elf Green Seer"},
    abilities = {"The Natural Cycle"},
    description = "Spend 3 Malice to weaken two enemies in range.",
    score = function(self, ai, token, ability)
        if Malice() < 3 then
            return nil, "not enough Malice"
        end
        local targets = ImmediateStrikeTargets(token, ability, {})
        if #targets < 2 then
            return nil, "fewer than two enemies in range"
        end
        return {score = 0.72, targets = targets}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local targets = ImmediateStrikeTargets(token, ability, {})
        if #targets > 0 then
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
        end
    end,
}

--------------------------------------------------------------------------------
-- Guerrilla.
--------------------------------------------------------------------------------

--Splinter Dagger's 3-Malice mode adds a second target, +3 damage when the two
--are adjacent to each other.
local function PairBonus(targets)
    local a = targets[1] and targets[1].token or nil
    local b = targets[2] and targets[2].token or nil
    if a ~= nil and b ~= nil and MonsterAI.TargetDistance(a, b) <= 1 then
        return 0.15
    end
    return 0
end

MonsterAI:RegisterMove{
    id = "Wode Elf Guerilla: Splinter Dagger",
    category = "Main Actions",
    monsters = {"Wode Elf Guerilla"},
    abilities = {"Splinter Dagger"},
    description = "Strike and teleport back into hiding; spend 3 Malice for a second target when two are in reach.",
    score = function(self, ai, token, ability)
        if Malice() >= 3 and HasModeExpend(ability, 2) then
            local double = DeepCopy(ability)
            double.numTargets = 2
            local loc = ai:FindBestMoveToUseStrike(token, double, StrikeTargetScore)
            if loc ~= nil then
                local targets = SortedStrikeTargets(ai, token, double, loc)
                if #targets >= 2 then
                    table.resize_array(targets, 2)
                    return {score = 1.2 + PairBonus(targets), loc = loc, mode = 2}
                end
            end
        end
        local loc, value = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc ~= nil and (value == nil or value > 0) then
            return {score = 1, loc = loc, mode = 1}
        end
        return nil, "no enemy can be struck this turn"
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local mode = scoringInfo.mode or 1
        if mode == 2 and Malice() < 3 then
            mode = 1
        end
        local planning = ability
        if mode == 2 then
            planning = DeepCopy(ability)
            planning.numTargets = 2
        end
        local targets = SortedStrikeTargets(ai, token, planning, scoringInfo.loc)
        table.resize_array(targets, mode == 2 and 2 or 1)
        if #targets < 2 then
            mode = 1
            table.resize_array(targets, 1)
        end
        ai:ExecuteAbility(token, ability:SwitchModes(mode), targets, {
            sleep = abilityPause,
            symbols = {mode = mode},
        })
    end,
}

--------------------------------------------------------------------------------
-- Gweiadur.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Gweiadur: Snare Bow",
    category = "Main Actions",
    monsters = {"Wode Elf Gweiadur"},
    abilities = {"Snare Bow"},
    description = "Shoot the best enemy in range, then shift into cover.",
    score = StandardStrikeScore(1),
    execute = StandardStrikeExecute(),
}

--Snare Bow's 3-Malice rider: restrain an enemy next to the restrained target.
MonsterAI:RegisterPrompt{
    id = "Wode Elf Gweiadur: Snare Bow Restrain",
    prompts = {"Wode Elf Gweiadur:Invoked Ability"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        if abilityClone.targetType ~= "target" then
            local generic = MonsterAI.prompts["Invoked Ability"]
            if generic ~= nil then
                return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
            end
            return nil
        end
        if Malice() < 3 then
            return {targets = {}}
        end
        local source = abilityClone:GetRangeSource(casterToken)
        local range = abilityClone:GetRange(casterToken.properties, symbols)
        local best = nil
        for _,enemy in ipairs(LiveEnemiesOf(casterToken)) do
            if MonsterAI.TargetDistance(source, enemy) <= range
                and abilityClone:TargetPassesFilter(casterToken, enemy, symbols or {})
                and not HasCondition(enemy, "Restrained") then
                local score = StrikeTargetScore(enemy, 0)
                if best == nil or score > best.score then
                    best = {token = enemy, score = score}
                end
            end
        end
        if best == nil then
            return {targets = {}}
        end
        return {targets = {{token = best.token}}}
    end,
}

MonsterAI:RegisterMove{
    id = "Wode Elf Gweiadur: You Activated My Trap!",
    category = "Maneuvers",
    monsters = {"Wode Elf Gweiadur"},
    abilities = {"You Activated My Trap!"},
    description = "Spend 3 Malice to mark and slow two or more enemies in a cube.",
    score = function(self, ai, token, ability)
        if Malice() < 3 then
            return nil, "not enough Malice"
        end
        local plan = BestStandingCube(token, ability, function(enemies, allies)
            return enemies
        end, 2)
        if plan == nil then
            return nil, "no cube holds two enemies"
        end
        plan.score = math.min(0.9, 0.7 + (plan.enemies - 2)*0.06)
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        Speak(ai, token, self.id)
        local area = BuildCubeArea(token, ability:GetRange(token.properties),
            ability:GetRadius(token.properties), scoringInfo.center)
        local targets = TokensInArea(token, ability, area, {})
        ExecuteAreaAbility(ai, token, ability, area, targets)
    end,
}

--------------------------------------------------------------------------------
-- Sentry.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Sentry: Tracer Longbow",
    category = "Main Actions",
    monsters = {"Wode Elf Sentry"},
    abilities = {"Tracer Longbow"},
    description = "Shoot the best enemy; spend 3 Malice for up to three targets when two or more are in range.",
    score = function(self, ai, token, ability)
        if Malice() >= 3 then
            local volley = DeepCopy(ability)
            volley.numTargets = 3
            local loc = ai:FindBestMoveToUseStrike(token, volley, StrikeTargetScore)
            if loc ~= nil then
                local targets = SortedStrikeTargets(ai, token, volley, loc)
                if #targets >= 2 then
                    return {score = 1.1 + math.min(0.2, (#targets - 2)*0.1), loc = loc, mode = 2}
                end
            end
        end
        local loc, value = ai:FindBestMoveToUseStrike(token, ability, StrikeTargetScore)
        if loc ~= nil and (value == nil or value > 0) then
            return {score = 1, loc = loc, mode = 1}
        end
        return nil, "no enemy can be struck this turn"
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local mode = scoringInfo.mode or 1
        if mode == 2 and Malice() < 3 then
            mode = 1
        end
        local planning = ability
        if mode == 2 then
            planning = DeepCopy(ability)
            planning.numTargets = 3
        end
        local targets = SortedStrikeTargets(ai, token, planning, scoringInfo.loc)
        table.resize_array(targets, mode == 2 and 3 or 1)
        if mode == 2 and #targets < 2 then
            mode = 1
            table.resize_array(targets, 1)
        end
        ai:ExecuteAbility(token, ability:SwitchModes(mode), targets, {
            sleep = abilityPause,
            symbols = {mode = mode},
        })
    end,
}

MonsterAI:RegisterMove{
    id = "Wode Elf Sentry: Death Blossom",
    category = "Maneuvers",
    monsters = {"Wode Elf Sentry"},
    abilities = {"Death Blossom"},
    description = "Spend 2 Malice when two or more marked enemies are within 5.",
    score = function(self, ai, token, ability)
        if Malice() < 2 then
            return nil, "not enough Malice"
        end
        local range = ability:GetRange(token.properties)
        local marked = 0
        for _,enemy in ipairs(LiveEnemiesOf(token)) do
            if MonsterAI.TargetDistance(token, enemy) <= range and HasCondition(enemy, "Mark") then
                marked = marked + 1
            end
        end
        if marked < 2 then
            return nil, "fewer than two marked enemies within range"
        end
        return {score = math.min(0.9, 0.7 + (marked - 2)*0.08), marked = marked}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        Speak(ai, token, self.id)
        ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Warleader: Wodeblade.
--------------------------------------------------------------------------------

local function OffsetLoc(loc, dx, dy)
    local result = loc
    local horizontal = dx >= 0 and "east" or "west"
    local vertical = dy >= 0 and "north" or "south"
    for _=1,math.abs(dx) do
        result = result[horizontal]
    end
    for _=1,math.abs(dy) do
        result = result[vertical]
    end
    return result
end

--A free square next to `target` within 3 of `fromLoc`: where Wodeblade's
--teleport lands for the second strike.
local function TeleportSquareNextTo(ai, token, target, fromLoc)
    local best = nil
    for dx=-1,1 do
        for dy=-1,1 do
            if dx ~= 0 or dy ~= 0 then
                local loc = OffsetLoc(target.loc, dx, dy)
                if loc ~= nil and fromLoc:DistanceInTiles(loc) <= 3
                    and SquareIsEmptyFor(token, loc)
                    and (ai:TargetDistanceFromLoc(token, target, loc) or 99) <= 1 then
                    local enemies = 0
                    for _,enemy in ipairs(LiveEnemiesOf(token)) do
                        if (ai:TargetDistanceFromLoc(token, enemy, loc) or 99) <= 1 then
                            enemies = enemies + 1
                        end
                    end
                    if best == nil or enemies < best.enemies then
                        best = {loc = loc, enemies = enemies}
                    end
                end
            end
        end
    end
    return best ~= nil and best.loc or nil
end

--Wodeblade from `loc`: first an adjacent enemy, then a second adjacent one, or
--one reached by teleporting up to 3 squares. Returns {first, second,
--teleportLoc, value} or nil.
local function PlanWodebladeAt(ai, token, loc)
    local adjacent = {}
    local near = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        local distance = ai:TargetDistanceFromLoc(token, enemy, loc) or 99
        if distance <= 1 then
            adjacent[#adjacent+1] = enemy
        elseif distance <= 5 then
            near[#near+1] = enemy
        end
    end
    if #adjacent == 0 then
        return nil
    end
    table.sort(adjacent, function(a, b) return StrikeTargetScore(a, 0) > StrikeTargetScore(b, 0) end)
    local first = adjacent[1]
    if #adjacent >= 2 then
        return {
            first = first,
            second = adjacent[2],
            value = StrikeTargetScore(first, 0) + StrikeTargetScore(adjacent[2], 0),
        }
    end
    table.sort(near, function(a, b) return StrikeTargetScore(a, 0) > StrikeTargetScore(b, 0) end)
    for _,enemy in ipairs(near) do
        local landing = TeleportSquareNextTo(ai, token, enemy, loc)
        if landing ~= nil then
            return {
                first = first,
                second = enemy,
                teleportLoc = landing,
                value = StrikeTargetScore(first, 0) + StrikeTargetScore(enemy, 0) - 0.1,
            }
        end
    end
    return {first = first, value = StrikeTargetScore(first, 0)}
end

local function FindWodebladePlan(ai, token)
    local best = nil
    for _,info in pairs(ai.paths or {}) do
        local plan = PlanWodebladeAt(ai, token, info.loc)
        if plan ~= nil then
            plan.loc = info.loc
            local value = plan.value - (info.cost or 0)*0.001
            if best == nil or value > best.utility then
                plan.utility = value
                best = plan
            end
        end
    end
    return best
end

--The plan the Wodeblade prompts follow. A villain action invokes Wodeblade with
--no move first, so plan from where the warleader stands.
local function CurrentWodebladePlan(ai, token)
    local plan = g_wodebladePlans[token.charid]
    if plan == nil then
        plan = PlanWodebladeAt(ai, token, token.loc) or {}
        g_wodebladePlans[token.charid] = plan
    end
    return plan
end

local function AdjacentEnemyOtherThan(token, excludeId)
    local best = nil
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if enemy.charid ~= excludeId and MonsterAI.TargetDistance(token, enemy) <= 1 then
            local score = StrikeTargetScore(enemy, 0)
            if best == nil or score > best.score then
                best = {token = enemy, score = score}
            end
        end
    end
    return best ~= nil and best.token or nil
end

--Wodeblade's invoked steps all share the name "Invoked Ability": the first and
--second target picks (told apart by their prompt text), and the 2-Malice extra
--3 damage on restrained targets (a map ability with a Malice cost).
local function WarleaderInvokedPrompt(ai, invokerToken, casterToken, abilityClone, symbols, options)
    if casterToken.playerControlled then
        return nil
    end
    local text = abilityClone:try_get("targetTextOverride") or ""
    local plan = CurrentWodebladePlan(ai, casterToken)

    if string.find(text, "First") ~= nil then
        local first = plan.first
        if not LiveCreature(first) or MonsterAI.TargetDistance(casterToken, first) > 1 then
            first = AdjacentEnemyOtherThan(casterToken, nil)
            plan.first = first
        end
        if first == nil then
            return {targets = {}}
        end
        return {targets = {{token = first}}}
    end

    if string.find(text, "Second") ~= nil then
        local firstId = plan.first ~= nil and plan.first.charid or nil
        local second = plan.second
        if not LiveCreature(second) or MonsterAI.TargetDistance(casterToken, second) > 1 then
            second = AdjacentEnemyOtherThan(casterToken, firstId)
            plan.second = second
        end
        if second == nil then
            return {targets = {}}
        end
        return {targets = {{token = second}}}
    end

    if abilityClone.targetType == "map" then
        if Malice() < 4 then
            return {targets = {}}
        end
        local targets = {}
        for _,target in ipairs({plan.first, plan.second}) do
            if LiveCreature(target) and HasCondition(target, "Restrained")
                and abilityClone:TargetPassesFilter(casterToken, target, symbols or {}) then
                targets[#targets+1] = {token = target}
            end
        end
        return {targets = targets}
    end

    local generic = MonsterAI.prompts["Invoked Ability"]
    if generic ~= nil then
        return generic.handler(ai, invokerToken, casterToken, abilityClone, symbols, options)
    end
    return nil
end

MonsterAI:RegisterPrompt{
    id = "Wode Elf Warleader: Wodeblade Steps",
    prompts = {"Wode Elf Warleader:Invoked Ability"},
    handler = WarleaderInvokedPrompt,
}

--The power roll hits the creatures carrying Wodeblade Target. Aim it at this
--cast's two picks, in case an earlier cast's marker is still on someone.
MonsterAI:RegisterPrompt{
    id = "Wode Elf Warleader: Wodeblade Power Roll",
    prompts = {"Wode Elf Warleader:Wodeblade Power Roll"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local plan = CurrentWodebladePlan(ai, casterToken)
        local targets = {}
        for _,target in ipairs({plan.first, plan.second}) do
            if LiveCreature(target) and abilityClone:TargetPassesFilter(casterToken, target, symbols or {}) then
                targets[#targets+1] = {token = target}
            end
        end
        return {targets = targets}
    end,
}

--Suppressing Volley and Is it Now or is it Then? invoke Wodeblade by name.
MonsterAI:RegisterPrompt{
    id = "Wode Elf Warleader: Named Wodeblade",
    prompts = {"Wode Elf Warleader:Wodeblade"},
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        if casterToken.playerControlled then
            return nil
        end
        local plan = CurrentWodebladePlan(ai, casterToken)
        if plan.first == nil then
            return {targets = {}}
        end
        return {targets = {{token = casterToken}}}
    end,
}

local function ExecuteWodeblade(ai, token, ability, plan)
    g_wodebladePlans[token.charid] = plan
    local ok, err = pcall(function()
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end)
    g_wodebladePlans[token.charid] = nil
    if not ok then
        error(err)
    end
end

MonsterAI:RegisterMove{
    id = "Wode Elf Warleader: Wodeblade",
    category = "Main Actions",
    monsters = {"Wode Elf Warleader"},
    abilities = {"Wodeblade"},
    description = "Strike an adjacent enemy, teleport up to 3 next to a second, and strike it too.",
    score = function(self, ai, token, ability)
        local plan = FindWodebladePlan(ai, token)
        if plan == nil then
            return nil, "no enemy can be reached"
        end
        plan.score = plan.second ~= nil and 1.2 or 1
        return plan
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local plan = PlanWodebladeAt(ai, token, token.loc)
        if plan == nil then
            return
        end
        ExecuteWodeblade(ai, token, ability, plan)
    end,
}

--------------------------------------------------------------------------------
-- Warleader: Fairness is a Human Concept and villain actions.
--------------------------------------------------------------------------------

local function HasEnemyInFreeStrikeReach(ally)
    local reach = ThreatReach(ally)
    local limit = reach.range >= 5 and 5 or 1
    for _,enemy in ipairs(LiveEnemiesOf(ally)) do
        if MonsterAI.TargetDistance(ally, enemy) <= limit and CanSee(ally, enemy) then
            return true
        end
    end
    return false
end

--Allies in `range` of the warleader with an enemy to free strike.
local function AlliesWithFreeStrikes(token, range, nonMinionsOnly)
    local inRange = {}
    local strikers = 0
    for _,ally in ipairs(LiveAlliesOf(token)) do
        if InCombat(ally) and MonsterAI.TargetDistance(token, ally) <= range
            and not (nonMinionsOnly and ally.properties.minion) then
            inRange[#inRange+1] = ally
            if HasEnemyInFreeStrikeReach(ally) then
                strikers = strikers + 1
            end
        end
    end
    return inRange, strikers
end

MonsterAI:RegisterMove{
    id = "Wode Elf Warleader: Fairness is a Human Concept",
    category = "Maneuvers",
    monsters = {"Wode Elf Warleader"},
    abilities = {"Fairness is a Human Concept"},
    description = "Spend 5 Malice when two or more non-minion allies within 10 have a free strike to make.",
    score = function(self, ai, token, ability)
        if Malice() < 5 then
            return nil, "not enough Malice"
        end
        local _, strikers = AlliesWithFreeStrikes(token, ability:GetRange(token.properties), true)
        if strikers < 2 then
            return nil, "fewer than two non-minion allies have a free strike"
        end
        return {score = math.min(0.9, 0.62 + strikers*0.08), strikers = strikers}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        Speak(ai, token, self.id)
        local allies = AlliesWithFreeStrikes(token, ability:GetRange(token.properties), true)
        WithTokenControl(ai, allies, function()
            ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
        end)
    end,
}

local function EnemiesWithin(token, range)
    local result = {}
    for _,enemy in ipairs(LiveEnemiesOf(token)) do
        if MonsterAI.TargetDistance(token, enemy) <= range then
            result[#result+1] = enemy
        end
    end
    return result
end

MonsterAI:RegisterVillainAction{
    id = "Wode Elf Warleader: You Will All Witness my Blade",
    monsters = {"Wode Elf Warleader"},
    abilities = {"You Will All Witness my Blade"},
    description = "Wodeblade every enemy within 5 with an edge; spend 2 Malice for +3 damage on the restrained.",
    score = function(self, ai, token, ability, context)
        local enemies = EnemiesWithin(token, ability:GetRange(token.properties))
        if #enemies == 0 then
            return nil, "no enemy within 5"
        end
        return {score = math.min(1, 0.35 + #enemies*0.2), enemies = #enemies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, self.id)
        local mode = 1
        if Malice() >= 4 and HasModeExpend(ability, 2) then
            mode = 2
        end
        ai:ExecuteAbility(token, ability:SwitchModes(mode), nil, {
            sleep = abilityPause,
            symbols = {mode = mode},
        })
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Wode Elf Warleader: Suppressing Volley",
    monsters = {"Wode Elf Warleader"},
    abilities = {"Suppressing Volley"},
    description = "Wodeblade from where the warleader stands, then every ally within 5 free strikes.",
    score = function(self, ai, token, ability, context)
        local plan = PlanWodebladeAt(ai, token, token.loc)
        local _, strikers = AlliesWithFreeStrikes(token, ability:GetRange(token.properties), false)
        local value = (plan ~= nil and 0.25 + (plan.second ~= nil and 0.15 or 0) or 0) + strikers*0.12
        if plan == nil and strikers < 2 then
            return nil, "no Wodeblade target and fewer than two allies can free strike"
        end
        return {score = math.min(1, 0.3 + value), strikers = strikers}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        local allies = AlliesWithFreeStrikes(token, ability:GetRange(token.properties), false)
        g_wodebladePlans[token.charid] = PlanWodebladeAt(ai, token, token.loc) or {}
        local ok, err = pcall(function()
            WithTokenControl(ai, allies, function()
                ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
            end)
        end)
        g_wodebladePlans[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

MonsterAI:RegisterVillainAction{
    id = "Wode Elf Warleader: Is it Now or is it Then?",
    monsters = {"Wode Elf Warleader"},
    abilities = {"Is it Now or is it Then?"},
    description = "Turn the warleader and allies within 5 invisible for the round, then Wodeblade.",
    score = function(self, ai, token, ability, context)
        local plan = PlanWodebladeAt(ai, token, token.loc)
        local allies = 0
        for _,ally in ipairs(LiveAlliesOf(token)) do
            if MonsterAI.TargetDistance(token, ally) <= ability:GetRange(token.properties) then
                allies = allies + 1
            end
        end
        local enemiesNear = #EnemiesWithin(token, 10)
        if enemiesNear == 0 then
            return nil, "no enemy near"
        end
        local value = 0.45 + math.min(0.25, allies*0.05) + (plan ~= nil and 0.2 or 0)
        return {score = math.min(1, value), allies = allies}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        Speak(ai, token, self.id)
        g_wodebladePlans[token.charid] = PlanWodebladeAt(ai, token, token.loc) or {}
        local ok, err = pcall(function()
            ai:ExecuteAbility(token, ability, nil, {sleep = abilityPause})
        end)
        g_wodebladePlans[token.charid] = nil
        if not ok then
            error(err)
        end
    end,
}

--------------------------------------------------------------------------------
-- Wodenelg.
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wodenelg: Gore",
    category = "Main Actions",
    monsters = {"Wodenelg"},
    abilities = {"Gore"},
    description = "Charge the best enemy; the rider free strikes after the charge.",
    score = StandardStrikeScore(1),
    execute = function(self, ai, token, scoringInfo, ability)
        MoveCinematically(ai, token, scoringInfo.loc)
        local targets = SortedStrikeTargets(ai, token, ability, scoringInfo.loc)
        table.resize_array(targets, 1)
        local riders = {}
        pcall(function()
            for _,rider in ipairs(token.riders or {}) do
                riders[#riders+1] = rider
            end
        end)
        WithTokenControl(ai, riders, function()
            ai:ExecuteAbility(token, ability, targets, {sleep = abilityPause})
        end)
    end,
}

MonsterAI:RegisterMove{
    id = "Wodenelg: Where I End the Woods Begin",
    category = "Maneuvers",
    monsters = {"Wodenelg"},
    abilities = {"Where I End the Woods Begin"},
    description = "Spend 3 Malice to turn the wodenelg and rider invisible when an enemy is close.",
    score = function(self, ai, token, ability)
        if Malice() < 3 or HasCondition(token, "Invisible") then
            return nil, "not enough Malice, or already invisible"
        end
        if #EnemiesWithin(token, 6) == 0 then
            return nil, "no enemy close enough to matter"
        end
        local riders = 0
        pcall(function() riders = #(token.riders or {}) end)
        return {score = 0.66 + (riders > 0 and 0.06 or 0)}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = abilityPause})
    end,
}

--------------------------------------------------------------------------------
-- Arrowswift (retainer).
--------------------------------------------------------------------------------

MonsterAI:RegisterMove{
    id = "Wode Elf Arrowswift: Longshot",
    category = "Main Actions",
    monsters = {"Wode Elf Arrowswift"},
    abilities = {"Longshot"},
    description = "Shoot the best enemy in range.",
    score = StandardStrikeScore(1),
    execute = StandardStrikeExecute(),
}
