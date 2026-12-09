local mod = dmhub.GetModLoading()

--Wraps a speech line that is said to the heroes, so it is spoken in a language
--they share (see "Speech audiences" in MonsterAI.lua).
local H = MonsterAI.ToHeroes

--The usual target score: 1 per target, 0.1 per edge, plus the slight lean
--toward targets with more Stamina left (MonsterAI.TargetStaminaBias), so
--monsters spread their damage instead of always striking whoever comes first.
local function StandardStrikeTargetScore(target, edges)
    if target.isObject or target.properties == nil then
        return 0.1
    end
    return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(target)
end

--Finds the strike targets from loc, best first by StandardStrikeTargetScore.
--ExecuteAbility keeps the first ones up to the ability's target count, so the
--strike goes at the targets the plan scored rather than list order.
local function FindRankedTargetsOfStrike(ai, token, ability, loc)
    local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
    table.sort(targets, function(a, b)
        return StandardStrikeTargetScore(a.token, a.edges) > StandardStrikeTargetScore(b.token, b.edges)
    end)
    return targets
end

local function GenerateStandardStrikeScoreFunction(score)
    return function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability, StandardStrikeTargetScore)
        if loc ~= nil then
            return {score = score, loc = loc}
        end
    end
end

local function GenerateStandardStrikeExecuteFunction()
    return function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)

        local targets = FindRankedTargetsOfStrike(ai, token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end
end

--The two generic free strikes score 0.2, so on a tie whichever was scored
--first won, and a melee monster often plinked from range instead of charging.
--The one that does not suit the signature's reach (MonsterAI.SignatureReach)
--scores a little less, so the other wins the tie. Neither changes for a
--monster whose signature is both melee and ranged, or that has none.
local g_freeStrikeScore = 0.2
local g_offReachFreeStrikeScore = 0.19

local function FreeStrikeScoreFunction(reach)
    local standard = GenerateStandardStrikeScoreFunction(g_freeStrikeScore)
    return function(self, ai, token, ability)
        local result = standard(self, ai, token, ability)
        if result ~= nil then
            local signatureReach = MonsterAI.SignatureReach(token)
            if (signatureReach == "melee" or signatureReach == "ranged") and signatureReach ~= reach then
                result.score = g_offReachFreeStrikeScore
            end
        end
        return result
    end
end

MonsterAI:RegisterMove{
    id = "Charge and Free Strike",
    category = "Basic Strikes",
    description = "Move to melee range and use a free strike, charging if possible. This is a generic move that is used if no other good options are available.",
    abilities = {"Melee Free Strike"},
    score = FreeStrikeScoreFunction("melee"),
    --never scores above 0.2, so it is not even scored once a better move is found.
    maxScore = g_freeStrikeScore,
    execute = GenerateStandardStrikeExecuteFunction(),
}

MonsterAI:RegisterMove{
    id = "Ranged Free Strike",
    category = "Basic Strikes",
    description = "Move to ranged attack range and use a free strike. This is a generic move that is used if no other good options are available.",
    abilities = {"Ranged Free Strike"},
    score = FreeStrikeScoreFunction("ranged"),
    --never scores above 0.2, so it is not even scored once a better move is found.
    maxScore = g_freeStrikeScore,
    execute = GenerateStandardStrikeExecuteFunction(),
}

local function GetKnockbackScoringFunction(token)
    local might = token.properties:GetAttribute("mgt"):Modifier()
    local oursize = token.properties:CreatureSizeWhenBeingForceMoved()
    return function(targetToken)
        if targetToken.properties:HasNamedCondition("Grabbed") then
            --don't knockback someone who we've grabbed.
            return -100
        end

        local size = targetToken.properties:CreatureSizeWhenBeingForceMoved()
        local result = 0.2 - targetToken.properties:Stability()*0.06 + might*0.06

        if oursize > size then
            result = result + 0.06
        end

        if targetToken.properties:CannotBeForceMoved() then
            --don't bother knockback on someone who can't be force moved.
            result = result - 100
        end

        return result
    end
end

--Score added per point of expected forced-movement damage, and the cap on a
--knockback's total score: under a signature strike (1.0), so the main action
--still goes first and the push cannot shove its target out of reach.
MonsterAI.knockbackDamageWeight = 0.05
MonsterAI.knockbackMaxScore = 0.9

--The forced movement in each power roll tier of an ability such as Knockback
--("Push 1", "Push 2", "Push 3"): movement type and per-tier distances, or nil.
local function ForcedMoveTierDistances(ability)
    for _,behavior in ipairs(ability.behaviors or {}) do
        local tiers = behavior:try_get("tiers")
        if tiers ~= nil then
            local movement = nil
            local distances = {}
            for i=1,3 do
                local text = string.lower(tiers[i] or "")
                for _,candidate in ipairs({"push", "pull", "slide"}) do
                    local n = tonumber(string.match(text, candidate .. "%s+(%d+)"))
                    if n ~= nil and (movement == nil or movement == candidate) then
                        movement = candidate
                        distances[i] = n
                        break
                    end
                end
            end
            if movement ~= nil then
                return movement, distances
            end
        end
    end
    return nil, nil
end

--Chance of each tier on 2d10 + bonus (tier 1 at 11 or less, tier 3 at 17+).
local function PowerRollTierChances(bonus)
    local chances = {0, 0, 0}
    for a=1,10 do
        for b=1,10 do
            local total = a + b + bonus
            local tier = 1
            if total >= 17 then
                tier = 3
            elseif total >= 12 then
                tier = 2
            end
            chances[tier] = chances[tier] + 0.01
        end
    end
    return chances
end

--How far a tier's forced movement really moves targetToken, by the rules in
--MCDMAbilityBehavior: less Stability, +1 Big Versus Little on a melee weapon
--ability, plus the target's Forced Movement Increase and the pusher's bonus.
local function ForcedMoveDistanceAgainst(token, ability, targetToken, movement, distance)
    local target = targetToken.properties
    local sizeBonus = 0
    if ability:HasKeyword("Weapon") and ability:HasKeyword("Melee") then
        local isKnockback = ability:IsKnockbackManeuver()
        if token.properties:CreatureSizeWhenForceMoving(isKnockback) > target:CreatureSizeWhenBeingForceMoved(isKnockback) then
            sizeBonus = 1
        end
    end
    local stability = target:Stability()
    --An ally chooses not to resist, so its stability is ignored.
    if token:IsFriend(targetToken) or token.properties:CalculateNamedCustomAttribute("Ignore Stability") > 0 then
        stability = 0
    end
    return math.max(0, distance - stability + sizeBonus
        + target:CalculateNamedCustomAttribute("Forced Movement Increase")
        + token.properties:ForcedMovementBonus(movement))
end

--Plans the knockback: the square to strike from and the target, scored by the
--old preferences (smaller, less stable targets) plus the damage the push is
--expected to deal from that square -- into walls, into other heroes, off
--ledges -- weighted by the chance of rolling each tier.
local function PlanKnockback(ai, token, ability)
    local baseScore = GetKnockbackScoringFunction(token)
    local movement, distances = ForcedMoveTierDistances(ability)
    local might = token.properties:GetAttribute("mgt"):Modifier()
    local chances = PowerRollTierChances(might)

    local expectedDamageMemo = {}
    local function ExpectedDamage(targetToken, attackerLoc)
        if movement == nil or distances == nil
            or targetToken.properties:CalculateNamedCustomAttribute("Cannot Be Force Moved") > 0 then
            return 0
        end
        local key = targetToken.charid .. "@" .. attackerLoc.str
        local cached = expectedDamageMemo[key]
        if cached ~= nil then
            return cached
        end
        local expected = 0
        local byDistance = {}
        for tier=1,3 do
            local distance = ForcedMoveDistanceAgainst(token, ability, targetToken, movement, distances[tier] or 0)
            if distance > 0 then
                local damage = byDistance[distance]
                if damage == nil then
                    damage = MonsterAI.BestForcedMoveDamage(token, targetToken, movement, distance, attackerLoc)
                    byDistance[distance] = damage
                end
                expected = expected + chances[tier]*damage
            end
        end
        expectedDamageMemo[key] = expected
        return expected
    end

    local best = nil
    for _,info in pairs(ai.paths) do
        for _,target in ipairs(ai:FindValidTargetsOfStrike(token, ability, info.loc)) do
            local damage = ExpectedDamage(target.token, target.charge or info.loc)
            local score = baseScore(target.token) + damage*MonsterAI.knockbackDamageWeight
            score = math.min(score, MonsterAI.knockbackMaxScore) - info.cost*0.001
            if score > 0 and (best == nil or score > best.score) then
                best = {score = score, loc = info.loc, targetid = target.token.charid, expectedDamage = damage}
            end
        end
    end

    if best ~= nil then
        ai:LogDecision("TARGET PLAN", {
            ability = ability.name,
            score = best.score,
            targets = ai.TargetsLogName({{token = dmhub.GetTokenById(best.targetid)}}),
            plan = string.format("move-to %s; expected-push-damage=%.2f", ai.LocLogName(best.loc), best.expectedDamage),
        })
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Knockback",
    category = "Maneuvers",
    description = "Maneuver: The generic knockback maneuver. Monsters pick the target and square that let the push deal the most damage (into walls, other enemies or off ledges, never into their allies), then prefer knocking back smaller and less stable targets. They won't knockback a grabbed target or a target that cannot be force moved, such as a restrained target.",
    abilities = {"Knockback"},
    score = function(self, ai, token, ability)
        return PlanKnockback(ai, token, ability)
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, ai:VoiceLines(token, "knockback", {"Knockback!", H"I'll give you a good shove"}))
        ai.Sleep(0.5)

        --the planned target first, then the old preference order.
        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        local scorefn = GetKnockbackScoringFunction(token)
        table.sort(targets, function(a,b)
            local aPlanned = a.token.charid == scoringInfo.targetid
            local bPlanned = b.token.charid == scoringInfo.targetid
            if aPlanned ~= bPlanned then
                return aPlanned
            end
            return scorefn(a.token) > scorefn(b.token)
        end)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

