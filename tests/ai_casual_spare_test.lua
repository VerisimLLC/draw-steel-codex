-- Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_casual_spare_test.lua
-- Casual Mode: monsters spare heroes. A strike that could kill a hero is worth
-- casualKillFactor, one likely to drop a hero to dying casualDyingFactor; a
-- hero already dying passes the dying check. Covers the damage estimate, the
-- target factor, the edge adjustment, a move's score and a minion squad's cost.
-- Deadly Mode: monsters go for the kill, by the real chance of dropping or
-- killing a hero (power roll tier odds), in the same three places.
local f = assert(io.open("Monster AI/MonsterAI.lua"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()
local function section(first, last)
    local start = assert(source:find(first, 1, true))
    return source:sub(start, assert(source:find(last, start + #first, true)) - 1)
end

--Globals go in through stub() so LuaLS does not take these mocks as their types.
local function stub(name, value) rawset(_G, name, value) end
local casualOn = true
local deadlyOn = false
stub("MonsterAI", {IsAIHero = function() return false end})
stub("EncounterOfTheWeekGame", {CasualInForce = function() return casualOn end,
    DeadlyInForce = function() return deadlyOn end})
assert(load(section("--Casual Mode: monsters spare heroes ----", "--- Plan a strike that cares where it is made from")))()
--the mock tokens and abilities below are plain tables.
local MonsterAI = rawget(_G, "MonsterAI") --[[@as any]]

local checks = 0
local function check(condition, message)
    assert(condition, message)
    checks = checks + 1
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

local function hero(stamina, maxStamina, temporary)
    return {charid = "hero" .. tostring(stamina), properties = {
        IsHero = function() return true end,
        CurrentHitpoints = function() return stamina end,
        TemporaryHitpoints = function() return temporary or 0 end,
        KillThresholdStamina = function() return -math.floor((maxStamina or 30)/2) end,
        IsWinded = function() return stamina <= (maxStamina or 30)/2 end,
    }}
end
local function monster(options)
    options = options or {}
    return {charid = options.id or "goblin", properties = {
        minion = options.minion or false,
        IsHero = function() return false end,
        OpportunityAttack = function() return options.freeStrike or 2 end,
        GetAttribute = function() return {Modifier = function() return options.might or 2 end} end,
    }}
end
local function strike(tiers, name)
    return {name = name or "Spear Thrust",
        HasKeyword = function(_, k) return k == "Strike" end,
        try_get = function() return nil end,
        behaviors = {{typeName = "ActivatedAbilityPowerRollBehavior",
            try_get = function(_, key) if key == "tiers" then return tiers end end}}}
end
local spear = strike({"3 damage", "5 fire damage; M<1 bleeding (save ends)", "7 damage"})

local logged = {}
local function ai()
    local result = setmetatable({}, {__index = MonsterAI})
    local memo = {casualFactors = {}, deadlyBonuses = {}}
    function result:try_get(key) return rawget(self, key) end
    function result:PlanningMemo() return memo end
    function result:LogDecision(event, fields) logged[#logged+1] = {event = event, fields = fields} end
    function result.AbilitiesLogName() return "" end
    function result.TargetsLogName() return "" end
    return result
end

-- Damage: tier 3 is the best; the average leans on tier 2; free strikes are flat.
local damage = MonsterAI.CasualStrikeDamage(monster(), spear)
check(damage.best == 7, "best is the tier 3 damage")
check(near(damage.average, 3*0.3 + 5*0.45 + 7*0.25), "average weights the tiers")
local plus = MonsterAI.CasualStrikeDamage(monster({might = 3}), strike({"2 + M damage", "4 + M damage", "push 2; 6 + M damage"}))
check(plus.best == 9, "a characteristic in the tier text is added")
local free = MonsterAI.CasualStrikeDamage(monster({freeStrike = 4}), {name = "Melee Free Strike"})
check(free.best == 4 and free.average == 4, "a free strike is its flat damage")
check(MonsterAI.CasualStrikeDamage(monster(), strike({"push 3", "push 4", "push 5"})) == nil, "no damage tiers: unknown")

-- Target factors (spear: best 7 + margin 2 = 9, average 4.9; hero max 30 dies at -15).
local goblin = monster()
check(MonsterAI.CasualTargetFactor(goblin, hero(30), spear) == 1, "a healthy hero is safe")
check(MonsterAI.CasualTargetFactor(goblin, hero(4), spear) == MonsterAI.casualDyingFactor, "average hit drops a hero to dying")
check(MonsterAI.CasualTargetFactor(goblin, hero(4, 30, 3), spear) == 1, "temporary Stamina shields a hero")
check(MonsterAI.CasualTargetFactor(goblin, hero(-2), spear) == 1, "a hero already dying passes the dying check")
check(MonsterAI.CasualTargetFactor(goblin, hero(-6), spear) == MonsterAI.casualKillFactor, "a hit that could kill")
check(MonsterAI.CasualTargetFactor(goblin, hero(-6, 30), strike({"1 damage", "1 damage", "1 damage"})) == 1,
    "a dying hero the hit cannot kill is not demoted")
local notHero = hero(-6)
notHero.properties.IsHero = function() return false end
check(MonsterAI.CasualTargetFactor(goblin, notHero, spear) == 1, "only heroes are spared")
local maneuver = strike({"7 damage", "7 damage", "7 damage"})
maneuver.HasKeyword = function() return false end
check(MonsterAI.CasualTargetFactor(goblin, hero(-6), maneuver) == 1, "only strikes count")

-- Edges: the target's score 1 + 0.1*edges is multiplied by the factor.
local a = ai()
local edges = a:CasualTargetEdges(goblin, hero(-6), spear, 0)
check(near(1 + 0.1*edges, 0.2), "a killable hero scores 0.2 of a target")
edges = a:CasualTargetEdges(goblin, hero(4), spear, -1)
check(near(1 + 0.1*(-1 + edges), 0.9*0.6), "the factor scales the edges already there")
check(a:CasualTargetEdges(goblin, hero(30), spear, 0) == 0, "a safe hero is unchanged")
check(a:CasualTargetEdges(monster({minion = true}), hero(-6), spear, 0) == 0, "minions are left to the squad planner")
local aiHero = a:CasualTargetEdges({charid = "h2", properties = {IsHero = function() return true end}}, hero(-6), spear, 0)
check(aiHero == 0, "a hero attacking is never Casual-limited")

-- A move whose plan still strikes a killable hero scores x0.2; a safe plan is unchanged.
local planLoc = {str = "3,4"}
local victim = hero(-6)
local info = {score = 5, loc = planLoc}
local result = ai():CasualMoveScore(goblin, {spear}, info, {[spear] = {[planLoc.str] = {{token = victim}}}})
check(near(result.score, 1) and info.score == 5, "the move's score is multiplied by 0.2, on a copy")
check(logged[#logged].event == "CASUAL SPARE", "the demotion is logged")
local safe = ai():CasualMoveScore(goblin, {spear}, info, {[spear] = {[planLoc.str] = {{token = hero(30)}}}})
check(safe == info, "a safe plan is unchanged")
local listed = ai():CasualMoveScore(goblin, {spear}, {score = 5, targets = {{token = hero(4)}}}, {})
check(near(listed.score, 3), "a plan's own targets count too (dying: x0.6)")
casualOn = false
check(ai():CasualMoveScore(goblin, {spear}, info, {[spear] = {[planLoc.str] = {{token = victim}}}}) == info,
    "only on Casual")
casualOn = true

-- Squads: each squad-mate already on a hero adds its free strike damage.
local minion = monster({minion = true, freeStrike = 3})
local sting = strike({"2 damage", "3 damage", "4 damage"})
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(20), 0) == 0, "one minion on a healthy hero is safe")
-- hero 7 of 12 (not Winded): alone avg 2.95 is safe; with two mates (+6) the average drops it to dying.
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(7, 12), 0) == 0, "a lone minion's average hit is safe")
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(7, 12), 2) == MonsterAI.casualSquadDyingPenalty,
    "the volley's added free strikes can drop a hero to dying")
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(12), 0) == MonsterAI.casualSquadWindedPenalty,
    "a Winded hero costs more even when the hit is safe")
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(-2), 0) == MonsterAI.casualSquadWindedPenalty,
    "a dying hero the volley cannot kill counts as Winded")
