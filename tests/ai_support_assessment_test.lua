--Run from the codex root: ../dependencies/lua/bin/lua.exe tests/ai_support_assessment_test.lua
--Exercises the bestiary AI support assessment (Monster AI/MonsterAISupport.lua)
--with stub monsters and registrations: each entry status, the band Malice
--weighting, triggers, minions, and the level rules.
local function try_get(self, key, default)
    if self[key] == nil then return default end
    return self[key]
end
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

dmhub = {
    GetModLoading = function() return {} end,
    Time = function() return 0 end,
}
gui = { ImplementationStatus = { WontImplement = 0, Unimplemented = 1, Bronze = 2, Silver = 3, Gold = 4 } }
CharacterResource = {
    actionResourceId = "action",
    maneuverResourceId = "maneuver",
    freeManeuverResourceId = "freemaneuver",
    triggerResourceId = "trigger",
}

MonsterAI = {
    moves = {},
    villainActions = {},
    maliceAbilities = {},
    prompts = {},
    triggerHandlersByGuid = {},
    triggerHandlersByMonsterAbility = {},
    triggerHandlersByAbility = {},
    triggerHandlersByMonsterText = {},
    triggerHandlersByText = {},
}
--the "similar to" helpers (AIMonsterType and friends) from MonsterAI.lua.
do
    local source = assert(io.open("Monster AI/MonsterAI.lua")):read("*a")
    local first = '--"Similar to" ---'
    local start = assert(source:find(first, 1, true))
    local stop = assert(source:find("function MonsterAI.MoveMatchesMonster", start, true))
    assert(load(source:sub(start, stop - 1), "MonsterAI similar to"))()
end
function MonsterAI.MoveMatchesMonster(token, move)
    if move.monsters == nil then return true end
    return MonsterAI.ListsAnyMonsterType(move.monsters, MonsterAI.AIMonsterTypes(token.properties))
end
function MonsterAI.MaliceAbilityMatchesMonster(token, registration)
    if registration.monsterGroups ~= nil then
        return registration.monsterGroups[1] == "Goblin"
    end
    return MonsterAI.MoveMatchesMonster(token, registration)
end
function MonsterAI.IsMinionSignatureAbility(ability)
    --fixture abilities are plain tables with a resource field, not ActivatedAbility.
    return ability.categorization == "Signature Ability" and (ability --[[@as table]]).resource == "action"
end
--the mode planning views (MonsterAI.ModeViews and friends) from MonsterAI.lua.
CharacterResource.maliceResourceId = "malice"
function DeepCopy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = DeepCopy(v) end
    return result
end
function table.contains(list, item)
    for _, v in ipairs(list) do if v == item then return true end end
    return false
end
do
    local source = assert(io.open("Monster AI/MonsterAI.lua")):read("*a")
    local first = "--Modes ---"
    local start = assert(source:find(first, 1, true))
    local stop = assert(source:find("--- options.ignoreImplementation skips", start, true))
    assert(load(source:sub(start, stop - 1), "MonsterAI modes"))()
end
--the generic AI takes abilities flagged synth (or with a synth behavior);
--"automate" ones only once the Gold check is skipped. Like the real check, it
--refuses an ability that would ask for a mode.
function MonsterAI:GetSynthesizedAbilityProfile(token, ability, options)
    if ability.multipleModes and #(ability.modeList or {}) >= 2 then
        return nil, "requires a cast-time choice"
    end
    local synthBehavior = false
    for _, behavior in ipairs(ability.behaviors or {}) do
        synthBehavior = synthBehavior or behavior.synth == true
    end
    if ability.synth or synthBehavior then
        return { confidence = 0.99, reason = "Strike keyword" }
    end
    if ability.automate then
        if options ~= nil and options.ignoreImplementation then
            return { confidence = 0.97, reason = "damage behavior" }
        end
        return nil, "is not fully automated"
    end
    return nil, "uses unsupported target type self"
end

local function Ability(args)
    args.try_get = try_get
    args.resource = args.resource or "action"
    args.implementation = args.implementation or 4
    args.ActionResource = function(self) return self.resource end
    return args
end
local function Modifier(args)
    args.try_get = try_get
    return args
