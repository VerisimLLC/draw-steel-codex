-- Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_undead_test.lua
-- Soulwight Stolen Vitality picks the most hurt non-minion ally it can heal for
-- most of the 10; Necrotic Rupture is bought only when undead likely to drop
-- stand near enough enemies, once a round; Death Tax is cast from the acting
-- non-minion undead with the most enemies within 5.
local f = assert(io.open("Monster AI/MonsterAIUndead.lua"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()
local function section(first, last)
    local start = assert(source:find(first, 1, true))
    if last == nil then
        return source:sub(start)
    end
    return source:sub(start, assert(source:find(last, start + #first, true)) - 1)
end

--Globals are set through stub() so LuaLS does not read the mocks as more
--definitions of the real MonsterAI and CharacterResource.
local function stub(name, value) rawset(_G, name, value) end

local moves = {}
local malice = {}
local currentMalice = 10
stub("MonsterAI", {
    RegisterMove = function(_, entry) moves[entry.id] = entry end,
    RegisterMaliceAbility = function(_, entry) malice[entry.id] = entry end,
    TargetDistance = function(actor, target)
        return math.max(math.abs(actor.x - target.x), math.abs(actor.y - target.y))
    end,
})
stub("CharacterResource", {GetMalice = function() return currentMalice end})

local stubs = [[
local abilityPause = 0
local LiveCreature, IsMinion, FriendlyCreatures, CanSee, StaminaFraction,
    KeepingMaliceForCryx, SavingForMarch, ExecuteMapAbility, FindAbility = ...
]]

local friends = {}
local cryxReserve = false
local savingForMarch = false
local mapCasts = {}
local function LiveCreature(t) return t ~= nil and t.valid and not t.dead end
local function IsMinion(t) return t.minion == true end
local function FriendlyCreatures() return friends end
local function CanSee() return true end
local function StaminaFraction(t) return t.properties:CurrentHitpoints()/t.properties:MaxHitpoints() end
local function KeepingMaliceForCryx() return cryxReserve end
local function SavingForMarch() return savingForMarch end
local function ExecuteMapAbility(_, caster, ability, targets)
    mapCasts[#mapCasts+1] = {caster = caster, ability = ability, targets = targets}
    currentMalice = currentMalice - 5
end
local function FindAbility(t, name) return t.abilities ~= nil and t.abilities[name] or nil end

assert(load(stubs .. section("local stolenVitalityHealing", nil)))(
    LiveCreature, IsMinion, FriendlyCreatures, CanSee, StaminaFraction,
    KeepingMaliceForCryx, SavingForMarch, ExecuteMapAbility, FindAbility)

local function creature(name, x, y, stamina, maxStamina, extra)
    local t = {name = name, charid = name, valid = true, x = x, y = y, undead = true}
    t.properties = {
        CurrentHitpoints = function() return stamina end,
        MaxHitpoints = function() return maxStamina end,
        Keywords = function() return {Undead = t.undead} end,
    }
    for k,v in pairs(extra or {}) do t[k] = v end
    function t:IsFriend(other) return other.enemy ~= true end
    return t
end

----------------------------------------------------------------- Stolen Vitality
local soulwight = creature("soulwight", 0, 0, 10, 10)
local heal = {
    GetRange = function() return 5 end,
    TargetPassesFilter = function() return true end,
    AbilityFilterFailureMessage = function() return nil end,
}
local move = assert(moves["Soulwight: Stolen Vitality"])
local ai = {enemyTokens = {}}

local scratched = creature("scratched", 2, 0, 35, 40)
local hurt = creature("hurt", 3, 0, 12, 40)
local worse = creature("worse", 4, 0, 5, 40)
local far = creature("far", 9, 0, 1, 40)
local minion = creature("minion", 1, 0, 1, 10, {minion = true})
friends = {soulwight, scratched, hurt, worse, far, minion}

local plan = move.score(move, ai, soulwight, heal)
assert(plan ~= nil and plan.target == worse, "heals the most hurt ally in range")
assert(plan.score < 1, "scored under the signature strike")

friends = {soulwight, scratched, minion, far}
assert(move.score(move, ai, soulwight, heal) == nil, "no ally in range would use 7 of the 10")

friends = {creature("self-hurt", 0, 0, 1, 40)}
friends[1].charid = soulwight.charid
assert(move.score(move, ai, soulwight, heal) == nil, "never heals itself (one ally)")

friends = {soulwight, worse}
heal.AbilityFilterFailureMessage = function() return "must strike first" end
assert(move.score(move, ai, soulwight, heal) == nil, "not again before a Soulstealer Longsword strike")
heal.AbilityFilterFailureMessage = function() return nil end
cryxReserve = true
assert(move.score(move, ai, soulwight, heal) == nil, "leaves Captain Cryx her Malice")
cryxReserve = false

---------------------------------------------------------------- Necrotic Rupture
local rupture = assert(malice["Undead Malice: Necrotic Rupture"])
local queue = {guid = "q1"}
local heroes = {
    creature("h1", 5, 0, 30, 30, {enemy = true}),
    creature("h2", 5, 1, 30, 30, {enemy = true}),
    creature("h3", 20, 0, 30, 30, {enemy = true}),
}
local context = {enemyTokens = heroes, initiativeQueue = queue, round = 2}

--Two minions next to two heroes: 2 * 0.5 * 2 * 8 = 16, not enough.
local m1 = creature("m1", 4, 0, 5, 5, {minion = true})
local m2 = creature("m2", 4, 1, 5, 5, {minion = true})
friends = {m1, m2, creature("healthy", 4, 2, 40, 40)}
assert(rupture.score(rupture, ai, m1, {}, context) == nil, "16 expected damage is not worth 5 Malice")

--Add a badly hurt non-minion beside both heroes: 16 + 8 = 24.
friends = {m1, m2, creature("hurt", 6, 0, 5, 40)}
local info = rupture.score(rupture, ai, m1, {}, context)
assert(info ~= nil and info.score >= 0.65, "worth it once about 20 damage is expected")
assert(math.abs(info.expectedDamage - 24) < 1e-6, "expected damage " .. tostring(info.expectedDamage))

--A living creature without the Undead keyword does not rupture.
local notUndead = creature("hurt", 6, 0, 5, 40)
notUndead.undead = false
friends = {m1, m2, notUndead}
assert(rupture.score(rupture, ai, m1, {}, context) == nil, "only undead rupture")

friends = {m1, m2, creature("hurt", 6, 0, 5, 40)}
savingForMarch = true
assert(rupture.score(rupture, ai, m1, {}, context) == nil, "saves Malice for a worthwhile Dread March")
savingForMarch = false

rupture.execute(rupture, ai, m1, info, {}, context)
assert(#mapCasts == 1, "cast as a map ability")
assert(rupture.score(rupture, ai, m1, {}, context) == nil, "not twice in a round")
context.round = 3
assert(rupture.score(rupture, ai, m1, {}, context) ~= nil, "available again next round")

----------------------------------------------------------------------- Death Tax
local tax = assert(malice["Undead Malice: Death Tax"])
local taxAbility = {
    CanAfford = function() return true end,
    AbilityFilterFailureMessage = function() return nil end,
    GetRange = function() return 5 end,
    TargetPassesFilter = function() return true end,
}
local lonely = creature("lonely", -10, 0, 30, 30, {abilities = {["Death Tax"] = taxAbility}})
local crowded = creature("crowded", 6, 0, 30, 30, {abilities = {["Death Tax"] = taxAbility}})
local squad = creature("squad", 5, 0, 5, 5, {minion = true, abilities = {["Death Tax"] = taxAbility}})
context = {enemyTokens = heroes, actingTokens = {lonely, squad, crowded}, round = 1}
info = tax.score(tax, ai, lonely, taxAbility, context)
assert(info ~= nil and info.actor == crowded, "cast from the non-minion with the most enemies within 5")
assert(info.enemies == 2, "two heroes within 5 of it")

context.actingTokens = {lonely, squad}
assert(tax.score(tax, ai, lonely, taxAbility, context) == nil, "a minion never casts it, and one enemy is not enough")

print("Undead round 2 AI tests passed")
