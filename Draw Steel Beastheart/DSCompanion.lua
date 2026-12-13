local mod = dmhub.GetModLoading()

local g_rampageResourceId = "9f418676-96be-402b-92da-0f50294146b3"

--- @class AnimalCompanion: monster
--- @field new fun(o?: table): AnimalCompanion
AnimalCompanion = RegisterGameType("AnimalCompanion", "monster")

creature.companionid = false

--- @class CompanionKindInfo
--- @field typeName string Game type name of the companion's stat blocks.
--- @field keywords string[] Ability keywords reserved for this companion: heroes and other creatures leave abilities with them out by default.
--- @field featureFlagLabel nil|string Label for the class-editor "applies to companion" checkbox.
--- @field featureFlagTooltip nil|string Tooltip for that checkbox.
--- @field ownHeroPanel boolean True when the kind draws its own hero-panel section.
--- @field choiceTypeName nil|string Type name of the choice a class uses to offer this companion. Needed for the checkbox: the class editor shows it only on class families that contain this choice, so a kind with featureFlagLabel but no choiceTypeName shows it nowhere.

--- Companion kinds other than the Beastheart's own. A class whose hero gets a
--- companion with different rules (a subtype of AnimalCompanion) registers it
--- here; the companion hooks read this table and do nothing for other kinds.
--A reload of just this file keeps the kinds other modules registered.
CompanionKind = rawget(_G, "CompanionKind") or {}

--- @type table<string, CompanionKindInfo>
CompanionKind.kinds = CompanionKind.kinds or {}

--- Register a companion kind. Calling it again for the same typeName replaces it,
--- except that its keywords are only ever added: a keyword reserved once stays reserved.
--- @param args {typeName: string, keywords?: string[], featureFlagLabel?: string, featureFlagTooltip?: string, ownHeroPanel?: boolean, choiceTypeName?: string}
function CompanionKind.Register(args)
    CompanionKind.kinds[args.typeName] = {
        typeName = args.typeName,
        keywords = args.keywords or {},
        featureFlagLabel = args.featureFlagLabel,
        featureFlagTooltip = args.featureFlagTooltip,
        ownHeroPanel = args.ownHeroPanel == true,
        choiceTypeName = args.choiceTypeName,
    }
    for _, keyword in ipairs(args.keywords or {}) do
        creature.AddCompanionKeyword(keyword)
    end
end

--- The kind a bestiary entry belongs to, or nil for any other stat block.
--- @param bestiaryId nil|string
--- @return CompanionKindInfo|nil
function CompanionKind.ForBestiaryId(bestiaryId)
    if bestiaryId == nil then
        return nil
    end
    local asset = assets.monsters[bestiaryId]
    if asset == nil or asset.properties == nil then
        return nil
    end
    return CompanionKind.kinds[asset.properties.typeName]
end

--- The checkbox label and tooltip for the "applies to companion" flag, or nil
--- when no registered kind asks for the checkbox. With several kinds the label
--- falls back to the generic word.
--- @return nil|string label
--- @return nil|string tooltip
function CompanionKind.FeatureFlagText()
    local label, tooltip, count = nil, nil, 0
    for _, kind in pairs(CompanionKind.kinds) do
        if kind.featureFlagLabel ~= nil then
            count = count + 1
            label = kind.featureFlagLabel
            tooltip = kind.featureFlagTooltip
        end
    end
    if count > 1 then
        return "Companion", "Applies to the companion instead of the hero."
    end
    return label, tooltip
end