local function GetGrabScoringFunction(token)
    local might = token.properties:GetAttribute("mgt"):Modifier()
    local stamina = token.properties:CurrentHitpoints()
    return function(targetToken)
        local staminaAdjustment = 0
        if stamina < 12 then
            --do not use since we are too low stamina.
            staminaAdjustment = -100
        elseif stamina < 20 then
            staminaAdjustment = -0.04
        end
        if targetToken.properties:HasNamedCondition("Grabbed") then
            --they are already grabbed.
            return -100
        end

        --the higher speed a target is the more valuable it is to grab it.
        local targetSpeed = targetToken.properties:CurrentMovementSpeed()
        return 0.08 + might*0.08 + (targetSpeed-6)*0.04 + staminaAdjustment
    end
end

MonsterAI:RegisterMove{
    id = "Grab",
    category = "Maneuvers",
    abilities = {"Grab"},
    description = "Grab: The generic grab maneuver. Only targets creatures that aren't already grabbed. Preferred by monsters with high might, and prefer to use on high speed targets. Monsters with low remaining stamina will avoid using grab, since an easily killed monster is not valuable for grabbing.",
    score = function(self, ai, token, ability)
        local loc, score = ai:FindBestMoveToUseStrike(token, ability, GetGrabScoringFunction(token))
        if loc ~= nil then
            return {score = score, loc = loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, ai:VoiceLines(token, "grab", {H"I'll get my hands on you!", H"I'll grab you!", H"You're not getting away!"}))
        ai.Sleep(0.5)

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

--Escape Grab ------------------------------------------------------------------
--The Grabbed condition gives the grabbed creature the Escape Grab maneuver. It
--has two modes: Careful (1), where a tier 2 result fails safely, and Reckless
--(2), where a tier 2 result escapes but lets the grabber make a melee free
--strike first.
local g_grabbedConditionId = "70504ebe-3899-41d3-9f60-74b52ce35e39"
local g_escapeGrabCareful = 1
local g_escapeGrabReckless = 2

--Score when the monster can survive the grabber's free strike. Above a
--standard signature strike (1.0) on purpose: escaping first gives back the
--monster's movement and removes the grabbed bane, and its main action is still
--left for the next cycle. Plus escapeGrabCharacteristicWeight per point of the
--monster's better of Might and Agility, the roll's characteristic.
MonsterAI.escapeGrabScore = 1.1
MonsterAI.escapeGrabCharacteristicWeight = 0.1
--Score when it can't survive that hit: a Careful attempt (which never provokes
--the free strike), below free strikes (0.2), so it only happens with a
--maneuver left over after fighting.
MonsterAI.escapeGrabLastResortScore = 0.05

