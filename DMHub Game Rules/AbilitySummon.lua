local mod = dmhub.GetModLoading()

--this file implements summoning behavior for abilities.

--- @class ActivatedAbilitySummonBehavior : ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilitySummonBehavior
--- @field ignoreSummonerLimits boolean If true, summons ignore the caster's MaximumMinions / MaxMinionSquads, even under strict:resources.
--- @field persistAfterCombat boolean If true, the summons stay on the map when combat ends.
ActivatedAbilitySummonBehavior = RegisterGameType("ActivatedAbilitySummonBehavior", "ActivatedAbilityBehavior")

--- @class creature
--- @field summonPersistsAfterCombat? boolean Set on tokens made by a Summon behavior: true keeps the token when combat ends, false dismisses it. Unset (other summoners, older tokens) means only minions are dismissed.

ActivatedAbility.RegisterType
{
	id = 'summon',
	text = 'Summon Creatures',
	createBehavior = function()
		return ActivatedAbilitySummonBehavior.new{
		}
	end
}

ActivatedAbilitySummonBehavior.summary = 'Summons Creatures'
ActivatedAbilitySummonBehavior.numSummons = "1"
ActivatedAbilitySummonBehavior.allCreaturesTheSame = false
ActivatedAbilitySummonBehavior.bestiaryFilter = "beast.cr = 1 and beast.type is beast"
ActivatedAbilitySummonBehavior.monsterType = "custom"
ActivatedAbilitySummonBehavior.hasReplaceCaster = true --display 'replace caster' in menu.
ActivatedAbilitySummonBehavior.replaceCaster = false
ActivatedAbilitySummonBehavior.casterControls = true
--In a trigger on an ongoing effect, the creature that applied the effect is the
--summoner, not the creature with the effect. If it is gone, the summons have no
--summoner and join the Director's side.
ActivatedAbilitySummonBehavior.effectCasterSummons = false
ActivatedAbilitySummonBehavior.casterChoosesCreatures = true
ActivatedAbilitySummonBehavior.changeCreatureWhileCasting = false
ActivatedAbilitySummonBehavior.groupInitiativeWithCaster = true
--when not grouped with the caster: put each cast's summons on a fresh
--initiative entry of their own. Without either, a summon gets no entry and
--is left out of an ongoing combat.
ActivatedAbilitySummonBehavior.newInitiativeGroup = false
ActivatedAbilitySummonBehavior.shareSurgesWithSummoner = false
ActivatedAbilitySummonBehavior.shareHeroicResourceWithSummoner = false
--Prompt for an existing same-type minion squad or a fresh squad even when
--the caster is not a rules-level Summoner. This does not enable Summoner
--limits or roster bookkeeping.
ActivatedAbilitySummonBehavior.chooseSquad = false
--Summon past the caster's MaximumMinions / MaxMinionSquads, even under
--strict:resources (e.g. Explosive Parade: "regardless of your minion maximum").
ActivatedAbilitySummonBehavior.ignoreSummonerLimits = false
--Summons are dismissed when combat ends unless this is ticked. Each summoned
--token records the choice in creature.summonPersistsAfterCombat, which
--RemoveSummonsAtEndOfCombat reads.
ActivatedAbilitySummonBehavior.persistAfterCombat = false
ActivatedAbilitySummonBehavior.choosePlacement = false
ActivatedAbilitySummonBehavior.summonRange = "1"

