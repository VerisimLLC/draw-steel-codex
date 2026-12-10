--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_monster_fallback_test.lua
--The generic answers for an AI-run monster's prompts and triggers that no band
--registered a handler for (Monster AI/MonsterAI.lua, "Monster prompt fallback" and
--"Monster trigger fallback"): self abilities, enemy and ally targets, heals, the
--caster's own relocation, "Prompt When Resolving" order prompts, and the
--free-or-Malice trigger policy.
local function section(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true))
    local finish = last and assert(source:find(last, start + #first, true)) or #source + 1
    return source:sub(start, finish - 1)
end
--Mocks of real globals go through rawset so LuaLS does not retype them codex-wide.
local function stub(name, value) rawset(_G, name, value) end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

local aiRunning = true
local dm = {allTokens = {}}
stub("dmhub", dm)
stub("AIRunningHere", function() return aiRunning end)
local printed = {}
stub("printf", function(fmt, ...) printed[#printed+1] = string.format(fmt, ...) end)
stub("CharacterResource", {maliceResourceId = "malice"})
function table.filter(t, f)
    local result = {}
    for _,v in ipairs(t) do if f(v) then result[#result+1] = v end end
    return result
end

local monsterAI = {
    shiftDropPenalty = 10,
}
stub("MonsterAI", monsterAI)
function monsterAI.TokenIsLiveCombatant(token) return token.dead ~= true end
--Chebyshev distance on a flat grid.
local function Distance(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
function monsterAI.TargetDistance(a, b) return Distance(a.loc, b.loc) end
function monsterAI.SignatureReach(token) return token.reach or "melee" end
function monsterAI.ApplyPromptAnswer(options, answer) for k,v in pairs(answer) do options[k] = v end end
function monsterAI.LocLogName(loc) return loc.str end
function monsterAI.TargetsLogName(targets) return tostring(#targets) end
function monsterAI.IsAIHero(token) return token.aiHero == true end

assert(load(section("Monster AI/MonsterAI.lua", "--Monster trigger fallback ---",
    "function MonsterAI:HandleAvailableTrigger")))()
assert(load(section("Monster AI/MonsterAI.lua", "--Monster prompt fallback ---", "--Modes ---")))()

--fixtures -------------------------------------------------------------------------
local function TryGet(self, key, default)
    local v = rawget(self, key)
    if v == nil then return default end
    return v
end
local function Loc(x, y, altitude)
    local loc = {x = x, y = y, altitude = altitude or 0, str = string.format("%d,%d", x, y)}
    loc.xyfloorOnly = {str = loc.str}
    function loc:DistanceInTiles(other) return Distance(self, other) end
    return loc
end
local function Token(charid, side, x, y, stamina, maxStamina)
    local token = {
        charid = charid, name = charid, side = side, loc = Loc(x, y), valid = true,
        properties = {
            CurrentHitpoints = function() return stamina or 10 end,
            MaxHitpoints = function() return maxStamina or 10 end,
            IsHero = function() return side == "heroes" end,
        },
    }
    function token:IsFriend(other) return self.side == other.side end
    function token:GetLocsWithinRadius(radius)
        local result = {}
        for dx=-radius,radius do
            for dy=-radius,radius do
                result[#result+1] = Loc(self.loc.x + dx, self.loc.y + dy)
            end
        end
        return result
    end
    function token:CalculatePathfindingArea(cost)
        local result = {}
        for i,loc in ipairs(self:GetLocsWithinRadius(math.floor(cost/10))) do result[i] = {loc = loc} end
        return result
    end
    return token
end
local function Ability(args)
    local ability = {
        name = args.name or "Test Ability",
        targetType = args.targetType or "target",
        behaviors = args.behaviors or {},
        range = args.range or 5,
        numTargets = args.numTargets or 1,
        filter = args.filter,
        try_get = TryGet,
    }
    function ability:GetRange() return self.range end
    function ability:GetRangeSource(caster) return caster end
    function ability:GetNumTargets() return self.numTargets end
    function ability:TargetPassesFilter(_, target) return self.filter == nil or self.filter(target) end
    function ability:TargetLocPassesFilterPredicate() return nil end
    return ability
end
local function Behavior(typeName, fields)
    local behavior = {typeName = typeName, try_get = TryGet}
    for k,v in pairs(fields or {}) do behavior[k] = v end
    return behavior
end

local logged = {}
local ai = setmetatable({}, {__index = monsterAI})
function ai:LogDecision(event, fields) logged[#logged+1] = {event = event, fields = fields} end
function ai:TargetDistanceFromLoc(_, target, loc) return Distance(loc, target.loc) end
function ai:MovementLocOverlapsCreature(caster, loc)
    for _,token in ipairs(dm.allTokens) do
        if token ~= caster and token.loc.str == loc.str then return true end
    end
    return false
end
local function LastEvent() return logged[#logged] and logged[#logged].event end

--who the fallback answers for --------------------------------------------------------
local monster = Token("ogre", "monsters", 0, 0)
local hero = Token("hero", "heroes", 3, 0)
hero.playerControlled = true
local object = Token("crate", "monsters", 9, 9)
object.isObject = true
check(monsterAI.UsesMonsterPromptFallback(monster), "a monster uses the fallback")
check(not monsterAI.UsesMonsterPromptFallback(hero), "a player's hero does not")
check(not monsterAI.UsesMonsterPromptFallback(object), "an object does not")
local directorHero = Token("pregen", "heroes", 4, 0)
check(not monsterAI.UsesMonsterPromptFallback(directorHero), "a hero the Director holds does not")
check(not monsterAI.UsesMonsterPromptFallback(nil), "no token, no fallback")
monsterAI.monsterPromptFallback = false
check(not monsterAI.UsesMonsterPromptFallback(monster), "switched off, nobody uses it")
monsterAI.monsterPromptFallback = true

--which prompts it can answer ---------------------------------------------------------
local relocate = Behavior("ActivatedAbilityRelocateCreatureBehavior", {movementType = "teleport"})
check(monsterAI.MonsterFallbackAnswers(Ability{targetType = "self"}), "self ability answered")
check(monsterAI.MonsterFallbackAnswers(Ability{targetType = "target"}), "creature target answered")
check(not monsterAI.MonsterFallbackAnswers(Ability{targetType = "target",
    behaviors = {Behavior("ActivatedAbilityAugmentedAbilityBehavior")}}), "ability chooser left to a handler")
check(not monsterAI.MonsterFallbackAnswers(Ability{targetType = "emptyspace"}), "a square for something else is not answered")
check(monsterAI.MonsterFallbackAnswers(Ability{targetType = "emptyspace", behaviors = {relocate}}), "own relocation answered")
check(not monsterAI.MonsterFallbackAnswers(Ability{targetType = "all"}), "burst shape not answered here")

--self ------------------------------------------------------------------------------
dm.allTokens = {monster}
--an earlier answer's square is still on the cast (Shadow Cloak's shift; band test
--2026-12-10): the self answer must replace it with the caster.
local options = {targets = {{loc = Loc(5, 5)}}}
check(ai:MonsterPromptFallback(monster, monster, Ability{targetType = "self"}, {}, options) == "inherit", "self accepted")
check(LastEvent() == "PROMPT RESOLVED", "self logged as resolved")
check(#options.targets == 1 and options.targets[1].token == monster, "self names the caster, not the earlier square")

--enemy targets: most worn first, range and filter honoured ---------------------------
local healthy = Token("healthy", "heroes", 2, 0, 10, 10)
local hurt = Token("hurt", "heroes", 3, 0, 3, 10)
local far = Token("far", "heroes", 9, 0, 1, 10)
local warded = Token("warded", "heroes", 1, 0, 1, 10)
local ally = Token("ally", "monsters", 1, 1, 2, 10)
dm.allTokens = {monster, healthy, hurt, far, warded, ally}
local strike = Ability{name = "Grab", range = 5, filter = function(t) return t ~= warded end}
options = {}
check(ai:MonsterPromptFallback(monster, monster, strike, {}, options) == "inherit", "enemy prompt answered")
check(#options.targets == 1 and options.targets[1].token == hurt, "the most worn enemy in range that passes the filter")
strike.numTargets = 3
options = {}
ai:MonsterPromptFallback(monster, monster, strike, {}, options)
check(#options.targets == 2, "only the two enemies in range that pass the filter")
check(options.targets[1].token == hurt and options.targets[2].token == healthy, "ordered by Stamina lost")

--nobody in range: turned down ---------------------------------------------------------
dm.allTokens = {monster, far}
options = {}
check(ai:MonsterPromptFallback(monster, monster, Ability{range = 2}, {}, options) == "skip", "no enemy in range: skip")
check(LastEvent() == "PROMPT DECLINED", "logged as declined")

--heals go to the most hurt ally; nobody hurt, declined ---------------------------------
local heal = Ability{name = "Mend", behaviors = {Behavior("ActivatedAbilityHealBehavior")}}
local scratched = Token("scratched", "monsters", 1, 0, 8, 10)
local bloodied = Token("bloodied", "monsters", 2, 0, 2, 10)
dm.allTokens = {monster, scratched, bloodied, Token("enemy", "heroes", 1, 1, 1, 10)}
options = {}
check(ai:MonsterPromptFallback(monster, monster, heal, {}, options) == "inherit", "heal answered")
check(options.targets[1].token == bloodied, "heal goes to the most hurt ally, never an enemy")
dm.allTokens = {monster, Token("fresh", "monsters", 1, 0, 10, 10), Token("enemy", "heroes", 1, 1, 1, 10)}
options = {}
check(ai:MonsterPromptFallback(monster, monster, heal, {}, options) == "skip", "nobody hurt: heal declined")

--an ally-named ability goes to an ally next to an enemy ---------------------------------
local idle = Token("idle", "monsters", 0, 4, 2, 10)
local engaged = Token("engaged", "monsters", 4, 0, 10, 10)
dm.allTokens = {monster, idle, engaged, Token("enemy", "heroes", 5, 0, 10, 10)}
options = {}
check(ai:MonsterPromptFallback(monster, monster, Ability{name = "Ally Shift", range = 5}, {}, options) == "inherit",
    "ally help answered")
check(options.targets[1].token == engaged, "the ally next to an enemy gets the help")

--the caster's own relocation ---------------------------------------------------------
local teleport = Ability{name = "Blink", targetType = "emptyspace", range = 5, behaviors = {relocate}}
local runner = Token("runner", "monsters", 0, 0)
local target = Token("target", "heroes", 4, 0)
dm.allTokens = {runner, target}
options = {}
check(ai:MonsterPromptFallback(runner, runner, teleport, {}, options) == "inherit", "relocation answered")
local landing = options.targets[1].loc
check(Distance(landing, target.loc) == 1, "a melee creature lands next to the enemy")
check(landing.str ~= target.loc.str, "never on the enemy")
runner.loc = Loc(3, 0)
options = {}
check(ai:MonsterPromptFallback(runner, runner, teleport, {}, options) == "skip", "already in reach: no better square, declined")

local archer = Token("archer", "monsters", 1, 0)
archer.reach = "ranged"
dm.allTokens = {archer, Token("target", "heroes", 0, 0)}
options = {}
ai:MonsterPromptFallback(archer, archer, teleport, {}, options)
local spot = options.targets[1].loc
local gap = Distance(spot, Loc(0, 0))
check(gap >= 2 and gap <= 5, "a ranged creature steps out of reach but stays within 5")

--"Prompt When Resolving" order prompts ------------------------------------------------
local chosen, cancelled = nil, false
local function Order(caster, targets)
    chosen, cancelled = nil, false
    return monsterAI.AnswerTargetChoiceForAI{
        sourceToken = caster, targets = targets, prompt = "Next target",
        choose = function(t) chosen = t end, cancel = function() cancelled = true end,
    }
end
local gone = Token("gone", "heroes", 1, 0)
gone.despawned = true
local next1 = Token("next1", "heroes", 2, 0)
check(Order(monster, {gone, next1}) == true and chosen == next1, "first candidate still on the map is chosen")
check(Order(monster, {gone}) == true and cancelled, "no candidate left: cancelled")
check(Order(hero, {next1}) == false and chosen == nil, "a player's hero chooses for itself")
local aiHero = Token("aihero", "heroes", 0, 0)
aiHero.playerControlled = true
aiHero.aiHero = true
check(Order(aiHero, {next1}) == true and chosen == next1, "an AI hero's order is answered")
aiRunning = false
check(Order(monster, {next1}) == false, "with the AI not running here, left to the table")
aiRunning = true

--trigger policy: free ones taken, Malice ones turned down --------------------------------
local function Trigger(fields)
    local t = {abilityName = "Retaliate", try_get = TryGet}
    for k,v in pairs(fields or {}) do t[k] = v end
    return t
end
local function Mods(entries)
    monster.properties.GetActiveModifiers = function() return entries end
end
Mods({})
local handler = ai:MonsterTriggerFallback(monster, Trigger())
check(handler ~= nil, "a monster's unhandled trigger gets the generic handler")
local decision = handler.handler(ai, monster, Trigger())
check(decision.activate == true, "a free trigger is taken")
decision = handler.handler(ai, monster, Trigger{heroicResourceCost = 2})
check(decision.dismiss == true and LastEvent() == "TRIGGER DECLINED", "a trigger costing Malice is turned down")
Mods({{mod = {try_get = function(_, key)
    if key == "triggeredAbility" then
        return {name = "Retaliate", try_get = TryGet, behaviors = {
            Behavior("ActivatedAbilityReplenishBehavior", {mode = "expend", resourceid = "malice", quantity = "1"}),
        }}
    end
end}}})
decision = handler.handler(ai, monster, Trigger())
check(decision.dismiss == true, "Malice spent through an expend behavior counts as a cost")
Mods({{mod = {try_get = function(_, key)
    if key == "triggeredAbility" then
        return {name = "Other", try_get = TryGet, behaviors = {
            Behavior("ActivatedAbilityReplenishBehavior", {mode = "expend", resourceid = "malice", quantity = "1"}),
        }}
    end
end}}})
check(handler.handler(ai, monster, Trigger()).activate == true, "another ability's Malice cost is not counted")
check(ai:MonsterTriggerFallback(hero, Trigger()) == nil, "a player's hero gets no generic trigger answer")
monsterAI.monsterTriggerFallback = false
check(ai:MonsterTriggerFallback(monster, Trigger()) == nil, "switched off: left to the Director")
monsterAI.monsterTriggerFallback = true

print(string.format("ai_monster_fallback_test: %d checks passed", checks))
