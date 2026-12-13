local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityRemoveCreatureBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityRemoveCreatureBehavior
--- @field summary string Short label shown in behavior lists.
--- @field dropsLoot boolean If true, the removed creature drops its loot.
--- @field leavesCorpse boolean If true, a corpse object is left behind.
--- @field waitForAbilitiesToFinish boolean If true, waits for other ability animations to complete before removing.
--- @field waitForTriggers boolean If true, waits for any pending triggered abilities on the target (both UI trigger prompts and executing trigger-ability coroutines) to finish before removing.
ActivatedAbilityRemoveCreatureBehavior = RegisterGameType("ActivatedAbilityRemoveCreatureBehavior", "ActivatedAbilityBehavior")

ActivatedAbility.RegisterType
{
	id = 'remove_creature',
	text = 'Remove Creature',
	createBehavior = function()
		return ActivatedAbilityRemoveCreatureBehavior.new{
		}
	end
}

ActivatedAbilityRemoveCreatureBehavior.summary = 'Remove Creatures'
ActivatedAbilityRemoveCreatureBehavior.dropsLoot = false
ActivatedAbilityRemoveCreatureBehavior.leavesCorpse = false
ActivatedAbilityRemoveCreatureBehavior.waitForAbilitiesToFinish = true
ActivatedAbilityRemoveCreatureBehavior.waitForTriggers = false

function ActivatedAbilityRemoveCreatureBehavior:SummarizeBehavior(ability, creatureLookup)
	return "Remove Creatures"
end

function ActivatedAbilityRemoveCreatureBehavior:DropLoot(token, newObj)
	local objects = assets:GetObjectsWithKeyword("corpse")

	if #objects == 0 then
		return newObj
	end

	local inventory = DeepCopy(token.properties:try_get("inventory", {}))


	--Draw Steel keeps real treasure in the leveled and trinket slots, so only
	--those drop -- the hands are mostly torches. Walking slots rather than item
	--categories also picks up artifacts, which share the leveled slots.
	for slotid,itemid in pairs(token.properties:Equipment()) do
		local slotInfo = creature.EquipmentSlots[slotid]
		if slotInfo ~= nil and (slotInfo.leveled or slotInfo.trinket) then
			local entry = inventory[itemid]
			if entry == nil then
				entry = { quantity = 0 }
				inventory[itemid] = entry
			end

			entry.quantity = (entry.quantity or 0) + 1
		end
	end

	local haveItems = false
	for _,itemid in pairs(inventory) do
		haveItems = true
		break
	end

	if haveItems == false then
		for k,v in pairs(token.properties:try_get("currency", {})) do
			if v ~= nil and v > 0 then
				haveItems = true
				break
			end
		end
	end

	if haveItems == false then
		return newObj
	end



	local floor = game.GetFloor(token.floorid)
	-- The token being removed is on the current map, so its floor exists.
	---@cast floor -nil

    if newObj == nil then
        newObj = floor:CreateLocalObjectFromBlueprint{
            assetid = objects[1].id,
        }

        newObj.scale = newObj.scale * token.radiusInTiles * 2
        newObj.x = token.pos.x
        newObj.y = token.pos.y
    end

    local appearanceComponent = newObj:GetComponent("Appearance")
    if appearanceComponent ~= nil then
        appearanceComponent:SetProperty("imageNumber", 1)
    end


	local loot = {
		["@class"] = "ObjectComponentLoot",
		destroyOnEmpty = false,
		instantLoot = false,
		locked = false,
		properties = {
			__typeName = "loot",
			inventory = inventory,
			currency = DeepCopy(token.properties:try_get("currency", {}))
		}
	}

	newObj:AddComponentFromJson("LOOT", loot)

    return newObj
end

local g_damageTypeToDescription = {
    acid = {"dissolved", "melted", "corroded"},
    cold = {"frozen"},
    corruption = {"rotted away", "withered", "consumed", "defiled"},
    fire = {"incinerated", "reduced to ashes", "immolated", "burned to a crisp"},
    holy = {"smitten", "purified", "cleansed in holy light", "struck down"},
    lightning = {"electrocuted", "struck down", "fried"},
    poison = {"poisoned", "envenomed"},
    psychic = {"mentally obliterated", "mind-shattered"},
    sonic = {"pulverized"},
    untyped = {"slain", "cut down", "felled", "killed"},
    collide = {"crushed", "smashed"},
    fall = {"forced over an edge", "thrown to their death", "hurled to their death"}
}