--where choosePlacement's summonRange is measured from: "caster" (default) or
--"target" (each of the ability's targets). "target" with range 1 summons next
--to the target, e.g. "summon a minion adjacent to the target".
ActivatedAbilitySummonBehavior.placementRangeFrom = "caster"

--optional context text prepended to the "Place minion N of M" placement
--prompt, e.g. "Lingering Hunger Trait:" so the user knows which ability or
--trait is asking them to place creatures. "" (the default) shows no prefix.
ActivatedAbilitySummonBehavior.placementPrompt = ""

--GoblinScript: damage_taken applied to each summoned creature right after it
--spawns, letting a summon start below its maximum Stamina. Applied as a
--direct property set (NOT InflictDamage), so no damage triggers fire.
--"0" (the default) or "" means summons spawn at full Stamina. Clamped so a
--summon never spawns already dead (at least 1 Stamina remains).
ActivatedAbilitySummonBehavior.initialDamageTaken = "0"

--When a non-summoner caster summons minions (no squad-selection UI), the
--minions of one cast join a single FRESH squad by default so their shared
--stamina pool never silently merges with an unrelated same-type squad
--already on the map. Set true to restore the old behavior of falling into
--the default "<monster type> Squad 1" squad (reinforcement-style content).
ActivatedAbilitySummonBehavior.joinExistingSquad = false

--tweak placement: summons are auto-placed around each target (hidden from
--players), then the user rearranges them within tweakRadius of the anchor and
--presses Continue to reveal them. See AbilityTweakCreaturePlacement.lua.
--choosePlacement takes precedence over tweakPlacement if both are set.
--Skipped (summons are auto-placed and seen at once) when the Monster AI casts,
--or when this client cannot see creatures hidden from players: a player host
--in a game with no Director never gets tokens for them, so they were never
--revealed. See TweakPlacementUsable.
--
--tweakAnchor:
--  "target" (default) -- placement anchors on each of the ability's targets.
--  "casterstart" -- placement anchors on the squares the caster occupied at
--                   the START of the cast, before any behavior moved them
--                   (e.g. "minions appear in the space the caster leaves
--                   behind" after a teleport). tweakRadius 0 restricts
--                   placement to exactly those squares.
--tweakMessage: optional override for the text after the creature names in the
--rearrange prompt; default is "placed around targets. Rearrange positions
--before continuing."
ActivatedAbilitySummonBehavior.tweakPlacement = false
ActivatedAbilitySummonBehavior.tweakRadius = "1"
ActivatedAbilitySummonBehavior.tweakAnchor = "target"
ActivatedAbilitySummonBehavior.tweakMessage = ""

--How summoned creatures arrive on the map. Purely cosmetic: each creature is
--on its summoned square the whole time, so nothing that reacts to movement
--(triggers, pressure plates, opportunity attacks, auras) sees the animation.
--  "none" (default) -- the creature simply appears on its square.
--  "fromCaster" -- the creature emerges from the caster's space and travels to
--                  its square over summonAnimationDuration seconds.
--Applies only to auto-placed summons: skipped when choosePlacement,
--tweakPlacement or replaceCaster is in effect, and in duplicate mode.
ActivatedAbilitySummonBehavior.summonAnimation = "none"
ActivatedAbilitySummonBehavior.summonAnimationDuration = 0.6

--duplicate mode fields
ActivatedAbilitySummonBehavior.duplicateMode = false
ActivatedAbilitySummonBehavior.copyStamina = false
ActivatedAbilitySummonBehavior.copyEffects = false
ActivatedAbilitySummonBehavior.copyConditions = false
ActivatedAbilitySummonBehavior.copyFeatures = false
ActivatedAbilitySummonBehavior.copyResistances = false
ActivatedAbilitySummonBehavior.copyAbilities = false
ActivatedAbilitySummonBehavior.copyTriggers = false
ActivatedAbilitySummonBehavior.duplicateTargetOrigin = "duplicate"

--Summon hooks: functions run on every creature a summon creates, once it is
--set up and before its first upload (so a hook writes token.properties
--directly, no ModifyProperties). A game mode registers one to adjust summons:
--Encounter of the Week levels the heroes' enemies' summons for the party's
--Level. Keyed by id, so a reload replaces rather than duplicates. Not run for
--duplicates (duplicate mode copies its source instead).
---@type table<string, fun(casterToken: CharacterToken, token: CharacterToken)>
local g_summonHooks = {}

--- Register (or with fn nil, remove) a summon hook under `id`.
--- @param id string
--- @param fn nil|fun(casterToken: CharacterToken, token: CharacterToken)
function ActivatedAbilitySummonBehavior.RegisterSummonHook(id, fn)
    g_summonHooks[id] = fn
end

--- Run every summon hook on a freshly spawned, not yet uploaded summon.
--- @param casterToken CharacterToken
--- @param token CharacterToken
function ActivatedAbilitySummonBehavior.RunSummonHooks(casterToken, token)
    for id, fn in pairs(g_summonHooks) do
        local ok, err = pcall(fn, casterToken, token)
        if not ok then
            printf("Summon hook '%s' failed: %s", tostring(id), tostring(err))
        end
    end
end

--Duplicate hooks: functions run on the caster's client for every duplicate a
--Duplicate behavior makes, once it is on the map. A game mode registers one to
--react to a particular duplicate: Encounter of the Week notes a hero who
--summoned their Famous Relative. Keyed by id, like summon hooks.
---@type table<string, fun(casterToken: CharacterToken, token: CharacterToken, ability: ActivatedAbility)>
local g_duplicateHooks = {}

--- Register (or with fn nil, remove) a duplicate hook under `id`.
--- @param id string
--- @param fn nil|fun(casterToken: CharacterToken, token: CharacterToken, ability: ActivatedAbility)
function ActivatedAbilitySummonBehavior.RegisterDuplicateHook(id, fn)
    g_duplicateHooks[id] = fn
end

--- The source's abilities for a duplicate, minus the ability making it: a
--- duplicate that could cast it would make duplicates of its own (a Famous
--- Relative summoning a relative of their own).
--- @param srcProps creature
--- @param castAbility ActivatedAbility
--- @return ActivatedAbility[]
local function DuplicateAbilities(srcProps, castAbility)
    local guid = castAbility:try_get("guid")
    local result = {}
    for _, a in ipairs(srcProps:GetActivatedAbilities{excludeGlobal = true}) do
        local same = (guid ~= nil and a:try_get("guid") == guid) or a.name == castAbility.name
        if not same then
            result[#result+1] = a
        end
    end
    return DeepCopy(result)
end

--Custom looks for the creatures a caster summons. Keyed by monster_type
--(several bestiary entries can share one monster_type; monsters without one
--fall back to their bestiary id). In each entry, nil means "not customized":
--the summon keeps its bestiary value, except portraitFrame where nil means
--"copy the caster's frame" and "" means "no frame". A copied frame brings the
--caster's tint too, unless the look has a tint of its own (portraitFrameHueShift).
--name renames the summon (a familiar's own name); nil leaves its name alone.
--Map of look key -> { name, portrait, portraitFrame, portraitFrameHueShift,
--portraitFrameSaturation, portraitFrameBrightness, tokenScale, portraitZoom,
--portraitOffset, popoutMode, popoutScale, portraitBackground }
---@type table<string, table>
creature.summonAppearances = {}

--- Returns the caster's custom look for this look key, or nil.
--- @param lookKey string
--- @return table|nil
function creature:GetSummonAppearance(lookKey)
    local t = self:try_get("summonAppearances")
    if t == nil then
        return nil
    end
    return t[lookKey]
end

--Every creature type this caster has ever summoned. The Summons tab lists these.
--Map of look key -> true.
---@type table<string, boolean>
creature.summonHistory = {}

--Set on a creature summoned with summonAnimation "fromCaster" until its
--arrival animation starts, so no client shows it on its square first. See
--"Summon arrival animation" below. Cleared (set to nil) by the summoning client.
creature.summonEmergeHide = false
--Seconds the arrival animation takes; read by every client that plays it.
creature.summonEmergeDuration = 0

--- Records a summoned creature type. Call from inside ModifyProperties.
--- @param lookKey string
function creature:RecordSummonHistory(lookKey)
    local t = self:get_or_add("summonHistory", {})
    t[lookKey] = true
end

--- Returns the look key for a bestiary monster: its monster_type, or its id if it has none.
--- @param monster any Entry of assets.monsters.
--- @param monsterid string
--- @return string
function ActivatedAbilitySummonBehavior.SummonLookKey(monster, monsterid)
    return monster.properties:try_get("monster_type") or monsterid
end

--- Finds the bestiary entry for a look key. When several entries share the
--- monster_type, prefers one that is not hidden.
--- @param lookKey string
--- @return string|nil monsterid
--- @return any|nil monster
function ActivatedAbilitySummonBehavior.ResolveSummonLookMonster(lookKey)
    local best = nil
    for k,monster in pairs(assets.monsters) do
        if monster.properties:try_get("monster_type") == lookKey then
            if best == nil or assets:GetMonsterNode(best.monsterid).hidden then
                best = { monsterid = k, monster = monster }
            end
        end
    end
    if best ~= nil then
        return best.monsterid, best.monster
    end

    --the key may be a bestiary id for a monster with no monster_type.
    local direct = assets.monsters[lookKey]
    if direct ~= nil then
        return lookKey, direct
    end
    return nil, nil
end

--- True when this engine stores Pop out of the frame on a look. Older engines
--- read the field as nil, and writing it there would fail mid-summon.
--- @param token CharacterToken|table
--- @return boolean
local function HasPopoutMode(token)
    return token.popoutMode ~= nil
end

--- Puts a token's look back to its bestiary entry's, before a custom look
--- goes on top. Works on a plain table too (the Hero sheet's previews).
--- @param token CharacterToken|table
--- @param monster any Entry of assets.monsters.
function ActivatedAbilitySummonBehavior.ResetToBestiaryLook(token, monster)
    local info = monster.info
    token.portrait = info.portrait
    token.portraitFrame = info.portraitFrame
    token.portraitFrameHueShift = info.portraitFrameHueShift
    token.portraitFrameSaturation = info.portraitFrameSaturation or 1
    token.portraitFrameBrightness = info.portraitFrameBrightness or 1
    token.tokenScale = info.tokenScale
    token.portraitZoom = info.portraitZoom
    token.portraitOffset = info.portraitOffset
    token.popoutScale = info.popoutScale or 1
    token.portraitBackground = info.portraitBackground
    if HasPopoutMode(token) and info.popoutMode ~= nil then
        token.popoutMode = info.popoutMode
    end
end

--- Applies the caster's custom look to a summoned token. A summon with no
--- frame of its own follows the caster's frame and tint. Does not upload the
--- token.
--- @param casterToken CharacterToken
--- @param token CharacterToken|table
--- @param lookKey string
function ActivatedAbilitySummonBehavior.ApplySummonLook(casterToken, token, lookKey)
    --A summon cast by a since-removed caster: a defunct token handle still
    --answers simple getters (.charid, .description) but its .properties reads
    --nil. Both the custom-look read below and the frame-copy fallback at the
    --bottom need a live caster, so skip look copying entirely rather than
    --crash.
    if casterToken == nil or casterToken.properties == nil then
        return
    end

    local custom = casterToken.properties:GetSummonAppearance(lookKey)
    if custom ~= nil then
        if custom.name ~= nil and custom.name ~= "" then
            token.name = custom.name
        end
        if custom.portrait ~= nil and custom.portrait ~= "" then
            token.portrait = custom.portrait
        end
        if custom.portraitFrame ~= nil then
            token.portraitFrame = custom.portraitFrame
        end
        if custom.portraitFrameHueShift ~= nil then
            token.portraitFrameHueShift = custom.portraitFrameHueShift
        end
        if custom.portraitFrameSaturation ~= nil then
            token.portraitFrameSaturation = custom.portraitFrameSaturation
        end
        if custom.portraitFrameBrightness ~= nil then
            token.portraitFrameBrightness = custom.portraitFrameBrightness
        end
        if custom.tokenScale ~= nil then
            token.tokenScale = custom.tokenScale
        end
        if custom.portraitZoom ~= nil then
            token.portraitZoom = custom.portraitZoom
        end
        if custom.portraitOffset ~= nil then
            --saved as a plain {x, y} table; the token takes a Vector2.
            token.portraitOffset = core.Vector2(custom.portraitOffset.x or 0, custom.portraitOffset.y or 0)
        end
        if custom.popoutScale ~= nil then
            token.popoutScale = custom.popoutScale
        end
        if custom.portraitBackground ~= nil then
            token.portraitBackground = cond(custom.portraitBackground == "", nil, custom.portraitBackground)
        end
        if custom.popoutMode ~= nil and HasPopoutMode(token) then
            token.popoutMode = custom.popoutMode
        end
    end

    if custom ~= nil and custom.portraitFrame ~= nil then
        return
    end

    --no frame of its own: the summon mimics the caster's frame, when both
    --have one or neither does (a frame is never forced onto unframed art).
    local summonerHasFrame = casterToken.portraitFrame ~= nil and casterToken.portraitFrame ~= ""
    local tokenHasFrame = token.portraitFrame ~= nil and token.portraitFrame ~= ""

    if summonerHasFrame == tokenHasFrame then
        token.portraitFrame = casterToken.portraitFrame
        if custom == nil or custom.portraitFrameHueShift == nil then
            token.portraitFrameHueShift = casterToken.portraitFrameHueShift
            token.portraitFrameSaturation = casterToken.portraitFrameSaturation or 1
            token.portraitFrameBrightness = casterToken.portraitFrameBrightness or 1
        end
    end
end

--- True when the summon follows the caster's frame: its look picks none.
--- @param casterToken CharacterToken
--- @param lookKey string
--- @return boolean
function ActivatedAbilitySummonBehavior.FollowsCasterFrame(casterToken, lookKey)
    local custom = casterToken.properties:GetSummonAppearance(lookKey)
    return custom == nil or custom.portraitFrame == nil
end

--- Returns the creatures this caster can customize, as a sorted list of
--- { key, monsterid, monster }: their summon history, plus anything with a
--- stored look, plus their live summons on the current map.
--- @param casterToken CharacterToken
--- @return table[]
function ActivatedAbilitySummonBehavior.GetCustomizableSummons(casterToken)
    local props = casterToken.properties
    if props == nil then
        return {}
    end

    local byType = {}
    for k,monster in pairs(assets.monsters) do
        local t = monster.properties:try_get("monster_type")
        if t ~= nil then
            if byType[t] == nil or (assets:GetMonsterNode(byType[t].monsterid).hidden and not assets:GetMonsterNode(k).hidden) then
                byType[t] = { monsterid = k, monster = monster }
            end
        end
    end

    local seen = {}
    local result = {}

    local function AddKey(lookKey)
        if lookKey == nil or seen[lookKey] ~= nil then
            return
        end
        local entry = byType[lookKey]
        if entry == nil then
            local monster = assets.monsters[lookKey]
            if monster == nil then
                return
            end
            entry = { monsterid = lookKey, monster = monster }
        end
        seen[lookKey] = true
        result[#result+1] = { key = lookKey, monsterid = entry.monsterid, monster = entry.monster }
    end

    for lookKey,_ in pairs(props:try_get("summonHistory") or {}) do
        AddKey(lookKey)
    end

    --anything with a stored look is listed so it can be reverted.
    for lookKey,_ in pairs(props:try_get("summonAppearances") or {}) do
        AddKey(lookKey)
    end

    --live summons on the current map.
    for _,tok in ipairs(dmhub.GetTokens()) do
        if tok.valid and tok.summonerid == casterToken.charid and tok.properties ~= nil then
            AddKey(tok.properties:try_get("monster_type"))
        end
    end

    table.sort(result, function(a,b) return (a.monster.name or "") < (b.monster.name or "") end)
    return result
end

--- Updates the caster's live summons of this creature type on the current map:
--- reset to the bestiary look, then apply the current custom look, then upload.
--- A summon renamed by hand keeps its name. The others follow the look's name;
--- when the look loses its name they go back to no name, as when first summoned.
--- @param casterToken CharacterToken
--- @param lookKey string
--- @param previousName nil|string the look's name before this change; pass it whenever the look may have had one
function ActivatedAbilitySummonBehavior.RestyleLiveSummons(casterToken, lookKey, previousName)
    local monsterid, monster = ActivatedAbilitySummonBehavior.ResolveSummonLookMonster(lookKey)
    if monster == nil then
        return
    end
    local monsterType = monster.properties:try_get("monster_type", lookKey)
    local statBlockName = monster.info.name
    local look = casterToken.properties:GetSummonAppearance(lookKey)
    local lookHasName = look ~= nil and look.name ~= nil and look.name ~= ""

    for _,tok in ipairs(dmhub.GetTokens()) do
        if tok.valid and tok.summonerid == casterToken.charid and tok.properties ~= nil and tok.properties:try_get("monster_type") == monsterType then
            --a name that is neither the look's old one nor the stat block's was typed on the map.
            local oldName = tok.name
            local renamedByHand = oldName ~= nil and oldName ~= "" and oldName ~= previousName and oldName ~= statBlockName
            ActivatedAbilitySummonBehavior.ResetToBestiaryLook(tok, monster)
            ActivatedAbilitySummonBehavior.ApplySummonLook(casterToken, tok, lookKey)
            if renamedByHand then
                tok.name = oldName
            elseif not lookHasName and previousName ~= nil and oldName == previousName then
                tok.name = ""
            end
            tok:UploadAppearance()
        end
    end
end

--- Restyles the caster's live summons that follow its frame, after the
--- caster's frame, tint or look changed. Summons with a frame of their own
--- are left alone, so nothing uploads for them.
--- @param casterToken CharacterToken
function ActivatedAbilitySummonBehavior.RestyleFollowingSummons(casterToken)
    if casterToken == nil or casterToken.properties == nil then
        return
    end
    local done = {}
    for _,tok in ipairs(dmhub.GetTokens()) do
        if tok.valid and tok.summonerid == casterToken.charid and tok.properties ~= nil then
            local lookKey = tok.properties:try_get("monster_type")
            if lookKey ~= nil and done[lookKey] == nil then
                done[lookKey] = true
                if ActivatedAbilitySummonBehavior.FollowsCasterFrame(casterToken, lookKey) then
                    ActivatedAbilitySummonBehavior.RestyleLiveSummons(casterToken, lookKey)
                end
            end
        end
    end
end

--- Whether a summoned creature should stay on the map when combat ends.
--- @param persist boolean the behavior's Persist After Combat box
--- @param replaceCaster boolean the summon stands in for its caster
--- @param casterIsSummon boolean the caster was itself a summon
--- @return boolean
local function SummonPersistsAfterCombat(persist, replaceCaster, casterIsSummon)
    --A Replace Caster summon stands in for a despawned caster (an animal form),
    --so dismissing it would make the hero vanish. A summon that turns into
    --another (an Elemental Mote) has nobody to restore, so it goes as usual.
    return persist or (replaceCaster and not casterIsSummon)
end

--- Deletes summoned characters (live or despawned) that don't outlive combat,
--- and their corpse objects on the current map. Called when combat ends.
--- Tokens from a Summon behavior go unless it had Persist After Combat ticked;
--- other summons (companions, older tokens) go only if they are minions.
function ActivatedAbilitySummonBehavior.RemoveSummonsAtEndOfCombat()
    local removeCharids = {}
    for charid,tok in pairs(dmhub.GetAllCharacters()) do
        local summonerid = tok.summonerid
        if summonerid ~= nil and summonerid ~= "" and tok.properties ~= nil then
            local persist = tok.properties:try_get("summonPersistsAfterCombat")
            if persist == false or (persist == nil and tok.properties.minion) then
                removeCharids[charid] = true
            end
        end
    end

    if next(removeCharids) == nil then
        return
    end

    local map = game.currentMap
    if map ~= nil then
        for _,floor in ipairs(map.floors or {}) do
            for _,obj in pairs(floor.objects or {}) do
                local corpse = obj:GetComponent("Corpse")
                if corpse ~= nil and corpse.properties ~= nil and removeCharids[corpse.properties.charid] then
                    obj:Destroy()
                end
            end
        end
    end

    local charids = {}
    for charid,_ in pairs(removeCharids) do
        charids[#charids+1] = charid
    end
    game.DeleteCharacters(charids)
end


setting{
	id = "summoncrcheck",
	storage = "preference",
	default = true,
}

setting{
	id = "summonallsame",
	storage = "preference",
	default = true,
}


function ActivatedAbilitySummonBehavior:SummarizeBehavior(ability, creatureLookup)
	if self.duplicateMode then
		return "Duplicate Token"
	end
	return "Summon Creatures"
end

--Memo for SummonedCreatureName below. The bestiary sweep is a full
--assets.monsters scan with a GoblinScript evaluation per monster, and the
--callers (the targeting prompt, the hovered-square label) run on every
--targeting refresh. Keyed by monster type + filter + caster, since a filter may
--reference the caster. Only invalidated by a reload; the value is display text
--on a targeting prompt, so a bestiary edit mid-session going unnoticed is
--acceptable.
local g_summonNameCache = {}

--- The name of the creature this behavior will summon, when that is knowable
--- before the cast: nil when the filter matches several creatures (the caster
--- picks one during the cast, so no single name is right yet) or when this is a
--- duplicate-token behavior.
--- @param casterToken CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbilitySummonBehavior:SummonedCreatureName(casterToken, symbols)
    if self.duplicateMode or casterToken == nil then
        return nil
    end

    if self.monsterType ~= "custom" then
        local monster = assets.monsters[self.monsterType]
        if monster == nil then
            return nil
        end
        return monster.properties:try_get("monster_type")
    end

    local key = string.format("%s|%s|%s", tostring(self.monsterType), tostring(self.bestiaryFilter), tostring(casterToken.charid))
    local cached = g_summonNameCache[key]
    if cached ~= nil then
        return cached.name
    end

    --Mirror the candidate sweep in Cast (same filter, same beast symbol), but
    --stop at the second match: we only care whether exactly one creature can be
    --summoned. A malformed filter must not take the targeting UI down with it.
    local name = nil
    pcall(function()
        local extra = {}
        if symbols ~= nil then
            for k,v in pairs(symbols) do
                extra[k] = v
            end
        end

        local found = nil
        for k,monster in pairs(assets.monsters) do
            if not assets:GetMonsterNode(k).hidden then
                extra.beast = GenerateSymbols(monster.properties)
                if monster.properties:has_key("monster_type") and ExecuteGoblinScript(self.bestiaryFilter, GenerateSymbols(casterToken.properties, extra), 0, string.format("Bestiary filter naming summons for filter %s", self.bestiaryFilter)) ~= 0 then
                    if found ~= nil then
                        --more than one candidate; the caster chooses at cast time.
                        found = nil
                        break
                    end
                    found = monster.properties:try_get("monster_type")
                end
            end
        end

        name = found
    end)

    g_summonNameCache[key] = { name = name }
    return name
end

--- @param casterToken CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbilitySummonBehavior:BehaviorPlacementName(casterToken, symbols)
    --Only the squares the ability itself targets are named here. When
    --choosePlacement is set the behavior runs its own "Place creature N of M"
    --prompt during the cast instead, and the ability's own target is something
    --else entirely (often the caster).
    if self.choosePlacement or self.replaceCaster then
        return nil
    end

    return self:SummonedCreatureName(casterToken, symbols)
end

--Returns the live encounter squad data used when a non-Summoner ability opts
--into squad choice. Rules-level Summoners keep using their private roster.
local function GetEncounterMinionSquads(monsterType)
    local squadsByType = {}
    local allSquads = {}
    local liveEntries = {}

    for _,token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.properties
        if token.valid and props ~= nil and props.minion and not props:IsDeadOrDying() then
            local squadName = props:MinionSquad()
            local entryMonsterType = props:try_get("monster_type")
            if squadName ~= nil then
                liveEntries[#liveEntries+1] = {
                    charid = token.charid,
                    squad = squadName,
                    monsterType = entryMonsterType,
                }

                local allInfo = allSquads[squadName]
                if allInfo == nil then
                    allInfo = { monsterType = entryMonsterType, count = 0, charids = {} }
                    allSquads[squadName] = allInfo
                end
                allInfo.count = allInfo.count + 1
                allInfo.charids[#allInfo.charids+1] = token.charid

                if entryMonsterType == monsterType then
                    local typeInfo = squadsByType[squadName]
                    if typeInfo == nil then
                        typeInfo = { monsterType = entryMonsterType, count = 0, charids = {} }
                        squadsByType[squadName] = typeInfo
                    end
                    typeInfo.count = typeInfo.count + 1
                    typeInfo.charids[#typeInfo.charids+1] = token.charid
                end
            end
        end
    end

    return squadsByType, allSquads, liveEntries
end

--- Next free square adjacent to a token's whole footprint, nearest ring first.
--- usedLocs tracks squares already handed out this cast. Occupancy comes from
--- token footprints: GetLocsWithinRadius locs carry no floor, so GetTokensAtLoc misses them.
--- @param aroundToken CharacterToken
--- @param usedLocs table<string, boolean>
--- @return Loc|nil
function ActivatedAbilitySummonBehavior.NextAdjacentSpawnLoc(aroundToken, usedLocs)
    local function Key(loc)
        return string.format("%d,%d", loc.x, loc.y)
    end

    local floor = aroundToken.loc.floor
    local occupied = {}
    for _, tok in ipairs(dmhub.allTokensIncludingObjects or {}) do
        if tok.valid and tok.loc ~= nil and tok.loc.floor == floor then
            for _, l in ipairs(tok:LocsOccupyingWhenAt(tok.loc) or {}) do
                occupied[Key(l)] = true
            end
        end
    end

    for radius = 1, 4 do
        local best = nil
        local bestDist = nil
        for _, loc in ipairs(aroundToken:GetLocsWithinRadius(radius) or {}) do
            local k = Key(loc)
            if loc.isOnMap and (not occupied[k]) and (not usedLocs[k]) then
                local dist = aroundToken:Distance(loc)
                --line of sight rejects wall squares and squares behind a wall.
                local ok, los = pcall(function() return aroundToken:GetLineOfSight(loc) end)
                local reachable = (not ok) or type(los) ~= "number" or los > 0
                if dist > 0 and reachable and (bestDist == nil or dist < bestDist) then
                    best = loc
                    bestDist = dist
                end
            end
        end
        if best ~= nil then
            usedLocs[Key(best)] = true
            return best
        end
    end

    return nil
end

--- Displays the squad-selection dialog for a summoning caster.
--- Returns nil if cancelled, otherwise a result table with the chosen squad and warning flags.
--- @param casterToken CharacterToken
--- @param monsterType string The canonical monster_type of the creature being summoned.
--- @param numSummons number How many creatures will be summoned into this squad.
--- @param maxMinions number MaximumMinions attribute (0 means unlimited).
--- @param maxSquads number MaxMinionSquads attribute (0 means unlimited).
--- @param useEncounterSquads boolean|nil Use all live same-type minion squads instead of the caster's Summoner roster.
--- @return table|nil result { squadName, isNew, exceededMinions, exceededSquads } or nil if cancelled.
function ActivatedAbilitySummonBehavior.ShowSquadChoiceDialog(casterToken, monsterType, numSummons, maxMinions, maxSquads, useEncounterSquads)
    local SQUAD_CAP = 8

    local caster = casterToken.properties
    local squadsByType
    local allSquads
    local liveEntries
    if useEncounterSquads then
        squadsByType, allSquads, liveEntries = GetEncounterMinionSquads(monsterType)
    else
        squadsByType = caster:GetSummonedSquadsByType(monsterType)
        allSquads = caster:GetSummonedSquadsByType(nil)
        liveEntries = caster:GetLiveSummonedEntries()
    end

    local existingSquadNames = {}
    for name,_ in pairs(squadsByType) do
        existingSquadNames[#existingSquadNames+1] = name
    end
    table.sort(existingSquadNames)

    local totalSquadCount = 0
    for _ in pairs(allSquads) do
        totalSquadCount = totalSquadCount + 1
    end

    local currentMinionCount = #liveEntries

    -- If no same-type squad exists the caster has no choice but to open a new squad,
    -- so we skip the dialog entirely and auto-assign a fresh squad name.
    local hasExistingSameTypeSquad = #existingSquadNames > 0
    if not hasExistingSameTypeSquad then
        local autoSquadName = monster.FindFreshSquadName(monsterType)
        local exceededMinions = (maxMinions > 0 and currentMinionCount + numSummons > maxMinions)
        return {
            squadName = autoSquadName,
            isNew = true,
            exceededMinions = exceededMinions,
            exceededSquads = false,
        }
    end

    local chosenSquadName = nil
    local chosenIsNew = false
    local canceled = false
    local finished = false
    local optionPanels = {}

    local function ComputeWarnings()
        local exceededMinions = false
        local exceededSquads = false
        if maxMinions > 0 and currentMinionCount + numSummons > maxMinions then
            exceededMinions = true
        end
        if chosenIsNew and hasExistingSameTypeSquad and maxSquads > 0 and totalSquadCount + 1 > maxSquads then
            exceededSquads = true
        end
        return exceededMinions, exceededSquads
    end

    local minionStatusLabel
    local squadStatusLabel

    local function FormatMinionStatus()
        local projected = currentMinionCount + numSummons
        if maxMinions > 0 then
            return string.format("Minions: %d -> %d / %d", currentMinionCount, projected, maxMinions), projected > maxMinions
        end
        return string.format("Minions: %d -> %d", currentMinionCount, projected), false
    end

    local function FormatSquadStatus(isNewSelection)
        local projected = totalSquadCount + (isNewSelection and 1 or 0)
        local exceeded = isNewSelection and hasExistingSameTypeSquad and maxSquads > 0 and projected > maxSquads
        if maxSquads > 0 then
            return string.format("Squads: %d -> %d / %d", totalSquadCount, projected, maxSquads), exceeded
        end
        return string.format("Squads: %d -> %d", totalSquadCount, projected), exceeded
    end

    local function RefreshStatusLabels()
        if minionStatusLabel ~= nil and minionStatusLabel.valid then
            local text, exceeded = FormatMinionStatus()
            minionStatusLabel.text = text
            minionStatusLabel:SetClass("exceeded", exceeded)
        end
        if squadStatusLabel ~= nil and squadStatusLabel.valid then
            local text, exceeded = FormatSquadStatus(chosenIsNew)
            squadStatusLabel.text = text
            squadStatusLabel:SetClass("exceeded", exceeded)
        end
    end

    local rowWidth = 560

    --full: no room for these minions (SQUAD_CAP); greyed and not selectable.
    local function BuildOptionRow(labelText, noteText, isNew, squadName, warn, full)
        local row
        row = gui.Panel{
            classes = {"squadOption", cond(warn, "warn"), cond(full, "full")},
            flow = "horizontal",
            width = rowWidth,
            gui.Label{
                classes = {"sizeM"},
                text = labelText,
                textAlignment = "left",
                halign = "left",
                width = "60%",
                height = "auto",
            },
            gui.Label{
                classes = {"sizeS", "squadOptionNote"},
                text = noteText or "",
                textAlignment = "left",
                halign = "left",
                width = "auto",
                height = "auto",
            },
            press = function(element)
                if full then
                    return
                end
                for _,p in ipairs(optionPanels) do
                    p:SetClass("selected", p == element)
                end
                chosenSquadName = squadName
                chosenIsNew = isNew
                RefreshStatusLabels()
            end,
        }
        return row
    end

    local exceedsMinionCap = (maxMinions > 0 and currentMinionCount + numSummons > maxMinions)

    --Rows are only built when the modal path actually needs them.
    local firstOpenSquadIndex = nil
    local function BuildRows()
        for _,row in ipairs(optionPanels) do
            if row.valid and row.parent == nil then
                row:DestroySelf()
            end
        end
        optionPanels = {}
        firstOpenSquadIndex = nil
        for _,name in ipairs(existingSquadNames) do
            local info = squadsByType[name]
            local newTotal = info.count + numSummons
            local full = newTotal > SQUAD_CAP
            local warn = (not full) and exceedsMinionCap
            local note = string.format("(%d/%d minions)", info.count, SQUAD_CAP)
            if full then
                note = string.format("(%d/%d minions - no room for %d)", info.count, SQUAD_CAP, numSummons)
            elseif firstOpenSquadIndex == nil then
                firstOpenSquadIndex = #optionPanels + 1
            end
            local row = BuildOptionRow(name, note, false, name, warn, full)
            optionPanels[#optionPanels+1] = row
        end
    end

    local newSquadName = monster.FindFreshSquadName(monsterType)
    local newWarn = exceedsMinionCap or (hasExistingSameTypeSquad and maxSquads > 0 and totalSquadCount + 1 > maxSquads)

    --Default: the first squad with room, else the new-squad option.
    local function AppendNewRowAndSelectDefault()
        local newRow = BuildOptionRow(string.format("New squad: %s", newSquadName), nil, true, newSquadName, newWarn, false)
        optionPanels[#optionPanels+1] = newRow

        local defaultIndex
        if firstOpenSquadIndex ~= nil then
            defaultIndex = firstOpenSquadIndex
            chosenSquadName = existingSquadNames[firstOpenSquadIndex]
            chosenIsNew = false
        else
            defaultIndex = #optionPanels
            chosenSquadName = newSquadName
            chosenIsNew = true
        end
        optionPanels[defaultIndex]:SetClass("selected", true)
    end

    local initialMinionText, initialMinionExceeded = FormatMinionStatus()
    local initialSquadText, initialSquadExceeded = FormatSquadStatus(chosenIsNew)

    local function BuildStatusLabels(width, align)
        minionStatusLabel = gui.Label{
            classes = {"sizeS", "statusLabel", cond(initialMinionExceeded, "exceeded")},
            text = initialMinionText,
            textAlignment = align,
            halign = align,
            valign = "top",
            width = width,
            height = "auto",
            vmargin = 2,
        }

        squadStatusLabel = gui.Label{
            classes = {"sizeS", "statusLabel", cond(initialSquadExceeded, "exceeded")},
            text = initialSquadText,
            textAlignment = align,
            halign = align,
            valign = "top",
            width = width,
            height = "auto",
            vmargin = 2,
        }
    end

    local headerText = string.format("Summoning %d %s%s - choose a squad:", numSummons, monsterType, cond(numSummons == 1, "", "s"))

    --Preferred host: the action bar's bottom prompt (one button per squad, hover
    --pulses the squad). Falls back to the modal when the action bar is unavailable.
    local promptShown = false
    if DrawSteelActionBar ~= nil and DrawSteelActionBar.ShowCastPrompt ~= nil then
        local choices = {}
        for _,name in ipairs(existingSquadNames) do
            local info = squadsByType[name]
            local full = info.count + numSummons > SQUAD_CAP
            local label = string.format("%s (%d/%d)", name, info.count, SQUAD_CAP)
            if full then
                label = label .. " - no room"
            end
            choices[#choices+1] = {
                text = label,
                disabled = full,
                warn = (not full) and exceedsMinionCap,
                charids = info.charids,
                click = function()
                    chosenSquadName = name
                    chosenIsNew = false
                    finished = true
                end,
            }
        end
        choices[#choices+1] = {
            text = string.format("New squad: %s", newSquadName),
            warn = newWarn,
            click = function()
                chosenSquadName = newSquadName
                chosenIsNew = true
                finished = true
            end,
        }

        promptShown = DrawSteelActionBar.ShowCastPrompt{
            text = string.format("Summoning %d %s%s: choose the squad they join (hover a squad to see it on the map)", numSummons, monsterType, cond(numSummons == 1, "", "s")),
            choices = choices,
            cancel = function()
                finished = true
                canceled = true
            end,
        }
    end

    if promptShown then
        while not finished do
            coroutine.yield(0.1)
        end
        DrawSteelActionBar.ClearCastPrompt()
    else

    BuildRows()
    AppendNewRowAndSelectDefault()
    BuildStatusLabels(560, "center")

    gamehud:ModalDialog{
        title = "Assign to Squad",
        buttons = {
            {
                text = "Assign",
                click = function()
                    finished = true
                end,
            },
            {
                text = "Cancel",
                escapeActivates = true,
                click = function()
                    finished = true
                    canceled = true
                end,
            },
        },

        styles = ThemeEngine.MergeTokens{
            {
                selectors = {"squadOption"},
                height = 28,
                width = 560,
                halign = "center",
                valign = "top",
                hmargin = 20,
                vmargin = 2,
                vpad = 4,
                bgimage = true,
                bgcolor = "clear",
            },
            { selectors = {"squadOption","warn"},            bgcolor = "@danger" },
            { selectors = {"squadOption","hover"},           bgcolor = "@bgAlt" },
            { selectors = {"squadOption","warn","hover"},    bgcolor = "@danger", brightness = 1.3 },
            { selectors = {"squadOption","selected"},        bgcolor = "@accent" },
            { selectors = {"squadOption","warn","selected"}, bgcolor = "@danger", brightness = 1.5 },
            { selectors = {"squadOption","full"},            brightness = 0.5 },
            { selectors = {"squadOption","full","hover"},    bgcolor = "clear" },

            { selectors = {"statusLabel"},                   color = "@fgMuted" },
            { selectors = {"statusLabel","exceeded"},        color = "@danger" },

            { selectors = {"squadOptionNote"},               color = "@fgMuted" },
            { selectors = {"squadOptionNote","parent:warn"}, color = "@warning" },
        },

        width = 650,
        height = 500,
        flow = "vertical",


        children = {
            gui.Label{
                classes = {"sizeM"},
                text = headerText,
                textAlignment = "center",
                halign = "center",
                valign = "top",
                width = 600,
                height = "auto",
                vmargin = 6,
            },
            minionStatusLabel,
            squadStatusLabel,
            gui.Panel{
                flow = "vertical",
                vscroll = true,
                valign = "top",
                width = 600,
                halign = "center",
                height = 340,
                children = optionPanels,
            },
        },
    }

    while not finished do
        coroutine.yield(0.1)
    end

    end --inline / modal

    if canceled then
        return nil
    end

    local exceededMinions, exceededSquads = ComputeWarnings()
    return {
        squadName = chosenSquadName,
        isNew = chosenIsNew,
        exceededMinions = exceededMinions,
        exceededSquads = exceededSquads,
    }
end

function ActivatedAbilitySummonBehavior.ShowCreatureChoiceDialog(choices, dialogOptions)
	dialogOptions = dialogOptions or {}
	local chosenOption = nil
	local canceled = false
	local finished = false
	local optionPanels = {}

	local minCR = nil
	local maxCR = 0
	local maxPrettyCR = "0"

	local allSameCheck = nil
	--offerAllSame is passed when the dialog runs before the number of summons
	--is known (the pre-pick before the numSummons roll); otherwise the check
	--shows whenever there are more summons after this one.
	local showAllSame = dialogOptions.offerAllSame
		or (dialogOptions.index ~= nil and dialogOptions.numSummons ~= nil and dialogOptions.index < dialogOptions.numSummons)
	if showAllSame and (not dialogOptions.allCreaturesTheSame) then
		local checkText
		if dialogOptions.offerAllSame then
			checkText = "Use this choice for all summons"
		else
			checkText = string.format("Use this choice for all %s summons", json(1+dialogOptions.numSummons - dialogOptions.index))
		end

		--shown in the bottom row, left of the Summon/Cancel buttons.
		allSameCheck = gui.Check{
			classes = {"sizeS"},
			vmargin = 0,
			hmargin = 8,
			width = 330,
			height = 30,
			text = checkText,
			value = dmhub.GetSettingValue("summonallsame"),
			change = function(element)
				dmhub.SetSettingValue("summonallsame", element.value)
			end,
		}
	end

	for i,option in ipairs(choices) do
		local cr = option.properties:CR()
		if cr > maxCR then
			maxCR = cr
			maxPrettyCR = option.properties:PrettyCR()
		end

		if minCR == nil or cr < minCR then
			minCR = cr
		end
	end

	--statblock preview of the currently selected creature, shown beside the list.
	local statblockPanel = nil
	local function RefreshStatblock()
		if statblockPanel == nil or not statblockPanel.valid then
			return
		end
		local children = {}
		if chosenOption ~= nil then
			local ok, rendered = pcall(function()
				return chosenOption.properties:Render({width = 480}, {asset = chosenOption})
			end)
			if ok and rendered ~= nil then
				children[#children+1] = rendered
			end
		end
		statblockPanel.children = children
	end

	for i,option in ipairs(choices) do
		local panel = gui.Panel{
			classes = {"option"},
			flow = "horizontal",
			data = {
				CR = option.properties:CR()
			},
			gui.Label{
				classes = {"sizeM"},
				text = option.properties.monster_type,
				textAlignment = "left",
				halign = "left",
				width = "60%",
				height = "auto",
			},
			gui.Label{
				classes = {"sizeM"},
				text = string.format("Level %s", option.properties:PrettyCR()),
				textAlignment = "left",
				halign = "left",
				width = "auto",
				height = "auto",
			},
			press = function(element)
				for _,p in ipairs(optionPanels) do
					p:SetClass("selected", p == element)
				end

				chosenOption = choices[i]
				RefreshStatblock()
			end,
		}

		if chosenOption == nil and option.properties:CR() == maxCR then
			panel:SetClass("selected", true)
			chosenOption = option
		end

		optionPanels[#optionPanels+1] = panel
	end

	local ShowMaxCROnly = function(val)
		for _,panel in ipairs(optionPanels) do
			if val then
				panel:SetClass("collapsed", panel.data.CR < maxCR)
			else
				panel:SetClass("collapsed", false)
			end
		end
	end

	ShowMaxCROnly(dmhub.GetSettingValue("summoncrcheck"))

	local dialogPanel = nil
	local function CloseDialog()
		if dialogPanel ~= nil and dialogPanel.valid then
			dialogPanel:FireEvent("close")
		end
	end

	--buttons live in our own bottom row (checks on the left, buttons on the
	--right) instead of ModalDialog's button strip, so pass no dialog buttons.
	dialogPanel = gamehud:ModalDialog{
		title = dialogOptions.title or "Summon Creature",
        valign = "top",
        tmargin = 12,
		buttons = {},

		styles = ThemeEngine.MergeTokens{
			{
				selectors = {"option"},
				height = 24,
				width = 480,
				halign = "center",
				valign = "top",
				hmargin = 20,
				vmargin = 0,
				vpad = 4,
				bgimage = true,
				bgcolor = "clear",
			},
			{ selectors = {"option","hover"},    bgcolor = "@bgAlt" },
			{ selectors = {"option","selected"}, bgcolor = "@accent" },
			--retint text inside the selected row so it stays legible against
			--the accent fill (same convention as drag-target labels).
			{ selectors = {"label", "parent:selected"}, priority = 5, color = "@fgInverse" },
		},

		width = 1100,
		height = 700,
		flow = "vertical",

		children = {

			--explicitly-sized client area (ModalDialog's client panel has no
			--real size of its own): two uniform columns filling most of the
			--dialog, with a bottom row anchored beneath them.
			gui.Panel{
				width = 1060,
				height = 627,
				halign = "center",
				valign = "top",
				flow = "none",

				--the creature list on the left and a statblock preview of the
				--selected creature on the right.
				gui.Panel{
					width = "100%",
					height = 555,
					halign = "center",
					valign = "top",
					flow = "horizontal",

					gui.Panel{
						classes = {"bordered"},
						width = 520,
						height = "100%",
						valign = "top",
						vpad = 8,
						flow = "vertical",
						vscroll = true,
						children = optionPanels,
					},

					gui.Panel{
						classes = {"bordered"},
						width = 520,
						height = "100%",
						hmargin = 10,
						valign = "top",
						vpad = 8,
						flow = "vertical",
						vscroll = true,
						create = function(element)
							statblockPanel = element
							RefreshStatblock()
						end,
					},
				},

				--bottom row: option checks on the left, buttons on the right.
				gui.Panel{
					width = "100%",
					height = 40,
					halign = "center",
					valign = "bottom",
					flow = "none",

					gui.Panel{
						width = "auto",
						height = "auto",
						halign = "left",
						valign = "center",
						flow = "horizontal",

						gui.Check{
							--"collapsed" (not "hidden"): hidden panels still occupy
							--layout space, which would misalign the row.
							classes = {"sizeS", cond(minCR == maxCR, "collapsed")},
							vmargin = 0,
							hmargin = 8,
							width = 330,
							height = 30,
							text = string.format("Show only Level %s creatures", maxPrettyCR),
							value = dmhub.GetSettingValue("summoncrcheck"),
							change = function(element)
								dmhub.SetSettingValue("summoncrcheck", element.value)
								ShowMaxCROnly(element.value)
							end,
						},
						allSameCheck,
					},

					gui.Panel{
						width = "auto",
						height = "auto",
						halign = "right",
						valign = "center",
						flow = "horizontal",

						gui.Button{
							classes = {"sizeL"},
							text = dialogOptions.buttonText or "Summon",
							hmargin = 8,
							click = function(element)
								finished = true
								CloseDialog()
							end,
						},
						gui.Button{
							classes = {"sizeL"},
							text = "Cancel",
							escapeActivates = true,
							escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
							hmargin = 8,
							click = function(element)
								finished = true
								canceled = true
								CloseDialog()
							end,
						},
					},
				},
			},
		}
	}

	while not finished do
		coroutine.yield(0.1)
	end

	if canceled then
		return nil
	end

	--the confirm click may have destroyed the dialog (and the check panel)
	--before this coroutine wakes, so don't read the panel: the change handler
	--mirrors the checkbox into the summonallsame setting, and the checkbox is
	--initialized from it, so the setting is always the checkbox's state.
	if allSameCheck ~= nil then
		dialogOptions.allSame = dmhub.GetSettingValue("summonallsame")
	end

	return chosenOption
end


function ActivatedAbilitySummonBehavior:CastDuplicate(ability, casterToken, targets, args)
    local summonedTokens = {}

    local initiativeGrouping = nil
    if self.groupInitiativeWithCaster then
        initiativeGrouping = InitiativeQueue.GetInitiativeId(casterToken)
    elseif self.newInitiativeGroup then
        --one fresh entry for this cast's duplicates (Green Phantom takes its own turn).
        initiativeGrouping = dmhub.GenerateGuid()
    end

    --targets comes from ApplyToTargets, which determines the SOURCE tokens to duplicate.
    --args.targets holds the original ability targets (the locations the player chose).
    --When applyto = "caster", targets = {{token = casterToken}} with no loc,
    --so we use the original target locs for spawn positions.
    local spawnLocs = {}
    if args.targets ~= nil then
        for _,t in ipairs(args.targets) do
            if t.loc ~= nil then
                spawnLocs[#spawnLocs+1] = t.loc
            end
        end
    end

    for i,target in ipairs(targets) do
        local sourceToken = target.token
        if sourceToken == nil then
            print("DUPLICATE:: target has no token, skipping")
            goto continue_duplicate
        end

        --use the original target loc for spawn position if available,
        --otherwise fall back to the source token's location.
        local loc = spawnLocs[i] or spawnLocs[1] or target.loc or sourceToken.loc

        local token = nil
        local isMonster = sourceToken.properties:try_get("__typeName") == "monster"

        if isMonster then
            --monsters can be duplicated directly from their bestiary entry
            local bestiaryId = sourceToken.bestiaryId
            if bestiaryId == nil or bestiaryId == "" then
                print("DUPLICATE:: monster has no bestiaryId, skipping")
                goto continue_duplicate
            end

            token = game.SpawnTokenFromBestiaryLocally(bestiaryId, loc.withGroundAltitude, {
                fitLocation = true,
            })

            if token == nil then
                print("DUPLICATE:: failed to spawn monster token from bestiary")
                goto continue_duplicate
            end
        else
            --character creatures (heroes, followers, etc.) are spawned as
            --monster tokens and have properties copied from the source.
            local newCharId = game.CreateCharacter("monster")
            local newChar = nil
            for attempt = 1, 100 do
                newChar = dmhub.GetCharacterById(newCharId)
                if newChar ~= nil then
                    break
                end
                coroutine.yield(0.1)
            end

            if newChar == nil then
                print("DUPLICATE:: timed out waiting for character creation")
                goto continue_duplicate
            end

            --start with default monster properties, then selectively copy
            --from the source based on settings. The token keeps its own
            --monster base so property types remain consistent.
            local props = newChar.properties
            props.monster_type = sourceToken.properties:try_get("name", "Duplicate")
            props.description = sourceToken.properties:try_get("description", "")

            local srcProps = sourceToken.properties
            local srcMaxHp = srcProps:MaxHitpoints()

            --size and squad membership are part of the duplicate's identity:
            --a duplicated minion keeps the source's size and joins its squad.
            props.creatureSize = srcProps.creatureSize
            props.minion = srcProps.minion
            if srcProps.minion then
                props.minionSquad = srcProps:MinionSquad()
            end
            if self.copyStamina then
                props.damage_taken = srcProps.damage_taken
                props.max_hitpoints = srcMaxHp
            end
            if self.copyFeatures then
                props.attributes = DeepCopy(srcProps.attributes)
                props.max_hitpoints = srcMaxHp
                props.walkingSpeed = srcProps:try_get("walkingSpeed", 5)
                props.skillRatings = DeepCopy(srcProps:try_get("skillRatings", {}))
                props.savingThrowRatings = DeepCopy(srcProps:try_get("savingThrowRatings", {}))
                props.innateAttacks = DeepCopy(srcProps:try_get("innateAttacks", {}))
                props.characterFeatures = DeepCopy(srcProps:try_get("characterFeatures", {}))
                props.equipment = DeepCopy(srcProps:try_get("equipment", {}))
            end
            if self.copyResistances then
                props.resistances = DeepCopy(srcProps:try_get("resistances", {}))
                props.innateConditionImmunities = DeepCopy(srcProps:try_get("innateConditionImmunities", {}))
            end
            if self.copyAbilities then
                --for characters, abilities come from class features and modifiers,
                --not just innateActivatedAbilities. Gather all computed abilities
                --and store them as innate on the monster duplicate.
                props.innateActivatedAbilities = DuplicateAbilities(srcProps, ability)
            end
            if self.copyTriggers then
                props.availableTriggers = DeepCopy(srcProps:try_get("availableTriggers", {}))
            end
            if self.copyConditions then
                props.inflictedConditions = DeepCopy(sourceToken.properties:try_get("inflictedConditions", {}))
            end
            if self.copyEffects then
                props.ongoingEffects = DeepCopy(sourceToken.properties:try_get("ongoingEffects", {}))
            end

            props.isDuplicate = true
            props.duplicateSourceId = sourceToken.charid

            newChar:UploadToken()
            game.UpdateCharacterTokens()
            newChar:ChangeLocation(core.Loc{x = loc.x, y = loc.y}.withGroundAltitude)

            --wait for the token to be fully created and available on the map,
            --following the same pattern as follower creation in DSFollower.lua.
            for attempt = 1, 100 do
                token = dmhub.GetTokenById(newCharId)
                if token ~= nil then
                    break
                end
                coroutine.yield(0.1)
            end

            if token == nil then
                print("DUPLICATE:: timed out waiting for spawned character token")
                goto continue_duplicate
            end
        end

        token.ownerId = casterToken.ownerId
        token.summonerid = casterToken.charid
        token.properties.summonPersistsAfterCombat = SummonPersistsAfterCombat(
            self:try_get("persistAfterCombat", false), self.replaceCaster,
            casterToken.summonerid ~= nil and casterToken.summonerid ~= "")

        if initiativeGrouping ~= nil then
            token.properties.initiativeGrouping = initiativeGrouping
        end

        --for monsters, selectively copy from the source onto the fresh
        --bestiary spawn. Character duplicates are already set up above.
        if isMonster then
            token:ModifyProperties{
                description = "Duplicate Token",
                execute = function()
                    token.properties.isDuplicate = true
                    token.properties.duplicateSourceId = sourceToken.charid

                    local srcProps = sourceToken.properties
                    local srcMaxHp = srcProps:MaxHitpoints()
                    if self.copyStamina then
                        token.properties.damage_taken = srcProps.damage_taken
                        token.properties.max_hitpoints = srcMaxHp
                    end
                    if self.copyConditions then
                        token.properties.inflictedConditions = DeepCopy(srcProps:try_get("inflictedConditions", {}))
                    end
                    if self.copyEffects then
                        token.properties.ongoingEffects = DeepCopy(srcProps:try_get("ongoingEffects", {}))
                    end
                    if srcProps.minion then
                        token.properties.minion = true
                        token.properties.minionSquad = srcProps:MinionSquad()
                    end
                    if self.copyFeatures then
                        token.properties.attributes = DeepCopy(srcProps.attributes)
                        token.properties.max_hitpoints = srcMaxHp
                        token.properties.walkingSpeed = srcProps:try_get("walkingSpeed", 5)
                        token.properties.skillRatings = DeepCopy(srcProps:try_get("skillRatings", {}))
                        token.properties.savingThrowRatings = DeepCopy(srcProps:try_get("savingThrowRatings", {}))
                        token.properties.innateAttacks = DeepCopy(srcProps:try_get("innateAttacks", {}))
                        token.properties.characterFeatures = DeepCopy(srcProps:try_get("characterFeatures", {}))
                        token.properties.equipment = DeepCopy(srcProps:try_get("equipment", {}))
                    end
                    if self.copyResistances then
                        token.properties.resistances = DeepCopy(srcProps:try_get("resistances", {}))
                        token.properties.innateConditionImmunities = DeepCopy(srcProps:try_get("innateConditionImmunities", {}))
                    end
                    if self.copyAbilities then
                        token.properties.innateActivatedAbilities = DuplicateAbilities(srcProps, ability)
                    end
                    if self.copyTriggers then
                        token.properties.availableTriggers = DeepCopy(srcProps:try_get("availableTriggers", {}))
                    end
                end,
            }
        end

        --copy full appearance (portrait, frame, zoom, offset, etc.) from source
        local appearanceData = sourceToken:SerializeAppearanceToString()
        if appearanceData ~= nil and appearanceData ~= "" then
            token:SerializeAppearanceFromString(appearanceData)
        end

        token.partyid = sourceToken.partyid

        local dupCharId = token.charid
        summonedTokens[#summonedTokens+1] = dupCharId

        token:UploadToken("Duplicate Token")
        game.UpdateCharacterTokens()
        coroutine.yield(0.1)

        for id, fn in pairs(g_duplicateHooks) do
            local ok, err = pcall(fn, casterToken, token, ability)
            if not ok then
                printf("Duplicate hook '%s' failed: %s", tostring(id), tostring(err))
            end
        end

        ::continue_duplicate::
    end

    --give a fresh group its entry on the caster's side, as CastSummons does.
    local q = dmhub.initiativeQueue
    if initiativeGrouping ~= nil and self.newInitiativeGroup and (not self.groupInitiativeWithCaster) and #summonedTokens > 0 and q ~= nil and (not q.hidden) then
        local entry = q:SetInitiative(initiativeGrouping, 0, 0)
        if casterToken.valid and casterToken.properties ~= nil then
            entry.player = q:IsEntryPlayer(InitiativeQueue.GetInitiativeId(casterToken))
        end
        dmhub:UploadInitiativeQueue()
    end

    --inject spawned duplicates into the target list so subsequent behaviors
    --can target them (e.g. to apply ongoing effects onto the duplicates).
    if #summonedTokens > 0 and args.targets ~= nil and self.duplicateTargetOrigin ~= "source" then
        --ensure all tokens are fully available before injecting
        game.UpdateCharacterTokens()
        coroutine.yield(0.2)
        game.UpdateCharacterTokens()

        --resolve all summoned tokens by charid
        local resolvedTokens = {}
        for _,charid in ipairs(summonedTokens) do
            local resolved = dmhub.GetTokenById(charid)
            if resolved ~= nil then
                resolvedTokens[#resolvedTokens+1] = resolved
            else
                print("DUPLICATE:: could not resolve token for target injection", charid)
            end
        end

        if self.duplicateTargetOrigin == "duplicate" then
            --replace all existing targets with the duplicates
            for i = #args.targets, 1, -1 do
                args.targets[i] = nil
            end
            for _,resolved in ipairs(resolvedTokens) do
                args.targets[#args.targets+1] = {token = resolved, loc = resolved.loc}
            end
        elseif self.duplicateTargetOrigin == "both" then
            --keep existing targets and add the duplicates
            for _,resolved in ipairs(resolvedTokens) do
                args.targets[#args.targets+1] = {token = resolved, loc = resolved.loc}
            end
        end
    end

    if ability:RequiresConcentration() and casterToken.properties:HasConcentration() then
        casterToken:ModifyProperties{
            description = "Concentrate on duplicates",
            execute = function()
                local concentration = casterToken.properties:MostRecentConcentration()
                local summonid = concentration:get_or_add("summonid", {})
                for _,charid in ipairs(summonedTokens) do
                    summonid[#summonid+1] = charid
                end
            end,
        }
    end

    game.UpdateCharacterTokens()
    coroutine.yield(0.1)

    --final re-resolution: ensure all injected targets have valid token refs
    --before subsequent behaviors try to use them.
    if args.targets ~= nil then
        for _,t in ipairs(args.targets) do
            if t.token ~= nil then
                local fresh = dmhub.GetTokenById(t.token.charid)
                if fresh ~= nil then
                    t.token = fresh
                end
            end
        end
    end

    ability:CommitToPaying(casterToken, args)
end

--- Floats a red "limit reached" label over the Summoner. The chat line alone was
--- easy to miss, which made a capped summon look like a lost click.
--- @param casterToken CharacterToken
--- @param summonsCapped table { what = "minions"|"minion squads" } from the strict limit check.
local function FloatSummonLimitReached(casterToken, summonsCapped)
    if casterToken == nil or not casterToken.valid then
        return
    end
    local label = summonsCapped.what == "minions" and "Minion limit reached" or "Minion squad limit reached"
    casterToken.properties:FloatLabel(label, "#ff0000")
end

--- Prompts the user to place summons. When squadCtx is provided, also renders an
--- inline squad chip bar.
--- @param casterToken CharacterToken
--- @param rangeTiles number max distance in tiles from casterToken.loc.
--- @param index number which summon
--- @param total number total summons being placed.
--- @param isMinion boolean true if the creature being placed is a minion.
--- @param squadCtx table|nil persistent squad-selection state (see Cast()).
--- @param creatureCtx table|nil persistent creature-selection state with .choices and .selectedCreature.
--- @param castOptions table|nil the running cast's options. When its abort is set (a Revert Turn / Turn Rewind cancelled the cast) the prompt closes and returns "aborted".
--- @param rangeFromToken CharacterToken|nil token rangeTiles is measured from instead of the caster.
--- @return Loc|nil pickedLoc, table|nil squadResult, table|nil pickedCreature, nil|"cancelled"|"abandoned"|"aborted" failReason Why no loc was picked.
function ActivatedAbilitySummonBehavior.PromptPlacementLoc(casterToken, rangeTiles, index, total, isMinion, squadCtx, creatureCtx, ability, promptPrefix, castOptions, rangeFromToken)
    rangeFromToken = rangeFromToken or casterToken

    --optional context text shown before "Place minion N of M", e.g.
    --"Lingering Hunger Trait:". Normalized here so every prompt variant
    --below can just concatenate it.
    if promptPrefix == nil or promptPrefix == "" then
        promptPrefix = ""
    else
        promptPrefix = promptPrefix .. " "
    end
    local SQUAD_CAP = 8

    --measure range from the token's full footprint, not just its anchor square.
    --GetLocsWithinRadius includes every tile the token occupies, so range from a
    --Size 2+ creature counts from all of its squares, not just the bottom-left one.
    local validLocs = rangeFromToken:GetLocsWithinRadius(rangeTiles)
    local occupiedLocs = rangeFromToken:LocsOccupyingWhenAt(rangeFromToken.loc)

    local pickedLoc = nil
    local pickedSquadResult = nil
    local pickedCreature = nil
    local cancelled = false

    ---@type LuaMultiObjectReference?
    local rangeMarker = dmhub.MarkLocs{
        locs = validLocs,
        color = "#22cc66",
    }
    local hoverMarker = nil

    local function destroyHoverMarker()
        if hoverMarker ~= nil then
            hoverMarker:Destroy()
            hoverMarker = nil
        end
    end

    local function isInRange(loc)
        if loc == nil then
            return false
        end
        for _,o in ipairs(occupiedLocs) do
            if o:DistanceInTiles(loc) <= rangeTiles then
                return true
            end
        end
        return false
    end

    ---@type Panel
    local pickerContent
    local commitWithSquadSelection

    if squadCtx == nil then
        pickerContent = gui.Label{
            halign = "center",
            width = "auto",
            minWidth = 200,
            textAlignment = "center",
            height = "auto",
            bold = true,
            fontSize = 16,
            text = promptPrefix .. string.format("Place %s %d of %d (Esc to cancel)", isMinion and "minion" or "creature", index, total),
        }
    else
        local headerLabel
        local statusLabel
        local squadBarPanel

        local function CurrentCreatureName()
            if creatureCtx ~= nil and creatureCtx.selectedCreature ~= nil then
                return creatureCtx.selectedCreature.properties.monster_type or (isMinion and "minion" or "creature")
            end
            return isMinion and "minion" or "creature"
        end

        local function SyncMonsterTypeFromCreatureCtx()
            if creatureCtx ~= nil and creatureCtx.selectedCreature ~= nil then
                local newType = creatureCtx.selectedCreature.properties.monster_type
                if squadCtx.monsterType ~= newType then
                    squadCtx.monsterType = newType
                    squadCtx.nextFreshName = nil
                end
            end
        end

        -- Build (or rebuild) the squad chip list, status text, and commit closure
        -- based on the current squadCtx.monsterType. Returns the chip panels.
        local function BuildSquadView()
            local caster = casterToken.properties
            local squadsByType
            local allSquads
            local liveEntries
            if squadCtx.useEncounterSquads then
                squadsByType = squadCtx.encounterSquadsByType
                allSquads = squadCtx.encounterAllSquads
                liveEntries = squadCtx.encounterLiveEntries
            else
                squadsByType = caster:GetSummonedSquadsByType(squadCtx.monsterType)
                allSquads = caster:GetSummonedSquadsByType(nil)
                liveEntries = caster:GetLiveSummonedEntries()
            end

            local baselineMinionCount = #liveEntries
            local baselineSquadCount = 0
            for _ in pairs(allSquads) do baselineSquadCount = baselineSquadCount + 1 end

            local totalPlacedSoFar = 0
            for _,c in pairs(squadCtx.placedBySquad) do totalPlacedSoFar = totalPlacedSoFar + c end
            local newSquadsOpenedSoFar = 0
            for _ in pairs(squadCtx.newSquadsOpened) do newSquadsOpenedSoFar = newSquadsOpenedSoFar + 1 end

            local projectedMinionsAfterThis = baselineMinionCount + totalPlacedSoFar + 1
            local exceedsMinionCap = (squadCtx.maxMinions > 0 and projectedMinionsAfterThis > squadCtx.maxMinions)

            local sameTypeNames = {}
            local sameTypeBaselineCount = {}
            for name,info in pairs(squadsByType) do
                sameTypeNames[#sameTypeNames+1] = name
                sameTypeBaselineCount[name] = info.count
            end
            for name,_ in pairs(squadCtx.newSquadsOpened) do
                if squadsByType[name] == nil and squadCtx.newSquadsType[name] == squadCtx.monsterType then
                    sameTypeNames[#sameTypeNames+1] = name
                    sameTypeBaselineCount[name] = 0
                end
            end
            table.sort(sameTypeNames)

            if squadCtx.nextFreshName == nil then
                squadCtx.nextFreshName = monster.FindFreshSquadName(squadCtx.monsterType)
            end
            local newSquadName = squadCtx.nextFreshName

            local hasExistingSameTypeNow = #sameTypeNames > 0

            local optionPanels = {}
            local sameTypePanelByName = {}

            for _,name in ipairs(sameTypeNames) do
                local placedHere = squadCtx.placedBySquad[name] or 0
                local currentCount = sameTypeBaselineCount[name] + placedHere
                local projectedSquad = currentCount + 1
                local capturedName = name
                local warnLines = {}
                if projectedSquad > SQUAD_CAP then
                    warnLines[#warnLines+1] = string.format("Squad would have %d minions, exceeding the cap of %d.", projectedSquad, SQUAD_CAP)
                end
                if exceedsMinionCap then
                    warnLines[#warnLines+1] = string.format("Total minions would be %d, exceeding your maximum of %d.", projectedMinionsAfterThis, squadCtx.maxMinions)
                end
                local warnText = table.concat(warnLines, "\n")
                local warn = warnText ~= ""
                local rowArgs = {
                    classes = {"advantage-element", cond(warn, "summon-squad-warn")},
                    text = string.format("%s (%d/%d)", name, currentCount, SQUAD_CAP),
                    press = function(element)
                        squadCtx.selectedSquadName = capturedName
                        squadCtx.selectedIsNew = false
                        for _,p in ipairs(optionPanels) do p:SetClass("selected", false) end
                        element:SetClass("selected", true)
                    end,
                }
                if warn then
                    rowArgs.hover = function(element)
                        gui.Tooltip{ text = warnText, color = "#ff6666", textAlignment = "center" }(element)
                    end
                end
                local panel = gui.Label(rowArgs)
                optionPanels[#optionPanels+1] = panel
                sameTypePanelByName[name] = panel
            end

            local newWarnLines = {}
            if hasExistingSameTypeNow and squadCtx.maxSquads > 0 and (baselineSquadCount + newSquadsOpenedSoFar + 1) > squadCtx.maxSquads then
                newWarnLines[#newWarnLines+1] = string.format("Opening this squad would put you at %d squads, exceeding your maximum of %d.", baselineSquadCount + newSquadsOpenedSoFar + 1, squadCtx.maxSquads)
            end
            if exceedsMinionCap then
                newWarnLines[#newWarnLines+1] = string.format("Total minions would be %d, exceeding your maximum of %d.", projectedMinionsAfterThis, squadCtx.maxMinions)
            end
            local newWarnText = table.concat(newWarnLines, "\n")
            local newWarn = newWarnText ~= ""
            local newRowArgs = {
                classes = {"advantage-element", cond(newWarn, "summon-squad-warn")},
                text = "+ New squad",
                press = function(element)
                    squadCtx.selectedSquadName = newSquadName
                    squadCtx.selectedIsNew = true
                    for _,p in ipairs(optionPanels) do p:SetClass("selected", false) end
                    element:SetClass("selected", true)
                end,
            }
            if newWarn then
                newRowArgs.hover = function(element)
                    gui.Tooltip{ text = newWarnText, color = "#ff6666", textAlignment = "center" }(element)
                end
            else
                local capturedName = newSquadName
                newRowArgs.hover = function(element)
                    gui.Tooltip(string.format("Open a new squad: %s", capturedName))(element)
                end
            end
            local newPanel = gui.Label(newRowArgs)
            optionPanels[#optionPanels+1] = newPanel

            -- Reconcile carried-over selection: a previous "+ New" pick may now be an existing
            -- same-type chip; or the previously-selected name may not exist for this monster type.
            if squadCtx.selectedSquadName ~= nil and squadCtx.selectedIsNew then
                if sameTypePanelByName[squadCtx.selectedSquadName] ~= nil then
                    squadCtx.selectedIsNew = false
                elseif squadCtx.selectedSquadName ~= newSquadName then
                    squadCtx.selectedSquadName = nil
                    squadCtx.selectedIsNew = false
                end
            end
            if squadCtx.selectedSquadName ~= nil and not squadCtx.selectedIsNew and sameTypePanelByName[squadCtx.selectedSquadName] == nil then
                squadCtx.selectedSquadName = nil
            end

            if squadCtx.selectedSquadName == nil then
                if #sameTypeNames > 0 then
                    squadCtx.selectedSquadName = sameTypeNames[1]
                    squadCtx.selectedIsNew = false
                else
                    squadCtx.selectedSquadName = newSquadName
                    squadCtx.selectedIsNew = true
                end
            end

            if squadCtx.selectedIsNew then
                newPanel:SetClass("selected", true)
            elseif sameTypePanelByName[squadCtx.selectedSquadName] ~= nil then
                sameTypePanelByName[squadCtx.selectedSquadName]:SetClass("selected", true)
            end

            local minionPart
            if squadCtx.maxMinions > 0 then
                minionPart = string.format("Minions: %d -> %d / %d", baselineMinionCount + totalPlacedSoFar, projectedMinionsAfterThis, squadCtx.maxMinions)
            else
                minionPart = string.format("Minions: %d -> %d", baselineMinionCount + totalPlacedSoFar, projectedMinionsAfterThis)
            end
            local squadPart
            if squadCtx.maxSquads > 0 then
                squadPart = string.format("Squads: %d / %d", baselineSquadCount + newSquadsOpenedSoFar, squadCtx.maxSquads)
            else
                squadPart = string.format("Squads: %d", baselineSquadCount + newSquadsOpenedSoFar)
            end
            local statusText = string.format("%s    %s", minionPart, squadPart)

            commitWithSquadSelection = function()
                if squadCtx.selectedSquadName == nil then
                    return nil
                end
                local exceededMinions = exceedsMinionCap
                local exceededSquads = squadCtx.selectedIsNew and hasExistingSameTypeNow and squadCtx.maxSquads > 0 and (baselineSquadCount + newSquadsOpenedSoFar + 1) > squadCtx.maxSquads
                return {
                    squadName = squadCtx.selectedSquadName,
                    isNew = squadCtx.selectedIsNew,
                    exceededMinions = exceededMinions,
                    exceededSquads = exceededSquads,
                }
            end

            return optionPanels, statusText
        end

        local function ApplyCreatureChange()
            SyncMonsterTypeFromCreatureCtx()
            local optionPanels, statusText = BuildSquadView()
            if squadBarPanel ~= nil and squadBarPanel.valid then
                squadBarPanel.children = optionPanels
            end
            if statusLabel ~= nil and statusLabel.valid then
                statusLabel.text = statusText
            end
            if headerLabel ~= nil and headerLabel.valid then
                headerLabel.text = promptPrefix .. string.format("Place %s %d of %d", CurrentCreatureName(), index, total)
            end
        end

        SyncMonsterTypeFromCreatureCtx()
        local initialOptionPanels, initialStatusText = BuildSquadView()

        local creatureBarPanel = nil
        if creatureCtx ~= nil and #creatureCtx.choices > 1 then
            local creatureChips = {}
            for _,opt in ipairs(creatureCtx.choices) do
                local capturedOpt = opt
                local optName = opt.properties.monster_type or "creature"
                local hoverText = nil
                if opt.properties.PrettyCR ~= nil then
                    hoverText = string.format("Level %s", opt.properties:PrettyCR())
                end
                local chipArgs = {
                    classes = {"advantage-element", cond(creatureCtx.selectedCreature == opt, "selected")},
                    text = optName,
                    press = function(element)
                        if creatureCtx.selectedCreature == capturedOpt then
                            return
                        end
                        creatureCtx.selectedCreature = capturedOpt
                        for _,c in ipairs(creatureChips) do c:SetClass("selected", false) end
                        element:SetClass("selected", true)
                        ApplyCreatureChange()
                    end,
                }
                if hoverText ~= nil then
                    chipArgs.hover = function(element)
                        gui.Tooltip(hoverText)(element)
                    end
                end
                creatureChips[#creatureChips+1] = gui.Label(chipArgs)
            end
            creatureBarPanel = gui.Panel{
                classes = {"advantage-bar"},
                width = "auto",
                maxWidth = 760,
                height = "auto",
                halign = "center",
                flow = "horizontal",
                wrap = true,
                bgcolor = "clear",
                vmargin = 4,
                children = creatureChips,
            }
        end

        headerLabel = gui.Label{
            halign = "center",
            width = "auto",
            height = "auto",
            bold = true,
            fontSize = 16,
            textAlignment = "center",
            text = promptPrefix .. string.format("Place %s %d of %d", CurrentCreatureName(), index, total),
            vmargin = 2,
        }
        statusLabel = gui.Label{
            halign = "center",
            width = "auto",
            height = "auto",
            fontSize = 13,
            color = "#cccccc",
            textAlignment = "center",
            text = initialStatusText,
            vmargin = 2,
        }
        squadBarPanel = gui.Panel{
            classes = {"advantage-bar"},
            width = "auto",
            maxWidth = 760,
            height = "auto",
            halign = "center",
            flow = "horizontal",
            wrap = true,
            bgcolor = "clear",
            vmargin = 6,
            children = initialOptionPanels,
        }

        ---@type Panel[]
        local pickerChildren = { headerLabel, statusLabel }
        if creatureBarPanel ~= nil then
            pickerChildren[#pickerChildren+1] = creatureBarPanel
        end
        pickerChildren[#pickerChildren+1] = squadBarPanel
        pickerChildren[#pickerChildren+1] = gui.Label{
            halign = "center",
            width = "auto",
            height = "auto",
            fontSize = 10,
            color = "#888888",
            textAlignment = "center",
            text = "Esc to cancel",
            vmargin = 2,
        }

        pickerContent = gui.Panel{
            width = "auto",
            height = "auto",
            flow = "vertical",
            halign = "center",
            valign = "center",
            interactable = true,
            styles = {
                Styles.AdvantageBar,
                {
                    selectors = {"advantage-element"},
                    width = "auto",
                    minWidth = 120,
                    maxWidth = 220,
                    height = 26,
                    fontSize = 14,
                    hpad = 12,
                    margin = 3,
                },
                {
                    selectors = {"advantage-element","summon-squad-warn"},
                    color = "#ffaa66",
                },
                {
                    selectors = {"advantage-element","summon-squad-warn","hover","~selected"},
                    bgcolor = "#ffaa6644",
                },
                {
                    selectors = {"advantage-element","summon-squad-warn","press"},
                    bgcolor = "#ffaa66",
                    color = "black",
                },
            },
            children = pickerChildren,
        }
    end

    local picker
    picker = gui.Panel{
        floating = true,
        width = "100%",
        height = "100%",
        halign = "left",
        valign = "top",
        bgcolor = "clear",
        interactable = true,
        mapfocus = true,
        captureEscape = true,
        escapePriority = EscapePriority.EXIT_DIALOG,

        gui.TooltipFrame(pickerContent, { vmargin = 85 }),

        mappress = function(element, loc, point)
            --Strict targeting: players can't place a summon outside the range.
            --The red hover marker already shows why. Directors bypass this.
            if (not dmhub.isDM) and dmhub.GetSettingValue("strict:targeting") and not isInRange(loc) then
                return
            end
            if commitWithSquadSelection ~= nil then
                local r = commitWithSquadSelection()
                if r == nil then
                    return
                end
                pickedSquadResult = r
            end
            if creatureCtx ~= nil then
                pickedCreature = creatureCtx.selectedCreature
            end
            pickedLoc = loc
        end,

        maphover = function(element, loc, point)
            destroyHoverMarker()
            if loc == nil then
                return
            end
            hoverMarker = dmhub.MarkLocs{
                locs = { loc },
                color = isInRange(loc) and "#ffffffcc" or "#cc2222cc",
            }
        end,

        escape = function(element)
            cancelled = true
        end,

        destroy = function(element)
            destroyHoverMarker()
            if rangeMarker ~= nil then
                rangeMarker:Destroy()
                rangeMarker = nil
            end
        end,
    }

    gamehud.popupPanel:AddChild(picker)

    local function castAborted()
        return castOptions ~= nil and castOptions.abort == true
    end

    while pickedLoc == nil and not cancelled and picker.valid and not castAborted() do
        coroutine.yield(0.1)
    end

    --the cast was cancelled under us: drop any click made on the same frame too.
    local aborted = castAborted()

    --the picker being destroyed externally (not by our own DestroySelf below)
    --means the placement UI was torn down under us, e.g. a HUD rebuild or the
    --caster being removed mid-cast. Report it distinctly from a user cancel
    --so the caller can auto-place instead of stranding the summons.
    local abandoned = (pickedLoc == nil) and (not cancelled) and (not picker.valid)

    if picker.valid then
        picker:DestroySelf()
    end

    if aborted then
        return nil, nil, nil, "aborted"
    end
    if cancelled then
        return nil, nil, nil, "cancelled"
    end
    if abandoned then
        return nil, nil, nil, "abandoned"
    end
    return pickedLoc, pickedSquadResult, pickedCreature
end

---------------------------------------------------------------------------
-- Summon arrival animation (summonAnimation = "fromCaster")
--
-- The creature is spawned on its real square, then plays a hidden teleport
-- style that snaps its VISUAL to the caster and slides it back to the square.
-- token.animation:Tween only works inside a registered teleport style, and a
-- same-square token:Teleport() is how every client is told to play it (the
-- Hop In Place precedent in AbilityJump.lua). The logical position never
-- leaves the summoned square, and _tmp_suppressTeleportEvent keeps the rules
-- from seeing a teleport, so no movement, trigger, plate or aura reacts.
--
-- Hiding before the animation: other clients get the new token a moment
-- before its teleport, so the token carries summonEmergeHide while it waits.
-- Each client's RefreshToken then draws it at opacity 0 and hides it from
-- players until the animation starts there (or a safety limit runs out, so a
-- summoner that disconnects mid-cast can never leave it invisible).
-- The origin is the summoner (token.summonerid), already networked.
---------------------------------------------------------------------------

local SUMMON_EMERGE_STYLE = "summonemerge"
--seconds after spawning before the teleports start, so every client has
--received the new tokens first (a client that gets both together skips it).
local SUMMON_EMERGE_SETTLE_SECONDS = 0.3
--delay between creatures, so a group reads as several arriving.
local SUMMON_EMERGE_STAGGER_SECONDS = 0.15
--longest a client keeps an awaiting creature hidden.
local SUMMON_EMERGE_HIDE_LIMIT_SECONDS = 15

--this client's view of creatures awaiting their arrival animation.
--charid -> { seenAt = dmhub.Time() first seen, started = animation began here }
local g_summonEmergeState = {}

--- The square the arrival animation starts from: the summoner's square nearest
--- the target, on the same map and floor. nil means "just appear in place".
--- @param token CharacterToken the summoned creature.
--- @param targetLoc Loc the square it was summoned into.
--- @return Loc|nil
function ActivatedAbilitySummonBehavior.EmergeOrigin(token, targetLoc)
    local summonerid = token.summonerid
    if summonerid == nil or summonerid == "" then
        return nil
    end
    local summoner = dmhub.GetTokenById(summonerid)
    if summoner == nil or (not summoner.valid) or (not summoner.onBoard) or summoner.mapid ~= token.mapid then
        return nil
    end

    --a large caster: start from the edge of its space facing the target.
    local best = nil
    local bestDist = nil
    for _,loc in ipairs(summoner:LocsOccupyingWhenAt(summoner.loc)) do
        if loc.floor == targetLoc.floor then
            local dx = math.abs(loc.x - targetLoc.x)
            local dy = math.abs(loc.y - targetLoc.y)
            local dist = math.max(dx, dy) * 1000 + dx + dy
            if bestDist == nil or dist < bestDist then
                best = loc
                bestDist = dist
            end
        end
    end
    return best
end

--- Called from creature:RefreshToken (Creature.lua) on every client for a
--- creature still flagged summonEmergeHide: keeps it unseen until its arrival
--- animation starts here. Runs after the game system's own hidden state, so it wins.
--- @param c creature
--- @param token CharacterToken
function ActivatedAbilitySummonBehavior.RefreshEmergeHide(c, token)
    local charid = token.charid
    local now = dmhub.Time()
    local state = g_summonEmergeState[charid]
    if state == nil then
        state = { seenAt = now, started = false }
        g_summonEmergeState[charid] = state

        --refresh again when the safety limit runs out so the creature shows
        --up even if its animation never plays on this client.
        dmhub.Schedule(SUMMON_EMERGE_HIDE_LIMIT_SECONDS + 0.1, function()
            if mod.unloaded then
                return
            end
            local tok = dmhub.GetTokenById(charid)
            --forget a creature whose arrival is over; one still flagged keeps its
            --entry so it is not hidden again for another full limit.
            if tok == nil or (not tok.valid) or tok.properties == nil or not tok.properties:try_get("summonEmergeHide", false) then
                g_summonEmergeState[charid] = nil
            end
            if tok ~= nil and tok.valid then
                tok:InvalidateObjects()
            end
        end)
    end

    if (not state.started) and now - state.seenAt < SUMMON_EMERGE_HIDE_LIMIT_SECONDS then
        --opacity 0 for everyone (the Director and controllers keep a faint
        --minimum), and fully hidden from players. Both are client-local.
        c._tmp_tokenOpacity = 0
        c._tmp_hiddenFromPlayers = true
    end
end


dmhub.tokenAnimations:RegisterTeleport{
    id = SUMMON_EMERGE_STYLE,
    name = "Summon Emerge",
    hidden = true,
    animation = function(token, targetLoc, opts)
        local anim = token.animation
        local origin = ActivatedAbilitySummonBehavior.EmergeOrigin(token, targetLoc)
        if origin ~= nil then
            anim:Tween{ translate = origin, duration = 0 }
        end

        --reveal now that the visual sits on the origin. The refresh is deferred
        --a moment so it does not run inside the engine's teleport update.
        local charid = token.charid
        local state = g_summonEmergeState[charid]
        if state ~= nil and not state.started then
            state.started = true
            dmhub.Schedule(0.01, function()
                if mod.unloaded then
                    return
                end
                local tok = dmhub.GetTokenById(charid)
                if tok ~= nil and tok.valid then
                    tok:InvalidateObjects()
                end
            end)
        end

        if origin == nil then
            return
        end

        local duration = 0.6
        local props = token.properties
        if props ~= nil then
            local d = tonumber(props:try_get("summonEmergeDuration"))
            if d ~= nil and d > 0 then
                duration = d
            end
        end

        anim:Tween{ translate = targetLoc, duration = duration, easing = "easeOut" }
        sleep(duration)
    end,
}

--- Ends the arrival state of summons: shows them on this client, clears the
--- networked flags and restores each creature's own teleport style. Also the
--- fallback when a cast stops before its animations could play.
--- @param entries {charid: string, previousStyle: string}[]
function ActivatedAbilitySummonBehavior.FinishEmergeSummons(entries)
    for _,entry in ipairs(entries) do
        local tok = dmhub.GetTokenById(entry.charid)
        if tok ~= nil and tok.valid and tok.properties ~= nil then
            local anim = tok.animation
            if anim ~= nil then
                anim:SetVisible(true)
            end
            if tok.teleportAnimation == SUMMON_EMERGE_STYLE then
                tok.teleportAnimation = entry.previousStyle
                tok:UploadAppearance()
            end
            if tok.properties.summonEmergeHide or tok.properties.summonEmergeDuration ~= 0 then
                tok:ModifyProperties{
                    description = "Summon arrival",
                    undoable = false,
                    execute = function()
                        tok.properties.summonEmergeHide = nil
                        tok.properties.summonEmergeDuration = nil
                    end,
                }
            end
        end
    end
end

--- Plays the arrival animation for creatures this cast just spawned, and
--- blocks the cast until the last one has reached its square.
--- @param entries {charid: string, previousStyle: string}[] summons flagged at spawn.
--- @param duration number seconds each creature takes to arrive.
--- @param args table the cast options (args.abort is set by Revert Turn).
function ActivatedAbilitySummonBehavior.PlayEmergeAnimations(entries, duration, args)
    --wait out a villain-action banner so the arrival is not hidden behind it.
    local banner = rawget(_G, "DramaticBanner")
    if banner ~= nil and coroutine.isyieldable() then
        while banner.TimeUntilDone() > 0 do
            coroutine.yield(0.1)
        end
    end

    game.UpdateCharacterTokens()

    local canYield = coroutine.isyieldable()
    local function Wait(seconds)
        if not canYield then
            return
        end
        local untilTime = dmhub.Time() + seconds
        while dmhub.Time() < untilTime and not args.abort do
            coroutine.yield(0.02)
        end
    end

    Wait(SUMMON_EMERGE_SETTLE_SECONDS)

    local landAt = dmhub.Time()
    for i,entry in ipairs(entries) do
        local tok = dmhub.GetTokenById(entry.charid)
        if tok ~= nil and tok.valid then
            --undo this client's own pre-hide (see the spawn loop) right before
            --the teleport, so the animation shows the creature.
            local anim = tok.animation
            if anim ~= nil then
                anim:SetVisible(true)
            end

            if not args.abort then
                --a same-square teleport: must not read as a real teleport to the rules.
                tok.properties._tmp_suppressTeleportEvent = true
                tok:Teleport(tok.loc)
                tok.properties._tmp_suppressTeleportEvent = nil
                landAt = dmhub.Time() + duration
            end

            --sent after the teleport, so a client that missed the animation
            --(it joined late, or got both at once) still shows the creature.
            tok:ModifyProperties{
                description = "Summon arrival",
                undoable = false,
                execute = function()
                    tok.properties.summonEmergeHide = nil
                end,
            }
        end

        if i < #entries then
            Wait(SUMMON_EMERGE_STAGGER_SECONDS)
        end
    end

    --put each creature's own teleport style back once every client has had
    --time to finish playing this one.
    dmhub.Schedule(math.max(0, landAt - dmhub.Time()) + 1, function()
        if mod.unloaded then
            return
        end
        ActivatedAbilitySummonBehavior.FinishEmergeSummons(entries)
    end)

    --hold the cast until the last creature lands, so later behaviors and the
    --Monster AI carry on after the creatures have arrived.
    Wait(math.max(0, landAt - dmhub.Time()) + 0.05)
end

function ActivatedAbilitySummonBehavior:Cast(ability, casterToken, targets, args)
    if self.duplicateMode then
        self:CastDuplicate(ability, casterToken, targets, args)
        return
    end

    local modContext = args.modContext
    local effect = modContext ~= nil and modContext.ongoingEffect or nil
    --Not from an ongoing effect, or set with Replace Caster: summon as usual.
    if (not self.effectCasterSummons) or self.replaceCaster or effect == nil then
        self:CastSummons(ability, casterToken, targets, args, false)
        return
    end

    --Summon as the creature that applied the effect. If it is gone, the
    --summons have no summoner and join the Director's side.
    local casterInfo = effect:try_get("casterInfo")
    local effectCaster = casterInfo ~= nil and casterInfo.tokenid ~= nil and dmhub.GetTokenById(casterInfo.tokenid) or nil
    if effectCaster ~= nil and effectCaster.valid and effectCaster.properties ~= nil then
        self:CastSummons(ability, effectCaster, targets, args, false)
    else
        self:CastSummons(ability, casterToken, targets, args, true)
    end
end

--- True when tweak placement can work for this cast. It spawns the summons
--- hidden from players and waits for a person to rearrange them, so it needs a
--- Director who sees hidden creatures (the engine makes no token for them on
--- any other client) and a person casting. The Monster AI has already picked
--- where its summons go, and nobody is there to press Continue.
--- @param casterToken CharacterToken
--- @return boolean
function ActivatedAbilitySummonBehavior.TweakPlacementUsable(casterToken)
    if creature.IsTokenAIControlled(casterToken.charid) then
        return false
    end
    if creature.GetAIActivityInProgress() ~= nil and not casterToken.playerControlled then
        return false
    end
    return dmhub.isDM and dmhub.GetSettingValue("dm:showinvisibletokens") == true
end

--- Summons the creatures for Cast, once it knows who the caster is.
--- @param detached boolean True when the summons have no summoner.
function ActivatedAbilitySummonBehavior:CastSummons(ability, casterToken, targets, args, detached)

    --After the cast, hide the ability card unless another cast's roll is still open on it.
    args.OnFinishCastHandlers = args.OnFinishCastHandlers or {}
    args.OnFinishCastHandlers[#args.OnFinishCastHandlers+1] = function()
        if GameHud == nil or not GameHud.instance then return end
        if rawget(GameHud.instance, "abilityDisplay") == nil then return end
        local panel = GameHud.instance.abilityDisplay

        --leave the card alone while another cast's roll is still open on it: a
        --summon triggered in the middle of a roll would otherwise destroy that roll.
        local embedded = nil
        if CharacterPanel.FindEmbeddedRollDialog ~= nil then
            embedded = CharacterPanel.FindEmbeddedRollDialog()
        end
        if embedded ~= nil and embedded.valid and embedded.data ~= nil then
            local owner = embedded.data.castCoroutine
            if owner ~= nil and owner ~= coroutine.GetCurrentId() and coroutine.IsCoroutineWithIdStillRunning(owner) then
                return
            end
        end

        if panel ~= nil and panel.valid then
            panel:FireEvent("hideAbility")
        end
    end

    --accumulate every summoned token across all outer targets so we can inject
    --them into the cast's target list once, after the outer loop completes. This
    --avoids mutating the `targets` table while it is still being iterated.
    local allSummonedTokens = {}

    --tweak-placement mode: summons are auto-placed around each outer target and
    --spawned hidden from players; after the outer loop the user rearranges them
    --within each group's radius and confirms. One group per outer target.
    local tweakGroups = {}

    --summonAnimation "fromCaster": every summon to animate once all are spawned.
    local emergeEntries = {}
    local emergeDuration = tonumber(self:try_get("summonAnimationDuration", 0.6)) or 0.6
    emergeDuration = math.min(3, math.max(0.1, emergeDuration))
    local emergePlayed = false

    --a cast that stops early (a dialog abandoned, an error, Revert Turn) must
    --never leave already-spawned summons hidden: show them without animating.
    args.OnFinishCastHandlers[#args.OnFinishCastHandlers+1] = function()
        if (not emergePlayed) and #emergeEntries > 0 then
            emergePlayed = true
            ActivatedAbilitySummonBehavior.FinishEmergeSummons(emergeEntries)
        end
    end

    --Shared by every target of the cast, so a multi-target summon (the Angulotl
    --Daybringer's New Dawn: four squares, one pollywog each) makes one squad and
    --one initiative entry, not one per square (3C5UBHTR, NXJXN8UC).

    --minions summoned with no squad-selection UI (non-summoner casters) join
    --ONE fresh squad per creature type for this cast, so they never merge into
    --an unrelated same-type squad's shared stamina pool.
    local freshSquadNames = {}

    --fresh-squad minion spawns with their evaluated initial damage
    --({charid, damage, squad}); seeds each new squad's shared pool after the
    --target loop, once the final member counts are known.
    local freshSquadSpawns = {}

    local initiativeGrouping = nil
    if self.groupInitiativeWithCaster and not detached then
        initiativeGrouping = InitiativeQueue.GetInitiativeId(casterToken)
    elseif self.newInitiativeGroup or detached then
        initiativeGrouping = dmhub.GenerateGuid()
    end

    for _,target in ipairs(targets) do
        --a cancelled cast (Revert Turn / Turn Rewind) summons nothing more.
        if args.abort then
            break
        end
        local newOwner = ""
        if self.casterControls and not detached then
            newOwner = casterToken.ownerId
        end

        --build the candidate creature list first, before rolling numSummons or
        --asking for placement, so we can expose the chosen creature as a symbol
        local choices = {}
        if self.monsterType == "custom" then
            --The filter can read the creature this summon is for as `target`
            --(e.g. Abyssal Evolution: "a horde demon of the target's level").
            local previousTarget = args.symbols.target
            if target.token ~= nil and target.token.properties ~= nil then
                args.symbols.target = GenerateSymbols(target.token.properties)
            end
            for k,monster in pairs(assets.monsters) do
                --GetMonsterNode can return nil mid-import/reload; skip rather than throw.
                local node = assets:GetMonsterNode(k)
                if node ~= nil and not node.hidden and monster.properties ~= nil then
                    args.symbols.beast = GenerateSymbols(monster.properties)
                    if monster.properties:has_key("monster_type") and ExecuteGoblinScript(self.bestiaryFilter, GenerateSymbols(casterToken.properties, args.symbols), 0, string.format("Bestiary filter for %s summons filter %s", ability.name, monster.properties.monster_type)) ~= 0 then
                        choices[#choices+1] = monster
                    end
                end
            end
            args.symbols.target = previousTarget
        else
            local monster = assets.monsters[self.monsterType]
            if monster ~= nil then
                choices[#choices+1] = monster
            end
        end

        args.symbols.beast = nil

        dmhub.Debug(string.format("SUMMON:: CHOICES: %d", #choices))
        if #choices == 0 then
            --Abandoning the summon must stop the whole cast: args.targets still
            --holds the pre-summon target list (for a self-targeted ability that
            --is the caster), and later behaviors -- e.g. Remove Creature --
            --must not run against it. Same guard on every abandonment return
            --below.
            args.stopProcessing = true
            return
        end

        table.sort(choices, function(a,b) return a.properties.monster_type < b.properties.monster_type end)

        local preCheckSummonerMaxMinions = casterToken.properties:CalculateNamedCustomAttribute("MaximumMinions")
        local preCheckSummonerMaxSquads = casterToken.properties:CalculateNamedCustomAttribute("MaxMinionSquads")
        local preCheckIsSummoner = (not casterToken.properties.minion) and (preCheckSummonerMaxMinions > 0 or preCheckSummonerMaxSquads > 0)
        local willPickCreatureInline = preCheckIsSummoner and self.casterChoosesCreatures and self.choosePlacement and (not self.replaceCaster) and #choices > 1 and self.changeCreatureWhileCasting

        --pre-pick the chosen creature so its symbols are available to numSummons
        --and to subsequent behaviors
        local allSame = false
        local chosenOption
        if #choices == 1 then
            chosenOption = choices[1]
        elseif willPickCreatureInline then
            --skip the upfront modal; the player will pick each creature inline during placement.
            --use the first sorted choice as a default so symbols and numSummons can resolve.
            chosenOption = choices[1]
        elseif self.casterChoosesCreatures then
            --the number of summons is not rolled yet (its formula may reference
            --the chosen creature), so offer a countless "all summons" check.
            local dialogOptions = { index = 1, numSummons = 1, allCreaturesTheSame = self.allCreaturesTheSame, offerAllSame = true }
            chosenOption = ActivatedAbilitySummonBehavior.ShowCreatureChoiceDialog(choices, dialogOptions)
            if chosenOption == nil then
                --abandoned: stop the whole cast (see the guard note above).
                args.stopProcessing = true
                return
            end
            if dialogOptions.allSame then
                allSame = true
            end
        else
            chosenOption = choices[math.random(#choices)]
        end

        --expose the chosen creature on the shared symbol table so numSummons
        --and subsequent behaviors can reference Summon.<attribute>.
        args.symbols.summon = GenerateSymbols(chosenOption.properties)

        local finishedRoll = false
        local numSummons = nil

        local numSummonsRoll = dmhub.EvalGoblinScript(self.numSummons, GenerateSymbols(casterToken.properties, args.symbols), string.format("Summons number of creatures for %s", ability.name))

        --a fixed count needs no roll. Skipping the dialog matters when this
        --summon runs while another roll is open: opening the roll dialog would
        --replace that roll.
        local fixedCount = tonumber(numSummonsRoll)
        if fixedCount ~= nil then
            numSummons = math.floor(fixedCount)
            finishedRoll = true
        else
            gamehud.rollDialog.data.ShowDialog{
                title = 'Roll for Number of Summons',
                description = string.format("%s Summons", ability.name),
                roll = numSummonsRoll,
                creature = casterToken.properties,
                skipDeterministic = true,
                type = 'numSummons',
                cancelRoll = function()
                    finishedRoll = true
                end,
                completeRoll = function(rollInfo)
                    finishedRoll = true
                    numSummons = rollInfo.total
                end
            }
        end

        while not finishedRoll do
            coroutine.yield(0.1)
        end

        dmhub.Debug(string.format("SUMMON:: %s", json(numSummons)))
        if numSummons == nil or numSummons <= 0 then
            --abandoned: stop the whole cast (see the guard note above).
            args.stopProcessing = true
            return
        end

        local manualPlacement = self.choosePlacement and (not self.replaceCaster)
        local rangeTiles = 0
        if manualPlacement then
            --EvalGoblinScript returns a string; a formula that does not reduce to a number falls back to 0.
            rangeTiles = tonumber(dmhub.EvalGoblinScript(self.summonRange, GenerateSymbols(casterToken.properties, args.symbols), string.format("Summon placement range for %s", ability.name))) or 0
            rangeTiles = math.max(0, math.floor(rangeTiles))
            if rangeTiles <= 0 then
                manualPlacement = false
            end
        end

        local tweakPlacement = self.tweakPlacement and (not manualPlacement) and (not self.replaceCaster)
            and ActivatedAbilitySummonBehavior.TweakPlacementUsable(casterToken)
        local tweakRadius = 1
        local tweakStartLocs = nil
        if tweakPlacement then
            tweakRadius = tonumber(dmhub.EvalGoblinScript(self.tweakRadius, GenerateSymbols(casterToken.properties, args.symbols), string.format("Tweak placement radius for %s", ability.name))) or 1
            tweakRadius = math.max(0, math.floor(tweakRadius))

            if self.tweakAnchor == "casterstart" then
                tweakStartLocs = args.casterStartLocs
                if tweakStartLocs == nil or #tweakStartLocs == 0 then
                    tweakStartLocs = casterToken:LocsOccupyingWhenAt(casterToken.loc)
                end
            end
        end

        --the arrival animation is for auto-placed summons only: hand-placed and
        --rearranged ones have already been seen where they stand.
        local emergeFromCaster = self:try_get("summonAnimation", "none") == "fromCaster"
            and (not manualPlacement) and (not tweakPlacement) and (not self.replaceCaster)

        local summonedTokens = {}
        local adjacentSpawnLocs = {}
        local summonerEntries = {}
        local summonedMonsterids = {}

        --Kill any minions sacrificed to lower this cast's cost now, so they free room under
        --the minion and squad limits counted below. Waits until here so that cancelling a
        --dialog above (creature choice, number of summons) still kills nobody.
        if args.resolveCostReducers ~= nil then
            args.resolveCostReducers()
        end

        local summonerMaxMinions = casterToken.properties:CalculateNamedCustomAttribute("MaximumMinions")
        local summonerMaxSquads = casterToken.properties:CalculateNamedCustomAttribute("MaxMinionSquads")
        --With no summoner, a Summoner hero must not be asked to pick squads for these summons.
        local isSummoner = (not detached) and (not casterToken.properties.minion) and (summonerMaxMinions > 0 or summonerMaxSquads > 0)
        if self:try_get("ignoreSummonerLimits", false) then
            --Runs after isSummoner on purpose, so the caster still picks squads.
            --A limit of 0 means "no limit" below: no strict cap, no over-limit warnings.
            summonerMaxMinions = 0
            summonerMaxSquads = 0
        end
        local chooseSquad = self:try_get("chooseSquad", false)
        local usesSquadChooser = isSummoner or chooseSquad
        local useEncounterSquads = chooseSquad and not isSummoner

        --A Summoner only picks squads for minions, so a Summoner's Dominion fixture
        --uses no squad slot. Other casters still pick for anyone: captains join squads.
        local function ChoosesSquadFor(option)
            return usesSquadChooser and ((not isSummoner) or option.properties:try_get("minion", false))
        end

        --When a summoned creature turns into another one, such as an Elemental
        --Mote, the new creature belongs to whoever summoned the old one. It used
        --to belong to the old creature, which is removed right after.
        local inheritedSummonerToken = nil
        local inheritedSummonerEntries = {}
        if self.replaceCaster and casterToken.summonerid ~= nil and casterToken.summonerid ~= "" then
            local summonerToken = dmhub.GetTokenById(casterToken.summonerid)
            if summonerToken ~= nil and summonerToken.valid and summonerToken.properties ~= nil then
                inheritedSummonerToken = summonerToken
            end
        end

        local cachedSquadResult = nil
        local placementSquadCtx = nil
        local placementCreatureCtx = nil
        local warningExceededMinions = false
        local warningExceededSquads = false

        --Under strict:resources a Summoner's limits are enforced, not just
        --reported. summonsCapped records which limit stopped the summons, and when.
        local strictSummonLimits = isSummoner and (not dmhub.isDM) and dmhub.GetSettingValue("strict:resources") == true
        local summonsCapped = nil

        --True when one more minion would go over the Summoner's limit. The
        --caster's minion list only updates when the cast ends, so minions
        --placed earlier in this cast (summonerEntries) are counted as well.
        local function MinionLimitReached()
            if summonerMaxMinions <= 0 then
                return false
            end
            local minionsAfter = #casterToken.properties:GetLiveSummonedEntries() + #summonerEntries + 1
            return minionsAfter > summonerMaxMinions
        end

        --set when the placement UI is torn down externally mid-cast: the
        --remaining summons auto-place near the target/caster instead of
        --prompting, so the summons are never stranded.
        local autoPlaceSummons = false

        -- For Summoner casters with manual placement, fold the creature-type choice
        -- into the inline placement picker so it can change per-summon.
        local creatureChoiceInline = isSummoner and manualPlacement and self.casterChoosesCreatures and #choices > 1 and self.changeCreatureWhileCasting

        --note: allSame is declared at pre-pick time above, so the pre-pick
        --dialog's "use this choice for all summons" carries into this loop.

        for j=1,numSummons do

            if j == 1 then
                --use the pre-picked chosenOption from before the numSummons roll.

            elseif self.allCreaturesTheSame or allSame then
                --all creatures are the same so just maintain the chosen option.

            elseif creatureChoiceInline then
                --creature is picked inside the inline placement picker below.

            elseif #choices > 1 and not self.casterChoosesCreatures then
                chosenOption = choices[math.random(#choices)]

            elseif #choices > 1 and self.casterChoosesCreatures then
                local dialogOptions = { index = j, numSummons = numSummons, allCreaturesTheSame = self.allCreaturesTheSame }
                chosenOption = ActivatedAbilitySummonBehavior.ShowCreatureChoiceDialog(choices, dialogOptions)
                if chosenOption == nil then
                    --abandoned: stop the whole cast (see the guard note above).
                    args.stopProcessing = true
                    return
                end

                if dialogOptions.allSame then
                    allSame = true
                end
            end

            --Strict rules: stop before asking the player to place a minion that
            --the limit would refuse, so they never click a square for nothing.
            if strictSummonLimits and chosenOption.properties:try_get("minion", false) and MinionLimitReached() then
                summonsCapped = { count = j - 1, limit = summonerMaxMinions, what = "minions" }
                break
            end

            local squadNameForSpawn = nil

            local loc
            if self.replaceCaster then
                if ChoosesSquadFor(chosenOption) then
                    local squadResult
                    if cachedSquadResult ~= nil then
                        squadResult = cachedSquadResult
                    else
                        local shared = self.allCreaturesTheSame or allSame
                        local dialogCount = shared and numSummons or 1
                        squadResult = ActivatedAbilitySummonBehavior.ShowSquadChoiceDialog(casterToken, chosenOption.properties.monster_type, dialogCount, summonerMaxMinions, summonerMaxSquads, useEncounterSquads)
                        if squadResult == nil then
                            --abandoned: stop the whole cast (see the guard note above).
                            args.stopProcessing = true
                            return
                        end
                        if shared then
                            cachedSquadResult = squadResult
                        end
                        if squadResult.exceededMinions then warningExceededMinions = true end
                        if squadResult.exceededSquads then warningExceededSquads = true end
                    end
                    squadNameForSpawn = squadResult.squadName
                end
                loc = casterToken.loc
            elseif manualPlacement then
                local squadCtxArg = nil
                --The player can change creature inside the placement picker, so offer
                --squads even while the current pick is not a minion.
                if ChoosesSquadFor(chosenOption) or (usesSquadChooser and creatureChoiceInline) then
                    if placementSquadCtx == nil then
                        local encounterSquadsByType = nil
                        local encounterAllSquads = nil
                        local encounterLiveEntries = nil
                        if useEncounterSquads then
                            encounterSquadsByType, encounterAllSquads, encounterLiveEntries = GetEncounterMinionSquads(chosenOption.properties.monster_type)
                        end
                        placementSquadCtx = {
                            maxMinions = summonerMaxMinions,
                            maxSquads = summonerMaxSquads,
                            useEncounterSquads = useEncounterSquads,
                            encounterSquadsByType = encounterSquadsByType,
                            encounterAllSquads = encounterAllSquads,
                            encounterLiveEntries = encounterLiveEntries,
                            selectedSquadName = nil,
                            selectedIsNew = false,
                            placedBySquad = {},
                            newSquadsOpened = {},
                            newSquadsType = {},
                            nextFreshName = nil,
                        }
                    end
                    placementSquadCtx.monsterType = chosenOption.properties.monster_type
                    squadCtxArg = placementSquadCtx
                end
                local creatureCtxArg = nil
                if creatureChoiceInline then
                    if placementCreatureCtx == nil then
                        placementCreatureCtx = {
                            choices = choices,
                            selectedCreature = chosenOption,
                        }
                    end
                    creatureCtxArg = placementCreatureCtx
                end
                local isMinion = chosenOption ~= nil and chosenOption.properties ~= nil and chosenOption.properties:try_get("minion", false)
                local pickedLoc = nil
                local squadResult = nil
                local pickedCreature = nil
                if not autoPlaceSummons then
                    local promptResult
                    local rangeFromToken = nil
                    if self:try_get("placementRangeFrom", "caster") == "target" and target.token ~= nil and target.token.valid then
                        rangeFromToken = target.token
                    end
                    pickedLoc, squadResult, pickedCreature, promptResult = ActivatedAbilitySummonBehavior.PromptPlacementLoc(casterToken, rangeTiles, j, numSummons, isMinion, squadCtxArg, creatureCtxArg, ability, self.placementPrompt, args, rangeFromToken)
                    if pickedLoc == nil then
                        if promptResult == "aborted" then
                            --the cast was cancelled (args.abort is already set): place nothing more.
                            break
                        elseif promptResult == "abandoned" then
                            --the placement UI was torn down externally (e.g.
                            --the caster was removed mid-cast): never strand
                            --the summons. Auto-place this and every remaining
                            --summon near the target/caster instead; the spawn
                            --uses fitLocation so they settle on free squares
                            --and can be dragged afterward.
                            autoPlaceSummons = true
                        else
                            --user cancelled; stop placing further summons but keep what's already there.
                            --If nothing has been summoned at all this is a full abandonment:
                            --stop the whole cast (see the guard note above).
                            if #summonedTokens == 0 and #allSummonedTokens == 0 then
                                args.stopProcessing = true
                            end
                            break
                        end
                    end
                end
                if autoPlaceSummons then
                    loc = target.loc
                    if loc == nil and casterToken.valid then
                        loc = casterToken.loc
                    end
                    if loc == nil then
                        break
                    end
                else
                    loc = pickedLoc
                end
                if pickedCreature ~= nil then
                    chosenOption = pickedCreature
                    args.symbols.summon = GenerateSymbols(chosenOption.properties)
                end
                if squadResult ~= nil and not ChoosesSquadFor(chosenOption) then
                    --the creature finally placed is not a minion: it takes no squad.
                    squadResult = nil
                end
                if squadResult ~= nil then
                    --PromptPlacementLoc only returns a squad result when given squadCtxArg, which is placementSquadCtx.
                    ---@cast placementSquadCtx -nil
                    squadNameForSpawn = squadResult.squadName
                    if squadResult.exceededMinions then warningExceededMinions = true end
                    if squadResult.exceededSquads then warningExceededSquads = true end
                    placementSquadCtx.placedBySquad[squadResult.squadName] = (placementSquadCtx.placedBySquad[squadResult.squadName] or 0) + 1
                    if squadResult.isNew and not placementSquadCtx.newSquadsOpened[squadResult.squadName] then
                        placementSquadCtx.newSquadsOpened[squadResult.squadName] = true
                        placementSquadCtx.newSquadsType[squadResult.squadName] = placementSquadCtx.monsterType
                        placementSquadCtx.nextFreshName = nil
                    end
                end
            else
                if ChoosesSquadFor(chosenOption) then
                    local squadResult
                    if cachedSquadResult ~= nil then
                        squadResult = cachedSquadResult
                    else
                        local shared = self.allCreaturesTheSame or allSame
                        local dialogCount = shared and numSummons or 1
                        squadResult = ActivatedAbilitySummonBehavior.ShowSquadChoiceDialog(casterToken, chosenOption.properties.monster_type, dialogCount, summonerMaxMinions, summonerMaxSquads, useEncounterSquads)
                        if squadResult == nil then
                            --abandoned: stop the whole cast (see the guard note above).
                            args.stopProcessing = true
                            return
                        end
                        if shared then
                            cachedSquadResult = squadResult
                        end
                        if squadResult.exceededMinions then warningExceededMinions = true end
                        if squadResult.exceededSquads then warningExceededSquads = true end
                    end
                    squadNameForSpawn = squadResult.squadName
                end
                if tweakStartLocs ~= nil then
                    --anchor on the caster's starting footprint: cycle summons
                    --through those squares (the caster has typically vacated
                    --them by now, e.g. via an earlier teleport behavior).
                    loc = tweakStartLocs[((j - 1) % #tweakStartLocs) + 1]
                else
                    loc = target.loc
                    --Spread summons over the squares adjacent to the creature's footprint.
                    if target.token ~= nil and target.token.valid and not self.replaceCaster then
                        local ringLoc = ActivatedAbilitySummonBehavior.NextAdjacentSpawnLoc(target.token, adjacentSpawnLocs)
                        if ringLoc ~= nil then
                            loc = ringLoc
                        end
                    end
                    --token-only targets (applyto caster, caster_mount, ...) carry no loc; with no
                    --free adjacent square, spawn at the token and let fitLocation find a space.
                    if loc == nil and target.token ~= nil and target.token.valid then
                        loc = target.token.loc
                    end
                end
            end

            if loc == nil then
                break
            end

            --Strict rules: a Summoner summons up to their minion and squad limits
            --and no further. Squads opened earlier in this cast are counted as well.
            if strictSummonLimits and chosenOption.properties:try_get("minion", false) then
                local squadNames = {}
                for name, _ in pairs(casterToken.properties:GetSummonedSquadsByType(nil)) do
                    squadNames[name] = true
                end
                for _, entry in ipairs(summonerEntries) do
                    if entry.squad ~= nil then
                        squadNames[entry.squad] = true
                    end
                end
                if squadNameForSpawn ~= nil then
                    squadNames[squadNameForSpawn] = true
                end
                local squadsAfter = #table.keys(squadNames)
                --Still checked here: an inline creature pick in the placement
                --picker can switch to a minion after the check above the prompt.
                if MinionLimitReached() then
                    summonsCapped = { count = j - 1, limit = summonerMaxMinions, what = "minions" }
                    break
                elseif summonerMaxSquads > 0 and squadsAfter > summonerMaxSquads then
                    summonsCapped = { count = j - 1, limit = summonerMaxSquads, what = "minion squads" }
                    break
                end
            end

            local token = game.SpawnTokenFromBestiaryLocally(chosenOption.id, loc.withGroundAltitude, {
                fitLocation = not self.replaceCaster,
            })
            --chosenOption comes from assets.monsters, the collection the spawn looks the id up in.
            ---@cast token -nil

            if tweakPlacement then
                --spawn hidden from players; the tweak mode reveals on Continue.
                --Meanwhile the token renders ghosted (40% alpha) to the director.
                token.invisibleToPlayers = true
            end

            token.ownerId = newOwner

            if inheritedSummonerToken ~= nil then
                token.summonerid = inheritedSummonerToken.charid
            elseif not detached then
                token.summonerid = casterToken.charid
            end

            token.properties.summonPersistsAfterCombat = SummonPersistsAfterCombat(
                self:try_get("persistAfterCombat", false), self.replaceCaster,
                casterToken.valid and casterToken.summonerid ~= nil and casterToken.summonerid ~= "")

            if self.shareSurgesWithSummoner then
                token.properties.sharesSurgesWithSummoner = true
            end

            if self.shareHeroicResourceWithSummoner then
                token.properties.sharesHeroicResourceWithSummoner = true
            end

            if squadNameForSpawn ~= nil then
                token.properties.minionSquad = squadNameForSpawn
                if isSummoner then
                    summonerEntries[#summonerEntries+1] = {
                        charid = token.charid,
                        squad = squadNameForSpawn,
                        monsterType = chosenOption.properties.monster_type,
                    }
                end
            elseif token.properties.minion and (not self.joinExistingSquad) then
                --minion spawned with no squad-selection UI (non-summoner
                --caster): creature:MinionSquad() would default it into
                --"<type> Squad 1", silently merging it -- and its shared
                --stamina pool -- with any unrelated same-type squad already
                --on the map. Open ONE fresh squad for this cast's minions
                --instead. Set joinExistingSquad on the behavior to restore
                --the old merging for content that wants reinforcements to
                --join an existing squad.
                local monsterType = token.properties:try_get("monster_type", "Minion")
                if freshSquadNames[monsterType] == nil then
                    local findFresh = rawget(monster, "FindFreshSquadName")
                    if findFresh ~= nil then
                        freshSquadNames[monsterType] = findFresh(monsterType)
                    else
                        --game systems without squad-name bookkeeping still get
                        --a unique squad per cast.
                        freshSquadNames[monsterType] = string.format("%s Squad %s", monsterType, string.sub(dmhub.GenerateGuid(), 1, 8))
                    end
                end
                token.properties.minionSquad = freshSquadNames[monsterType]
            end

            if initiativeGrouping ~= nil then
                token.properties.initiativeGrouping = initiativeGrouping
            end

            local notes = token.properties:get_or_add("notes", {})
            notes[#notes+1] = {
                title = "Summoned",
                text = string.format("Summoned by %s", casterToken.description),
            }

            --optionally start the summon below max Stamina. Direct property
            --set (before the upload below), so no damage triggers fire.
            local initialDamageFormula = trim(self:try_get("initialDamageTaken", "0"))
            if initialDamageFormula ~= "" and initialDamageFormula ~= "0" then
                local initialDamageText = dmhub.EvalGoblinScript(initialDamageFormula, GenerateSymbols(casterToken.properties, args.symbols), string.format("Initial damage taken for %s summons", ability.name))
                local initialDamage = math.floor(tonumber(initialDamageText) or 0)
                if initialDamage > 0 then
                    --never spawn the summon already dead.
                    local maxhp = token.properties:MaxHitpoints()
                    if initialDamage >= maxhp then
                        initialDamage = maxhp - 1
                    end
                end
                if initialDamage > 0 then
                    local squad = token.properties:try_get("minionSquad")
                    if token.properties.minion and squad ~= nil and freshSquadNames[token.properties:try_get("monster_type", "Minion")] == squad then
                        --minions share a squad stamina pool derived from the
                        --damage_taken_seq fan-out (see RefreshSquadInfo), so
                        --a bare per-token damage_taken write is invisible to
                        --it. Collect the amount instead; the fresh squad's
                        --pool is seeded after the target loop, once the final
                        --member count is known.
                        freshSquadSpawns[#freshSquadSpawns+1] = { charid = token.charid, damage = initialDamage, squad = squad }
                    else
                        token.properties.damage_taken = token.properties.damage_taken + initialDamage
                    end
                end
            end

            summonedTokens[#summonedTokens+1] = token

            if inheritedSummonerToken ~= nil and token.properties.minion then
                inheritedSummonerEntries[#inheritedSummonerEntries+1] = {
                    charid = token.charid,
                    squad = token.properties:try_get("minionSquad"),
                    monsterType = chosenOption.properties.monster_type,
                }
            end

            if self.casterControls and not detached then
                local lookKey = ActivatedAbilitySummonBehavior.SummonLookKey(chosenOption, chosenOption.id)

                ActivatedAbilitySummonBehavior.ApplySummonLook(casterToken, token, lookKey)
                summonedMonsterids[lookKey] = true

                --if the caster controls the summoned tokens then they inherit
                --the caster's party. Skipped when the caster token went
                --defunct mid-cast (e.g. a minion removed while its triggered
                --summon was still resolving).
                if casterToken.valid then
                    token.partyid = casterToken.partyid
                end
            end

            if emergeFromCaster then
                --ride along in the token's first upload, so every client knows
                --to keep it hidden and which animation to play.
                emergeEntries[#emergeEntries+1] = {
                    charid = token.charid,
                    previousStyle = token.teleportAnimation or "",
                }
                token.teleportAnimation = SUMMON_EMERGE_STYLE
                token.properties.summonEmergeHide = true
                token.properties.summonEmergeDuration = emergeDuration
            end

            --a monster-side summon (Abyssal Evolution, a monster calling help) is
            --named like an encounter spawn ("Demon Ruinant 3"); the spawn skips
            --OnCreateFromBestiary, so it would otherwise have no name. Hero
            --summons keep their old unnamed behavior.
            if not (casterToken.valid and casterToken.playerControlled) and (token.name or "") == "" then
                pcall(function()
                    if token.properties:IsMonster() then
                        monster.AssignGeneratedName(token.properties --[[@as monster]], token)
                    end
                end)
            end

            ActivatedAbilitySummonBehavior.RunSummonHooks(casterToken, token)

            token:UploadToken("Summon Creature")
            game.UpdateCharacterTokens()

            if emergeFromCaster then
                --hide it outright on this client until its teleport (the opacity
                --hide leaves the Director a faint ghost). Client-local.
                local live = dmhub.GetTokenById(token.charid)
                if live ~= nil and live.valid then
                    local anim = live.animation
                    if anim ~= nil then
                        anim:SetVisible(false)
                    end
                end
            end
        end

        --remember every token summoned for this outer target so we can inject them
        --all into the cast target list after the outer loop finishes.
        for _,summoned in ipairs(summonedTokens) do
            allSummonedTokens[#allSummonedTokens+1] = summoned
        end

        if tweakPlacement and #summonedTokens > 0 then
            local anchorToken = target.token
            if anchorToken == nil or not anchorToken.valid then
                anchorToken = casterToken
            end
            local groupTokens = {}
            for _,summoned in ipairs(summonedTokens) do
                groupTokens[#groupTokens+1] = summoned
            end
            tweakGroups[#tweakGroups+1] = {
                tokens = groupTokens,
                anchorToken = anchorToken,
                anchorLocs = tweakStartLocs, --nil unless tweakAnchor is "casterstart"
                radius = tweakRadius,
            }
        end

        if #summonedTokens > 0 then
            --the caster can be removed mid-cast (e.g. a minion skull-killed
            --while its triggered summon resolves): a defunct token still
            --answers simple getters (.charid, .description) but .properties
            --reads nil. Skip caster-side bookkeeping in that case while still
            --finishing the cast; CommitToPaying self-guards against a defunct
            --caster inside FireUseAbility.
            local casterAlive = casterToken ~= nil and casterToken.valid and casterToken.properties ~= nil

            if casterAlive and ability:RequiresConcentration() and casterToken.properties:HasConcentration() then
                casterToken:ModifyProperties{
                    description = "Concentrate on summons",
                    execute = function()
                        local concentration = casterToken.properties:MostRecentConcentration()
                        local summonid = concentration:get_or_add("summonid", {})
                        for _,token in ipairs(summonedTokens) do
                            summonid[#summonid+1] = token.charid
                        end
                    end,
                }
            end

            if casterAlive and isSummoner and #summonerEntries > 0 then
                casterToken:ModifyProperties{
                    description = "Register summons",
                    execute = function()
                        for _,entry in ipairs(summonerEntries) do
                            casterToken.properties:RegisterSummonedMinion(entry.charid, entry.squad, entry.monsterType)
                        end
                    end,
                }
            end

            --Show the new minions in the summoner's panel too. Otherwise they
            --belong to the summoner but are missing from their panel.
            if inheritedSummonerToken ~= nil and inheritedSummonerToken.valid and #inheritedSummonerEntries > 0 then
                inheritedSummonerToken:ModifyProperties{
                    description = "Register summons",
                    execute = function()
                        for _,entry in ipairs(inheritedSummonerEntries) do
                            inheritedSummonerToken.properties:RegisterSummonedMinion(entry.charid, entry.squad, entry.monsterType)
                        end
                    end,
                }
            end

            if casterAlive then
                --add newly summoned creature types to the caster's summon history.
                local newHistory = {}
                local existingHistory = casterToken.properties:try_get("summonHistory")
                for monsterid,_ in pairs(summonedMonsterids) do
                    if existingHistory == nil or existingHistory[monsterid] == nil then
                        newHistory[#newHistory+1] = monsterid
                    end
                end
                if #newHistory > 0 then
                    casterToken:ModifyProperties{
                        description = "Record summon history",
                        undoable = false,
                        execute = function()
                            for _,monsterid in ipairs(newHistory) do
                                casterToken.properties:RecordSummonHistory(monsterid)
                            end
                        end,
                    }
                end
            end

            if summonsCapped ~= nil then
                FloatSummonLimitReached(casterToken, summonsCapped)
                chat.Send(string.format("%s has reached their limit of %d %s; only %d of %d summons arrived.",
                    casterToken.description, summonsCapped.limit, summonsCapped.what, summonsCapped.count, numSummons))
            elseif not strictSummonLimits then
                if warningExceededMinions then
                    chat.Send(string.format("%s exceeded their MaximumMinions limit of %d.", casterToken.description, summonerMaxMinions))
                end
                if warningExceededSquads then
                    chat.Send(string.format("%s exceeded their MaxMinionSquads limit of %d.", casterToken.description, summonerMaxSquads))
                end
            end

            dmhub.Debug(string.format("SUMMON:: DONE"))
            game.UpdateCharacterTokens()

            --we summoned, so consume resources.
            ability:CommitToPaying(casterToken, args)

            if self.replaceCaster and casterAlive then
                casterToken:ModifyProperties{
                    description = "Replace caster",
                    execute = function()
                        casterToken.despawned = true
                    end,
                }
            end
        elseif summonsCapped ~= nil then
            --The limit was hit before the first summon. Tell the player, or the
            --ability looks like it did nothing.
            FloatSummonLimitReached(casterToken, summonsCapped)
            chat.Send(string.format("%s has reached their limit of %d %s; none of the %d summons arrived.",
                casterToken.description, summonsCapped.limit, summonsCapped.what, numSummons))
        end
    end

    --If nothing was summoned, end the cast here. The target list still holds the
    --original targets (the caster, for a self-targeted ability), and later steps
    --such as Remove Creature would act on them instead.
    if #allSummonedTokens == 0 then
        args.stopProcessing = true
    end

    --seed each fresh squad's shared stamina pool with its summons' initial
    --damage. Squad stamina is derived from the member carrying the highest
    --damage_taken_seq (see RefreshSquadInfo in MCDMCreature.lua), so every
    --member gets the pool total, a seq of 1 and the member count -- exactly
    --the shape real squad damage fans out.
    local poolDamageBySquad = {}
    for _,entry in ipairs(freshSquadSpawns) do
        poolDamageBySquad[entry.squad] = (poolDamageBySquad[entry.squad] or 0) + entry.damage
    end
    for squad,poolDamage in pairs(poolDamageBySquad) do
        local members = {}
        for _,tok in ipairs(allSummonedTokens) do
            if tok.valid and tok.properties ~= nil and tok.properties.minion and tok.properties:try_get("minionSquad") == squad then
                members[#members+1] = tok
            end
        end

        if poolDamage > 0 and #members > 0 then
            for _,tok in ipairs(members) do
                tok:ModifyProperties{
                    description = "Initial summon damage",
                    undoable = false,
                    combine = true,
                    execute = function()
                        tok.properties.damage_taken = poolDamage
                        tok.properties.damage_taken_seq = 1
                        tok.properties.damage_taken_minion_count = #members
                    end,
                }
            end
        end
    end

    --give the fresh group its entry, on the caster's side (hero or director),
    --mirroring the add_to_initiative ability mode.
    local q = dmhub.initiativeQueue
    --Summons with no summoner (the effect's caster is gone) join the Director's side, not the hero's.
    local freshGroup = detached or (self.newInitiativeGroup and not self.groupInitiativeWithCaster)
    if freshGroup and #allSummonedTokens > 0 and q ~= nil and (not q.hidden) then
        local entry = q:SetInitiative(initiativeGrouping, 0, 0)
        if detached then
            entry.player = false
        elseif casterToken.valid and casterToken.properties ~= nil then
            entry.player = q:IsEntryPlayer(InitiativeQueue.GetInitiativeId(casterToken))
        end
        dmhub:UploadInitiativeQueue()
    end

    --summonAnimation "fromCaster": every summon is spawned (and hidden); now
    --show them arriving from the caster, holding the cast until they land.
    if #emergeEntries > 0 and not emergePlayed then
        ActivatedAbilitySummonBehavior.PlayEmergeAnimations(emergeEntries, emergeDuration, args)
        --only once it returns: if it errors, the finish handler still shows them.
        emergePlayed = true
    end

    --tweak-placement mode: all summons are on the map (hidden from players).
    --Show the rearrange UI and block until the user presses Continue, which
    --reveals them. If the tweaker module is unavailable, just reveal immediately.
    if #tweakGroups > 0 then
        game.UpdateCharacterTokens()
        coroutine.yield(0.1)

        local groups = {}
        local nameCounts = {}
        local nameOrder = {}
        local revealedUnseen = false
        for _,g in ipairs(tweakGroups) do
            local groupTokens = {}
            for _,tok in ipairs(g.tokens) do
                local resolved = dmhub.GetTokenById(tok.charid)
                --This client has no token for a hidden creature (Director
                --vision off), so it cannot be rearranged: reveal it now rather
                --than leave it hidden for good. Only one still in the game, so
                --a summon removed mid-cast (Revert Turn) is not brought back.
                local stored = resolved == nil and dmhub.GetCharacterById(tok.charid) or nil
                if stored ~= nil and stored.invisibleToPlayers and not stored.despawned then
                    stored.invisibleToPlayers = false
                    stored:UploadToken("Reveal summon")
                    revealedUnseen = true
                elseif resolved ~= nil and resolved.valid then
                    groupTokens[#groupTokens+1] = resolved
                    local name = resolved.description
                    if name == nil or name == "" then
                        name = "creature"
                    end
                    if nameCounts[name] == nil then
                        nameCounts[name] = 0
                        nameOrder[#nameOrder+1] = name
                    end
                    nameCounts[name] = nameCounts[name] + 1
                end
            end

            if #groupTokens > 0 and g.anchorLocs ~= nil then
                --anchored on fixed squares (e.g. the caster's starting footprint):
                --derive the valid area from the anchor locs directly.
                local seen = {}
                local validLocs = {}
                for _,anchorLoc in ipairs(g.anchorLocs) do
                    for dx = -g.radius, g.radius do
                        for dy = -g.radius, g.radius do
                            local l = anchorLoc:dir(dx, dy)
                            local key = string.format("%d,%d,%d", l.x, l.y, l.floor)
                            if not seen[key] then
                                seen[key] = true
                                validLocs[#validLocs+1] = l
                            end
                        end
                    end
                end
                groups[#groups+1] = {
                    tokens = groupTokens,
                    anchorLocs = g.anchorLocs,
                    radius = g.radius,
                    validLocs = validLocs,
                }
            elseif #groupTokens > 0 and g.anchorToken ~= nil and g.anchorToken.valid then
                groups[#groups+1] = {
                    tokens = groupTokens,
                    anchorLocs = g.anchorToken:LocsOccupyingWhenAt(g.anchorToken.loc),
                    radius = g.radius,
                    validLocs = g.anchorToken:GetLocsWithinRadius(g.radius),
                }
            end
        end

        if revealedUnseen then
            game.UpdateCharacterTokens()
        end

        local tweaker = rawget(_G, "CreaturePlacementTweaker")
        if tweaker ~= nil and #groups > 0 then
            local nameParts = {}
            for _,name in ipairs(nameOrder) do
                local count = nameCounts[name]
                if count > 1 then
                    nameParts[#nameParts+1] = string.format("%d %ss", count, name)
                else
                    nameParts[#nameParts+1] = string.format("1 %s", name)
                end
            end
            local messageSuffix = self.tweakMessage
            if messageSuffix == nil or messageSuffix == "" then
                messageSuffix = tr("placed around targets. Rearrange positions before continuing.")
            end
            local message = string.format("%s %s", table.concat(nameParts, ", "), messageSuffix)
            tweaker.Run{
                groups = groups,
                message = message,
            }
        else
            for _,g in ipairs(tweakGroups) do
                for _,tok in ipairs(g.tokens) do
                    local resolved = dmhub.GetTokenById(tok.charid)
                    if resolved ~= nil and resolved.valid then
                        resolved.invisibleToPlayers = false
                    end
                end
            end
            game.UpdateCharacterTokens()
        end
    end

    --inject ALL summoned tokens into the cast target list so subsequent behaviors
    --(e.g. ActivatedAbilityApplyOngoingEffectBehavior with applyto: targets) act on
    --every summoned creature instead of only the last one. Previously a single
    --shared target.token was overwritten once per spawn, so only the final summon
    --survived in the target list. We mirror the duplicate-summon injection pattern.
    --This runs after the outer target loop so we never mutate `targets` mid-iteration.
    if #allSummonedTokens > 0 and args.targets ~= nil then
        --ensure all spawned tokens are fully available before resolving them.
        game.UpdateCharacterTokens()
        coroutine.yield(0.2)
        game.UpdateCharacterTokens()

        --replace the original placement targets with one entry per summoned token.
        for i = #args.targets, 1, -1 do
            args.targets[i] = nil
        end

        for _,summoned in ipairs(allSummonedTokens) do
            local resolved = dmhub.GetTokenById(summoned.charid)
            if resolved ~= nil then
                args.targets[#args.targets+1] = {token = resolved, loc = resolved.loc}
            else
                print("SUMMON:: could not resolve token for target injection", summoned.charid)
            end
        end
    end
end

function ActivatedAbilitySummonBehavior:EditorItems(parentPanel)
	local result = {}

	result[#result+1] = gui.Check{
		text = "Duplicate Mode",
		value = self.duplicateMode,
		minWidth = 300,
		change = function(element)
			self.duplicateMode = element.value
			parentPanel:FireEvent("refreshBehavior")
		end,
	}

	if self.duplicateMode then
		self:ApplyToEditor(parentPanel, result)
		self:FilterEditor(parentPanel, result)

		result[#result+1] = gui.Check{
			text = "Copy Stamina",
			value = self.copyStamina,
			minWidth = 300,
			change = function(element)
				self.copyStamina = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Effects",
			value = self.copyEffects,
			minWidth = 300,
			change = function(element)
				self.copyEffects = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Conditions",
			value = self.copyConditions,
			minWidth = 300,
			change = function(element)
				self.copyConditions = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Features",
			value = self.copyFeatures,
			minWidth = 300,
			change = function(element)
				self.copyFeatures = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Resistances",
			value = self.copyResistances,
			minWidth = 300,
			change = function(element)
				self.copyResistances = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Abilities",
			value = self.copyAbilities,
			minWidth = 300,
			change = function(element)
				self.copyAbilities = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Copy Triggers",
			value = self.copyTriggers,
			minWidth = 300,
			change = function(element)
				self.copyTriggers = element.value
			end,
		}

		result[#result+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Targeting Origin:",
			},
			gui.Dropdown{
				classes = {"formDropdown"},
				options = {
					{id = "duplicate", text = "Duplicate Token"},
					{id = "source", text = "Source Token"},
					{id = "both", text = "Both"},
				},
				idChosen = self.duplicateTargetOrigin,
				change = function(element)
					---@cast element Dropdown
					self.duplicateTargetOrigin = element.idChosen
				end,
			},
		}

		result[#result+1] = gui.Check{
			text = "Caster controls duplicate",
			minWidth = 300,
			value = self.casterControls,
			change = function(element)
				self.casterControls = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Group with caster",
			minWidth = 300,
			value = self.groupInitiativeWithCaster,
			change = function(element)
				self.groupInitiativeWithCaster = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "New initiative group (if not grouped)",
			minWidth = 300,
			value = self.newInitiativeGroup,
			change = function(element)
				self.newInitiativeGroup = element.value
			end,
		}

		result[#result+1] = gui.Check{
			text = "Persist after combat",
			hover = gui.Tooltip("Keep the duplicate when combat ends."),
			minWidth = 300,
			value = self:try_get("persistAfterCombat", false),
			change = function(element)
				self.persistAfterCombat = element.value
			end,
		}
	else
		self:SummonEditor(parentPanel, result, {numSummons = true, casterControls = true, effectCasterSummons = true})
	end

	return result
end

-- @options: { haveTargetCreature = bool? }
function ActivatedAbilityBehavior:SummonEditor(parentPanel, list, options)

	options = options or {}

	if options.numSummons then
		local numSummonsHelpSymbols = DeepCopy(ActivatedAbility.helpCasting)
		numSummonsHelpSymbols.summon = {
			name = "Summon",
			type = "creature",
			desc = "The creature being summoned. Resolved from the player's selection (or random pick) before this script runs, so its custom attributes (e.g. Summon.SummonNum, Summon.SummonCost) are available here.",
			examples = {"Summon.SummonNum", "Summon.SummonCost + 1"},
		}

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Num. Summons:",
			},
			gui.GoblinScriptInput{
				value = self.numSummons,
				change = function(element)
					self.numSummons = element.value
				end,

				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript is used to determine the number of creatures that can be summoned with this ability."),
					output = "number",
					examples = {
						{
							script = "1",
							text = "1 creature will be summoned. Using a simple number is a common use of this script.",
						},
						{
							script = "3 + upcast",
							text = "3 creatures will be summoned with an additional creature for every level the spell slot used for this spell is above the spell's level.",
						},
						{
							script = "Summon.SummonNum",
							text = "Number of summons is read from the chosen creature's 'Summon Num' custom attribute. Useful for Heroic summons where each stat block defines its own party size.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = numSummonsHelpSymbols,
				},

			},
		}

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Initial Dmg Taken:",
			},
			gui.GoblinScriptInput{
				value = self:try_get("initialDamageTaken", "0"),
				change = function(element)
					self.initialDamageTaken = element.value
				end,

				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript determines how much damage each summoned creature has already taken when it appears, letting a summon start below its maximum Stamina. It is applied as a direct stat change (not an attack), so no damage triggers fire. Clamped so the summon never spawns dead. Leave as 0 to spawn at full Stamina."),
					output = "number",
					examples = {
						{
							script = "0",
							text = "Summons appear at full Stamina.",
						},
						{
							script = "4",
							text = "Each summon appears with 4 damage already taken (e.g. at 4 Stamina for an 8 Stamina creature).",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = numSummonsHelpSymbols,
				},
			},
		}

		list[#list+1] = gui.Check{
			text = "Choose placement for each creature",
			value = self.choosePlacement,
			minWidth = 300,
			change = function(element)
				self.choosePlacement = element.value
				element.parent:FireEventTree("refreshChoosePlacement")
			end,
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self.choosePlacement, "collapsed")},
			refreshChoosePlacement = function(element)
				element:SetClass("collapsed", not self.choosePlacement)
			end,
			gui.Label{
				classes = "formLabel",
				text = "Range:",
			},
			gui.GoblinScriptInput{
				value = self.summonRange,
				change = function(element)
					self.summonRange = element.value
				end,

				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript is used to determine the maximum distance, in squares, from the caster within which the player may place each summoned creature."),
					output = "number",
					examples = {
						{
							script = "3",
							text = "The player chooses placement for each creature within 3 squares of the caster.",
						},
						{
							script = "1 + Charges",
							text = "The play can place 1 creature + the number of channeled resources used.",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = ActivatedAbility.helpCasting,
				},
			},
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self.choosePlacement, "collapsed")},
			refreshChoosePlacement = function(element)
				element:SetClass("collapsed", not self.choosePlacement)
			end,
			gui.Label{
				classes = "formLabel",
				text = "Range From:",
			},
			gui.Dropdown{
				classes = {"formDropdown"},
				options = {
					{ id = "caster", text = "The caster" },
					{ id = "target", text = "Each target" },
				},
				idChosen = self:try_get("placementRangeFrom", "caster"),
				change = function(element)
					---@cast element Dropdown
					self.placementRangeFrom = element.idChosen
				end,
			},
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self.choosePlacement, "collapsed")},
			refreshChoosePlacement = function(element)
				element:SetClass("collapsed", not self.choosePlacement)
			end,
			gui.Label{
				classes = "formLabel",
				text = "Prompt Prefix:",
			},
			gui.Input{
				classes = "formInput",
				text = self.placementPrompt,
				placeholderText = "e.g. Lingering Hunger Trait:",
				characterLimit = 120,
				change = function(element)
					self.placementPrompt = element.text
				end,
			},
		}

		list[#list+1] = gui.Check{
			text = "Auto-place, then rearrange",
			value = self.tweakPlacement,
			minWidth = 300,
			change = function(element)
				self.tweakPlacement = element.value
				element.parent:FireEventTree("refreshTweakPlacement")
			end,
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self.tweakPlacement, "collapsed")},
			refreshTweakPlacement = function(element)
				element:SetClass("collapsed", not self.tweakPlacement)
			end,
			gui.Label{
				classes = "formLabel",
				text = "Radius:",
			},
			gui.GoblinScriptInput{
				value = self.tweakRadius,
				change = function(element)
					self.tweakRadius = element.value
				end,

				documentation = {
					domains = parentPanel.data.parentAbility.domains,
					help = string.format("This GoblinScript is used with auto-placement: summons are placed around each target automatically, then the user may rearrange them within this many squares of the target before confirming. If 'Choose placement for each creature' is also checked, that takes precedence."),
					output = "number",
					examples = {
						{
							script = "1",
							text = "Summons appear in spaces adjacent to each target and may be rearranged within 1 square of the target.",
						},
						{
							script = "3",
							text = "Summons may be rearranged within 3 squares of each target (e.g. a 3 burst).",
						},
					},
					subject = creature.helpSymbols,
					subjectDescription = "The creature using the ability",
					symbols = ActivatedAbility.helpCasting,
				},
			},
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not self.tweakPlacement, "collapsed")},
			refreshTweakPlacement = function(element)
				element:SetClass("collapsed", not self.tweakPlacement)
			end,
			gui.Label{
				classes = "formLabel",
				text = "Anchor:",
			},
			gui.Dropdown{
				classes = {"formDropdown"},
				options = {
					{ id = "target", text = "Around each target" },
					{ id = "casterstart", text = "Caster's starting space" },
				},
				idChosen = self.tweakAnchor,
				change = function(element)
					---@cast element Dropdown
					self.tweakAnchor = element.idChosen
				end,
			},
		}

		--arrival animation; see summonAnimation at the top of this file.
		local isFromCaster = function()
			return self:try_get("summonAnimation", "none") == "fromCaster"
		end

		list[#list+1] = gui.Panel{
			classes = "formPanel",
			gui.Label{
				classes = "formLabel",
				text = "Arrival:",
			},
			gui.Dropdown{
				classes = {"formDropdown"},
				options = {
					{ id = "none", text = "Appear in place" },
					{ id = "fromCaster", text = "Emerge from caster" },
				},
				idChosen = self:try_get("summonAnimation", "none"),
				change = function(element)
					---@cast element Dropdown
					self.summonAnimation = element.idChosen
					element.parent.parent:FireEventTree("refreshSummonAnimation")
				end,
			},
		}

		list[#list+1] = gui.Panel{
			classes = {"formPanel", cond(not isFromCaster(), "collapsed")},
			refreshSummonAnimation = function(element)
				element:SetClass("collapsed", not isFromCaster())
			end,
			gui.Label{
				classes = "formLabel",
				text = "Arrival Seconds:",
			},
			gui.Input{
				classes = "formInput",
				text = tostring(self:try_get("summonAnimationDuration", 0.6)),
				characterLimit = 6,
				change = function(element)
					--only auto-placed summons animate; 0.1 to 3 seconds.
					local value = tonumber(element.text)
					if value == nil then
						element.text = tostring(self:try_get("summonAnimationDuration", 0.6))
						return
					end
					value = math.min(3, math.max(0.1, value))
					self.summonAnimationDuration = value
					element.text = tostring(value)
				end,
			},
		}
	end

    local monsterOptions = {}
    for k,monster in pairs(assets.monsters) do
        if not assets:GetMonsterNode(k).hidden then
			if monster and monster.properties and monster.properties:try_get("monster_type") ~= nil then
				monsterOptions[#monsterOptions+1] = {
					id = k,
					text = monster.properties.monster_type,
				}
			end
        end
    end

    table.sort(monsterOptions, function(a,b) return a.text < b.text end)
    table.insert(monsterOptions, 1, {id = "custom", text = "Custom Filter"})

    list[#list+1] = gui.Panel{
        classes = "formPanel",
        gui.Label{
            classes = "formLabel",
            text = "Monster Type",
        },
        gui.Dropdown{
            classes = {"formDropdown"},
            options = monsterOptions,
            idChosen = self.monsterType,
            hasSearch = true,
            change = function(element)
                ---@cast element Dropdown
                self.monsterType = element.idChosen
                element.parent.parent:FireEventTree("refreshMonsterType")
            end,
        }
    }

	local bestiaryFilterHelpSymbols = DeepCopy(ActivatedAbility.helpCasting)
	bestiaryFilterHelpSymbols[#bestiaryFilterHelpSymbols+1] = {
		name = "Beast",
		type = "creature",
		desc = "This is the monster from the Bestiary that is being examined to see if it is possible to use with this ability.",
		examples = {"Beast.CR <= 1"},
	}

	if options.haveTargetCreature then
		bestiaryFilterHelpSymbols[#bestiaryFilterHelpSymbols+1] = {
			name = "Target",
			type = "creature",
			desc = "The target creature that we are transforming.",
			examples = {"Beast.CR <= Target.CR"},
		}
	end

	list[#list+1] = gui.Panel{
		classes = {"formPanel", cond(self.monsterType ~= "custom", "collapsed")},
        refreshMonsterType = function(element)
            element:SetClass("collapsed", self.monsterType ~= "custom")
        end,
		gui.Label{
			classes = "formLabel",
			text = "Bestiary Filter",
		},
		gui.GoblinScriptInput{
			value = self.bestiaryFilter,
			change = function(element)
				self.bestiaryFilter = element.value
			end,

			documentation = {
				domains = parentPanel.data.parentAbility.domains,
				help = string.format("This GoblinScript is used to determine which creatures from the Bestiary can be summoned using this ability. The GoblinScript will be used once for every creature found in the bestiary. If the result is <b>true</b>, then that creature will be included in the list of creatures that can be summoned with this ability. If the result is <b>false</b>, then that creature will not be included."),
				output = "boolean",
				examples = {
					{
						script = "Beast.CR <= 1 and Beast.Type is Fey",
						text = "Creatures with a challenge rating less than or equal to 1 that are Fey can be summoned with this ability.",
					},
					{
						script = "((Beast.CR = 1/2 and mode = 1) or\n(Beast.CR = 1 and mode = 2) or\n(Beast.CR = 2 and mode = 3))\nand Beast.Type is Beast",
						text = "Creatures are included in the list depending upon the mode that the player is choosing to use for this ability. You could use this in conjuction with the Number of Summons field being dependent upon the mode to make an ability where the player could, for instance, summon 8 CR 1/2 creatures, 4 CR 1 creatures, or 2 CR 2 creatures.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "The creature casting the ability is the main subject. The beast that is being considered is found as an additional field, Beast.",
				symbols = bestiaryFilterHelpSymbols,
			},

		},
	}

    if self.hasReplaceCaster then
        list[#list+1] = gui.Check{
            text = "Replace Caster",
            value = self.replaceCaster,
            minWidth = 300,
            change = function(element)
                self.replaceCaster = element.value
                if element.value and self:try_get("effectCasterSummons", false) then
                    self.effectCasterSummons = false
                    parentPanel:FireEvent("refreshBehavior")
                end
            end,
        }
    end

    --Only a trigger can come from an ongoing effect. Ticking this turns Replace
    --Caster off, and the other way round: the two don't work together.
    local parentAbility = parentPanel.data.parentAbility
    if options.effectCasterSummons and parentAbility ~= nil and parentAbility.typeName == "TriggeredAbility" then
        list[#list+1] = gui.Check{
            text = "Effect's Caster Summons",
            hover = gui.Tooltip("In a trigger on an ongoing effect, the creature that applied the effect is the summoner, not the creature with the effect."),
            value = self:try_get("effectCasterSummons", false),
            minWidth = 300,
            change = function(element)
                self.effectCasterSummons = element.value
                if element.value and self:try_get("replaceCaster", false) then
                    self.replaceCaster = false
                    parentPanel:FireEvent("refreshBehavior")
                end
            end,
        }
    end

	list[#list+1] = gui.Check{
		text = "Caster Chooses Creature Types",
		value = self.casterChoosesCreatures,
        minWidth = 300,
		change = function(element)
			self.casterChoosesCreatures = element.value
		end,
	}

	if not options.haveTargetCreature then
		list[#list+1] = gui.Check{
			text = "Change Creature Choice While Casting",
			value = self.changeCreatureWhileCasting,
	        minWidth = 300,
			change = function(element)
				self.changeCreatureWhileCasting = element.value
			end,
		}
	end

	list[#list+1] = gui.Check{
		text = "All creatures the same",
		value = self.allCreaturesTheSame,
        minWidth = 300,
		change = function(element)
			self.allCreaturesTheSame = element.value
		end,
	}

	list[#list+1] = gui.Check{
		text = "Choose minion squad during casting",
		value = self:try_get("chooseSquad", false),
		minWidth = 300,
		change = function(element)
			self.chooseSquad = element.value
		end,
	}

	list[#list+1] = gui.Check{
		text = "Ignore summoner minion/squad limits",
		value = self:try_get("ignoreSummonerLimits", false),
		minWidth = 300,
		change = function(element)
			self.ignoreSummonerLimits = element.value
		end,
	}

	if options.casterControls then
		--Summon behaviors only (Transform also uses this editor and has no summons to keep).
		list[#list+1] = gui.Check{
			text = "Persist after combat",
			hover = gui.Tooltip("Keep the summons when combat ends."),
			minWidth = 300,
			value = self:try_get("persistAfterCombat", false),
			change = function(element)
				self.persistAfterCombat = element.value
			end,
		}

		list[#list+1] = gui.Check{
			text = "Caster controls summons",
            minWidth = 300,
			value = self.casterControls,
			change = function(element)
				self.casterControls = element.value
			end,
		}

        list[#list+1] = gui.Check{
            text = "Group with caster",
            minWidth = 300,
            value = self.groupInitiativeWithCaster,
            change = function(element)
                self.groupInitiativeWithCaster = element.value
            end,
        }

        list[#list+1] = gui.Check{
            text = "New initiative group (if not grouped)",
            minWidth = 300,
            value = self.newInitiativeGroup,
            change = function(element)
                self.newInitiativeGroup = element.value
            end,
        }

        list[#list+1] = gui.Check{
            text = "Summons Share Surges",
            minWidth = 300,
            value = self.shareSurgesWithSummoner,
            change = function(element)
                self.shareSurgesWithSummoner = element.value
            end,
        }

        list[#list+1] = gui.Check{
            text = "Summons Share Heroic Resource",
            minWidth = 300,
            value = self.shareHeroicResourceWithSummoner,
            change = function(element)
                self.shareHeroicResourceWithSummoner = element.value
            end,
        }
	end

end

----------------------------------------------------------------------------
-- Block Editor block (DMHub Utils/BlockBehaviors.lua): summon a number of one
-- monster, or of creatures a bestiary filter picks (that filter, placement,
-- squads and initiative are kept as saved and edited in the Advanced editor).
-- A summon that replaces its caster or duplicates a creature opens as an
-- Advanced block.
----------------------------------------------------------------------------

--the monster list is built once a few seconds, not each time a word is drawn.
local SUMMON_OPTIONS_SECONDS = 5
--- @type {id: string, text: string}[]|nil
local g_summonOptions = nil
local g_summonOptionsTime = -1

--- The creatures a summon can name: "creatures a filter picks", then every
--- monster that is not hidden, by name. A hidden monster a summon already names
--- is listed too, so it reads by its name.
--- @param value? any the summon's monster
--- @return {id: string, text: string}[]
local function SummonOptions(value)
    local now = dmhub.Time()
    if g_summonOptions == nil or now - g_summonOptionsTime >= SUMMON_OPTIONS_SECONDS then
        g_summonOptions = nil
    end
    local result = g_summonOptions or {}
    if g_summonOptions ~= nil then
        if type(value) == "string" and value ~= "custom" then
            for _, option in ipairs(result) do
                if option.id == value then
                    return result
                end
            end
            local monster = assets.monsters[value]
            local name = nil
            pcall(function() name = monster.properties:try_get("monster_type") end)
            if name ~= nil then
                local withValue = { result[1], { id = value, text = tostring(name) } }
                for i = 2, #result do
                    withValue[#withValue + 1] = result[i]
                end
                return withValue
            end
        end
        return result
    end
    local monsters = {}
    for key, monster in pairs(assets.monsters) do
        local node = assets:GetMonsterNode(key)
        if (node == nil or not node.hidden) and monster and monster.properties then
            local name = monster.properties:try_get("monster_type")
            if name ~= nil then
                monsters[#monsters + 1] = { id = key, text = tostring(name) }
            end
        end
    end
    table.sort(monsters, function(first, second) return first.text < second.text end)
    table.insert(monsters, 1, { id = "custom", text = "creatures a bestiary filter picks" })
    g_summonOptions = monsters
    g_summonOptionsTime = now
    return SummonOptions(value)
end

Block.RegisterBehaviorBlock{
    id = "ability.summon",
    family = "step",
    group = "areas",
    label = "Summon",
    desc = "Brings new creatures onto the map, either a set monster or a choice from a filtered bestiary list.",
    sentence = { "Summon ", { slot = "count" }, " ", { slot = "creature" } },
    slots = {
        count = { kind = "formula", default = "1", options = {} },
        creature = { kind = "choice", default = "custom", search = true, options = SummonOptions },
    },
    fits = { "step" },
    order = 61,
    claims = { "ActivatedAbilitySummonBehavior" },
    accept = function(behavior)
        local count = Block.FieldValue(behavior, "numSummons")
        return not Block.FieldValue(behavior, "replaceCaster") and not Block.FieldValue(behavior, "duplicateMode")
            and (type(count) == "string" or type(count) == "number")
    end,
    fields = {
        count = {
            read = function(behavior)
                local count = Block.FieldValue(behavior, "numSummons")
                return count ~= nil and tostring(count) or "1"
            end,
            write = function(behavior, value)
                behavior.numSummons = tostring(value)
            end,
        },
        creature = { field = "monsterType", default = "custom" },
    },
}