--- True when the class editor should offer the "applies to companion" checkbox on
--- this class or subclass: its family (the class and all its subclasses) contains the
--- choice that picks a kind asking for the checkbox. Other classes have no companion
--- for ticked content to go to, so they never show it.
--- @param class Class a class or subclass
--- @return boolean
function CompanionKind.ClassOffersFlag(class)
    local choiceTypes = {}
    for _, kind in pairs(CompanionKind.kinds) do
        if kind.featureFlagLabel ~= nil and kind.choiceTypeName ~= nil then
            choiceTypes[kind.choiceTypeName] = true
        end
    end
    if next(choiceTypes) == nil then
        return false
    end

    local parentId = class.id
    if class.primaryClassId ~= "" then
        parentId = class.primaryClassId
    end
    --The edited class itself (it may hold unsaved edits), not its stored row too.
    local family = { class }
    local parent = dmhub.GetTable(Class.tableName)[parentId]
    if parent ~= nil and parent.id ~= class.id then
        family[#family + 1] = parent
    end
    for _, subclass in unhidden_pairs(dmhub.GetTable("subclasses") or {}) do
        if subclass.primaryClassId == parentId and subclass.id ~= class.id then
            family[#family + 1] = subclass
        end
    end

    local found = false
    for _, member in ipairs(family) do
        for _, level in pairs(member:try_get("levels") or {}) do
            level:VisitAllFeatures(function(node)
                if choiceTypes[node.typeName] then
                    found = true
                end
            end)
            if found then
                return true
            end
        end
    end
    return false
end

--- The class and subclass features this hero's content flags as applying to its
--- companion, with their chosen options (see Class:FillCompanionFeaturesForLevel).
--- Prerequisites are checked against the hero. Cached for one game update, since
--- the companion asks on every modifier pass.
--- @return CharacterFeature[]
function character:GetCompanionClassFeatures()
    --Check both: the game update number changes only when cloud data arrives, but the
    --hero's cache number changes as soon as a local edit rebuilds its modifiers.
    local serial = CreatureCache.SerialOf(self)
    local cached = self:try_get("_tmp_companionClassFeatures")
    if cached ~= nil and cached.update == dmhub.ngameupdate and cached.serial == serial then
        --a copy, so a caller that adds to or sorts the list can't change the cache.
        return { table.unpack(cached.features) }
    end

    local features = {}
    local levelChoices = self:GetLevelChoices()
    for i, entry in ipairs(self:GetClassesAndSubClasses()) do
        entry.class:FillCompanionFeaturesForLevel(levelChoices, entry.level, self:ExtraLevelInfo(), i ~= 1, features)
    end

    --Same rule as the hero's own class features: any one prerequisite met is enough.
    local passed = {}
    for _, feature in ipairs(features) do
        local prerequisites = feature:try_get("prerequisites") or {}
        local met = #prerequisites == 0
        for _, prerequisite in ipairs(prerequisites) do
            if prerequisite:Met(self) then
                met = true
                break
            end
        end
        if met then
            passed[#passed + 1] = feature
        end
    end

    --read the serial afterwards: checking prerequisites may rebuild the hero's modifiers.
    self._tmp_companionClassFeatures = { update = dmhub.ngameupdate, serial = CreatureCache.SerialOf(self), features = passed }
    return { table.unpack(passed) }
end

--- Only a hero has class features to give a companion.
--- @return CharacterFeature[]
function creature:GetCompanionClassFeatures()
    return {}
end

--- Return the beastheart's sticky name override for a given companion type,
--- or nil if none is set. Names are stored keyed by bestiary GUID so that
--- switching companion species swaps the active name without losing the
--- name set for the other species.
--- @param companionType string bestiary id of an AnimalCompanion
--- @return string|nil
function creature:GetCompanionName(companionType)
    if companionType == nil or companionType == "" then
        return nil
    end
    local stored = self:try_get("companionNames", {})[companionType]
    if stored == nil or stored == "" then
        return nil
    end
    return stored
end

--- Write the beastheart's sticky name override for a given companion type.
--- Empty/nil name clears the override (next spawn falls back to the bestiary
--- stat block's default name). Caller is responsible for wrapping this in
--- ModifyProperties when invoked on a live token.
--- @param companionType string bestiary id of an AnimalCompanion
--- @param name string|nil
function creature:SetCompanionName(companionType, name)
    if companionType == nil or companionType == "" then
        return
    end
    self:get_or_add("companionNames", {})[companionType] = name
end

--- The token fields that make up a companion's saved look. Read by both the
--- capture pass in RefreshToken and the reapply on spawn, so a field added
--- here starts persisting on both sides at once.
local COMPANION_APPEARANCE_FIELDS = {
    "portrait",
    "portraitFrame",
    "portraitFrameHueShift",
    "portraitFrameSaturation",
    "portraitFrameBrightness",
    "portraitBackground",
    "portraitRibbon",
    "portraitOffset",
    "portraitZoom",
    "offTokenPortrait",
    "popoutScale",
    "tokenScale",
    "hideShadow",
    --the look's card framing and Pop out choice (engines that have them;
    --older ones read nil, and a nil is never written back).
    "cardZoom",
    "cardOffset",
    "popoutMode",
}

--- The look fields as they currently stand on a live companion token.
--- @param token CharacterToken
--- @return table look
local function ReadCompanionLook(token)
    local look = {}
    for _, field in ipairs(COMPANION_APPEARANCE_FIELDS) do
        look[field] = token[field]
    end
    return look
end

--- A comparable string for a look, so the per-update compare never rests on
--- table identity or on an engine value type implementing equality.
--- @param look table|nil
--- @return string
local function CompanionLookSignature(look)
    if look == nil then
        return ""
    end

    local parts = {}
    for _, field in ipairs(COMPANION_APPEARANCE_FIELDS) do
        parts[#parts + 1] = tostring(look[field])
    end
    return table.concat(parts, "|")
end

--- Return the beastheart's sticky appearance override for a given companion
--- type, or nil if none is set. Keyed by bestiary GUID alongside the name, so
--- switching companion species swaps the look without losing the other one's.
--- @param companionType string bestiary id of an AnimalCompanion
--- @return table|nil
function creature:GetCompanionAppearance(companionType)
    if companionType == nil or companionType == "" then
        return nil
    end
    local stored = self:try_get("companionAppearances", {})[companionType]
    if stored == nil or next(stored) == nil then
        return nil
    end
    return stored
end

--- Write the beastheart's sticky appearance override for a given companion
--- type. An empty/nil look clears the override (next spawn keeps whatever the
--- bestiary stat block looks like). Caller is responsible for wrapping this in
--- ModifyProperties when invoked on a live token.
--- @param companionType string bestiary id of an AnimalCompanion
--- @param look table|nil
function creature:SetCompanionAppearance(companionType, look)
    if companionType == nil or companionType == "" then
        return
    end
    if look ~= nil and next(look) == nil then
        look = nil
    end
    self:get_or_add("companionAppearances", {})[companionType] = look
end

--- Reapply the beastheart's saved look onto a freshly spawned companion token.
--- Does not upload: the caller's UploadToken carries the appearance, which
--- ModifyProperties would not.
--- @param companionType string bestiary id of an AnimalCompanion
--- @param token CharacterToken the spawned companion
function creature:ApplyCompanionAppearance(companionType, token)
    if token == nil then
        return
    end

    local look = self:GetCompanionAppearance(companionType)
    if look == nil then
        return
    end

    for _, field in ipairs(COMPANION_APPEARANCE_FIELDS) do
        if look[field] ~= nil then
            token[field] = look[field]
        end
    end
end

--- Find this beastheart's companion by the token-side back-link instead of the
--- forward one. Reports EXY2RYBS and its duplicate both had a companionid
--- naming a character that no longer exists in the game while summonerid still
--- pointed home, which killed every hero-to-companion effect silently. Two
--- deliberate limits: a second match is refused rather than guessed at (an
--- unrelated summon sharing an AnimalCompanion stat block must not be
--- adopted), and nothing is written back - repairing companionid from a read
--- called by GoblinScript symbols would mean cloud writes from inside refresh.
--- @param selfToken CharacterToken the beastheart
--- @return CharacterToken|nil
local function FindCompanionBySummoner(selfToken)
    local found = nil

    for _, tok in ipairs(dmhub.GetTokens{haveProperties = true}) do
        if tok.valid and tok.summonerid == selfToken.charid
            and tok.properties:IsCompanion() then
            if found ~= nil then
                --Ambiguous: which one is "the" companion is unknowable here.
                return nil
            end
            found = tok
        end
    end

    return found
end

--- The companion token, or nil. Reached by the forward companionid link first;
--- a link that names nothing falls back to the back-link scan above, which is
--- the only case whose behaviour changes (it returned nil before).
--- @return CharacterToken|nil
function creature:GetCompanionToken()
    local companionid = self.companionid
    if not companionid then
        return nil
    end

    local token = dmhub.GetTokenById(companionid)
    if token and token.valid then
        return token
    end

    --Only a set-but-dangling link scans, so a hero with no companion at all
    --never pays for this on the GoblinScript refresh path.
    local selfToken = dmhub.LookupToken(self)
    if selfToken == nil or not selfToken.valid then
        return nil
    end

    local recovered = FindCompanionBySummoner(selfToken)
    if recovered ~= nil then
        --Logged rather than repaired: nobody has been able to explain how these
        --links go stale, and the stale-vs-found pair is the evidence for that.
        dmhub.Debug(string.format(
            "COMPANION:: recovered by summonerid; %s had stale companionid %s, using %s",
            tostring(selfToken.charid), tostring(companionid), tostring(recovered.charid)))
    end

    return recovered
end

--GoblinScript symbol so formulas can write `Caster.Companion.X` (or
--`Self.Companion.X`) to reach the companion's stats / position. Mirrors
--the existing `Summoner` symbol but in the opposite direction. Returns
--nil for any creature without a summoned companion.
creature.RegisterSymbol {
    symbol = "companion",
    lookup = function(c)
        local companionToken = c:GetCompanionToken()
        if companionToken ~= nil and companionToken.valid then
            return companionToken.properties
        end
        return nil
    end,
    help = {
        name = "Companion",
        type = "creature",
        desc = "The animal companion summoned by this creature (Beastheart class), if any. Use Caster.Companion.X / Self.Companion.X to read companion stats.",
        seealso = {"Summoner"},
    },
}

--GoblinScript symbol used by Beastheart-companion features to gate effects
--on the companion being in its rampaging state. Per the Beastheart rules
--("Rampage"), a companion is rampaging when its Rampage stat is 8 or more.
--Returns false for any non-AnimalCompanion creature (and false when the
--companion has no Rampage resource yet, so it never errors mid-summon /
--for fresh tokens).
creature.RegisterSymbol {
    symbol = "rampaging",
    lookup = function(c)
        if not c:IsCompanion() then
            return false
        end
        local quantity = c:GetUnboundedResourceQuantity(g_rampageResourceId) or 0
        return quantity >= 8
    end,
    help = {
        name = "Rampaging",
        type = "boolean",
        desc = "True when this creature is an animal companion whose Rampage stat is 8 or more (per the Beastheart Rampage rule). False for any other creature.",
        examples = {"Self.Rampaging", "Caster.Companion.Rampaging"},
        seealso = {"Companion"},
    },
}

--GoblinScript symbol: is THIS creature's summoned companion currently
--rampaging? Caster/summoner-side and nil-safe -- returns false when there is
--no summoned companion (GetCompanionToken() == nil), so a summoner-hosted
--filterCondition/activationCondition can gate on "my companion is rampaging"
--without the two-hop `Companion.Rampaging` chain ERRORING on an unsummoned
--companion (which, in a filterCondition, would otherwise fail OPEN to the
--default-pass). Mirrors the `rampaging` symbol's Rampage>=8 check, applied to
--the companion token. Usage: `Self.CompanionRampaging`.
creature.RegisterSymbol {
    symbol = "companionrampaging",
    lookup = function(c)
        local companionToken = c:GetCompanionToken()
        if companionToken == nil or (not companionToken.valid) then
            return false
        end

        local p = companionToken.properties
        if p == nil or (not p:IsCompanion()) then
            return false
        end

        local quantity = p:GetUnboundedResourceQuantity(g_rampageResourceId) or 0
        return quantity >= 8
    end,
    help = {
        name = "Companion Rampaging",
        type = "boolean",
        desc = "True when this creature's summoned companion is currently rampaging (Rampage 8 or more). False when there is no summoned companion. Nil-safe for gating summoner-side effects.",
        examples = {"Self.CompanionRampaging", "Caster.CompanionRampaging"},
        seealso = {"Companion", "Rampaging"},
    },
}

--GoblinScript symbol: is this creature's light source currently switched on?
--The engine treats the light loadout (selectedLoadout == 1) as "light on" (see
--the /light macro in Creature.lua and the light readouts in GameHud /
--MCDMCharacterPanel). Used by the Lightbender "Lightbearer" feature to impose a
--bane on strikes against it while it is glowing (light on) and rampaging.
creature.RegisterSymbol {
    symbol = "sheddinglight",
    lookup = function(c)
        return c:try_get("selectedLoadout", 0) == 1
    end,
    help = {
        name = "Shedding Light",
        type = "boolean",
        desc = "True when this creature's light source is switched on (the light loadout is active). False otherwise.",
        examples = {"Self.SheddingLight", "Target.SheddingLight"},
    },
}

--GoblinScript function symbol: "is the creature I am shown grabbed by MY
--animal companion?". Caster-side and fully nil-safe -- returns false when the
--beastheart has no companion, so callers avoid `Caster.Companion and ...`,
--which the engine evaluates to nil for a bare object operand. Registered as a
--function symbol (the lookup returns a closure) mirroring the built-in
--`Distance` and `Cast.AnyTargetHas` patterns. Usage in a GoblinScript field
--where Target is bound (e.g. a behavior filterTarget):
--`Caster.CompanionIsGrabbing(Target)`.
creature.RegisterSymbol {
    symbol = "companionisgrabbing",
    lookup = function(c)
        return function(other)
            local companionToken = c:GetCompanionToken()
            if companionToken == nil or (not companionToken.valid) then
                return false
            end

            --The argument may arrive as a creature-properties table or as a
            --symbol-resolver function; coerce to properties the same way
            --Cast.AnyTargetHas / Cast.HasTarget do in ActivatedAbilityCast.lua.
            if type(other) == "function" then
                other = other("self")
            end

            local targetToken = dmhub.LookupToken(other)
            if targetToken == nil then
                return false
            end

            local grabbedCond = CharacterCondition.conditionsByName["grabbed"]
            if grabbedCond == nil then
                return false
            end

            --creature:HasCondition returns the grabber's tokenid (== charid)
            --when the caster is known, true when the grabber is unknown, or
            --false when not grabbed. Only an exact companion match counts.
            local grabber = targetToken.properties:HasCondition(grabbedCond.id)
            return grabber == companionToken.charid
        end
    end,
    help = {
        name = "Companion Is Grabbing",
        type = "function",
        desc = "A function shown a creature; returns true if that creature is grabbed by this creature's animal companion (Beastheart partner). False when there is no companion or the grab was applied by anyone else.",
        examples = {"Caster.CompanionIsGrabbing(Target)"},
        seealso = {"Companion"},
    },
}

--GoblinScript symbol: the human-readable name of the companion type this
--creature has chosen, or "" if it has none. GetCompanionType() returns the
--chosen bestiary id from any behavior=="companion" feature (class-agnostic,
--not beastheart-specific); we resolve it to the stat-block name the same way
--the companion picker builds its option text (see DSModifierCompanion.lua).
creature.RegisterSymbol {
    symbol = "companiontype",
    lookup = function(c)
        local companionType = c:GetCompanionType()
        if companionType == nil or companionType == "" then
            return ""
        end

        local monster = assets.monsters[companionType]
        if monster == nil then
            return ""
        end

        return monster.name or monster.properties.monster_type or "Companion"
    end,
    help = {
        name = "Companion Type",
        type = "text",
        desc = "The readable name of the companion this creature has chosen (from any companion feature), or empty if it has none. Use Companion to reach a currently-summoned companion's stats.",
        examples = {"Self.CompanionType is not \"\"", "Caster.CompanionType is \"Wolf\""},
        seealso = {"Companion", "Has Companion"},
    },
}

--GoblinScript symbol: does this creature have a companion type chosen? True
--for any creature with a behavior=="companion" feature that has picked a
--companion; distinct from the Companion symbol, which resolves a currently-
--summoned companion token.
creature.RegisterSymbol {
    symbol = "hascompanion",
    lookup = function(c)
        return c:GetCompanionType() ~= nil
    end,
    help = {
        name = "Has Companion",
        type = "boolean",
        desc = "True when this creature has a companion type chosen (from any companion feature). Use Companion to reach a currently-summoned companion's stats.",
        examples = {"Self.HasCompanion", "Caster.HasCompanion"},
        seealso = {"Companion", "Companion Type"},
    },
}

--- Soft-release the beastheart's currently-summoned companion (if any) and
--- clear the companionid link so the next Call summons a fresh one. The
--- companion token is despawned (token.despawned = true), not destroyed --
--- the underlying bestiary entry and any per-token state survive.
--- @param beastheartToken CharacterToken
function creature:ReleaseCompanion(beastheartToken)
    local companionToken = self:GetCompanionToken()
    if companionToken ~= nil then
        companionToken.despawned = true
    end

    if beastheartToken ~= nil and beastheartToken.valid then
        beastheartToken:ModifyProperties{
            description = "Released companion",
            execute = function()
                beastheartToken.properties.companionid = false
            end,
        }
    end
end

function AnimalCompanion:IsCompanion()
    return true
end

function AnimalCompanion:IsMonster()
    return false
end

-- Animal companions follow the hero death rules rather than the default
-- monster behavior: they enter a dying state at 0 Stamina and only die when
-- pushed past -BloodiedThreshold. Mirrors character:IsDead / character:IsDying
-- (and the retainer branch of monster:IsDead / monster:IsDying).
function AnimalCompanion:IsDead()
    return self:CurrentHitpoints() <= -self:BloodiedThreshold()
end

function AnimalCompanion:IsDying()
    local hp = self:CurrentHitpoints()
    return hp <= 0 and hp > -self:BloodiedThreshold()
end

-- A companion's Stamina (and therefore its bloodied/dying threshold) is
-- derived from its summoner -- see MaxHitpoints above. Delegate the threshold
-- to the summoner too, rather than going through this companion's own
-- CalculateNamedCustomAttribute("dying value"). That cached value is computed
-- from MaxHitpoints(), but the companion is never invalidated when the
-- summoner changes (or when the summoner token finishes loading), so the
-- companion-side cache can latch a stale value. In particular, if it is first
-- computed before the summoner resolves, MaxHitpoints() returns its 1-HP
-- fallback, the threshold caches as floor(1/2) = 0, and IsDead()/IsDying()
-- then treat the companion as dead at 0 Stamina instead of -half. The
-- summoner's own threshold cache is invalidated correctly, so deferring to it
-- always reflects current Stamina.
function AnimalCompanion:BloodiedThreshold()
    local summoner = self:SummonerToken()
    if summoner ~= nil and summoner.properties ~= nil then
        return summoner.properties:BloodiedThreshold()
    end
    return creature.BloodiedThreshold(self)
end

-- Companions level up alongside their summoner (the beastheart). Without this
-- override the monster default returns self.cr, leaving level-gated rampage
-- progression rows (lvl 4 / 7 / 10) permanently locked even for high-level
-- beasthearts.
function AnimalCompanion:CharacterLevel()
    local summoner = self:SummonerToken()
    if summoner ~= nil and summoner.properties ~= nil then
        return summoner.properties:CharacterLevel()
    end
    return monster.CharacterLevel(self)
end

-- The GoblinScript symbol "Level" for monsters is backed by
-- monster.lookupSymbols.level -> c:SpellcastingLevel() (see Monster.lua), which
-- falls through to self.cr (always 1 on a companion stat block). Without this
-- override the GoblinScript "Level" symbol on a companion always reads as 1,
-- breaking any companion ability or modifier formula that scales on level
-- (damage scaling, prereqs, level-gated rampage rows, etc.). Delegate to the
-- summoner's CharacterLevel so the symbol follows the same summoner-aware path
-- used by CharacterLevel(). The Lua-side monster:Level() helper also reads
-- self.cr directly; override it too so any Lua callers stay consistent.
function AnimalCompanion:SpellcastingLevel()
    local summoner = self:SummonerToken()
    if summoner ~= nil and summoner.properties ~= nil then
        return summoner.properties:CharacterLevel()
    end
    return monster.SpellcastingLevel(self)
end

function AnimalCompanion:Level()
    return self:CharacterLevel()
end

-- Free strikes for animal companions are derived (1 + Might modifier) per the
-- Beastheart rules, so the character sheet displays them read-only and the
-- monster-side stored opportunityAttack string is ignored for companions.
function AnimalCompanion:OpportunityAttack()
    return 1 + self:GetAttribute("mgt"):Modifier()
end

-- Animal companions have only a melee free strike (no ranged free strike), per
-- the Beastheart rules. Damage uses OpportunityAttack(), with damage type
-- copied from the signature ability when one is present (mirrors
-- monster:FillFreeStrikes' detection logic).
function AnimalCompanion:FillFreeStrikes(options, result)
    local meleeFreeStrike = MCDMUtils.GetStandardAbility("Melee Free Strike")
    if meleeFreeStrike == nil then return end

    local ability = meleeFreeStrike:MakeTemporaryClone()

    local damageType = "untyped"
    local signature = self:GetSignatureAbility()
    if signature ~= nil then
        for _,behavior in ipairs(signature.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                ---@cast behavior ActivatedAbilityPowerRollBehavior
                local matchDamageType = regex.MatchGroups(behavior.tiers[3], "[0-9]+ (?<damageType>[a-z]+) damage")
                if matchDamageType ~= nil then
                    --without options.indexes each group is a plain string.
                    damageType = matchDamageType.damageType --[[@as string]]
                end
                break
            end
        end

        if signature:HasKeyword("Melee") then
            local signatureRange = signature:GetRange(self) or 1
            ability.range = math.max(1, signatureRange)
        end
    end

    local freeStrikeDamage = tostring(self:OpportunityAttack())
    --No *Charges factor: free strike damage is a flat number and never scales
    --with charges. Multiplying by it zeroed the roll whenever the strike was
    --invoked from a channeled ability, whose Charges defaults to 0 and is
    --forwarded across the invoke boundary. See MCDMMonster:FillFreeStrikes.
    ability.behaviors[1].roll = freeStrikeDamage
    ability.behaviors[1].damageType = damageType

    if damageType == "untyped" then
        ability.description = string.format("%s damage", freeStrikeDamage)
    else
        ability.description = string.format("%s %s damage", freeStrikeDamage, damageType)
    end

    --Same wiring as monster:FillFreeStrikes: append the flagged
    --power-modifier applicator after the damage behavior so that
    --modifiers like "Tear You to Ribbons" (Bleeding (EoT) when rampaging)
    --land on companion free strikes too.
    if ActivatedAbilityApplyFreeStrikePowerRollModifiersBehavior ~= nil then
        ActivatedAbilityApplyFreeStrikePowerRollModifiersBehavior.AppendToFreeStrike(ability)
    end

    result[#result+1] = ability
end

-- Skill sharing: per Beastheart "Shared Skills" rule, the companion has any
-- skill its summoner has and vice versa. We override SkillProficiencyLevel on
-- both sides; the recursion guard breaks the cycle when each side delegates
-- to the partner. SkillProficiencyLevel is the right hook because the
-- character sheet, the skill-check roller, and the expertise UI all read it
-- (whereas HasSkillProficiency is used by the SkillsDialog to edit the
-- explicit override table -- "own skills only" semantics are correct there).
local g_skillshareRecursion = 0

local function PickHigherProficiency(a, b)
    if a == nil or a.multiplier == nil then return b end
    if b == nil or b.multiplier == nil then return a end
    if b.multiplier > a.multiplier then return b end
    return a
end

function AnimalCompanion:SkillProficiencyLevel(skillInfo)
    local own = monster.SkillProficiencyLevel(self, skillInfo)
    if g_skillshareRecursion > 0 then return own end

    local summoner = self:SummonerToken()
    if summoner == nil then return own end

    g_skillshareRecursion = g_skillshareRecursion + 1
    local shared = summoner.properties:SkillProficiencyLevel(skillInfo)
    g_skillshareRecursion = g_skillshareRecursion - 1

    return PickHigherProficiency(own, shared)
end

local g_originalCharacterSkillProficiencyLevel = character.SkillProficiencyLevel
function character.SkillProficiencyLevel(self, skillInfo)
    local own = g_originalCharacterSkillProficiencyLevel(self, skillInfo)
    if g_skillshareRecursion > 0 then return own end

    local companionToken = self:GetCompanionToken()
    if companionToken == nil then return own end

    g_skillshareRecursion = g_skillshareRecursion + 1
    local shared = companionToken.properties:SkillProficiencyLevel(skillInfo)
    g_skillshareRecursion = g_skillshareRecursion - 1

    return PickHigherProficiency(own, shared)
end

-- Language sharing, granted by a perk that sets the attribute below on the
-- beastheart (Voice of the Wild). Hooked on LanguageCounts rather than
-- LanguagesKnown because every other consumer -- the chat language picker, the
-- sheet, the Languages GoblinScript symbol -- derives from this tally, and
-- because a tally dedupes for free: a language both of them know just counts
-- twice and is still known once.
--creature:CalculateNamedCustomAttribute memoizes per creature until the compendium
--tables change, so a value read before an ongoing effect was applied stays stale for
--the rest of the session. Both hooks below are asked mid-session, after an effect may
--have been applied, so they read through the uncached GetCustomAttribute path instead.
local function CustomAttributeValue(c, lookupSymbol)
    local attrInfo = CustomAttribute.attributeInfoByLookupSymbol[lookupSymbol]
    if attrInfo == nil then
        return 0
    end

    return c:GetCustomAttribute(attrInfo)
end

local g_languageShareSymbol = "shareslanguageswithcompanion"
local g_languageShareRecursion = 0

local g_companionLanguageCountsBase = creature.LanguageCounts
function AnimalCompanion:LanguageCounts()
    local counts = g_companionLanguageCountsBase(self)
    if g_languageShareRecursion > 0 then
        return counts
    end

    local summoner = self:SummonerToken()
    if summoner == nil or summoner.properties == nil then
        return counts
    end

    if CustomAttributeValue(summoner.properties, g_languageShareSymbol) <= 0 then
        return counts
    end

    --guards the pathological case of a beastheart being another beastheart's companion.
    g_languageShareRecursion = g_languageShareRecursion + 1
    local shared = summoner.properties:LanguagesKnown()
    g_languageShareRecursion = g_languageShareRecursion - 1

    for langid,known in pairs(shared or {}) do
        if known then
            counts[langid] = (counts[langid] or 0) + 1
        end
    end

    return counts
end

-- Companion-keyword abilities normally belong to the companion: every creature
-- drops them via g_defaultExcludeKeywords in creature:GetActivatedAbilities, and
-- AnimalCompanion excludes "Beastheart" and the other kinds' keywords instead.
-- Content that lets a beastheart use them (the Werewolf Tooth Pendant's hybrid form) sets the
-- attribute below, which clears the exclusion for that character only. The
-- abilities are already on the beastheart -- this only stops them being filtered.
--
-- Only fills in a default: a caller that names its own excludeKeywords keeps it,
-- so the companion's own "Beastheart" exclusion is never affected.
local g_useCompanionAbilitiesSymbol = "usecompanionabilities"

local g_baseCharacterGetActivatedAbilities = character.GetActivatedAbilities
function character:GetActivatedAbilities(options)
    if (options == nil or options.excludeKeywords == nil)
       and CustomAttributeValue(self, g_useCompanionAbilitiesSymbol) > 0 then
        options = table.shallow_copy(options or {})
        --Only the Companion keyword is let through: keywords other companion kinds
        --reserved still belong to those companions.
        options.excludeKeywords = creature.OtherCompanionKeywords({"Companion"})
    end

    return g_baseCharacterGetActivatedAbilities(self, options)
end

-- Per Beastheart "Modify Companion" support: any modifier on the summoner
-- whose behavior implements modifyCompanion gets a chance to contribute extra
-- modifiers to this companion's effective modifier list. Captures
-- monster.FillTemporalActiveModifiers (already wrapped by MCDMMonster.lua to
-- include captain/minion logic) so the base monster behavior is preserved.
--
-- This is also where the beastheart's KIT stat bonuses reach the companion.
-- Per the class rules both you and your companion gain the kit's benefits
-- (excluding the signature ability and the melee damage choice, which are
-- handled by excludeKitAbilities / excludeKitModifications and
-- GetCompanionMeleeBonus below). Kit:StatsFeature emits those bonuses as plain
-- behavior=="attribute" modifiers, which have no modifyCompanion callback, so
-- the dispatch above never sees them and they must be forwarded explicitly.
local g_animalCompanionFillTemporalActiveModifiersBase = monster.FillTemporalActiveModifiers
function AnimalCompanion:FillTemporalActiveModifiers(result)
    -- The base call MUST come first. Companion stat blocks declare stability
    -- with operation "set", and CalculateAttribute applies modifiers in list
    -- order, so the kit's "add" has to land after the stat block's "set" or it
    -- is silently discarded.
    g_animalCompanionFillTemporalActiveModifiersBase(self, result)

    if mod.unloaded then return end

    local summonerToken = self:SummonerToken()
    if summonerToken == nil then return end

    local summonerCreature = summonerToken.properties

    -- The set of guids a kit stat modifier could be sourced from. Matching the
    -- guid rather than calling summonerCreature:Kit() keeps this off the
    -- Kit.CombineKits path, which rebuilds the kit (deep copies plus a clone of
    -- every signature ability) on every call -- far too expensive for a
    -- per-frame modifier recalculation. Kit.CombineKits ids are the two kit ids
    -- concatenated in (kitid, kitid2) order.
    local kitIds = {}
    local kitid1 = summonerCreature:try_get("kitid")
    local kitid2 = summonerCreature:try_get("kitid2")
    if kitid1 ~= nil then kitIds[kitid1] = true end
    if kitid2 ~= nil then kitIds[kitid2] = true end
    if kitid1 ~= nil and kitid2 ~= nil then kitIds[kitid1 .. kitid2] = true end

    -- Collected rather than appended inline: the companion feature that gates
    -- the forwarding can appear after the kit modifiers in the summoner's list.
    local kitStatMods = {}
    local perkMods = {}
    local hasCompanionFeature = false

    for _,summonerMod in ipairs(summonerCreature:GetActiveModifiers()) do
        summonerMod.mod:FillCompanionModifiers(summonerMod, summonerCreature, self, result)

        local behavior = summonerMod.mod.behavior
        if behavior == "companion" then
            local companionType = summonerMod.mod:try_get("companionType")
            if companionType ~= nil and companionType ~= "" and companionType ~= "none" then
                hasCompanionFeature = true
            end
        elseif behavior == "attribute"
            and kitIds[summonerMod.mod:try_get("sourceguid", "")]
            and summonerMod.mod:try_get("attribute", "armorClass") ~= "hitpoints"
        then
            -- hitpoints is skipped because AnimalCompanion:MaxHitpoints ignores
            -- the modifier list entirely and delegates to the summoner, so
            -- forwarding it would be inert and would only add a phantom entry
            -- to the companion's Stamina tooltip. The behavior test also
            -- excludes the kit's kitmodifyability modifier, preserving the
            -- excludeKitModifications intent in GetActivatedAbilities.
            kitStatMods[#kitStatMods+1] = summonerMod.mod
        end

        -- Shared Perks, Titles, and Complications: every benefit or drawback
        -- the beastheart earns from one is shared with the companion. Perks,
        -- titles and complications are the only tables that mark modifiers with
        -- these two sources, so class/career/background features cannot leak
        -- through. Tested independently of the behavior chain above because
        -- these entries carry every behavior type, not just attributes.
        local featSource = summonerMod.mod:try_get("source", "")
        if (featSource == "Feat" or featSource == "Complications")
            and summonerMod.mod:try_get("attribute", "armorClass") ~= "hitpoints"
        then
            -- hitpoints is skipped for the same reason as the kit block: the
            -- companion's Stamina is delegated wholesale to the summoner, so
            -- forwarding it is inert and only adds a phantom tooltip entry.
            perkMods[#perkMods+1] = summonerMod.mod
        end
    end

    -- Only a creature that has actually chosen a companion shares its kit with
    -- that companion. The behavior=="companion" modifier comes from the
    -- companion picker (see CharacterCompanionChoice:FillChoice in
    -- DSCompanionChoice.lua), so this covers the beastheart and any homebrew
    -- class built on the same companion feature, while excluding a creature
    -- that merely happens to have summoned an AnimalCompanion stat block
    -- through an unrelated summon behavior -- a Summoner whose portfolio
    -- matches a companion stat block, for instance, must not leak their kit.
    if hasCompanionFeature then
        for _,kitMod in ipairs(kitStatMods) do
            -- Deliberately NOT marked temporal: DescribeModifications
            -- propagates that flag and the action bar then renders the kit's
            -- speed as a temporary overflow segment. A kit bonus is permanent.
            result[#result+1] = { mod = kitMod }
        end

        for _,perkMod in ipairs(perkMods) do
            result[#result+1] = { mod = perkMod }
        end
    end
end

-- The mirror direction -- companion -> summoner via modsummoner -- is
-- dispatched generically for ALL creature types from
-- creature:FillTemporalActiveModifiers in DMHub Game Rules/Creature.lua. That
-- hook scans dmhub.GetTokens() for any token whose summonerid points at this
-- creature's token (so it picks up the beastheart's companion via the
-- summonerid set in DSBeastheart.lua, plus any other summon created via
-- AbilitySummon, AbilityCompanion, or table-roll summons). The recursion guard
-- inside creature:GetActiveModifiers (_tmp_calculatingActiveModifiers) breaks
-- the cycle when summoner and summon ask each other for modifiers
-- mid-calculation.

function AnimalCompanion:RefreshToken(token)
    monster.RefreshToken(self, token)

    local summonerid = token.summonerid
    self._tmp_summonerid = summonerid

    local summonerToken = summonerid and dmhub.GetTokenById(self._tmp_summonerid)
    if summonerToken and summonerToken.valid then
        self._tmp_summonerToken = summonerToken

        -- If the summoner has switched companion species (or this companion was
        -- spawned before the bestiary stamp existed), soft-release it so the
        -- next Call spawns the correct type. Only the controlling client runs
        -- the action to avoid duplicate despawns.
        if (not token.despawned) and summonerToken.canControl then
            local expectedType = summonerToken.properties:GetCompanionType()
            local actualType = self:try_get("companionBestiaryId")
            if expectedType ~= nil and actualType ~= expectedType then
                local capturedSummoner = summonerToken
                dmhub.Schedule(0, function()
                    if mod.unloaded then return end
                    if not capturedSummoner.valid then return end
                    capturedSummoner.properties:ReleaseCompanion(capturedSummoner)
                end)
            end
        end

        -- Sync any in-session rename of this companion back onto the
        -- beastheart's per-type sticky name map, so a despawn/recall (or
        -- session reload) reapplies the player's chosen name. Guarded by the
        -- controlling client flag and a tmp cache of the last value we wrote,
        -- so this is a no-op on every refresh once the name is stable.
        if (not token.despawned) and summonerToken.canControl then
            local bestiaryId = self:try_get("companionBestiaryId")
            local currentName = token.name or ""
            if bestiaryId ~= nil and self:try_get("_tmp_lastSyncedName") ~= currentName then
                local storedName = summonerToken.properties:try_get("companionNames", {})[bestiaryId] or ""
                if storedName ~= currentName then
                    local capturedSummoner = summonerToken
                    local capturedBestiaryId = bestiaryId
                    local capturedName = currentName
                    dmhub.Schedule(0, function()
                        if mod.unloaded then return end
                        if not capturedSummoner.valid then return end
                        capturedSummoner:ModifyProperties{
                            description = "Sync companion name",
                            execute = function()
                                capturedSummoner.properties:SetCompanionName(capturedBestiaryId, capturedName)
                            end,
                        }
                    end)
                end
                self._tmp_lastSyncedName = currentName
            end

            --The appearance tab's fields get the same sticky treatment: an
            --in-session restyle is written back to the beastheart so the next
            --Call restores it. Compared by signature because a look holds
            --engine value types that need not compare equal by identity.
            if bestiaryId ~= nil then
                local currentLook = ReadCompanionLook(token)
                local currentSignature = CompanionLookSignature(currentLook)
                if self:try_get("_tmp_lastSyncedLook") ~= currentSignature then
                    local storedLook = summonerToken.properties:GetCompanionAppearance(bestiaryId)
                    if CompanionLookSignature(storedLook) ~= currentSignature then
                        local capturedSummoner = summonerToken
                        local capturedBestiaryId = bestiaryId
                        local capturedLook = currentLook
                        dmhub.Schedule(0, function()
                            if mod.unloaded then return end
                            if not capturedSummoner.valid then return end
                            capturedSummoner:ModifyProperties{
                                description = "Sync companion appearance",
                                execute = function()
                                    capturedSummoner.properties:SetCompanionAppearance(capturedBestiaryId, capturedLook)
                                end,
                            }
                        end)
                    end
                    self._tmp_lastSyncedLook = currentSignature
                end
            end
        end
    else
        self._tmp_summonerToken = nil
    end
end

function AnimalCompanion:SummonerToken()
    if self:try_get("_tmp_summonerToken") and self._tmp_summonerToken.valid then
        return self._tmp_summonerToken
    end

    -- The transient cache above is only populated by RefreshToken, so it can be
    -- nil right after load or on a client that hasn't refreshed this companion's
    -- token yet. Fall back to resolving the summoner directly from our own
    -- token's summonerid (mirrors creature:GetPotencySummonerToken). Without
    -- this fallback MaxHitpoints() returns its bogus 1-HP default, collapsing
    -- BloodiedThreshold() to 0 and making the companion read as dead at 0
    -- Stamina instead of following the hero rule of dying only at -half.
    local selfToken = dmhub.LookupToken(self)
    if selfToken ~= nil and selfToken.summonerid then
        local summonerToken = dmhub.GetTokenById(selfToken.summonerid)
        if summonerToken ~= nil and summonerToken.valid then
            return summonerToken
        end
    end

    return nil
end

function AnimalCompanion:MaxHitpoints(modifiers)
    local summoner = self:SummonerToken()
    if not summoner then
        return 1
    end

    return summoner.properties:MaxHitpoints()
end

local g_companionSharedResources = {
    "5bd90f9b-46be-4cf2-8ca6-a96430d62949", --recovery
    "d19658a2-4d7b-4504-af9e-1a5410fb17fd", --main action
    "a513b9a6-f311-4b0f-88b8-4e9c7bf92d0b", --maneuver
    "8b0ae5fe-0eb3-45fa-9e6d-b9de68f5cc6d", --surges
    "2d3d5511-4b80-46d1-a8c6-4705b9aa45ca", --heroic resources
    "2166c5fe-260e-4691-9743-06cf097a59f3", --hero tokens
    "1c8e3d92-4b5f-4a76-b428-7c1d3e6f5a82", --electric surge once-per-turn limit (Elemental Spark)
    "b9bc06dd-80f1-4f33-bc55-25c114e3300c", --triggered action (per "Companion Actions" rule: one triggered action per round shared between beastheart + companion)
    "9c1e4b7a-2d38-4f60-a915-3c6e0d8f2b41", --This One's Yours once-per-turn limit (Punisher, shared beastheart + companion)
}

local g_companionSharedResourcesKeyed = {}
for _,key in ipairs(g_companionSharedResources) do
    g_companionSharedResourcesKeyed[key] = true
end

function AnimalCompanion:GetResources()

    local cached = self:try_get("_tmp_companionresources")
    if cached ~= nil and self:try_get("_tmp_companionresourcesUpdate") == dmhub.ngameupdate then
        return cached
    end

    local result = table.shallow_copy(monster.GetResources(self))

    local summoner = self:SummonerToken()
    if summoner then
        local summonerResources = summoner.properties:GetResources()
        for _,key in ipairs(g_companionSharedResources) do
            result[key] = summonerResources[key]
        end
    end

    self._tmp_companionresources = result
    self._tmp_companionresourcesUpdate = dmhub.ngameupdate

    return result
end

--GetResources above caches the companion's own resources plus those shared
--from its Beastheart. Clear that cache too, so a change this frame (such as
--Rampage from a Ferocity spend) shows up right away, not at the next update.
function AnimalCompanion:InvalidateResources()
    monster.InvalidateResources(self)
    self._tmp_companionresources = nil
    self._tmp_companionresourcesUpdate = nil
end

function AnimalCompanion:GetHeroicOrMaliceResources()
    local summoner = self:SummonerToken()
    if summoner then
        return summoner.properties:GetHeroicOrMaliceResources()
    end

    return 0
end

--Companions pay heroic-resource ability costs from their summoner's shared
--pool (Ferocity), not from Malice. The ability cost pipeline (see
--ActivatedAbility:GetCost and DSAugmentAbilities) remaps a heroic resource
--cost to creature.resourceid / GetHeroicOrMaliceId, which AnimalCompanion
--would otherwise inherit from monster (= Malice). Resolving to the hero
--heroic resource id keeps the cost on the shared pool, where GetResources /
--ConsumeResource above already route reads and writes through the summoner.
AnimalCompanion.resourceid = CharacterResource.heroicResourceId
AnimalCompanion.resourceRefresh = "unbounded"

function AnimalCompanion:GetHeroicOrMaliceId()
    return CharacterResource.heroicResourceId
end


function AnimalCompanion:ConsumeResource(key, refreshType, quantity, note)
    if g_companionSharedResourcesKeyed[key] then
        local summoner = self:SummonerToken()
        if summoner then
            print("RESOURCE:: CONSUME ON SUMMONER", quantity)
            summoner:ModifyProperties {
                description = "Consume Resource from Animal Companion",
                execute = function()
                    summoner.properties:ConsumeResource(key, refreshType, quantity, note)
                end,
            }
        end

        return
    end

    return monster.ConsumeResource(self, key, refreshType, quantity, note)
end


function AnimalCompanion:RefreshResource(key, refreshType, quantity, note)
            print("RESOURCE:: REFRESH...", quantity)
    if g_companionSharedResourcesKeyed[key] then
        local summoner = self:SummonerToken()
        if summoner then
            print("RESOURCE:: REFRESH ON SUMMONER", quantity)
            summoner:ModifyProperties {
                description = "Refresh Resource from Animal Companion",
                execute = function()
                    summoner.properties:RefreshResource(key, refreshType, quantity, note)
                end,
            }
        end

        return
    end

    monster.RefreshResource(self, key, refreshType, quantity, note)
end

function AnimalCompanion:AddUnboundedResource(key, quantity, note)
    if g_companionSharedResourcesKeyed[key] then
        local summoner = self:SummonerToken()
        if summoner then
            summoner:ModifyProperties {
                description = "Add Resource from Animal Companion",
                execute = function()
                    summoner.properties:AddUnboundedResource(key, quantity, note)
                end,
            }
        end

        return
    end

    return monster.AddUnboundedResource(self, key, quantity, note)
end

function AnimalCompanion:GetUnboundedResourceQuantity(resourceid)
    if g_companionSharedResourcesKeyed[resourceid] then
        local summoner = self:SummonerToken()
        if summoner then
            return summoner.properties:GetUnboundedResourceQuantity(resourceid)
        end

        return 0
    end

    return monster.GetUnboundedResourceQuantity(self, resourceid)
end

-- Usage-limit reads must mirror Consume/Refresh: without this override the spark
-- queries its own local usage counter (always 0) for a shared usageLimitOptions
-- resource, so a per-turn limit set up on the beastheart would never fire as
-- "spent" from the spark's side. Two triggers (one on each creature) using the
-- same shared resourceid for usageLimitOptions need both reads and writes to
-- route through the summoner; otherwise only one direction of the share works.
function AnimalCompanion:GetResourceUsage(resourceid, refreshType)
    if g_companionSharedResourcesKeyed[resourceid] then
        local summoner = self:SummonerToken()
        if summoner then
            return summoner.properties:GetResourceUsage(resourceid, refreshType)
        end

        return 0
    end

    return monster.GetResourceUsage(self, resourceid, refreshType)
end

function AnimalCompanion:GetHeroicResourceName()
    local summoner = self:SummonerToken()
    if summoner then
        return summoner.properties:GetHeroicResourceName()
    end

    return "Ferocity"
end


function AnimalCompanion:GetHeroTokens()
    --deliberately borrows the hero implementation for this monster subtype (it reads only the global pool).
    ---@diagnostic disable-next-line: param-type-mismatch
    return character.GetHeroTokens(self)
end

--Per-tier damage bonus application for companion melee abilities. Mirrors
--ApplyBonusesFromKit's PowerRollBehavior loop in MCDMKit.lua, but scoped to
--just the damage portion -- the companion never inherits the kit's range,
--reach, or area bonuses. Walks nested InvokeAbility chains so the burst-side
--rolls inside Feral Strike still pick up the bonus.
local function applyCompanionMeleeBonus(ability, bonuses)
    local function recurse(currentAbility)
        --Idempotence stamp: the same ability object can reach this function
        --twice -- once when GetActivatedAbilities merges the summoner's
        --abilities onto the companion (descending into nested InvokeAbility
        --customAbilities), and again when the InvokeAbility behavior clones
        --the nested ability and PostProcessInvokedAbility runs on the clone.
        --_tmp_ fields survive DeepCopy/MakeTemporaryClone/bifurcation but are
        --never serialized, so the stamp follows the clone without polluting
        --saved data.
        if currentAbility:try_get("_tmp_companionMeleeBonusApplied") then
            return
        end
        currentAbility._tmp_companionMeleeBonusApplied = true
        for _, behavior in ipairs(currentAbility.behaviors or {}) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                for i, bonus in ipairs(bonuses) do
                    local tier = behavior.tiers and behavior.tiers[i]
                    if tier ~= nil and bonus ~= 0 then
                        local match = regex.MatchGroups(tier, "(?<damage>\\d+)( [ A-Za-z,+]+)? damage", {indexes = true})
                        if match ~= nil then
                            local index = match.damage.index
                            local length = match.damage.length
                            local before = string.sub(tier, 1, index-1)
                            local after = string.sub(tier, index+length)
                            behavior.tiers[i] = string.format("%s%d%s", before, tonumber(match.damage.value) + bonus, after)
                        end
                    end
                end
            --A registered type's ability gets this bonus when it is cast; any customAbility it stores is never cast.
            elseif behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" and not behavior:UsesRegisteredType() and behavior:try_get("customAbility") ~= nil then
                recurse(behavior.customAbility)
            end
        end
    end
    recurse(ability)
end

--Looks up the bonus the companion should add to melee+weapon abilities. If
--the summoner has a kit and the player chose "kit", returns the kit's melee
--damage bonus. Otherwise returns the default companion bonus +0/+0/+4.
--@return integer[]|nil three-entry table or nil if no bonus should apply
function AnimalCompanion:GetCompanionMeleeBonus()
    local summoner = self:SummonerToken()
    if summoner == nil or summoner.properties == nil then return nil end
    local summonerCreature = summoner.properties

    local kit = summonerCreature.Kit and summonerCreature:Kit() or nil
    local levelChoices = (summonerCreature.GetLevelChoices and summonerCreature:GetLevelChoices()) or {}
    local bonusChoices = levelChoices["companionBonusChoices"] or {}
    local choice = bonusChoices["melee"] or "kit"

    if choice ~= "default" and kit ~= nil then
        local kitBonus = kit:DamageBonuses()["melee"]
        if kitBonus ~= nil then
            return kitBonus
        end
    end
    return {0, 0, 4}
end

--The kitmodifyability modifier belonging to the summoner's kit, or nil if the
--summoner has no kit. Read off the summoner's modifier list (cached per game
--update) rather than calling summonerCreature:Kit(), which reruns
--Kit.CombineKits -- deep copies plus a clone of every signature ability -- on
--every call, and this sits on a per-frame path.
--@return CharacterModifier|nil
local function findSummonerKitModifier(companion)
    local summoner = companion:SummonerToken()
    if summoner == nil or summoner.properties == nil then return nil end

    for _, entry in ipairs(summoner.properties:GetActiveModifiers()) do
        if entry.mod.behavior == "kitmodifyability" then
            return entry.mod
        end
    end
    return nil
end

--Distance half of the kit's ability modifications: melee reach, ranged range
--and burst area. The companion shares its summoner's kit, but the kit's
--ability modifications are excluded wholesale from the derived ability list
--(options.excludeKitModifications below) because the damage half is replaced by
--the kit-or-default picker in GetCompanionMeleeBonus. So the distance half is
--reapplied here, mirroring the range block of ApplyBonusesFromKit in
--MCDMKit.lua. Callers must pre-filter with willModifyAbility.
--@param kit Kit the summoner's kit
--@param ability ActivatedAbility modified in place
local function applyCompanionKitRange(kit, ability)
    --Idempotence stamp, for the same reason applyCompanionMeleeBonus carries
    --one: an ability nested under an InvokeAbility behavior is reached once
    --here and again when the invoke clones it and PostProcessInvokedAbility
    --runs. _tmp_ fields survive DeepCopy/MakeTemporaryClone/bifurcation and are
    --never serialized.
    if ability:try_get("_tmp_companionKitRangeApplied") then
        return
    end

    --Only abilities carrying a power roll take a kit distance bonus, and each
    --one in the nested InvokeAbility chain takes it separately -- same rule
    --ApplyBonusesFromKit applies.
    local rollAbilities = {}
    local function collect(currentAbility)
        currentAbility._tmp_companionKitRangeApplied = true
        local hasRoll = false
        for _, behavior in ipairs(currentAbility.behaviors or {}) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                hasRoll = true
            --A registered type's ability gets this bonus when it is cast; any customAbility it stores is never cast.
            elseif behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" and not behavior:UsesRegisteredType() and behavior:try_get("customAbility") ~= nil then
                collect(behavior.customAbility)
            end
        end
        if hasRoll then
            rollAbilities[#rollAbilities+1] = currentAbility
        end
    end
    collect(ability)

    --Where the hero-side pass gives up. Every companion signature strike --
    --Clamping Jaws, Backhand, Terrible Claws, Web Shot -- states its damage as
    --Draw Steel command text instead of a power roll, so requiring one would
    --skip all of them. With no power roll anywhere in the tree the ability's
    --own range IS the strike distance, so the bonus lands there.
    if #rollAbilities == 0 then
        rollAbilities[1] = ability
    end

    local keywords = ability.keywords or {}
    local range = 0
    local rangeDescription = ""
    local rangeTextLabel = nil

    if keywords["Melee"] and (ability.targetType == "cube" or not keywords["Area"]) then
        range = kit.reach
        rangeDescription = "reach"
        rangeTextLabel = "Melee"
    elseif keywords["Ranged"] then
        range = kit.range
        rangeDescription = "range"
        rangeTextLabel = "Ranged"
    elseif keywords["Area"] and ability.targetType == "all" then
        --A burst, which has a size but no range to a target.
        range = kit.area
        rangeDescription = "area"
    end

    if range <= 0 then
        return
    end

    --An ability that spells its distance out in text ("Melee 1", or
    --"Melee 1 or Ranged 5" on a strike that works both ways) needs that text
    --rewritten too, or the card contradicts the range it actually has. Only the
    --half this branch is bumping gets rewritten.
    local rangeTextOverride = ability:try_get("rangeTextOverride")
    if rangeTextOverride ~= nil then
        if tonumber(rangeTextOverride) ~= nil then
            ability.rangeTextOverride = string.format("%d", tonumber(rangeTextOverride) + range)
        elseif rangeTextLabel ~= nil then
            ability.rangeTextOverride = (rangeTextOverride:gsub("(" .. rangeTextLabel .. "%s+)(%d+)", function(prefix, numStr)
                return string.format("%s%d", prefix, tonumber(numStr) + range)
            end))
        end
    end

    for _, rollAbility in ipairs(rollAbilities) do
        if type(rollAbility.range) == "number" then
            rollAbility.range = rollAbility.range + range
        elseif type(rollAbility.range) == "string" then
            if tonumber(rollAbility.range) ~= nil then
                rollAbility.range = tonumber(rollAbility.range) + range
            else
                --A GoblinScript range such as "Grab Range"; append the bonus
                --rather than trying to evaluate it here.
                rollAbility.range = rollAbility.range .. string.format(" + %d", range)
            end
        end
    end

    local log = ability:get_or_add("modificationLog", {})
    log[#log+1] = string.format("Includes +%d %s from %s kit", range, rangeDescription, kit.name)
end

--Applies the kit's distance bonus to an ability and its melee/ranged
--variations. Returns the ability, which may have been swapped for a temporary
--clone. Which abilities a kit touches is decided by kitmodifyability's own
--willModifyAbility, exactly as it is for the hero -- a martial kit reaches
--Weapon-keyworded abilities only, so a companion's Magic breath or its stock
--monster free strike (keyworded Melee and Strike, but not Weapon) is left
--alone, while every companion signature strike does carry Weapon and gains the
--kit's reach.
--@param companion AnimalCompanion
--@param kitMod CharacterModifier the summoner's kitmodifyability modifier
--@return ActivatedAbility
local function applyCompanionKitRangeToAbility(companion, kitMod, ability)
    if ability == nil or ability.keywords == nil then
        return ability
    end
    --Abilities that come from a kit are never modified by one.
    if ability:try_get("_tmp_fromKit") then
        return ability
    end
    if not CharacterModifier.TypeInfo.kitmodifyability.willModifyAbility(kitMod, companion, ability) then
        return ability
    end
    --A self-targeted ability's range is not a distance to a target -- it is a
    --burst size, or nothing at all (Heart of the Beast reads "Self") -- so a
    --kit must not stretch it.
    if ability.targetType == "self" then
        return ability
    end

    if not ability:try_get("_tmp_temporaryClone") then
        ability = ability:MakeTemporaryClone()
    end

    --A strike with both Melee and Ranged keywords is split into variations that
    --each carry their own distance, and each takes the matching bonus: reach on
    --the melee side, range on the ranged one. The container they hang off keeps
    --both keywords and the ranged distance, so bumping it would put reach on a
    --ranged range -- only the variations are touched.
    local variations = ability:GetVariations()
    if variations ~= nil and ability:try_get("meleeAndRanged") then
        for i = 1, #variations do
            applyCompanionKitRange(kitMod.kit, variations[i])
        end
        return ability
    end

    applyCompanionKitRange(kitMod.kit, ability)

    if variations ~= nil then
        for i = 1, #variations do
            applyCompanionKitRange(kitMod.kit, variations[i])
        end
    end

    return ability
end

function AnimalCompanion:GetActivatedAbilities(options)
	options = table.shallow_copy(options or {})
    --Keywords other companion kinds reserved stay with those companions, even when
    --the Beastheart hero has such an ability (shared content, a multiclass).
    options.excludeKeywords = creature.OtherCompanionKeywords({"Companion"})
    options.excludeKeywords[#options.excludeKeywords + 1] = "Beastheart"
    --The beastheart's kit signature ability belongs to the beastheart only;
    --the companion shouldn't pick it up when deriving abilities from the
    --summoner. (Kit features that appear via Companion-keyword channels are
    --intentional and remain.)
    options.excludeKitAbilities = true
    --The kit's blanket ability modifications are excluded here because their
    --damage half is replaced by the kit-or-default picker in
    --GetCompanionMeleeBonus. The distance half (reach/range/area) IS shared, so
    --it is reapplied below, after merging, by applyCompanionKitRangeToAbility.
    options.excludeKitModifications = true

    local result = {}

    local summoner = self:SummonerToken()
    if summoner then
        local g = options.excludeGlobal
        options.excludeGlobal = true
        result = summoner.properties:GetActivatedAbilities(options)
        options.excludeGlobal = g
    end

    local numDerivedAbilities = #result

    --On a name clash the companion's own ability replaces the summoner's copy.
    --Abilities granted through modcompanion are written from the companion's side
    --(e.g. Heart of the Beast targets caster_summoner); the hero's copy targets
    --caster_companion, which is empty when the companion casts it (QXRKJTP6).
    --Each derived entry is replaced at most once, keeping the hero's list order.
    local replaced = {}
    local ourAbilities = monster.GetActivatedAbilities(self, options)
    for i,ability in ipairs(ourAbilities) do
        local matchIndex = nil
        for j=1,numDerivedAbilities do
            if not replaced[j] and result[j].name == ability.name then
                matchIndex = j
                break
            end
        end

        if matchIndex ~= nil then
            result[matchIndex] = ability
            replaced[matchIndex] = true
        else
            result[#result+1] = ability
        end
    end

    --Share the kit's reach/range/area with every ability the kit would modify,
    --derived and innate alike. Runs before the melee damage pass because both
    --may clone the ability, and this keeps the clone swap in one place.
    local kitMod = findSummonerKitModifier(self)
    if kitMod ~= nil then
        for i, ability in ipairs(result) do
            result[i] = applyCompanionKitRangeToAbility(self, kitMod, ability)
        end
    end

    --Apply the chosen companion melee bonus to every melee+weapon ability
    --(both ones derived from the summoner and the companion's innate ones).
    --Keywords-driven, so it correctly skips ranged/supernatural abilities.
    local meleeBonus = self:GetCompanionMeleeBonus()
    if meleeBonus ~= nil then
        for i, ability in ipairs(result) do
            local kw = ability.keywords
            if kw ~= nil and kw["Melee"] and kw["Weapon"] then
                if not ability:try_get("_tmp_temporaryClone") then
                    ability = ability:MakeTemporaryClone()
                    result[i] = ability
                end
                applyCompanionMeleeBonus(ability, meleeBonus)
            end
        end
    end

    return result
end

--Mirror the kit-range and melee-bonus passes for invoked custom abilities
--(which bypass GetActivatedAbilities entirely). The InvokeAbility behavior
--bifurcates the clone first, so for dual-keyword strikes only the melee variant
--qualifies (the ranged variant has had its Melee keyword stripped).
function AnimalCompanion:PostProcessInvokedAbility(ability)
    if ability == nil or ability.keywords == nil then
        return ability
    end

    --Usually a no-op: an ability nested under an InvokeAbility behavior was
    --already reached, and stamped, when its parent went through
    --GetActivatedAbilities. This covers the ones that never did.
    local kitMod = findSummonerKitModifier(self)
    if kitMod ~= nil then
        ability = applyCompanionKitRangeToAbility(self, kitMod, ability)
    end

    local meleeBonus = self:GetCompanionMeleeBonus()
    if meleeBonus == nil then
        return ability
    end

    local function applyToAbility(target)
        if target == nil or target.keywords == nil then return end
        if target.keywords["Melee"] and target.keywords["Weapon"] then
            applyCompanionMeleeBonus(target, meleeBonus)
        end
    end

    applyToAbility(ability)
    local variations = ability:GetVariations()
    if variations ~= nil then
        for i = 1, #variations do
            applyToAbility(variations[i])
        end
    end

    return ability
end

local function CreateCharacterDisplayPanel(element)
    ---@type CharacterToken
    local m_token = nil


    element.data.resourcePanel = gui.Panel {
        width = "100%",
        height = "auto",
        flow = "horizontal",

        hover = function(element)
            local desc = "Rampage"
            local text = nil
            element.tooltip = gui.StatsHistoryTooltip{ text = text, description = desc, entries = m_token.properties:GetStatHistory(g_rampageResourceId):GetHistory() }
        end,


        gui.Label {
            width = "auto",
            height = "auto",
            halign = "left",
            fontSize = 16,
            color = Styles.textColor,
            text = "<b>Rampage</b>:",
        },
        gui.Label {
            editable = true,
            numeric = true,
            lmargin = 8,
            width = 40,
            characterLimit = 3,
            fontSize = 16,
            height = "auto",
            change = function(element)
                local quantity = tonumber(element.text) or 0
                if quantity < 0 then
                    quantity = 0
                end

                local currentQuantity = m_token.properties:GetUnboundedResourceQuantity(g_rampageResourceId)

                m_token:ModifyProperties {
                    description = "Set Rampage",
                    execute = function()
                        m_token.properties:AddUnboundedResource(g_rampageResourceId, quantity - currentQuantity, "Rampage")
                    end,
                }

                element:FireEvent("refreshCompanion", m_token)
            end,

            refreshCompanion = function(element, token)
                m_token = token

                local quantity = token.properties:GetUnboundedResourceQuantity(g_rampageResourceId)
                element.text = tostring(quantity)
            end,
        }
    }

    element:AddChild(element.data.resourcePanel)

end

local g_refreshGuid = dmhub.GenerateGuid()

function AnimalCompanion:DisplayCharacterPanel(token, element)
    local summoner = self:SummonerToken()
    if not summoner then
        element:SetClass("collapsed", true)
        return
    end

    print("DISPLAY:: CREATING")
    element:SetClass("collapsed", false)

    if element.data.init ~= g_refreshGuid then
        element.data.init = g_refreshGuid
        CreateCharacterDisplayPanel(element)
    end

    element:FireEventTree("refreshCompanion", token)

    return true
end

function creature:GetProgressionResource()
    return self:GetHeroicOrMaliceResources()
end

function creature:GetProgressionResourceHighWaterMark()
    return self:HeroicResourceHighWaterMarkForTurn()
end

function AnimalCompanion:GetProgressionResource()
    return self:GetUnboundedResourceQuantity(g_rampageResourceId)
end

function AnimalCompanion:GetProgressionResourceHighWaterMark()
    return self:GetProgressionResource()
end

--- Returns the token whose Rampage value should be displayed for this creature.
--- For a companion, returns their own token. For a beastheart (has a bound
--- companion), returns the companion's token. Returns nil for any other
--- creature -- callers use that as the cue to hide rampage UI.
--- @return CharacterToken|nil
function creature:GetRampageDisplayToken()
    if self:IsCompanion() then
        return dmhub.LookupToken(self)
    end
    return self:GetCompanionToken()
end

--- Heroic Resources panel display for Rampage. Visible whenever
--- GetRampageDisplayToken() returns non-nil (beastheart or companion).
local function CreateRampageBox()
    return gui.Panel{
        styles = TacPanelStyles.TokenBox,
        classes = {"tokenbox", "rampage"},
        data = { displayToken = nil },

        refreshCharacter = function(element, token)
            local displayToken = token and token.valid and token.properties:GetRampageDisplayToken() or nil
            element.data.displayToken = displayToken
            element:SetClass("collapsed", displayToken == nil)
        end,
        refreshToken = function(element, token)
            element:FireEvent("refreshCharacter", token)
        end,
        refreshValue = function(element, token)
            element:FireEvent("refreshCharacter", token)
        end,

        linger = function(element)
            local displayToken = element.data.displayToken
            if displayToken == nil then return end
            element.tooltip = gui.StatsHistoryTooltip{
                description = "Rampage",
                entries = displayToken.properties:GetStatHistory(g_rampageResourceId):GetHistory(),
            }
        end,

        gui.Label{
            classes = {"tokenbox", "title", "rampage"},
            text = "RAMPAGE",
        },

        gui.Panel{
            classes = {"container"},
            halign = "center",
            flow = "horizontal",
            gui.Input{
                classes = {"tokenbox", "value"},
                text = "0",
                characterLimit = 3,
                selectAllOnFocus = true,
                placeholderText = "--",
                numeric = true,
                refreshCharacter = function(element, token)
                    local displayToken = token and token.valid and token.properties:GetRampageDisplayToken() or nil
                    if displayToken == nil then return end
                    local quantity = displayToken.properties:GetUnboundedResourceQuantity(g_rampageResourceId)
                    element.textNoNotify = string.format("%d", quantity)
                end,
                refreshToken = function(element, token)
                    element:FireEvent("refreshCharacter", token)
                end,
                refreshValue = function(element, token)
                    element:FireEvent("refreshCharacter", token)
                end,
                change = function(element)
                    ---@cast element Input
                    local displayToken = element.parent.parent.data.displayToken
                    if displayToken == nil then return end
                    local n = tonumber(element.text) or 0
                    if n < 0 then n = 0 end
                    local current = displayToken.properties:GetUnboundedResourceQuantity(g_rampageResourceId)
                    if n ~= current then
                        displayToken:ModifyProperties{
                            description = "Set Rampage",
                            execute = function()
                                displayToken.properties:AddUnboundedResource(g_rampageResourceId, n - current, "Rampage")
                            end,
                        }
                    end
                    element.textNoNotify = string.format("%d", n)
                end,
            },
        },
    }
end

if TacPanel ~= nil and TacPanel.RegisterHeroicResourceDisplay ~= nil then
    TacPanel.RegisterHeroicResourceDisplay{
        id = "rampage",
        create = CreateRampageBox,
        ord = 2,
        classic = true,
        --the hero card's back shows it as a line in its own style.
        card = function(token)
            local displayToken = token.properties:GetRampageDisplayToken()
            if displayToken == nil then
                return nil
            end
            return { name = "Rampage", resourceid = g_rampageResourceId, holder = displayToken }
        end,
    }
end