local windedFoe = hero(12)
windedFoe.properties.IsHero = function() return false end
check(MonsterAI.CasualSquadPenalty(minion, sting, windedFoe, 0) == 0, "only Winded heroes are avoided")
check(MonsterAI.CasualSquadPenalty(minion, sting, hero(-8), 1) == MonsterAI.casualSquadKillPenalty,
    "a volley that could kill costs the most")
-- each squad-mate already on a target costs 10000; at most 6 stack on one.
check(MonsterAI.casualSquadWindedPenalty > 10000*6, "a Winded hero is worse than any pile-up on a hero who is not")
check(MonsterAI.casualSquadDyingPenalty > MonsterAI.casualSquadWindedPenalty + 10000*6, "dropping a hero is worse still")
check(MonsterAI.casualSquadKillPenalty > MonsterAI.casualSquadDyingPenalty + 10000*6, "killing is worst")

-- Deadly Mode ---------------------------------------------------------------
casualOn = false
deadlyOn = true

-- Tier odds for 2d10 + bonus: 55/35/10 at +0, 36/43/21 at +2; an edge is +2,
-- two edges a tier up; a natural 19-20 is always tier 3.
local function odds(bonus, edges, p1, p2, p3)
    local t = MonsterAI.PowerRollTierOdds(bonus, edges)
    return near(t[1], p1) and near(t[2], p2) and near(t[3], p3)