--The token that has this creature grabbed, or nil. Read from the condition's
--caster rather than _tmp_grabbedby, which the engine can wipe mid-turn.
local function EscapeGrabGrabber(token)
    local inflicted = token.properties:try_get("inflictedConditions")
    local grabbed = inflicted ~= nil and inflicted[g_grabbedConditionId] or nil
    if grabbed == nil then
        return nil, false
    end
    local casterInfo = grabbed.casterInfo
    local tokenid = casterInfo ~= nil and casterInfo.tokenid or nil
    local grabber = tokenid ~= nil and dmhub.GetTokenById(tokenid) or nil
    if grabber == nil or not grabber.valid or grabber.properties == nil then
        return nil, true
    end
    return grabber, true
end

local g_characteristicLetters = {M = "mgt", A = "agl", R = "rea", I = "inu", P = "prs"}

--Damage of a hero-style free strike tier such as "7 + M or A damage": the
--number plus the best characteristic named. nil when the text has no damage.
local function TierTextDamage(creatureProps, text)
    if type(text) ~= "string" then
        return nil
    end
    local damagePart = string.match(text, "^(.-)damage")
    if damagePart == nil then
        return nil
    end
    local base = tonumber(string.match(damagePart, "%d+"))
    if base == nil then
        return nil
    end
    local best = nil
    for letter in string.gmatch(damagePart, "%f[%a](%u)%f[%A]") do
        local attrid = g_characteristicLetters[letter]
        if attrid ~= nil then
            local value = creatureProps:GetAttribute(attrid):Modifier()
            if best == nil or value > best then
                best = value
            end
        end
    end
    return base + (best or 0)
