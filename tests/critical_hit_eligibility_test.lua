--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/critical_hit_eligibility_test.lua
--Which rolls can be a Critical Hit (ActivatedAbility:CanCriticalHit), with the
--real invoke-clone and augment code that records which of the striker's own
--actions a roll is part of, and the on-turn extra main action (usage below 0).

--Stubs go through rawset with a computed name so LuaLS does not read them as
--definitions of the real globals (see LUA_TYPING_REFERENCE.md).
local function stub(name, value) rawset(_G, name, value) end

local function readFile(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    return source
end
local function slice(source, first, last)
    local start = assert(source:find(first, 1, true), first)
    local finish = assert(source:find(last, start + #first, true), last)
    return source:sub(start, finish - 1)
end

local MAIN, MANEUVER, FREEMAN, TRIGGER = "main", "maneuver", "freemaneuver", "trigger"

local resourceInfo = {[MAIN] = {usageLimit = "turn"}}
local CR = {
    actionResourceId = MAIN, maneuverResourceId = MANEUVER, freeManeuverResourceId = FREEMAN,
    triggerResourceId = TRIGGER, tableName = "characterResources", customRefreshTypes = {},
}
function CR.new(o) return o end
function CR.ParseRefreshType(refreshType) return refreshType, nil end
stub("CharacterResource", CR)

local currentTurn = "turn-1"
stub("dmhub", {GetTable = function(name) assert(name == "characterResources"); return resourceInfo end})

--The ability class: reads of unset fields fall to class defaults, try_get and
--has_key see only fields set on the instance, as on a real game type.
local AA = {castingTime = "none"}
function AA:try_get(key, default)
    local value = rawget(self, key)
    if value == nil then return default end
    return value
end
function AA:has_key(key) return rawget(self, key) ~= nil end
stub("ActivatedAbility", AA)
local abilityMeta = {__index = AA}
local function Ability(fields) return setmetatable(fields or {}, abilityMeta) end

local baseRules = readFile("DMHub Game Rules/ActivatedAbility.lua")
assert(load(slice(baseRules, "function ActivatedAbility:ActionResource()", "function ActivatedAbility:MultiCharge()")))()

local dsRules = readFile("Draw Steel Core Rules/MCDMActivatedAbility.lua")
assert(load(slice(dsRules, "local function IsMainActionAbility(c)", "RegisterGoblinScriptSymbol(ActivatedAbility, {")))()
assert(load(slice(dsRules, "function ActivatedAbility.UnspentCriticalHitRecipients", "local function GetTargetsWithTokens")))()

--The augment step of DSAugmentAbilities (Make Free Strike rebuilding a strike).
local augmentSource = slice(readFile("Draw Steel Core Rules/DSAugmentAbilities.lua"),
    "synth.baseActionResourceId = synth:ActionResource()", "synth.castingTimeDuration")
local augmentStep = assert(load("return function(ability, synth)\n" .. augmentSource .. "\nend"))()

--The invoke-clone step of ActivatedAbilityInvokeAbilityBehavior.
local invokeSource = slice(readFile("DMHub Game Rules/AbilityInvokeAbility.lua"),
    "--Which of the striker's own actions this clone", "local squadParticipants = nil")
local invokeStep = assert(load("return function(self, ability, abilityClone, invokerToken, casterToken, options)\n" .. invokeSource .. "\nend"))()

local checks = 0
local function check(value, message)
    if not value then error("FAIL: " .. message, 2) end
    checks = checks + 1
end

local function copy(t)
    local result = {}
    for k,v in pairs(t) do result[k] = v end
    return setmetatable(result, abilityMeta)
end

--An augmenter rebuilding one of the striker's abilities, as DSAugmentAbilities does.
local function Augment(augmenter, strike)
    local synth = copy(strike)
    augmentStep(augmenter, synth)
    return synth
end

local hero = {charid = "hero"}
local ally = {charid = "ally"}
local behavior = setmetatable({}, abilityMeta)
local suppressing = setmetatable({suppressInvokedActionCost = true}, abilityMeta)
local function CastOptions(rolled)
    return {symbols = {cast = Ability{naturalRoll = rolled}}}
end

--Invoke `clone` from `invoking`, cast by `invokerToken` (the caster is the hero).
local function Invoke(invoking, clone, invokerToken, rolled, invokeBehavior)
    local result = copy(clone)
    invokeStep(invokeBehavior or behavior, invoking, result, invokerToken, hero, CastOptions(rolled))
    return result
end

--Standard abilities as the data has them.
local meleeFreeStrike = Ability{name = "Melee Free Strike", actionResourceId = MAIN}
local rangedFreeStrike = Ability{name = "Ranged Free Strike", actionResourceId = MAIN}
local makeFreeStrike = Ability{name = "Make Free Strike"} --an augmenter with no action of its own
local gunshot = Ability{name = "Gunshot", actionResourceId = MAIN}
local signature = Ability{name = "Signature", actionResourceId = MAIN}

--1. A main action on your own turn.
check(signature:CanCriticalHit(), "a main action can crit")

--2. A maneuver, and a maneuver made with the main action (Use Maneuver).
local maneuver = Ability{name = "Grab", actionResourceId = MANEUVER}
check(not maneuver:CanCriticalHit(), "a maneuver cannot crit")
check(not Ability{actionResourceId = FREEMAN}:CanCriticalHit(), "a free maneuver cannot crit")
local useManeuver = Ability{name = "Use a maneuver", actionResourceId = MAIN}
check(not Augment(useManeuver, maneuver):CanCriticalHit(), "Use Maneuver: still a maneuver")

--3. Black Ash Dart: "As a maneuver, you make a ranged free strike" (an augment costing a maneuver).
local blackAshDart = Ability{name = "Black Ash Dart", actionResourceId = MANEUVER}
local dart = Augment(blackAshDart, rangedFreeStrike)
check(dart.partOfActionResourceId == MANEUVER, "Black Ash Dart's strike is part of a maneuver")
check(not dart:CanCriticalHit(), "Black Ash Dart cannot crit (HGD6N754)")
check(not Augment(Ability{name = "Timesplitter", actionResourceId = MANEUVER}, meleeFreeStrike):CanCriticalHit(),
    "Timesplitter cannot crit")

--4. Psi Blade: a maneuver invoking Make Melee Free Strike on the caster.
local psiBlade = Ability{name = "Psi Blade", actionResourceId = MANEUVER}
local psiInvoked = Invoke(psiBlade, makeFreeStrike, hero, nil)
check(psiInvoked.partOfActionResourceId == MANEUVER, "Psi Blade's invoked augmenter is part of a maneuver")
check(not psiInvoked:try_get("invokerCanCriticalHit", false), "a maneuver gives no invoker crit")
local psiStrike = Augment(psiInvoked, meleeFreeStrike)
check(psiStrike.partOfActionResourceId == MANEUVER, "partOf survives the augment step")
check(not psiStrike:CanCriticalHit(), "Psi Blade's free strike cannot crit")

--5. Lead the Pack (a maneuver): the caster's own strike cannot crit, the allies' can.
local leadThePack = Ability{name = "Lead the Pack", actionResourceId = MANEUVER}
check(not Augment(Invoke(leadThePack, makeFreeStrike, hero, nil), meleeFreeStrike):CanCriticalHit(),
    "Lead the Pack: the caster's own strike cannot crit")
local packAlly = Augment(Invoke(leadThePack, makeFreeStrike, ally, nil), meleeFreeStrike)
check(packAlly.partOfActionResourceId == nil, "an ally's strike is no action of the ally's")
check(packAlly:CanCriticalHit(), "Lead the Pack: an ally's strike can crit")

--6. Dramatic Reversal: the Troubadour's ability gives an ally a free strike off-turn.
local dramaticReversal = Ability{name = "Dramatic Reversal", actionResourceId = TRIGGER}
check(Augment(Invoke(dramaticReversal, makeFreeStrike, ally, nil), meleeFreeStrike):CanCriticalHit(),
    "Dramatic Reversal's granted free strike can crit")
--Even when the granting ability is the Troubadour's main action and has rolled.
check(Augment(Invoke(signature, makeFreeStrike, ally, 20), meleeFreeStrike):CanCriticalHit(),
    "a free strike granted by another creature's main action can crit")

--7. Now! (Tactician maneuver): an ally's free strike.
local now = Ability{name = "Now!", actionResourceId = MANEUVER}
check(Augment(Invoke(now, makeFreeStrike, ally, nil), meleeFreeStrike):CanCriticalHit(), "Now!: the ally's strike can crit")

--8. Gunshot through Make Free Strike, off-turn and with no action of the striker's.
local gunshotFree = Augment(makeFreeStrike, gunshot)
check(gunshotFree.baseActionResourceId == MAIN, "Gunshot's own action type is kept")
check(gunshotFree:CanCriticalHit(), "Gunshot used as a free strike can crit")
local opportunityAttack = Ability{name = "Opportunity Attack", actionResourceId = "freetriggered"}
check(Augment(Invoke(opportunityAttack, makeFreeStrike, hero, nil), meleeFreeStrike):CanCriticalHit(),
    "an opportunity attack can crit")

--9. Acceleration Field: an ally takes a main action off-turn (an augment with no action).
local accelerationMain = Ability{name = "Acceleration Field Main Action"}
local accelerationField = Ability{name = "Acceleration Field", actionResourceId = MAIN}
local allyMain = Augment(Invoke(accelerationField, accelerationMain, ally, 20), signature)
check(allyMain:CanCriticalHit(), "Acceleration Field: the ally's main action can crit")
--The same with the invoked ability's cost suppressed.
check(Invoke(accelerationField, signature, ally, 20, suppressing):CanCriticalHit(),
    "an ally's main action with its cost suppressed can crit")

--10. Riposte: a triggered action's free strike.
local riposte = Ability{name = "Riposte", actionResourceId = TRIGGER}
local riposteInvoked = Invoke(riposte, makeFreeStrike, hero, nil)
check(riposteInvoked.partOfActionResourceId == TRIGGER, "Riposte's strike is part of a triggered action")
check(Augment(riposteInvoked, meleeFreeStrike):CanCriticalHit(), "Riposte's free strike can crit")

--11. One action, one crit: a free strike inside your own main action.
local mainAction = Ability{name = "Charge", actionResourceId = MAIN}
local unrolled = Invoke(mainAction, makeFreeStrike, hero, nil)
check(unrolled.invokerCanCriticalHit == true, "the main action has not rolled: its free strike may crit")
local unrolledStrike = Augment(unrolled, meleeFreeStrike)
check(unrolledStrike.invokerCanCriticalHit == true, "invokerCanCriticalHit survives the augment step")
check(unrolledStrike:CanCriticalHit(), "a free strike inside an unrolled main action can crit")
local rolled = Augment(Invoke(mainAction, makeFreeStrike, hero, 20), meleeFreeStrike)
check(rolled.partOfActionResourceId == MAIN, "the free strike is part of the main action")
check(not rolled:CanCriticalHit(), "a free strike inside a main action that already rolled cannot crit")
--A main action whose invoked step has its cost suppressed (Devastating Rush) is still a main action.
check(Invoke(mainAction, signature, hero, 20, suppressing):CanCriticalHit(), "a suppressed-cost main action step can crit")
--A clone that pays its own main action is that main action, even from a maneuver.
local ownAction = Invoke(maneuver, signature, hero, nil)
check(ownAction.partOfActionResourceId == nil, "a clone paying its own action is not part of the invoker")
check(ownAction:CanCriticalHit(), "a main action invoked by a maneuver and paying for itself can crit")

--12. Minion squad: a minion's signature strike, and a minion's free strike off-turn.
local minionSignature = Ability{name = "Whistling Axes", actionResourceId = MAIN, categorization = "Signature Ability"}
check(minionSignature:CanCriticalHit(), "a minion squad's signature strike can crit")
check(Augment(Invoke(opportunityAttack, makeFreeStrike, hero, nil), meleeFreeStrike):CanCriticalHit(),
    "a minion's opportunity attack can crit")

--The extra main action on your own turn: usage below 0, stamped with this turn.
local creatureClass = {}
function creatureClass:GetResourceTable() return self.resources end
function creatureClass:GetResourceRefreshId(refreshType)
    assert(refreshType == "turn")
    return currentTurn
end
function creatureClass:get_or_add(key, default)
    if self[key] == nil then self[key] = default end
    return self[key]
end
function creatureClass:IsDead() return self.dead == true end
function creatureClass:IsOurTurn() return self.ourTurn == true end
function creatureClass:GetResources() return {[MAIN] = 1} end
function creatureClass:GetOrAddAnimation(anim)
    self.anim = self.anim or anim
    return self.anim
end
function creatureClass:GetStatHistory()
    local creature = self
    return {Append = function(_, entry) creature.history[#creature.history+1] = entry end}
end
--The real usage reader and the consume step's stamp rule.
function creatureClass:Spend()
    local entry = self.resources[MAIN]
    if entry == nil then
        entry = {refreshid = "", used = 0}
        self.resources[MAIN] = entry
    end
    if not self:IsResourceUsageCurrent("turn", entry.refreshid) then
        entry.refreshid = currentTurn
        entry.used = 0
    end
    entry.used = entry.used + 1
end
stub("creature", creatureClass)
assert(load(slice(readFile("DMHub Game Rules/Resource.lua"), "function creature:GetResourceUsage(key, refreshType)", "--can afford the exact resource")))()
local creatureMeta = {__index = creatureClass}
local function Creature(fields)
    fields.resources = fields.resources or {}
    fields.history = {}
    return setmetatable(fields, creatureMeta)
end
local function Available(c) return 1 - c:GetResourceUsage(MAIN, "turn") end

local critHit = Ability{guid = "crit"}
AA.criticalHitTriggerGuid = "crit"
local refill = setmetatable({applyto = "caster", resourceid = MAIN}, abilityMeta)

--A creature that has not spent its main action and crits on its turn.
local fresh = Creature{ourTurn = true}
local freshTok = {valid = true, properties = fresh}
local recipients = AA.UnspentCriticalHitRecipients(refill, critHit, {{token = freshTok}})
check(#recipients == 1 and recipients[1] == freshTok, "an unspent main action on your turn gets the extra action")
AA.GrantExtraTurnAction(fresh, MAIN, "Critical Hit!")
check(fresh.resources[MAIN].used == -1, "usage goes to -1")
check(Available(fresh) == 2, "two main actions are available")
check(fresh.history[1].set == "2/1", "the history shows 2 of 1")
fresh:Spend()
check(Available(fresh) == 1, "spending one leaves one")
fresh:Spend()
check(Available(fresh) == 0, "spending both leaves none")
--A second crit while unspent stacks.
local twice = Creature{ourTurn = true}
AA.GrantExtraTurnAction(twice, MAIN)
AA.GrantExtraTurnAction(twice, MAIN)
check(Available(twice) == 3, "two crits before acting give three main actions")
--Next turn the stamp is stale: back to one, no carry-over.
currentTurn = "turn-2"
check(Available(fresh) == 1 and Available(twice) == 1, "the next turn starts with one main action")
--A stale stamp from an earlier turn starts the count fresh.
AA.GrantExtraTurnAction(fresh, MAIN)
check(fresh.resources[MAIN].used == -1 and fresh.resources[MAIN].refreshid == "turn-2", "a stale entry resets before going below 0")

--Who gets it: only the crit refill, on your own turn, with the main action unspent.
local spent = Creature{ourTurn = true}
spent:Spend()
check(#AA.UnspentCriticalHitRecipients(refill, critHit, {{token = {valid = true, properties = spent}}}) == 0,
    "a spent main action is refilled the normal way")
local offTurn = Creature{ourTurn = false}
check(#AA.UnspentCriticalHitRecipients(refill, critHit, {{token = {valid = true, properties = offTurn}}}) == 0,
    "off turn the immediate action grant is used instead")
local dead = Creature{ourTurn = true, dead = true}
check(#AA.UnspentCriticalHitRecipients(refill, critHit, {{token = {valid = true, properties = dead}}}) == 0,
    "a dead creature gets nothing")
check(#AA.UnspentCriticalHitRecipients(refill, Ability{guid = "other"}, {{token = freshTok}}) == 0,
    "another ability's main action refill never goes below 0")
local maneuverRefill = setmetatable({applyto = "caster", resourceid = MANEUVER}, abilityMeta)
check(#AA.UnspentCriticalHitRecipients(maneuverRefill, critHit, {{token = freshTok}}) == 0,
    "only the main action refill")
--A minion squad: every widened participant whose action is unspent gets one.
local m1, m2 = Creature{ourTurn = true}, Creature{ourTurn = true}
m2:Spend()
local squad = AA.UnspentCriticalHitRecipients(refill, critHit,
    {{token = {valid = true, properties = m1}}, {token = {valid = true, properties = m2}}})
check(#squad == 1 and squad[1].properties == m1, "squad: only the participant with an unspent action goes below 0")

print(string.format("PASS: %d critical hit checks", checks))
