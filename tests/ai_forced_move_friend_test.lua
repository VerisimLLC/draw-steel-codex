--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_forced_move_friend_test.lua
--The Monster AI never force moves a creature into its own side (David 2026-12-13):
--a push, pull or slide that would hit or hurt the invoker or one of its allies is
--ruled out, a push may stop short instead, and a pull never slams the target into
--the puller. Loads the forced-move section of Monster AI/MonsterAIPrompts.lua over
--a small stub grid where movement runs in straight lines.
local function section(path, first, last)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true))
    local finish = assert(source:find(last, start + #first, true))
    return source:sub(start, finish - 1)
end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

--Grid squares. A Loc is {x, y, altitude}.
local LocMeta = {}
local function L(x, y, altitude)
    return setmetatable({x = x, y = y, altitude = altitude or 0, str = x .. "," .. y}, LocMeta)
end
local LocMethods = {
    dir = function(self, dx, dy) return L(self.x + dx, self.y + dy, self.altitude) end,
    WithAltitude = function(self, altitude) return L(self.x, self.y, altitude) end,
    DistanceInTiles = function(self, other) return math.max(math.abs(self.x - other.x), math.abs(self.y - other.y)) end,
}
LocMeta.__index = function(self, key)
    if key == "north" then return L(self.x, self.y - 1, self.altitude) end
    if key == "south" then return L(self.x, self.y + 1, self.altitude) end
    if key == "east" then return L(self.x + 1, self.y, self.altitude) end
    if key == "west" then return L(self.x - 1, self.y, self.altitude) end
    return LocMethods[key]
end

local tokens = {}
local function TokenAt(loc)
    for _,tok in ipairs(tokens) do
        if tok.loc.x == loc.x and tok.loc.y == loc.y then
            return tok
        end
    end
end

--Straight-line forced movement toward target, as the engine's preview arrow: it
--stops at the first creature in the way, which it collides with if squares remain.
local function MarkMovementArrow(self, target, options)
    local range = options.forcedMovementDistance
    local want = math.min(self.loc:DistanceInTiles(target), range)
    local sx = (target.x > self.loc.x and 1) or (target.x < self.loc.x and -1) or 0
    local sy = (target.y > self.loc.y and 1) or (target.y < self.loc.y and -1) or 0
    local loc = self.loc
    local steps = {}
    local moved = 0
    local collideWith = nil
    while moved < want do
        local nextLoc = L(loc.x + sx, loc.y + sy)
        local blocker = TokenAt(nextLoc)
        if blocker ~= nil then
            collideWith = {blocker}
            break
        end
        loc = nextLoc
        moved = moved + 1
        steps[#steps+1] = loc
    end
    local hasCollision = collideWith ~= nil
    return {
        path = {
            origin = self.loc,
            destination = loc,
            freeMovementSteps = moved,
            hasCollision = hasCollision,
            collisionForce = hasCollision and (want - moved) or -1,
            steps = steps,
            fallDistance = 0,
        },
        collideWith = collideWith or {},
    }
end

local function Token(charid, side, x, y, options)
    options = options or {}
    local token = {charid = charid, side = side, loc = L(x, y), valid = true, isObject = false}
    token.properties = {
        minion = false,
        IsDead = function() return false end,
        CanFly = function() return false end,
        CalculateNamedCustomAttribute = function() return 0 end,
        --1 a square left, +2 into an object or wall; 0 for a creature immune to it.
        PredictedCollisionDamage = function(_, speed, withobject)
            if options.noForcedMoveDamage then
                return 0
            end
            return speed + (withobject and 2 or 0)
        end,
        PredictedFallDamage = function() return 0 end,
        GetForcedPushOptions = function() return {} end,
    }
    function token:IsFriend(other) return self.side == other.side end
    function token:Distance(loc) return self.loc:DistanceInTiles(loc) end
    token.MarkMovementArrow = MarkMovementArrow
    function token:ClearMovementArrow() end
    tokens[#tokens+1] = token
    return token
end

--The direction the move may go, as the forced-movement ability's target filter.
local allowSquare = function() return true end
local function Ability(forcedMovement, range)
    return {
        name = forcedMovement,
        range = range,
        forcedMovement = forcedMovement,
        targetType = "anyspace",
        try_get = function(self, key, default)
            if self[key] == nil then return default end
            return self[key]
        end,
        TargetLocPassesFilterPredicate = function() return allowSquare end,
    }
end

--Through a helper, so LuaLS does not take these stand-ins as the real globals'
--types codex-wide (a literal rawset name is still read as a definition).
local function stub(name, value) rawset(_G, name, value) end
stub("cond", function(a, b, c) if a then return b else return c end end)
local function StandardAbility(name)
    return Ability(string.lower(string.match(name, "Forced Movement: (%a+)") or "slide"), 0)
end
stub("MonsterAI", {})
stub("TargetableObject", {TokenSuppressesCollisionDamage = function() return false end})
stub("MCDMUtils", {
    GetStandardAbility = function(name) return StandardAbility(name) end,
    DeepReplace = function() end,
})
stub("DeepCopy", function(t) local r = {} for k,v in pairs(t) do r[k] = v end return r end)
stub("game", {
    GetTokensAtLoc = function(loc) local tok = TokenAt(loc) return tok and {tok} or {} end,
    currentFloor = {GetAltitudeAtLoc = function() return 0 end},
})
stub("dmhub", {
    tablesUpdateId = 1,
    allTokens = tokens,
    --every square within radius of the creature.
    CalculateShape = function(args)
        local locations = {}
        local origin = args.token.loc
        for dx = -args.radius,args.radius do
            for dy = -args.radius,args.radius do
                locations[#locations+1] = origin:dir(dx, dy)
            end
        end
        return {locations = locations}
    end,
})

local chunk = section("Monster AI/MonsterAIPrompts.lua", "local verticalForcedMovementTypes = {",
    "--Answer a forced-move prompt with loc")
chunk = chunk .. "\nreturn {Pull = FindBestPullLocation, Predict = PredictForcedMoveDamage}"
local api = assert(load(chunk, "forced move section"))()
--The stand-in ability, tokens and squares are tables, not the engine types.
local Best = MonsterAI.BestForcedMoveDamage --[[@as any]]
local Pull = api.Pull --[[@as any]]

local function Reset()
    for i = #tokens,1,-1 do tokens[i] = nil end
    allowSquare = function() return true end
end

--Push a hero east, away from the monster at (0,0).
local function EastOnly(hero)
    return function(loc) return loc.y == hero.loc.y and loc.x > hero.loc.x end
end

--1. An ally in the way: the full push would slam the hero into it (net 0 before
--this change, so it could be picked). The push stops short of the ally instead.
Reset()
local pusher = Token("pusher", "monsters", 0, 0)
local hero = Token("hero", "heroes", 1, 0)
Token("ally", "monsters", 3, 0)
allowSquare = EastOnly(hero)
local damage, loc = Best(pusher, hero, "push", 3, pusher.loc)
check(damage == 0, "push past an ally: no damage, got " .. tostring(damage))
check(loc ~= nil and loc.x == 2, "push stops short of the ally at x=2, got " .. tostring(loc and loc.x))

--2. An enemy in the way instead: the full push into it still wins.
Reset()
pusher = Token("pusher", "monsters", 0, 0)
hero = Token("hero", "heroes", 1, 0)
Token("hero2", "heroes", 3, 0)
allowSquare = EastOnly(hero)
damage, loc = Best(pusher, hero, "push", 3, pusher.loc)
check(damage == 4, "push into another hero: 2 each, got " .. tostring(damage))
check(loc ~= nil and loc.x == 4, "full-length push into the hero, got " .. tostring(loc and loc.x))

--3. An ally immune to collision damage: net damage would be positive (the hero
--takes 2, the ally 0), and the AI used to prefer it. Still ruled out.
Reset()
pusher = Token("pusher", "monsters", 0, 0)
hero = Token("hero", "heroes", 1, 0)
local tough = Token("tough", "monsters", 3, 0, {noForcedMoveDamage = true})
allowSquare = EastOnly(hero)
local info = hero:MarkMovementArrow(L(4, 0), {forcedMovementDistance = 3})
local net, _, hurtsFriend = api.Predict(pusher, hero, Ability("push", 3), L(4, 0), info, 3, "push")
check(net == 2 and hurtsFriend, "into an immune ally: net 2 but hits a friend")
check(MonsterAI.ForcedMoveHitsFriend(pusher, info), "ForcedMoveHitsFriend sees the ally")
damage, loc = Best(pusher, hero, "push", 3, pusher.loc)
check(damage == 0 and loc ~= nil and loc.x == 2, "push stops short of the immune ally")
check(tough.loc.x == 3, "ally untouched")

--4. A slide is never shortened (one that stops short asks the slid creature to
--"Continue sliding"): with only the ally's line open, there is no slide.
Reset()
pusher = Token("pusher", "monsters", 0, 0)
hero = Token("hero", "heroes", 1, 0)
Token("ally", "monsters", 3, 0)
allowSquare = EastOnly(hero)
damage, loc = Best(pusher, hero, "slide", 3, pusher.loc)
check(damage == 0 and loc == nil, "slide into an ally: none, got " .. tostring(loc and loc.x))

--5. A friendly mover is never hurt: sliding an ally into a hero hurts the ally.
Reset()
pusher = Token("pusher", "monsters", 0, 0)
local ally = Token("ally", "monsters", 1, 0)
Token("hero", "heroes", 3, 0)
allowSquare = EastOnly(ally)
info = ally:MarkMovementArrow(L(4, 0), {forcedMovementDistance = 3})
_, _, hurtsFriend = api.Predict(pusher, ally, Ability("slide", 3), L(4, 0), info, 3, "slide")
check(hurtsFriend, "an ally slid into a hero takes damage: hurts a friend")

--6. A pull that can only slam an adjacent hero into the puller: declined, where
--the AI used to take the hit when it could afford it.
Reset()
local puller = Token("puller", "monsters", 0, 0)
hero = Token("hero", "heroes", 1, 0)
allowSquare = function(l) return l.y == 0 and l.x < hero.loc.x end
local pullLoc, pullDamage, hitFriend = Pull(puller, hero, Ability("pull", 2), {}, 2, "pull", function(l) return l end)
check(pullLoc == nil and pullDamage == nil, "no pull into the puller")
check(hitFriend == true, "reported as turned down for hitting the puller's side")

--7. A distant hero: the pull stops next to the puller instead of hitting it.
Reset()
puller = Token("puller", "monsters", 0, 0)
hero = Token("hero", "heroes", 3, 0)
allowSquare = function(l) return l.y == 0 and l.x < hero.loc.x end
pullLoc, pullDamage = Pull(puller, hero, Ability("pull", 3), {}, 3, "pull", function(l) return l end)
check(pullLoc ~= nil and pullLoc.x == 1, "pull lands next to the puller, got " .. tostring(pullLoc and pullLoc.x))
check(pullDamage == 0, "no damage from that pull")

--8. A pull past an ally that stands in the line: never into the ally.
Reset()
puller = Token("puller", "monsters", 0, 0)
Token("ally", "monsters", 2, 0)
hero = Token("hero", "heroes", 4, 0)
allowSquare = function(l) return l.y == 0 and l.x < hero.loc.x end
pullLoc = Pull(puller, hero, Ability("pull", 3), {}, 3, "pull", function(l) return l end)
check(pullLoc ~= nil and pullLoc.x == 3, "pull stops next to the ally, got " .. tostring(pullLoc and pullLoc.x))

print(string.format("ai_forced_move_friend_test: %d checks passed", checks))