end

--The grabber's melee free strike damage on a tier 3 result, or nil when it
--can't be worked out. A monster's free strike is one flat number; a hero's is
--the tier 3 row of their melee Basic Attack.
local function GrabberFreeStrikeTier3Damage(grabber)
    local props = grabber.properties
    local flat = 0
    pcall(function() flat = props:OpportunityAttack() end)
    if type(flat) == "number" and flat > 0 then
        return flat
    end

    local best = nil
    for _,ability in ipairs(props:GetActivatedAbilities() or {}) do
        if ability.categorization == "Basic Attack" then
            local melee = ability
            if ability.meleeAndRanged then
                melee = ability.meleeVariation
            elseif not (ability.name == "Melee Free Strike" or ability:HasKeyword("Melee")) then
                melee = nil
            end
            for _,behavior in ipairs(melee ~= nil and melee:try_get("behaviors", {}) or {}) do
                if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                    local damage = TierTextDamage(props, behavior:try_get("tiers", {})[3])
                    if damage ~= nil and (best == nil or damage > best) then
                        best = damage
                    end
                end
            end
        end
    end
    return best
end

MonsterAI:RegisterMove{
    id = "Escape Grab",
    category = "Maneuvers",
    abilities = {"Escape Grab"},
    description = "Escape Grab: the generic escape maneuver, used only while grabbed. If the monster can survive the grabber's tier 3 free strike, it escapes before acting, accepting the free strike on a tier 2 result (Reckless), and prefers this over most other maneuvers, more so with high Might or Agility. A monster that can't survive that hit fights on, and only tries a Careful escape with a maneuver left over.",
    score = function(self, ai, token, ability)
        local grabber, grabbed = EscapeGrabGrabber(token)
        if not grabbed then
            return nil, "not grabbed"
        end

        local props = token.properties
        local stamina = props:CurrentHitpoints() + props:TemporaryHitpoints()
        --An unknown grabber or free strike counts as survivable.
        local hit = grabber ~= nil and GrabberFreeStrikeTier3Damage(grabber) or nil
        if hit ~= nil and stamina <= hit then
            return {score = MonsterAI.escapeGrabLastResortScore, loc = token.loc,
                mode = g_escapeGrabCareful, freeStrikeDamage = hit}
        end

        local characteristic = math.max(props:GetAttribute("mgt"):Modifier(), props:GetAttribute("agl"):Modifier())
        return {
            score = MonsterAI.escapeGrabScore + characteristic*MonsterAI.escapeGrabCharacteristicWeight,
            loc = token.loc,
            mode = g_escapeGrabReckless,
            freeStrikeDamage = hit,
        }
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local mode = scoringInfo.mode or g_escapeGrabCareful
        ai:ExecuteAbility(token, ability:SwitchModes(mode), {{token = token}}, {
            symbols = {mode = mode},
        })
    end,
}

MonsterAI:RegisterMove{
    id = "Aid Attack",
    category = "Maneuvers",
    description = "Maneuver: The generic aid attack maneuver. Will usually be less preferred than knockback unless the creature is large or stable.",
    abilities = {"Aid Attack"},
    score = function(self, ai, token, ability)
        --TODO: be selective about target, positioning, etc for knockback.
        local targets = ai:FindValidTargetsOfStrike(token, ability, token.loc)
        --remove any targets that already have aid attack.
        if targets ~= nil then
            for i=#targets,1,-1 do
                if targets[i].token.properties._tmp_ai_aidAttack then
                    table.remove(targets, i)
                end
            end
        end

        if targets ~= nil and #targets > 0 then
            return {score = 0.1, loc = token.loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, ai:VoiceLines(token, "aidAttack", {"Aid Attack!", "Help me get them!"}))
        ai.Sleep(0.5)

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

--Solo Action is the same 5 Malice "extra main action" in every solo monster's
--group, so one rule covers them all. A band that registers its own Solo Action
--(e.g. the Emerald Dragon, which keeps Malice back) is left to that rule.
local g_soloActionName = "Solo Action"
local g_soloActionId = "Generic Malice: Solo Action"

local function HasBandSoloAction(ai, token)
    for id, registration in pairs(ai.maliceAbilities) do
        if id ~= g_soloActionId and (registration.abilities or {})[1] == g_soloActionName
            and MonsterAI.MaliceAbilityMatchesMonster(token, registration, true) then
            return true
        end
    end
    return false
end

MonsterAI:RegisterMaliceAbility{
    id = g_soloActionId,
    abilities = {g_soloActionName},
    description = "Spend 5 Malice for an extra main action while enemies remain. Monsters with their own Solo Action AI use that instead.",
    score = function(self, ai, token, ability, context)
        if HasBandSoloAction(ai, token) then
            return nil, "this monster's own AI decides Solo Action"
        end
        if #(context.enemyTokens or {}) == 0 then
            return nil, "no enemies"
        end
        return {score = 0.78}
    end,
}

MonsterAI:RegisterMove{
    id = "Spear Charge",
    category = "Main Actions",
    description = "Goblin Warrior spear charge action, uses charge to get in range.",
    monsters = {"Goblin Warrior"},
    abilities = {"Spear Charge"},
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability)
        if loc ~= nil then
            return {score = 1, loc = loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Bury the Point",
    category = "Main Actions",
    description = "Bury the Point Malice ability. This will be preferred over using Spear Charge if the target is reachable.",
    monsters = {"Goblin Warrior"},
    abilities = {"Bury the Point"},
    score = GenerateStandardStrikeScoreFunction(2),
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})

        ai.Sleep(1.0)
        ai:Speech(token, {"Bury the Point!", H"I'll bury this spear in you!"})
        ai.Sleep(0.5)

        local targets = FindRankedTargetsOfStrike(ai, token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end
}