end
local function Monster(args)
    local props = {
        monster_type = args.type,
        aiSimilarTo = args.similarTo,
        minion = args.minion,
        innateActivatedAbilities = args.abilities or {},
        characterFeatures = args.features or {},
        try_get = try_get,
    }
    function props:GetActivatedAbilities()
        local result = {}
        for _, ability in ipairs(self.innateActivatedAbilities) do result[#result + 1] = ability end
        for _, name in ipairs({ "Grab", "Knockback", "Melee Free Strike" }) do
            result[#result + 1] = Ability{ name = name, categorization = "Common Ability" }
        end
        return result
    end
    function props:MonsterGroup()
        return args.group
    end
    return props
end

local chunk = assert(io.open("Monster AI/MonsterAISupport.lua", "r")):read("*a")
assert(load(chunk, "MonsterAISupport.lua"))()

local status = MonsterAI.supportStatus
local function EntryNamed(result, name)
    for _, entry in ipairs(result.entries) do
        if entry.name == name then return entry end
    end
end

--registrations
MonsterAI.moves["Spear Charge"] = { id = "Spear Charge", monsters = { "Goblin Warrior" }, abilities = { "Spear Charge" }, registeredAt = "MonsterAIGoblins.lua:10" }
MonsterAI.moves["Renamed"] = { id = "Renamed", monsters = { "Goblin Warrior" }, abilities = { "Old Name" } }
MonsterAI.moves["Knockback"] = { id = "Knockback", abilities = { "Knockback" } }
MonsterAI.villainActions["Kill!"] = { id = "Kill!", monsters = { "Goblin Warrior" }, abilities = { "Kill!" } }
MonsterAI.maliceAbilities["Goblin Mode"] = { id = "Goblin Mode", monsterGroups = { "Goblin" }, abilities = { "Goblin Mode" } }
MonsterAI.triggerHandlersByMonsterText["Goblin Warrior:Skitter"] = { id = "Skitter", monsters = { "Goblin Warrior" } }

local goblinGroup = {
    try_get = try_get,
    maliceAbilities = {
        Ability{ name = "Goblin Mode", categorization = "Malice" },
        Ability{ name = "Tiny Stabs", categorization = "Malice" },
        Ability{ name = "Lore", categorization = "Malice", implementation = 0 },
    },
}

local function TriggerFeature(name, mandatory)
    return Modifier{
        name = name,
        implementation = 4,
        modifiers = {
            Modifier{ behavior = "triggerdisplay", ability = Modifier{ name = name, trigger = "It takes damage." } },
            Modifier{ behavior = "trigger", triggeredAbility = Modifier{ name = "Inner " .. name, mandatory = mandatory, guid = name .. "-guid" } },
        },
    }
end

local warrior = MonsterAI.AssessSupport(Monster{
    type = "Goblin Warrior",
    group = goblinGroup,
    abilities = {
        Ability{ name = "Spear Charge", categorization = "Signature Ability" },
        Ability{ name = "Stab", categorization = "Heroic Ability", synth = true },
        Ability{ name = "Hide", categorization = "Maneuver", resource = "maneuver" },
        Ability{ name = "Blast", categorization = "Heroic Ability", automate = true, implementation = 2 },
        Ability{ name = "Kill!", categorization = "Villain Action", villainAction = "Villain Action 3" },
        Ability{ name = "Knockback", categorization = "Common Ability", resource = "maneuver" },
    },
    features = {
        TriggerFeature("Skitter", false),
        TriggerFeature("Bloodlust", true),
        TriggerFeature("Retort", false),
        --a trait that grants an ability (a signature carried this way).
        Modifier{ name = "Granted", modifiers = { Modifier{ behavior = "activated", activatedAbility = Ability{ name = "Granted Bite", categorization = "Signature Ability", synth = true } } } },
    },
})

check(EntryNamed(warrior, "Spear Charge").status == status.tailored, "own move claims its ability")
check(EntryNamed(warrior, "Spear Charge").source == "MonsterAIGoblins.lua:10", "source is the registration call site")
check(EntryNamed(warrior, "Stab").status == status.synthesized, "generic AI picks up a fully automated attack")
check(EntryNamed(warrior, "Hide").status == status.unused and EntryNamed(warrior, "Hide").kind == "Maneuver", "self maneuver is never used")
check(EntryNamed(warrior, "Blast").automationOnly == true, "blocked only by automation is flagged")
check(EntryNamed(warrior, "Knockback").status == status.generic, "shared moves count as generic")
check(EntryNamed(warrior, "Kill!").status == status.tailored, "registered villain action in slot 3")
check(EntryNamed(warrior, "Goblin Mode").status == status.tailored, "band Malice registration")
check(EntryNamed(warrior, "Tiny Stabs").status == status.unused, "unregistered Malice is never spent")
check(EntryNamed(warrior, "Lore").status == status.narrative and EntryNamed(warrior, "Lore").weight == 0, "narrative Malice is neutral")
check(math.abs(EntryNamed(warrior, "Goblin Mode").weight - 1) < 1e-9, "band Malice splits a weight of 2")
check(EntryNamed(warrior, "Skitter").status == status.tailored, "trigger handler found by display name")
check(EntryNamed(warrior, "Bloodlust").status == status.automatic and EntryNamed(warrior, "Bloodlust").weight == 0, "mandatory trigger is automatic")
check(EntryNamed(warrior, "Retort").status == status.unused, "optional trigger with no handler")
check(EntryNamed(warrior, "Granted Bite").status == status.synthesized, "trait-granted abilities are part of the kit")
check(warrior.unhandledTriggers == 1, "one unhandled trigger")
check(#warrior.stale == 1 and warrior.stale[1].missing == "Old Name", "stale registration reported")
check(warrior.handWritten, "hand-written AI found")
check(warrior.signatureUsable, "signature usable")
--one unhandled trigger keeps it below Tailored.
check(warrior.level == "Capable", "level is Capable, got " .. warrior.level)

--minion: the squad strike is its AI; other abilities are not used.
local minion = MonsterAI.AssessSupport(Monster{
    type = "Goblin Spinecleaver",
    minion = true,
    group = goblinGroup,
    abilities = {
        Ability{ name = "Axe", categorization = "Signature Ability" },
        Ability{ name = "Duck", categorization = "Maneuver", resource = "maneuver", synth = true },
    },
})
check(EntryNamed(minion, "Axe").status == status.squad, "minion signature is a squad strike")
check(EntryNamed(minion, "Duck").status == status.unused, "minions only use their signature")
check(minion.handWritten, "squad AI counts as hand-written")

--signature the AI cannot use: Minimal.
local stuck = MonsterAI.AssessSupport(Monster{
    type = "Odd Thing",
    abilities = { Ability{ name = "Weird", categorization = "Signature Ability" } },
})
check(stuck.level == "Minimal" and not stuck.signatureUsable, "unusable signature is Minimal")

--fully covered by the generic AI alone: capped at Capable.
local generic = MonsterAI.AssessSupport(Monster{
    type = "Plain Brute",
    abilities = { Ability{ name = "Smash", categorization = "Signature Ability", synth = true } },
})
check(generic.coverage == 1 and generic.level == "Capable", "generic-only AI tops out at Capable")

--everything hand-written and handled: Tailored.
MonsterAI.moves["Claw"] = { id = "Claw", monsters = { "Ghoul" }, abilities = { "Claw" } }
local ghoul = MonsterAI.AssessSupport(Monster{
    type = "Ghoul",
    abilities = { Ability{ name = "Claw", categorization = "Signature Ability" } },
})
check(ghoul.level == "Tailored", "fully hand-written is Tailored")

--"similar to": a reskin borrows the Goblin Warrior's hand-written AI for
--the abilities it shares by name, and the warrior's moves for abilities it
--lacks are not stale for it.
local reskin = MonsterAI.AssessSupport(Monster{
    type = "Goblin Grunt",
    similarTo = "Goblin Warrior",
    abilities = { Ability{ name = "Spear Charge", categorization = "Signature Ability" } },
})
check(reskin.similarTo == "Goblin Warrior", "similar to type is reported")
check(EntryNamed(reskin, "Spear Charge").status == status.tailored, "similar to borrows the hand-written move")
check(#reskin.stale == 0, "the similar monster's registrations are never stale for the reskin")
local plain = MonsterAI.AssessSupport(Monster{
    type = "Goblin Grunt",
    abilities = { Ability{ name = "Spear Charge", categorization = "Signature Ability" } },
})
check(plain.similarTo == nil and EntryNamed(plain, "Spear Charge").status ~= status.tailored,
    "without similar to the move is not borrowed")

--"similar to" from the kit (N13 2026-11-28: the Prince of Slime had every
--Human Blackguard ability by name, no "similar to", and never used a villain
--action). Goblin Warrior registrations name Spear Charge, Kill! and Skitter.
--With no "similar to" set the AI plays a clear match as that type.
local function PrinceKit(args)
    args.type = "Prince of Slime"
    args.abilities = {
        Ability{ name = "Spear Charge", categorization = "Signature Ability" },
        Ability{ name = "Kill!", categorization = "Villain Action", villainAction = "Villain Action 1" },
    }
    return Monster(args)
end
MonsterAI.ClearSimilarCache()
local princeProps = PrinceKit{ features = { TriggerFeature("Skitter", false) } }
local prince = MonsterAI.AssessSupport(princeProps)
check(prince.similarTo == "Goblin Warrior" and prince.similarFromKit, "a clear kit match plays as that type")
check(table.concat(prince.similarShared, ",") == "Kill!,Skitter,Spear Charge", "shared names are listed")
check(EntryNamed(prince, "Kill!").status == status.tailored and prince.villainActionsHandled,
    "the matched type's villain action runs")
check(table.concat(MonsterAI.AIMonsterTypes(princeProps), ",") == "Prince of Slime,Goblin Warrior",
    "registrations match its own type and the matched one")
check(MonsterAI.AIMonsterType(princeProps) == "Goblin Warrior", "band code sees the matched type")
--matches are remembered per monster type until the cache is cleared.
check(MonsterAI.SimilarMonsterType(PrinceKit{}) == "Goblin Warrior", "a remembered match is reused")
MonsterAI.ClearSimilarCache()
local twoShared = MonsterAI.AssessSupport(PrinceKit{})
check(twoShared.similarTo == nil and not twoShared.similarFromKit, "two shared names are not enough")
check(EntryNamed(twoShared, "Kill!").status == status.unused, "with no match the villain action is unused")
MonsterAI.ClearSimilarCache()
local optedOut = MonsterAI.AssessSupport(PrinceKit{ similarTo = MonsterAI.similarToOwnAI, features = { TriggerFeature("Skitter", false) } })
check(optedOut.similarTo == nil and not optedOut.similarFromKit and EntryNamed(optedOut, "Kill!").status == status.unused,
    "None in the Monster AI tab keeps its own AI")
local chosen = MonsterAI.AssessSupport(PrinceKit{ similarTo = "Ghoul", features = { TriggerFeature("Skitter", false) } })
check(chosen.similarTo == "Ghoul" and not chosen.similarFromKit, "a type its author chose beats the kit match")
check(MonsterAI.SimilarMonsterType(Monster{ abilities = { Ability{ name = "Spear Charge" }, Ability{ name = "Kill!" } },
    features = { TriggerFeature("Skitter", false) } }) == nil, "no kit match without a monster type")
check(MonsterAI.SuggestSimilarMonsterType(Monster{
    type = "Goblin Warrior",
    abilities = { Ability{ name = "Spear Charge" }, Ability{ name = "Kill!" } },
    features = { TriggerFeature("Skitter", false) },
}) == nil, "a type with its own hand-written AI gets no suggestion")
--one registration listing two types: they tie with the same names, so the
--first alphabetically is suggested. Types tying on different names: none.
MonsterAI.moves["Shadow Chains"] = { id = "Shadow Chains", monsters = { "Goblin Pirate Assassin", "Goblin Assassin" }, abilities = { "Sword Stab", "Shadow Chains", "Vanish" } }
local assassinKit = { Ability{ name = "Sword Stab" }, Ability{ name = "Shadow Chains" }, Ability{ name = "Vanish" } }
check(MonsterAI.SuggestSimilarMonsterType(Monster{ type = "Slime Assassin", abilities = assassinKit }) == "Goblin Assassin",
    "types sharing one registration tie harmlessly")
MonsterAI.moves["Rival"] = { id = "Rival", monsters = { "Bugbear Rival" }, abilities = { "Maul", "Roar", "Stomp" } }
local mixedKit = { Ability{ name = "Sword Stab" }, Ability{ name = "Shadow Chains" }, Ability{ name = "Vanish" },
    Ability{ name = "Maul" }, Ability{ name = "Roar" }, Ability{ name = "Stomp" } }
check(MonsterAI.SuggestSimilarMonsterType(Monster{ type = "Odd Mix", abilities = mixedKit }) == nil,
    "an ambiguous match suggests nothing")

--Multi-mode abilities: the generic AI plans each mode as its own view.
local function Behavior(args)
    args.try_get = try_get
    return args
end
local function ModeAbility(args)
    local ability = Ability(args)
    ability.multipleModes = args.multipleModes or true
    ability.ModeAvailableForTarget = function(self, token, target, mode)
        return not (self.unavailableModes or {})[mode]
    end
    ability.CanAfford = function() return true end
    ability.SwitchModes = function(self, mode) return self.modeList[mode].variation end
    return ability
end
local bash = ModeAbility{
    name = "Bash", categorization = "Signature Ability",
    modeList = { { text = "Normal" }, { text = "2 Malice" } },
    behaviors = {
        Behavior{ typeName = "ActivatedAbilityPowerRollBehavior", modesSelected = { 1 }, synth = true },
        Behavior{ typeName = "ActivatedAbilityPowerRollBehavior", modesSelected = { 2 } },
        Behavior{ typeName = "ActivatedAbilityReplenishBehavior", modesSelected = { 2 }, mode = "expend", resourceid = "malice", quantity = "2" },
    },
}
local shove = ModeAbility{
    name = "Shove", categorization = "Main Action",
    modeList = { { text = "Enemy" }, { text = "Ally" } },
    behaviors = { Behavior{ typeName = "ActivatedAbilityRelocateCreatureBehavior" } },
}
local swing = ModeAbility{
    name = "Swing", categorization = "Heroic Ability", multipleModes = "variations",
    modeList = { { text = "Normal" }, { text = "5 Malice", hasAbility = true,
        variation = Ability{ name = "Swing", categorization = "Heroic Ability", synth = true } } },
    behaviors = { Behavior{ typeName = "ActivatedAbilityCastSpellBehavior" } },
}
local moded = MonsterAI.AssessSupport(Monster{ type = "Mode Brute", abilities = { bash, shove, swing } })
check(EntryNamed(moded, "Bash").status == status.synthesized, "a multi-mode signature counts when one mode plans")
check(EntryNamed(moded, "Bash").reason:find("picks a mode", 1, true) ~= nil, "the reason says it picks a mode")
check(EntryNamed(moded, "Shove").status == status.unused, "no mode that plans leaves it unused")
check(EntryNamed(moded, "Swing").status == status.synthesized, "a variation mode is planned from its own ability")
check(moded.signatureUsable and moded.rank > 1, "a usable multi-mode signature lifts it above Minimal")

local fakeToken = { properties = Monster{ type = "Mode Brute" }, valid = true }
--fixtures are plain tables, so read the views as such.
local views = MonsterAI.ModeViews(fakeToken, bash) --[[@as table]]
check(views ~= nil and #views == 2, "a view per mode")
check(#views[1].behaviors == 1 and views[1]._tmp_aiModeDroppedBehaviors, "mode 1 keeps only its own behaviors")
check(views[2]._tmp_aiModeMaliceExpend == 2 and views[1]._tmp_aiModeMaliceExpend == 0, "Malice spent by an expend behavior is counted")
check(views[2]._tmp_aiModeSource == bash and views[2]._tmp_aiMode == 2 and views[2]._tmp_aiModeName == "2 Malice", "a view casts as its source in its mode")
check(MonsterAI.ModeViews(fakeToken, views[1]) == nil, "a view is never expanded again")
bash.unavailableModes = { [2] = true }
local expanded = MonsterAI.ExpandModes(fakeToken, { bash, Ability{ name = "Plain" } }) --[[@as table]]
check(#expanded == 2 and expanded[1]._tmp_aiMode == 1 and expanded[2].name == "Plain", "only usable modes are offered; others pass through")

--a variation with no rating of its own is rated by its parent; one with its own keeps it.
local unrated = { name = "Trap", try_get = try_get, behaviors = {} }
local rated = { name = "Trap", try_get = try_get, behaviors = {}, implementation = 3 }
local trap = ModeAbility{
    name = "Trap", categorization = "Main Action", multipleModes = "variations", implementation = 4,
    modeList = { { text = "Spring", hasAbility = true, variation = unrated },
        { text = "Place", hasAbility = true, variation = rated } },
}
local trapViews = MonsterAI.ModeViews(fakeToken, trap) --[[@as table]]
check(trapViews[1].implementation == 4, "an unrated variation takes its parent's rating")
check(trapViews[2].implementation == 3, "a variation's own rating is kept")

--band Malice above the monster's level never reaches it, so it is not assessed.
local highGroup = {
    try_get = try_get,
    maliceAbilities = {
        Ability{ name = "Low Malice", categorization = "Malice" },
        Ability{ name = "High Malice", categorization = "Malice", minLevel = 4 },
    },
}
local lowMonster = Monster{ type = "Level One", group = highGroup,
    abilities = { Ability{ name = "Bite", categorization = "Signature Ability", synth = true } } }
function lowMonster:Level() return 1 end
local lowResult = MonsterAI.AssessSupport(lowMonster)
check(EntryNamed(lowResult, "Low Malice") ~= nil and EntryNamed(lowResult, "High Malice") == nil,
    "Malice with a higher minLevel is left out")
local highMonster = Monster{ type = "Level Four", group = highGroup,
    abilities = { Ability{ name = "Bite", categorization = "Signature Ability", synth = true } } }
function highMonster:Level() return 4 end
check(EntryNamed(MonsterAI.AssessSupport(highMonster), "High Malice") ~= nil, "Malice at the monster's level is assessed")

print(string.format("ai_support_assessment_test: %d checks passed", checks))