function ActivatedAbilityRemoveCreatureBehavior:LeaveCorpse(token, newObj)
    local objects = assets:GetObjectsWithKeyword("corpse")

    if #objects == 0 then
        return newObj
    end

    local floor = game.GetFloor(token.floorid)
    if floor == nil then
        return newObj
    end

    if newObj == nil then
        newObj = floor:CreateLocalObjectFromBlueprint{
            assetid = objects[1].id,
        }

        newObj.scale = newObj.scale * token.radiusInTiles * 2
        newObj.x = token.pos.x
        newObj.y = token.pos.y
    end


    --what the corpse's blood needs (BloodSpatter.EmitCorpse), captured now
    --because the dead creature may change or be gone by the time a client
    --sees the corpse: how big it was, what it bled, and how far past dead the
    --killing blow took it (stamina below zero = a messier death).
    local props = token.properties
    local overkill = 0
    local damageType = nil
    if props ~= nil then
        overkill = math.max(0, (props.damage_taken or 0) - props:MaxHitpoints())
        local lastType = props:try_get("_tmp_lastdamagetype")
        if lastType ~= nil then
            damageType = string.lower(tostring(lastType))
        end
    end

    newObj:AddComponentFromJson("CORPSE", {
        ["@class"] = "ObjectComponentCorpse",
        properties = {
            __typeName = "CorpseComponent",
            charid = token.charid,
            bloodColor = (props ~= nil and BloodSpatter ~= nil) and BloodSpatter.GetColorId(props) or nil,
            bloodRadius = token.radiusInTiles,
            overkill = overkill,
            damageType = damageType,
        }
    })

    local message = creature.GetTokenDescription(token)

    if message ~= nil and message ~= "(unknown token)" then
        local q = dmhub.initiativeQueue
        local round = nil
        if q ~= nil and (not q.hidden) then
            round = q.round
        end

        local damageType = token.properties:try_get("_tmp_lastdamagetype", nil)
        local damageOptions = g_damageTypeToDescription[damageType or "untyped"] or g_damageTypeToDescription.untyped
        local damageDescription = damageOptions[math.random(1, #damageOptions)]

        message = string.format("%s, %s", message, damageDescription)

        local attackerName = nil
        local attacker = token.properties:try_get("_tmp_lastattacker", nil)
        print("ATTACKER:: LAST =", attacker, damageType)
        if attacker ~= nil then
            if type(attacker) == "function" then
                attacker = attacker("self")
            end
            local attackerToken = dmhub.LookupToken(attacker)
            print("ATTACKER:: LOOKUP =", attackerToken ~= nil, attackerToken ~= nil and attackerToken.valid)
            if attackerToken ~= nil and attackerToken.valid then
                print("ATTACKER:: NAME =", attackerToken.name)
                attackerName = attackerToken.name
            end
        end

        if attackerName ~= nil then
            message = string.format("%s by %s", message, attackerName)
        end

        if round ~= nil then
            message = string.format("%s on round %d", message, round)
        end


        newObj:AddComponentFromJson("MESSAGE", {
            ["@class"] = "ObjectComponentHoverText",
            text = message,
        })
        
    end

    return newObj
end

function ActivatedAbilityRemoveCreatureBehavior:Cast(ability, casterToken, targets, options)
    local charids = {}
    local removedInitiativeIds = {}

    --Re-evaluates filterTarget against the target's current state. The waits
    --below can last many seconds, and the target may stop matching during them
    --(e.g. a hero spends hero tokens on Recovery on Death and is no longer dead).
    local function stillPassesFilter(target, i)
        local filterTarget = trim(self.filterTarget)
        if filterTarget == "" then
            return true
        end
        local symbols = table.shallow_copy(options.symbols or {})
        symbols.target = target.token.properties
        symbols.caster = casterToken.properties
        symbols.targetnumber = i
        symbols.numberoftargets = #targets
        return GoblinScriptTrue(ExecuteGoblinScript(filterTarget, target.token.properties:LookupSymbol(symbols), 1, "Filter remove creature"))
    end

    for i,target in ipairs(targets) do

        --A target can be destroyed/despawned before we get here (e.g. by an earlier
        --target in this same loop, or another concurrent cast): the token reference
        --survives but .valid is false and .properties is nil. Require live properties
        --before dereferencing them below -- same guard this function already applies
        --after the wait loop (see the .valid / .properties check further down).
        local targetPasses = target.token ~= nil and target.token.valid and target.token.properties ~= nil
        if targetPasses and self.waitForAbilitiesToFinish then
            --Minions deliberately do NOT wait on unrelated casts: their death is
            --confirmed by clicking the skull, usually while the killing cast is
            --still resolving, and making the corpse wait for that would feel
            --broken. They must still not vanish while they are themselves the
            --CASTER of a live cast, though: abilities that invoke off the struck
            --target run with the target as caster (e.g. the Censor's "Your Allies
            --Cannot Save You!", where each enemy adjacent to the minion is pushed
            --away FROM the minion). Despawning mid-prompt strands that cast --
            --ActivatedAbilityDrawSteelCommandBehavior:Cast breaks out of its
            --"prompt for the next target" loop as soon as it sees a gone caster,
            --so the remaining pushes are silently dropped. Same 120s backstop as
            --the general wait below so a stuck cast can't park the corpse forever.
            local minion = target.token.properties.minion
            --- Only `activity` is used here: CountActiveCasts skips casts marked "reaping".
            ---@class AbilityRemoveCreatureCastInfo
            ---@field activity string|nil
            ---@field waitsForAllCasts boolean|nil

            ---@type AbilityRemoveCreatureCastInfo
            local castInfo = ActivatedAbility.CurrentCastInfo() or {}
            castInfo.activity = "reaping"

            local startTime = dmhub.Time()

            if minion then
                --Also wait for the minion's own triggers still queued behind other casts
                --(Necrotic Rupture on 0 Stamina while a hero's roll is open): a trigger
                --whose creature is gone by the time it runs is silently dropped.
                local selfCo = coroutine.running()
                while dmhub.Time() < startTime + 120
                    and target.token.valid and target.token.properties ~= nil
                    and (ActivatedAbility.TokenHasOtherActiveCasts(target.token)
                        or ActivatedAbility.HasDeferredCastFor(target.token, selfCo)) do
                    coroutine.yield(0.1)
                end
            else
                --This waits on every other cast, so none may wait on it in turn: an
                --invoke queued behind it (ActivatedAbility.HasCoroutinesNotInSnapshot)
                --would never start, and this would sit out the full 120s (3DPN6VF2).
                castInfo.waitsForAllCasts = true
                --Nor may it wait on another removal that has moved on to awaiting its
                --target's triggers: that one waits on a Recovery on Death queued behind
                --this cast, so the two deadlocked until the 30s stall watchdog fired.
                local ignored = {reaping = true, [ActivatedAbility.AWAITING_TRIGGERS_ACTIVITY] = true}
                local selfCo = coroutine.running()
                while dmhub.Time() < startTime + 120 and (ActivatedAbility.CountActiveCasts(ignored) > 0
                    or (target.token.valid and ActivatedAbility.HasDeferredCastFor(target.token, selfCo))) do
                    coroutine.yield(0.1)
                end

                if dmhub.Time() > startTime + 0.5 then
                    --wait a little longer just to clear up any forced moves/etc
                    coroutine.yield(0.5)
                end
            end

            castInfo.activity = nil
            castInfo.waitsForAllCasts = nil

            --guard against token being destroyed/despawned during the coroutine yield.
            if not target.token.valid or target.token.properties == nil then
                targetPasses = false
            end

            --make sure we still pass the filter.
            if targetPasses then
                targetPasses = stillPassesFilter(target, i)
            end
        end

        --Wait for any pending triggered abilities on the target to finish
        --Signals:
        --  hasPrompt = target has entries in availableTriggers (UI prompt
        --              queue for non-mandatory TriggeredAbilities).
        --  hasCast   = target has a CastCoroutine running (ability is
        --              actively executing on/by the target).
        if targetPasses and self.waitForTriggers and target.token.valid and target.token.properties ~= nil then
            local idleRequired = 0.3
            local waitStart = dmhub.Time()
            local waitDeadline = waitStart + 45
            local idleSince = nil

            --An accepted trigger (Recovery on Death) does not start its cast until
            --every running cast finishes -- and this cast is one of them. Mark this
            --cast as only waiting, so those triggers start now, and release any that
            --were queued behind it before the wait began.
            --- @type {activity: string|nil}|nil
            local castInfo = ActivatedAbility.CurrentCastInfo()
            local priorActivity = castInfo ~= nil and castInfo.activity or nil
            if castInfo ~= nil then
                castInfo.activity = ActivatedAbility.AWAITING_TRIGGERS_ACTIVITY
                ActivatedAbility.FlushCastCompleteActionsSoon()
            end

            while dmhub.Time() < waitDeadline do
                if not target.token.valid or target.token.properties == nil then
                    break
                end
                --Hostile prompts (e.g. pending Bleeding damage) never age out,
                --so they must not hold the removal open; only ordinary prompts
                --(which resolve within the trigger window) are waited on.
                local hasPrompt = false
                for _,pendingTrigger in pairs(target.token.properties:GetAvailableTriggers() or {}) do
                    if not pendingTrigger.hostile then
                        hasPrompt = true
                        break
                    end
                end
                --An accepted trigger still queued to start counts as a cast in flight.
                local hasCast = ActivatedAbility.TokenHasOtherActiveCasts(target.token)
                    or ActivatedAbility.HasDeferredCastFor(target.token)
                if (not hasPrompt) and (not hasCast) then
                    idleSince = idleSince or dmhub.Time()
                    if dmhub.Time() - idleSince >= idleRequired then
                        break
                    end
                else
                    idleSince = nil
                end
                coroutine.yield(0.1)
            end

            if castInfo ~= nil then
                castInfo.activity = priorActivity
            end

            --re-validate after the wait. The prompts waited on here can undo
            --the death itself (Recovery on Death, report BGGJ7TH2), so the
            --filter must be checked again, not just the token.
            if not target.token.valid or target.token.properties == nil then
                targetPasses = false
            else
                targetPasses = stillPassesFilter(target, i)
            end
        end

        if targetPasses then
            --Remember whose turn this creature was on before it leaves the map,
            --so an entry emptied by this removal can be closed out below.
            local initiativeid = InitiativeQueue.GetInitiativeId(target.token)
            if initiativeid ~= nil then
                removedInitiativeIds[initiativeid] = true
            end

            local corpse = nil
            if self.leavesCorpse then
                corpse = self:LeaveCorpse(target.token, corpse)
            end

            if self.dropsLoot then
                corpse = self:DropLoot(target.token, corpse)
            end

            if corpse ~= nil then
                corpse:Upload()
            end

            if target.token.properties:IsMonster() then
                target.token.despawned = true
            else
                --Never hard-delete a player's hero: game.DeleteCharacters
                --bypasses the engine's despawn-instead-of-delete guard for
                --owned characters (GameLua passes deletePlayerChars=true), so
                --a hero fed through it loses its character record entirely. A
                --hero can end up targeted here via cast target-list bugs
                --(report H5EEEYHX: cancelling Explosive Parade's summon step
                --left the self-targeted caster in the list). Owned,
                --non-summoned heroes despawn instead, mirroring the engine
                --guard; summons (summonerid set) still delete as before.
                local ownerId = target.token.ownerId or ""
                local summonerid = target.token.summonerid or ""
                if ownerId ~= "" and summonerid == "" then
                    target.token.despawned = true
                else
                    charids[#charids+1] = target.token.charid
                end
            end
        end

    end

    if #charids > 0 then
        game.DeleteCharacters(charids)
    end
    ability:CommitToPaying(casterToken, options)

    ActivatedAbilityRemoveCreatureBehavior.EndTurnIfEntryEmptied(removedInitiativeIds)
end

--If a removal just emptied the initiative entry whose turn it is, end that
--turn. A creature that is no longer on the map can't act, and nobody controls
--it, so without this the End Turn button vanishes for everyone but a Director
--and the combat sits on "Hero Turn" with no way to proceed -- seen when a hero
--died on their own turn and the Hero Death rule removed them. Runs on the one
--client that executed the removal (the rule is mandatory:local), so exactly
--one client advances. Deferred a beat so the engine's token list has dropped
--the despawned/deleted tokens before the entry is re-resolved, and re-checked
--against the live queue in case the turn already moved on (e.g. the Monster
--AI advancing after its own monster fell).

--- Game-system hook: true while something must happen before the emptied turn
--- may end. Draw Steel sets it to "a hero still holds a critical hit's extra
--- main action", which lasts only until this turn ends (EQ8KSCYK).
--- @return boolean
function ActivatedAbilityRemoveCreatureBehavior.HoldTurnEnd()
    return false
end

--While HoldTurnEnd holds, the check repeats every HOLD_POLL_SECONDS, for at
--most HOLD_LIMIT_SECONDS. Once it lets go, HOLD_RELEASE_SECONDS gives the
--Monster AI (which waits on the same thing) the first chance to end the turn.
local HOLD_POLL_SECONDS = 0.5
local HOLD_LIMIT_SECONDS = 600
local HOLD_RELEASE_SECONDS = 1.5

--- @param removedInitiativeIds table<string, boolean>
--- @param hold? {since: number, released: boolean} set when re-checking after a hold
function ActivatedAbilityRemoveCreatureBehavior.EndTurnIfEntryEmptied(removedInitiativeIds, hold)
    if next(removedInitiativeIds) == nil then
        return
    end

    local delay = 0.2
    if hold ~= nil then
        delay = hold.released and HOLD_RELEASE_SECONDS or HOLD_POLL_SECONDS
    end

    dmhub.Schedule(delay, function()
        if mod.unloaded then
            return
        end
        local q = dmhub.initiativeQueue
        if q == nil or q.hidden or q:ChoosingTurn() then
            return
        end

        local currentid = q:CurrentInitiativeId()
        if currentid == nil or not removedInitiativeIds[currentid] then
            return
        end

        local remaining = InitiativeQueue.GetTokensForInitiativeId(currentid)
        for _, tok in ipairs(remaining) do
            if tok.valid and not tok.despawned then
                return
            end
        end

        if GameHud.instance == nil then
            return
        end

        if hold == nil or not hold.released then
            local now = dmhub.Time()
            local since = hold ~= nil and hold.since or now
            if ActivatedAbilityRemoveCreatureBehavior.HoldTurnEnd() and now - since < HOLD_LIMIT_SECONDS then
                if hold == nil then
                    print("RemoveCreature: initiative entry", currentid, "emptied on its own turn; holding the turn end")
                end
                ActivatedAbilityRemoveCreatureBehavior.EndTurnIfEntryEmptied(removedInitiativeIds, {since = since, released = false})
                return
            end
            if hold ~= nil then
                ActivatedAbilityRemoveCreatureBehavior.EndTurnIfEntryEmptied(removedInitiativeIds, {since = since, released = true})
                return
            end
        end

        print("RemoveCreature: initiative entry", currentid, "emptied on its own turn; ending the turn")
        GameHud.instance:NextInitiative(function()
            dmhub:UploadInitiativeQueue()
        end)
    end)
end

--Deleting a creature by hand (the Director's Delete key or the token context
--menu) goes through the engine's DeleteCharacters, which calls OnDelete -- or
--OnDespawn, for a player's hero -- on the deleting client just before the
--token leaves. Route those through the check above so deleting the creature
--whose turn it is ends that turn instead of stranding the initiative queue.
--One delete can remove several creatures in a row, so their ids are batched
--into a single check.
local g_pendingRemovedInitiativeIds = nil

local function NoteCreatureLeavingMap(creatureProps)
    local initiativeid = InitiativeQueue.GetInitiativeId(dmhub.LookupToken(creatureProps))
    if initiativeid == nil then
        return
    end

    local ids = g_pendingRemovedInitiativeIds
    if ids == nil then
        ids = {}
        g_pendingRemovedInitiativeIds = ids
        dmhub.Schedule(0.01, function()
            g_pendingRemovedInitiativeIds = nil
            if mod.unloaded then
                return
            end
            ActivatedAbilityRemoveCreatureBehavior.EndTurnIfEntryEmptied(ids)
        end)
    end
    ids[initiativeid] = true
end

--Aura.lua (loaded earlier in this mod) defines OnDelete; chain onto it.
local g_baseOnDelete = creature.OnDelete
function creature:OnDelete()
    g_baseOnDelete(self)
    NoteCreatureLeavingMap(self)
end

function creature:OnDespawn()
    NoteCreatureLeavingMap(self)
end



function ActivatedAbilityRemoveCreatureBehavior:EditorItems(parentPanel)
	local result = {}
	self:ApplyToEditor(parentPanel, result)
	self:FilterEditor(parentPanel, result)

	result[#result+1] = gui.Check{
		text = "Drops Loot",
		value = self.dropsLoot,
		change = function(element)
			self.dropsLoot = element.value
		end,
	}

    result[#result+1] = gui.Check{
        text = "Leaves Corpse Object",
        value = self.leavesCorpse,
        change = function(element) 
            self.leavesCorpse = element.value
        end,
    }

    result[#result+1] = gui.Check{
        text = "Wait for Abilities to Finish",
        value = self.waitForAbilitiesToFinish,
        change = function(element)
            self.waitForAbilitiesToFinish = element.value
        end,
    }

    result[#result+1] = gui.Check{
        text = "Wait for Triggers",
        value = self.waitForTriggers,
        change = function(element)
            self.waitForTriggers = element.value
        end,
    }

	return result
end

--- @class CorpseComponent: GameType
--- @field new fun(o?: table): CorpseComponent
--- @field charid string The dead creature's character id.
--- @field bloodColor nil|string What the creature bled when it died: a BloodSpatter.colors id (nil = red; corpses left before this field existed).
--- @field bloodRadius nil|number The dead creature's token radius in tiles (nil = medium).
--- @field overkill nil|number How far below zero the creature's stamina was when it died (nil = 0).
--- @field damageType nil|string The damage type of the killing blow, lowercase (nil = untyped or unknown): picks the marks the corpse lies in (BloodSpatter.damageEffects).
--- @field charred nil|boolean Older corpses only: true meant a fire kill (now damageType = "fire").
CorpseComponent = RegisterGameType("CorpseComponent")

CorpseComponent.charid = "none"

--Engine hooks (ObjectComponentCorpse): every client hears when a corpse object
--appears here, moves, and goes away, and keeps its blood in step. Client-local:
--the blood is drawn from the fields above, seeded from the object id, so every
--client draws the same.
--- @param obj LuaObjectInstance
function CorpseComponent:OnAppear(obj)
    if BloodSpatter ~= nil then
        BloodSpatter.EmitCorpse(self, obj)
    end
end

--- @param obj LuaObjectInstance
function CorpseComponent:OnMoved(obj)
    if BloodSpatter ~= nil then
        BloodSpatter.ClearCorpse(obj)
        BloodSpatter.EmitCorpse(self, obj)
    end
end

--- @param obj LuaObjectInstance
function CorpseComponent:OnDisappear(obj)
    if BloodSpatter ~= nil then
        BloodSpatter.ClearCorpse(obj)
    end
end

-- Diagnostic logger used by both the kill (LeaveCorpse path) and the revive
-- (Respawn). Tagged "[CORPSE_REVIVE]" so it's easy to grep out of the logs
-- on either client. Snapshots the fields that matter for the desync where
-- some monsters (Essence of Change, an Elite Mount) revive locally on the
-- DM but never re-appear on player clients despite the corpse-delete arriving.
local function _dumpCorpseTokenState(tag, charid, token)
    if token == nil then
        print(string.format("[CORPSE_REVIVE] %s charid=%s token=NIL", tostring(tag), tostring(charid)))
        return
    end
    local props = token.properties
    local mtype = props and props:try_get("monster_type") or "(non-monster)"
    local locInfo = token.locInfo
    local mountedOn = locInfo and locInfo.mountedOn or ""
    local mountedOnObject = locInfo and locInfo.mountedOnObject or ""
    local mapid = locInfo and locInfo.mapid or "(nil)"
    local mountedByCount = 0
    if token.mountedBy ~= nil then
        for _ in pairs(token.mountedBy) do mountedByCount = mountedByCount + 1 end
    end
    local x, y, fi = "?", "?", "?"
    if token.loc ~= nil then x = token.loc.x; y = token.loc.y; fi = token.loc.floorIndex end
    print(string.format(
        "[CORPSE_REVIVE] %s charid=%s name=%s monster=%s despawned=%s inactive=%s mapid=%s loc=%s,%s,%s mountedOn=%s mountedOnObject=%s mountedByCount=%d valid=%s",
        tostring(tag), tostring(charid), tostring(token.name), tostring(mtype),
        tostring(token.despawned), tostring(token.invisibleToPlayers), tostring(mapid),
        tostring(x), tostring(y), tostring(fi),
        tostring(mountedOn), tostring(mountedOnObject), mountedByCount,
        tostring(token.valid)))
end

function CorpseComponent:Respawn(obj)
    print(string.format("[CORPSE_REVIVE] Respawn invoked: corpseObjid=%s storedCharid=%s",
        tostring(obj and obj.id), tostring(self.charid)))
    local token = dmhub.GetCharacterById(self.charid)
    _dumpCorpseTokenState("BEFORE", self.charid, token)
    if token ~= nil then
        -- Order matters here. We must clear `despawned` BEFORE any
        -- ChangeLocation, not after.
        --
        -- ChangeLocation routes through GameController.SummonTokens, which
        -- (a) locally sets charInfo.locInfo.despawned = false on the
        -- caller and (b) ships a single PATCH of the entire locInfo
        -- object. LocationInfo.despawned is tagged
        -- [NoSerializeValue(false)], so the serialized patch OMITS the
        -- field, and PatchObject's class-merge path on the receiver
        -- preserves the receiver's existing `despawned = true` (set at
        -- kill time). Worse, by the time we then try to set
        -- `token.despawned = false` here, the setter sees the local copy
        -- already false (mutated by SummonTokens) and short-circuits the
        -- upload entirely -- so the despawn=false PUT is never sent and
        -- player clients leave the token hidden.
        --
        -- Writing despawned=false first guarantees the leaf PUT to
        -- /locInfo/despawned goes through (the setter's diff check sees a
        -- real change), and the subsequent SummonTokens PATCH lands on a
        -- receiver whose `despawned` is already false -- the merge then
        -- correctly preserves it.
        --
        -- Affects size>=2 tokens (mounts): for size 1 the corpse position
        -- equals token.loc and ChangeLocation is skipped, so the explicit
        -- setter call has always carried the despawn=false write. Mounts
        -- like the Essence of Change tripped this because the corpse is
        -- at the visual centre (token.pos), not the anchor (token.loc).
        print("[CORPSE_REVIVE] writing token.despawned = false (pre-move)")
        token.despawned = false

        if obj ~= nil then
            local x = round(obj.x)
            local y = round(obj.y)
            if token.loc.x ~= x or token.loc.y ~= y then
                print(string.format("[CORPSE_REVIVE] ChangeLocation -> %d,%d floor %d (was %s,%s,%s)",
                    x, y, obj.floorIndex,
                    tostring(token.loc.x), tostring(token.loc.y), tostring(token.loc.floor)))
                token:ChangeLocation(core.Loc{x = x, y = y, floorIndex = obj.floorIndex}:WithGroundLevelAltitude())
            else
                print("[CORPSE_REVIVE] ChangeLocation skipped (same x,y)")
            end
        end
        _dumpCorpseTokenState("AFTER", self.charid, token)
    else
        print("[CORPSE_REVIVE] WARNING: no token resolved for corpse charid -- nothing to revive")
    end
end

function CorpseComponent:DeadCreatureToken()

    local result = dmhub.GetCharacterById(self.charid)
    print("Dead::", self.charid, result)
    return result
end