MonsterAI:RegisterMove{
    id = "Shadow Chains",
    category = "Main Actions",
    description = "Shadow Chains Malice ability. This is the Goblin Assassin's preferred ability as long as they can hit three targets.",
    monsters = {"Goblin Pirate Assassin", "Goblin Assassin"},
    abilities = {"Shadow Chains"},
    score = function(self, ai, token, ability)
        local loc,score = ai:FindBestMoveToUseStrike(token, ability)
        if loc ~= nil then
            return {score = score*0.4, loc = loc} --the scoring will make it more desirable than sword stab as long as there are three targets.
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(1.0)
        ai:Speech(token, "Shadow Chains!")

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Sword Stab",
    category = "Main Actions",
    description = "The Goblin Assassin's main ability. Used when Shadow Chains is not optimal or they can't afford the malice.",
    monsters = {"Goblin Pirate Assassin", "Goblin Assassin"},
    abilities = {"Sword Stab"},
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability)
        if loc ~= nil then
            return {score = 1, loc = loc}
        end
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})

        ai:Speech(token, {H"Take this!", H"Feel my blade!", H"Die!"})
        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Hide in Concealment",
    category = "Maneuvers",
    description = "Move to an available concealed location and hide.",
    monsters = {"Goblin Pirate Assassin", "Goblin Assassin"},
    abilities = {"Hide"},
    score = function(self, ai, token, ability)
        if token.properties:HasNamedCondition("Hidden") then
            return nil
        end
        local loc = ai:FindReachableConcealment()
        if loc ~= nil then
            return {score = 0.5, loc = loc}
        end

        return nil
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:Speech(token, {H"You can't catch me!", H"Now you see me, now you don't!", H"Try to find me!"})
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})

        ai:ExecuteAbility(token, ability, {})
    end,
}

MonsterAI:RegisterMove{
    id = "Shadow Drag",
    category = "Main Actions",
    monsters = {"Bugbear Channeler"},
    abilities = {"Shadow Drag"},
    description = "Bugbear Channeler's Shadow Drag ability, pulls targets maximizing collision damage if possible.",
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability)
        if loc ~= nil then
            local targets = ai:FindValidTargetsOfStrike(token, ability, loc)
            return {score = math.min(#targets,2), loc = loc}
        end

        return nil
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, {"Shadow Drag!", H"I'll pull you over here!"})
        ai.Sleep(0.5)

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Twist Shape",
    category = "Main Actions",
    monsters = {"Bugbear Channeler"},
    abilities = {"Twist Shape"},
    description = "Bugbear Channeler's Twist Shape ability. This will be preferred over Shadow Drag if we can afford the malice.",
    score = function(self, ai, token, ability)
        local loc = ai:FindBestMoveToUseStrike(token, ability)
        if loc ~= nil then
            return {score = 2.5, loc = loc}
        end

        return nil
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, {H"I'll warp your very existence!", "Twist Shape!"})
        ai.Sleep(0.5)

        local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Blistering Element",
    category = "Main Actions",
    monsters = {"Bugbear Channeler"},
    abilities = {"Blistering Element"},
    description = "The Bugbear Channeler will run to the middle of a cluster of enemies to use this ability. It will be preferred over other abilities if it can hit at least three targets.",
    score = function(self, ai, token, ability)
        local loc, score = ai:FindBestMoveToUseBurst(token, ability)
        return {score = score*0.9, loc = loc} --this scoring will make it prefers to use drag unless it can get three heroes.
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        ai:Speech(token, {"Blistering Element!", H"I'll end you all!"})
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, ability)
    end,
}