end
check(odds(0, 0, 0.55, 0.35, 0.10), "tier odds at +0")
check(odds(2, 0, 0.36, 0.43, 0.21), "tier odds at +2")
check(odds(0, 1, 0.36, 0.43, 0.21), "an edge is +2")
check(odds(0, 2, 0, 0.55, 0.45), "two edges are a tier up")
check(odds(-20, 0, 0.97, 0, 0.03), "a natural 19 or 20 is always tier 3")

-- Chances (spear 3/5/7 at +0; hero max 30 dies at -15).
local dying, kill = MonsterAI.HeroStrikeOdds(goblin, hero(5), spear)
check(near(dying, 0.45) and kill == 0, "tiers 2 and 3 drop a 5-Stamina hero")
dying, kill = MonsterAI.HeroStrikeOdds(goblin, hero(-10), spear)
check(dying == 0 and near(kill, 0.45), "tiers 2 and 3 kill a hero at -10; a dying hero cannot drop again")
dying, kill = MonsterAI.HeroStrikeOdds(goblin, hero(1), strike({"16 damage", "16 damage", "16 damage"}))
check(dying == 0 and kill == 1, "a sure kill")
dying, kill = MonsterAI.HeroStrikeOdds(goblin, hero(5, 30, 1), spear)
check(near(dying, 0.10), "temporary Stamina lowers the chance")
check(MonsterAI.HeroStrikeOdds(goblin, notHero, spear) == 0, "only heroes")
check(MonsterAI.HeroStrikeOdds(goblin, hero(5), maneuver) == 0, "only strikes")
dying = MonsterAI.HeroStrikeOdds(monster({freeStrike = 5}), hero(5), {name = "Melee Free Strike"})
check(dying == 1, "a free strike is flat damage, no roll")
local plusTwo = strike({"3 damage", "5 damage", "7 damage"})
plusTwo.behaviors[1].try_get = function(_, key)
    if key == "tiers" then return {"3 damage", "5 damage", "7 damage"} end
    if key == "roll" then return "2d10 + Might" end