MonsterAI:RegisterMove{
    id = "Two Shot",
    category = "Main Actions",
    monsters = {"Ryll"},
    abilities = {"Two Shot"},
    description = "Will position to hit two targets if possible.",
    score = GenerateStandardStrikeScoreFunction(1),
    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        local targets = FindRankedTargetsOfStrike(ai, token, ability, scoringInfo.loc)
        ai.Sleep(0.5)
        if #targets >= 2 then
            ai:Speech(token, {"Two arrows notched!", H"Both of you at once!"})
        else
            ai:Speech(token, {"Just one arrow today.", "Two stones, but only one bird."})
        end
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Razor Claws",
    category = "Main Actions",
    monsters = {"Ghoul"},
    abilities = {"Razor Claws"},
    description = "Ghoul's preferred melee attack.",
    score = GenerateStandardStrikeScoreFunction(1),
    execute = GenerateStandardStrikeExecuteFunction(),
}

--A leap then a claw looks like a charge: Razor Claws with a 3-square charge
--engages the AI's leap probe (chargeDistanceOverride), and each target's
--.charge is the square the ghoul jumps to.
local function LeapAndClawPlanningStrike(razorClawsAbility)
    local fakeAbility = DeepCopy(razorClawsAbility)
    fakeAbility:AddKeyword("Charge")
    fakeAbility.chargeDistanceOverride = 3
    return fakeAbility
end

--Only leap on targets small enough for the leap to knock prone.
local function LeapAndClawTargetScore(targetToken, edges)
    if targetToken.tileSize > 1 then
        return -1
    end
    return 2
end

--Valid targets from loc, best first by the score the plan was chosen with.
local function LeapAndClawRankedTargets(ai, token, fakeAbility, loc)
    local targets = ai:FindValidTargetsOfStrike(token, fakeAbility, loc)
    table.sort(targets, function(a, b)
        local sa, sb = LeapAndClawTargetScore(a.token, a.edges), LeapAndClawTargetScore(b.token, b.edges)
        if sa ~= sb then
            return sa > sb
        end
        return a.edges > b.edges
    end)
    return targets
end

MonsterAI:RegisterMove{
    id = "Leap and Claw",
    category = "Maneuvers",
    monsters = {"Ghoul"},
    abilities = {"Leap", "Razor Claws"},
    description = "Ghouls will use their Leap ability to target size 1 creatures. Then they will move adjacent to them and use Razor Claws.",
    score = function(self, ai, token, leapAbility, razorClawsAbility)
        --Plan with the same synthetic strike execute uses (Razor Claws with a
        --3-square charge standing in for the leap), and carry the chosen target
        --to execute. Planning with Leap itself and re-picking targets[1] in
        --execute made the ghoul score one hero and leap on another (2026-10-18).
        local fakeAbility = LeapAndClawPlanningStrike(razorClawsAbility)
        local loc, score = ai:FindBestMoveToUseStrike(token, fakeAbility, LeapAndClawTargetScore)
        if loc == nil or score == nil or score <= 0 then
            return nil
        end
        local target = nil
        for _,info in ipairs(LeapAndClawRankedTargets(ai, token, fakeAbility, loc)) do
            if info.charge ~= nil and LeapAndClawTargetScore(info.token, info.edges) > 0 then
                target = info.token
                break
            end
        end
        if target == nil then
            return nil, "no leap lands next to a target from the best square"
        end
        return {score = score, loc = loc, target = target}
    end,
    execute = function(self, ai, token, scoringInfo, leapAbility, razorClawsAbility)
        local fakeAbility = LeapAndClawPlanningStrike(razorClawsAbility)

        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)
        if not MonsterAI.TokenIsLiveCombatant(scoringInfo.target) then
            return
        end

        --Re-probe the jump now the ghoul has moved, but only toward the planned target.
        local targets = {}
        for _,info in ipairs(ai:FindValidTargetsOfStrike(token, fakeAbility, scoringInfo.loc)) do
            if info.token.charid == scoringInfo.target.charid and info.charge ~= nil then
                targets[1] = info
                break
            end
        end
        if #targets == 0 then
            return
        end

        local leapTargets = {
            {
                loc = targets[1].charge,
            }
        }

        targets[1].charge = nil

        --The leap ability prompts us to select a target to knock prone, set up the targets we will
        --use for this expected prompt.
        ai:SetTargetsForExpectedPrompt{
            casterid = token.charid,
            targets = targets,
            sleep = 0.5,
        }
        
        ai:ExecuteAbility(token, leapAbility, leapTargets)
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, razorClawsAbility, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Clobber and Clutch",
    category = "Main Actions",
    monsters = {"Zombie"},
    abilities = {"Clobber and Clutch"},
    description = "Zombie's preferred melee attack.",
    score = GenerateStandardStrikeScoreFunction(1),
    execute = GenerateStandardStrikeExecuteFunction(),
}

MonsterAI:RegisterMove{
    id = "Zombie Dust",
    category = "Maneuvers",
    monsters = {"Zombie"},
    abilities = {"Zombie Dust"},
    description = "Maneuver: Zombies will use this if they can hit at least three enemies. They will use it after their main attack so they can attack before falling prone.",
    score = function(self, ai, token, ability)
        local loc, score = ai:FindBestMoveToUseBurst(token, ability)
        if loc == nil or score == nil or score < 3 then
            return nil
        end

        return {score = 0.8, loc = loc}
    end,

    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, ability)
    end,
}

MonsterAI:RegisterMove{
    id = "Bone Shards",
    category = "Main Actions",
    monsters = {"Skeleton"},
    abilities = {"Bone Shards"},
    description = "Skeleton's preferred attack.",
    score = GenerateStandardStrikeScoreFunction(1),
    execute = GenerateStandardStrikeExecuteFunction(),
}

MonsterAI:RegisterMove{
    id = "Bone Spur",
    category = "Maneuvers",
    monsters = {"Skeleton"},
    abilities = {"Bone Spur"},
    description = "Maneuver: Skeletons will use this if they can hit at least two enemies.",
    score = function(self, ai, token, ability)
        local loc, score = ai:FindBestMoveToUseBurst(token, ability)
        if loc == nil or score == nil or score < 2 then
            return nil
        end

        return {score = 0.8, loc = loc}
    end,

    execute = function(self, ai, token, scoringInfo, ability)
        local path = ai:MoveToken(token, scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, ability)
    end,
}

MonsterAI:RegisterTrigger{
    id = "War Spider:Skitter",
    monsters = {"War Spider"},
    triggers = {"Skitter"},
    description = "Use Skitter to halve damage to the war spider or one of its riders, then shift 2 after the triggering effect resolves.",
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}

--------------------------------------------------------------------------------
-- Wallmaster.
--
-- The wallmaster is speed 0 and never moves; its whole kit works through wall
-- voxels created by its Living Labyrinth trait (tagged with wallcreator = its
-- charid, see AbilityBuildWall.lua). Living Labyrinth itself is a DM-driven
-- begin-round trigger card, not an AI move: wall placement is a strategic
-- choice made outside the AI turn loop.
--------------------------------------------------------------------------------