end
dying = MonsterAI.HeroStrikeOdds(goblin, hero(5), plusTwo)
check(near(dying, 0.64), "the roll's characteristic is the bonus (Might 2)")

-- Edges: 10 per point of 1.5 x dying + 4 x kill.
local d = ai()
local dEdges, reason = d:DeadlyTargetEdges(goblin, hero(5), spear)
check(near(dEdges, 10*1.5*0.45) and reason == "dying 45% kill 0%", "a hero the strike may drop is worth more")
check(near(d:DeadlyTargetEdges(goblin, hero(-10), spear), 10*4*0.45), "a hero it may kill is worth far more")
check(d:DeadlyTargetEdges(goblin, hero(30), spear) == 0, "a healthy hero is unchanged")
check(d:DeadlyTargetEdges(monster({minion = true}), hero(5), spear) == 0, "minions are left to the squad planner")
check(d:DeadlyTargetEdges({charid = "h3", properties = {IsHero = function() return true end}}, hero(5), spear) == 0,
    "a hero attacking never seeks kills")
deadlyOn = false
check(ai():DeadlyTargetEdges(goblin, hero(5), spear) == 0, "only on Deadly")
deadlyOn = true

-- A move adds the bonus once per hero struck; a sure kill (+4) beats any move.
local dropped = hero(5)
local plain = {score = 2, loc = planLoc}
local raised = ai():DeadlyMoveScore(goblin, {spear}, plain, {[spear] = {[planLoc.str] = {{token = dropped}, {token = dropped}}}})
check(near(raised.score, 2 + 1.5*0.45) and plain.score == 2, "the move's score rises, on a copy; a hero counts once")
check(logged[#logged].event == "DEADLY KILL SEEK", "the bonus is logged")
local two = ai():DeadlyMoveScore(goblin, {spear}, {score = 1, targets = {{token = hero(5)}, {token = hero(-10)}}}, {})
check(near(two.score, 1 + 1.5*0.45 + 4*0.45), "each hero struck adds its own bonus")
check(ai():DeadlyMoveScore(goblin, {spear}, plain, {[spear] = {[planLoc.str] = {{token = hero(30)}}}}) == plain,
    "no chance: unchanged")
check(ai():DeadlyMoveScore(goblin, {spear}, {score = 0, targets = {{token = hero(5)}}}, {}).score == 0,
    "a move that scores nothing is not raised")
check(ai():DeadlyMayRaise(goblin, {spear}) and not ai():DeadlyMayRaise(goblin, {maneuver}),
    "only strikes skip the maxScore shortcut")

-- Squads: the chance this minion's free strike adds to the volley.
-- hero 7 of 12 vs sting 2/3/4, free strike 3: two hits drop it on tier 3
-- (10%), three always drop it.
check(MonsterAI.DeadlySquadBonus(minion, sting, hero(7, 12), 0) == 0, "a lone hit cannot drop it")
check(near(MonsterAI.DeadlySquadBonus(minion, sting, hero(7, 12), 1), MonsterAI.deadlySquadDyingBonus*0.1),
    "the second hit adds a 10% chance")
local third, why = MonsterAI.DeadlySquadBonus(minion, sting, hero(7, 12), 2)
check(near(third, MonsterAI.deadlySquadDyingBonus*0.9) and why == "volley dying 100% kill 0%", "the third makes it sure")
check(MonsterAI.DeadlySquadBonus(minion, sting, hero(30), 2) == 0, "no chance on a healthy hero")
check(MonsterAI.deadlySquadDyingBonus > 10000, "a sure drop outweighs doubling up")

print(string.format("ai_casual_spare_test: %d checks passed", checks))