--true if this wall voxel token is the topmost cube of its tile's column; only
--top cubes are legal targets for Wall Slam / Dead End (Target.WallTop filter).
local function IsTopWallVoxel(wallToken)
    if wallToken.objectInstance == nil then
        return false
    end

    local loc = wallToken.loc
    local voxelFloor = game.currentMap:GetFloorFromLoc(loc)
    if voxelFloor == nil then
        return false
    end

    local voxels = voxelFloor:GetWallVoxelsAt(loc)
    if voxels == nil or #voxels == 0 then
        return false
    end

    return voxels[#voxels].objid == wallToken.objectInstance.objid
end

--own wall voxel tokens created by this creature's Living Labyrinth trait.
--Only the topmost cube per tile is returned (the targetable "square of wall").
local function FindWallmasterWalls(token)
    local result = {}
    for _,wallToken in ipairs(Encounter.GetTargetableObjectsWithKeyword("wallvoxel")) do
        if wallToken.valid and wallToken.properties:try_get("wallcreator") == token.charid and IsTopWallVoxel(wallToken) then
            result[#result+1] = wallToken
        end
    end
    return result
end

--enemies of token within 1 square of wallToken, best (lowest stamina fraction) first.
local function EnemiesAdjacentToWall(token, wallToken)
    local result = {}
    for _,tok in ipairs(dmhub.allTokens) do
        if tok.valid and (not tok:IsFriend(token)) and (not tok.properties:IsDead()) and MonsterAI.TargetDistance(wallToken, tok) <= 1 then
            result[#result+1] = tok
        end
    end

    table.sort(result, function(a,b)
        local afrac = a.properties:CurrentHitpoints() / math.max(1, a.properties.max_hitpoints)
        local bfrac = b.properties:CurrentHitpoints() / math.max(1, b.properties.max_hitpoints)
        return afrac < bfrac
    end)

    return result
end

MonsterAI:RegisterMove{
    id = "Wall Slam",
    category = "Main Actions",
    monsters = {"Wallmaster"},
    abilities = {"Wall Slam"},
    description = "Main action: topple squares of the wallmaster's Living Labyrinth wall onto adjacent enemies. Used when at least one enemy stands within 1 of one of its wall squares.",
    score = function(self, ai, token, ability)
        local range = ability:GetRange(token.properties)

        local slams = {}
        for _,wallToken in ipairs(FindWallmasterWalls(token)) do
            if MonsterAI.TargetDistance(token, wallToken) <= range then
                local enemies = EnemiesAdjacentToWall(token, wallToken)
                if #enemies > 0 then
                    slams[#slams+1] = { wall = wallToken, victim = enemies[1] }
                end
            end
        end

        if #slams == 0 then
            return nil
        end

        --prefer slams whose victims are most wounded.
        table.sort(slams, function(a,b)
            local afrac = a.victim.properties:CurrentHitpoints() / math.max(1, a.victim.properties.max_hitpoints)
            local bfrac = b.victim.properties:CurrentHitpoints() / math.max(1, b.victim.properties.max_hitpoints)
            return afrac < bfrac
        end)

        return {score = 1.5, loc = token.loc, slams = slams}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:Speech(token, {H"The walls close in!", H"Be crushed!"})
        ai.Sleep(0.5)

        --base two wall squares; the per-square victim picks are answered by the
        --"Wall Slam Topple" prompt handler below.
        local targets = {}
        for i,slam in ipairs(scoringInfo.slams) do
            if i <= 2 then
                targets[#targets+1] = { token = slam.wall }
            end
        end

        ai:ExecuteAbility(token, ability, targets)
    end,
}

MonsterAI:RegisterMove{
    id = "Dead End",
    category = "Maneuvers",
    monsters = {"Wallmaster"},
    abilities = {"Dead End"},
    description = "Maneuver: a Living Labyrinth wall square pushes an adjacent enemy and shifts into a square they vacate.",
    score = function(self, ai, token, ability)
        local range = ability:GetRange(token.properties)

        local best = nil
        for _,wallToken in ipairs(FindWallmasterWalls(token)) do
            if MonsterAI.TargetDistance(token, wallToken) <= range then
                local enemies = EnemiesAdjacentToWall(token, wallToken)
                if #enemies > 0 and best == nil then
                    best = { wall = wallToken, victim = enemies[1] }
                end
            end
        end

        if best == nil then
            return nil
        end

        return {score = 0.8, loc = token.loc, deadEnd = best}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:Speech(token, {H"No way out.", "Dead end."})
        ai.Sleep(0.5)

        ai:ExecuteAbility(token, ability, { { token = scoringInfo.deadEnd.wall } })
    end,
}

MonsterAI:RegisterMove{
    id = "The Wall Sees All",
    category = "Maneuvers",
    monsters = {"Wallmaster"},
    abilities = {"The Wall Sees All"},
    description = "Malice: teleport to a wall within 10 squares and affix to it. Used when none of the wallmaster's own wall squares are within reach of its abilities.",
    score = function(self, ai, token, ability)
        --only worth relocating when the wallmaster has no useful wall in range:
        --no own wall square within 10 that has an enemy within 3 of it.
        for _,wallToken in ipairs(FindWallmasterWalls(token)) do
            if MonsterAI.TargetDistance(token, wallToken) <= 10 then
                for _,tok in ipairs(dmhub.allTokens) do
                    if tok.valid and (not tok:IsFriend(token)) and (not tok.properties:IsDead()) and MonsterAI.TargetDistance(wallToken, tok) <= 3 then
                        return nil
                    end
                end
            end
        end

        return {score = 0.6, loc = token.loc}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:Speech(token, {"The wall sees all.", H"I am everywhere."})
        ai.Sleep(0.5)

        --the invoked standard Teleport prompts for a destination; there is no
        --AI handler for it, so the DM picks the wall to affix to.
        ai:ExecuteAbility(token, ability)
    end,
}

--Stand Up (every creature's maneuver, from the Maneuvers global rule mod):
--a prone monster stands before anything else, so its strikes lose the bane
--and melee against it loses the edge. Its own filter skips a creature that
--is not prone or cannot stand (the Can't Stand rider).
MonsterAI:RegisterMove{
    id = "Stand Up",
    category = "Maneuvers",
    abilities = {"Stand Up"},
    description = "Stand up when prone, before striking.",
    maxScore = 1.5,
    score = function(self, ai, token, ability)
        if not ability:TargetPassesFilter(token, token, {}) then
            return nil, "not prone, or cannot stand"
        end
        return {score = 1.5}
    end,
    execute = function(self, ai, token, scoringInfo, ability)
        ai:ExecuteAbility(token, ability, {{token = token}}, {sleep = 0.6})
    end,
}
