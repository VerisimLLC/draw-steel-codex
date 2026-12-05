local mod = dmhub.GetModLoading()

--The riders of `mount` that sit in a locked saddle and that the user controls. Grabbing a
--locked rider drags its mount instead, and the engine reports neither the selection nor the
--hover as the rider, so we can't tell which one the player reached for: any drag of a mount
--with locked riders gets the reminder.
function GameHud.LockedRidersOf(mount)
    local result = {}
    if mount == nil or not mount.valid then
        return result
    end

    for _,rider in ipairs(mount.riders or {}) do
        if rider.valid and (not rider.saddleUnlocked) and rider.canControl then
            result[#result+1] = rider
        end
    end
    return result
end

--Shows a keybinding string ("alt+up") as "Alt + <up arrow>": the final "up"/"down" key
--becomes an arrow glyph. Returns nil when nothing is bound. \u escapes keep this file ASCII.
local g_arrowGlyphs = { up = "\u{2191}", down = "\u{2193}" }
local function PrettyKeystroke(keystroke)
	if keystroke == nil or keystroke == "" then
		return nil
	end
	local parts = {}
	for part in string.gmatch(keystroke, "[^+]+") do
		parts[#parts+1] = g_arrowGlyphs[part] or (string.upper(string.sub(part, 1, 1)) .. string.sub(part, 2))
	end
	return table.concat(parts, " + ")
end

--- Which capability lets this creature move vertically right now: "fly", "climb", "swim",
--- "burrow" or "cling" (let go of a ceiling), or nil if none does. When several apply, the
--- creature's current movement mode wins, since that is what the keys will use; otherwise
--- fly, then climb, then burrow.
--- @param token CharacterToken
--- @return string|nil
function GameHud.VerticalMovementSource(token)
	local creature = token.properties
	if creature == nil then
		return nil
	end

	local moveType = creature:CurrentMoveType()
	if creature:IsClingingToCeiling() then
		return "cling"
	elseif moveType == "swim" then
		return "swim"
	elseif moveType == "fly" and creature:CanFlyVertically() then
		return "fly"
	elseif moveType == "climb" and token.canCurrentlyClimb then
		return "climb"
	elseif moveType == "burrow" and creature:CanBurrow() then
		return "burrow"
	elseif creature:CanFlyVertically() then
		return "fly"
	elseif token.canCurrentlyClimb then
		return "climb"
	elseif creature:CanBurrow() then
		return "burrow"
	end
	return nil
end

--- The Codex Callout telling a creature which keys move it up or down, led by what gives it
--- that ability ("Climb: ..."), or nil when it cannot move vertically right now. Sources: a
--- fly speed that allows vertical flight, climbing (only at a climbable surface), swimming in
--- water, a burrow speed, and clinging to a ceiling.
--- @param token CharacterToken the token being dragged
--- @param path table the engine's movement path
--- @return string|nil
function GameHud.VerticalMovementCallout(token, path)
	if token.properties == nil or path.forced or path.teleport then
		return nil
	end

	local source = GameHud.VerticalMovementSource(token)
	local up = PrettyKeystroke(dmhub.GetCommandBinding("flyup"))
	local down = PrettyKeystroke(dmhub.GetCommandBinding("flydown"))
	if source == nil or up == nil or down == nil then
		return nil
	end
	return UIText.T("movement.callout.hold_to_move_vertically", {
		source = UIText.T("movement.callout.vertical_source." .. source),
		up = up,
		down = down,
	})
end

--functions called by dmhud to indicate that a token is moving or has finished moving.
function GameHud.TokenMoving(self, token, path)

	--The token being drag-moved (cleared by FinishTokenMoving), for the
	--flight wheel input hint. Not a forced (alt) or teleport (ctrl) drag:
	--those use the wheel for their own altitude.
	GameHud.dragMovingToken = cond(path.forced or path.teleport, nil, token)

	local diagonals = dmhub.GetSettingValue("truediagonals") and math.floor(path.numDiagonals/2) or 0

	local distance = path.numSteps + diagonals
	distance = distance * dmhub.unitsPerSquare

    local forcedText = ""

    if path.forced then
        forcedText = "Forced "
    end

    local statusText = ""

    --How-to-use-the-Codex notes, drawn as boxed callouts under the tooltip text.
    local codexCallouts = {}

    --No legal route exists, so the engine's flat fallback route is what we're being handed
    --(see the longer note on the "No path found" line below). Its step count, elevation
    --delta and terrain breakdown are all fiction -- a wall the creature cannot climb reads
    --as a one-square step -- so suppress the entire movement-cost line rather than quote
    --numbers that make no sense. What survives is the creature's speed, the hazards, and
    --the "No path found" advisory.
    local noPath = (not path.valid) and (not path.teleport) and (not path.forced)

	local text = ""
    local altitudeDelta = path.destination.altitude - path.origin.altitude

    if not noPath then
        text = string.format(tr('%sMovement: %s %s'), forcedText, MeasurementSystem.NativeToDisplayString(distance), string.lower(MeasurementSystem.UnitName()))

        if altitudeDelta < 0 then
            text = string.format(tr("%s (%d elevation)"), text, round(altitudeDelta))
        elseif altitudeDelta > 0 then
            text = string.format(tr("%s (+%d elevation)"), text, round(altitudeDelta))
        end
    end

    --Predicted collision/fall damage numbers, forwarded to the movement
    --cross-section diagram (movingPathDamages below) so it draws the same red
    --"-N" annotations the forced-move targeting labels show on the map.
    local diagramCollisionDamage = nil
    local diagramFallDamage = nil

    if path.forced then
        if path.collisionSpeed > 0 then
            local collideCreatures = path:GetCreaturesCollidingWith(token)
            local collideObjects = path:GetObjectsCollidingWith(token)

            if collideCreatures == nil or #collideCreatures == 0 then
                text = string.format(tr("%s\n<color=#ff0000>Pushing %d tiles into an object, inflicting %d damage.</color>"), text, path.forcedMovementTotalDistance, path.collisionSpeed+2)
                diagramCollisionDamage = path.collisionSpeed + 2
            else
                text = string.format(tr("%s\n<color=#ff0000>Pushing %d tiles, inflicting %d damage.</color>"), text, path.forcedMovementTotalDistance, path.collisionSpeed)
                diagramCollisionDamage = path.collisionSpeed
            end
        end

        if token.properties:Stability() > 0 then
            text = string.format(tr("%s\nNote: This creature has <b>%d stability</b>"), text, token.properties:Stability())
        end
    end

	local walkAndSwim = false

	--All of these are ";"-suffixes on the movement-cost line, and all read off the same
	--fallback route, so they go away with it.
	if token.properties ~= nil and not path.forced and not noPath then
		if path.mount then
			text = string.format(tr("%s\nMounting or dismounting takes half of movement for the round."), text)
		end

		local moveType = token.properties:CurrentMoveType()
		if moveType == "walk" or moveType == "swim" then

			local waterSteps = math.floor(path.waterSteps) * dmhub.unitsPerSquare
			if waterSteps > 0 and waterSteps < distance then
				text = string.format(tr("%s; swim %s %s"), text, MeasurementSystem.NativeToDisplayString(waterSteps), string.lower(MeasurementSystem.UnitName()))
				walkAndSwim = true
			end

			local difficultDistance = math.floor(path.difficultSteps) * dmhub.unitsPerSquare
			if difficultDistance == distance and distance > 0 then
				text = string.format(tr("%s; all in difficult terrain"), text)
			elseif difficultDistance > 0 then
				text = string.format(tr("%s; %s %s in difficult terrain"), text, MeasurementSystem.NativeToDisplayString(difficultDistance), string.lower(MeasurementSystem.UnitName()))
			end

			local fastSteps = 0
			for i=1,path.numSteps do
				for _,flag in ipairs(path:GetStepFlags(i) or {}) do
					if flag == "Fast" then
						fastSteps = fastSteps + 1
					end
				end
			end
			if fastSteps > 0 then
				text = string.format(tr("%s; %s %s in fast terrain"), text, MeasurementSystem.NativeToDisplayString(fastSteps*dmhub.unitsPerSquare), string.lower(MeasurementSystem.UnitName()))
			end

            --Skipped when the creature can't shift at all: the "You cannot shift currently"
            --line further down already says so.
            if difficultDistance > 0 and path.shifting and token.properties:ShiftBlockedReason() == nil then
                local canNavigate = token.properties:CanNavigateDifficultTerrain{shifting = true}
                if not canNavigate then
                    statusText = statusText .. "\n" .. tr("<color=#ff0000>Cannot shift through difficult terrain</color>")
                else
                    local modifications = token.properties:DescribeModificationsToNamedCustomAttribute("Can Shift In Difficult Terrain")
                    local reason = nil
                    for _,mod in ipairs(modifications) do
                        reason = mod.key
                    end
                    if reason ~= nil then
                        statusText = statusText .. "\n" .. tr("<color=#00ff00>" .. reason .. " allows shifting through difficult terrain</color>")
                    else
                        statusText = statusText .. "\n" .. tr("<color=#00ff00>Can shift through difficult terrain</color>")
                    end
                end
            end

			local squeezeDistance = math.floor(path.squeezeSteps) * dmhub.unitsPerSquare
			if squeezeDistance == distance and distance > 0 then
				text = string.format(tr("%s; squeezing through a tight space"), text)
			elseif squeezeDistance > 0 then
				text = string.format(tr("%s; %s %s squeezing through tight spaces"), text, MeasurementSystem.NativeToDisplayString(squeezeDistance), string.lower(MeasurementSystem.UnitName()))
			end
		end
	end

    if path.hasClimbing then
        statusText = statusText .. "\n" .. tr("<color=#ff0000>This path requires climbing.</color>")
    end

    if path.fallDistance > 0 and not path.forced and not path.teleport then
        local safe = token.properties ~= nil and token.properties:SafeFallDistance(path.landsInWater) or 0
        if path.fallDistance <= safe then
            --Green to match the cross-section diagram's "Falls Safely" drop arrow (MovementCrossSection.ColSafeDrop).
            statusText = statusText .. "\n" .. string.format(tr("<color=#4dc74d>Safely drops %d squares.</color>"), path.fallDistance)
        else
            local predicted = token.properties ~= nil and token.properties:PredictedFallDamage(path.fallDistance, path.landsInWater) or 0
            if predicted > 0 then
                statusText = statusText .. "\n" .. string.format(tr("<color=#ff0000>Falls %d squares, taking %d damage.</color>"), path.fallDistance, predicted)
            else
                statusText = statusText .. "\n" .. string.format(tr("<color=#ff0000>Falls %d squares, taking damage.</color>"), path.fallDistance)
            end
        end
    end

    --Fall-damage number for the cross-section diagram: any damaging end-of-move
    --fall, INCLUDING forced movement (the red tooltip line above deliberately
    --excludes forced paths, but the diagram draws their fall arrow and should
    --number it). Flyers hover rather than fall.
    if path.fallDistance > 0 and not path.teleport and token.properties ~= nil and not token.properties:CanFly() then
        local predicted = token.properties:PredictedFallDamage(path.fallDistance, path.landsInWater)
        if predicted > 0 then
            diagramFallDamage = predicted
        end
    end

	if path.teleport then
        local distance = path.origin:DistanceInTiles(path.destination)
        --Teleport cost is the largest single dimension of the jump. DistanceInTiles only
        --covers the lateral (x/y) dimensions, so fold in the vertical (altitudeDelta was
        --computed above): a purely upward teleport is charged for its climb instead of
        --reading as near-zero distance.
        distance = math.max(distance, math.abs(altitudeDelta))
		text = string.format(tr('Teleport: %d %s'), distance, string.lower(MeasurementSystem.UnitName()))


        --A creature that can teleport is spending its own movement on this (see
        --creature:HandleTeleportMove), so quote the cost the way a walking move does.
        --A Director's Ctrl-drag is a free reposition, so it has no cost to quote, but a
        --Director's drag in the Teleport movement mode is the creature's own movement.
        local mover = token.properties
        if mover ~= nil and mover:CanTeleport() and mover:IsOurTurn() and ((not dmhub.isDM) or mover:CurrentMoveType() == "teleport") then
            local speed = mover:GetEffectiveSpeed(mover:CurrentMoveType())
            local alreadyMoved = mover:DistanceMovedThisTurn()
            text = string.format(tr("%s\nUses %s of %s's %s %s allowed by Advance Move Action"), text, MeasurementSystem.NativeToDisplayString(distance*dmhub.unitsPerSquare), mover.GetTokenDescription(token), MeasurementSystem.NativeToDisplayString(speed), string.lower(MeasurementSystem.UnitName()))
            if alreadyMoved > 0 then
                text = string.format(tr("%s\nAlready moved %s %s this turn."), text, MeasurementSystem.NativeToDisplayString(alreadyMoved*dmhub.unitsPerSquare), string.lower(MeasurementSystem.UnitName()))
            end
            if (alreadyMoved + distance)*dmhub.unitsPerSquare > speed then
                statusText = statusText .. "\n<color=#ff0000>" .. UIText.T("movement.teleport_beyond_remaining") .. "</color>"
            end
        end
	end

	local floorDelta = nil

	if path.destination.floor ~= token.loc.floor then
		local diff = token.loc:FloorDifference(path.destination)
		floorDelta = diff
		--floorDelta still feeds the cross-section diagram; only the text suffix, which
		--hangs off the suppressed movement line, is skipped.
		if noPath then
			--no movement line to suffix.
		elseif diff == 1 then
			text = text .. tr(' (+1 Floor)')
		elseif diff == -1 then
			text = text .. tr(' (-1 Floor)')
		else
			local prefix = '+'
			if diff < 0 then
				prefix = '-'
				diff = -diff
			end

			text = text .. tr(' (' .. prefix .. tostring(diff) .. ' Floors)')
		end
	end

	local creature = token.properties
	--- @type string|nil
	local cannotShift = nil
	if creature ~= nil and (not path.teleport) and (not path.forced) and (not path.shifting) then
		if not path.valid then
			--No legal route to the destination exists. When the real pathfinder fails the engine
			--re-routes with a FLAT fallback cost function (10 orthogonal / 15 diagonal per tile,
			--CharacterToken.cs ~18357) that emits no climb, elevation or difficult-terrain flags at
			--all -- so path.cost is fiction: stepping onto a 3-square-high wall comes back as "uses
			--1" instead of 7 (bug CHV77QCP). There is no legal path, so there is no cost worth
			--quoting: state the creature's speed and leave it at that. The GM additionally gets the
			--"No path found" line below.
			text = string.format(tr("%s\n%s %s %s %s per round"), text, creature.GetTokenDescription(token), string.lower(creature:CurrentMoveTypeInfo().tense), MeasurementSystem.NativeToDisplayString(creature:GetEffectiveSpeed(creature:CurrentMoveType())), string.lower(MeasurementSystem.UnitName()))
		else
			--How much this move actually spends. Mirror creature:CreatureMove exactly (path.cost/10
			--with the same diagonal rounding) so the reported "Uses N" matches what will be deducted,
			--INCLUDING climbing and difficult terrain -- neither of which is visible in the top-line
			--square count (that uses path.numSteps, the flat tile count).
			local usedTiles = path.cost/10
			local newDiagonals = cond(usedTiles > math.floor(usedTiles), 1, 0)
			usedTiles = math.floor(usedTiles)
			if dmhub.GetSettingValue("truediagonals") and newDiagonals > 0 and (creature:DiagonalsMovedThisTurn()%2) == 1 then
				usedTiles = usedTiles + 1
			end

			text = string.format(tr("%s\nUses %s of %s's %s %s allowed by Advance Move Action"), text, MeasurementSystem.NativeToDisplayString(usedTiles*dmhub.unitsPerSquare), creature.GetTokenDescription(token), MeasurementSystem.NativeToDisplayString(creature:GetEffectiveSpeed(creature:CurrentMoveType())), string.lower(MeasurementSystem.UnitName()))
		end

		if walkAndSwim then
			local otherMode = "walk"
			if creature:CurrentMoveType() == "walk" then
				otherMode = "swim"
			end

			text = string.format(tr("%s\n%s %s %s %s per round"), text, creature.GetTokenDescription(token), string.lower(creature.movementTypeById[otherMode].tense), MeasurementSystem.NativeToDisplayString(creature:GetEffectiveSpeed(otherMode)), string.lower(MeasurementSystem.UnitName()))
		end

		local distMoved = creature:DistanceMovedThisTurn()
		if distMoved > 0 then
			text = string.format(tr("%s\nAlready moved %s %s this turn."), text, MeasurementSystem.NativeToDisplayString(distMoved*dmhub.unitsPerSquare), string.lower(MeasurementSystem.UnitName()))
		end
    elseif creature ~= nil and path.shifting then
		text = string.format(tr('%s\n%s moves %s %s per round when using <b>disengage</b> to shift'), text, creature.GetTokenDescription(token), MeasurementSystem.NativeToDisplayString(creature:CarefulMovementSpeed()), string.lower(MeasurementSystem.UnitName()))

        --Whatever stops the shift (Slowed, an aura, difficult terrain). Stands in for
        --"No path found" below. Same red as the other warning lines ("This path requires climbing.").
        cannotShift = creature:CannotShiftMessage()
        if cannotShift ~= nil then
            statusText = statusText .. "\n" .. string.format("<color=#ff0000>%s</color>", tr(cannotShift))
        end
	end

    local hazards = path:CalculateHazards(token)
    local damageHazards = {}
    if hazards ~= nil then
        for _,hazard in ipairs(hazards) do
            if hazard.type == "damage" then
                local found = false

                for _,existing in ipairs(damageHazards) do
                    if existing.type == hazard.damageType and existing.name == hazard.aura.aura.name then
                        existing.damage = existing.damage + hazard.damageAmount
                        found = true
                        break
                    end
                end

                if not found then
                    damageHazards[#damageHazards+1] = {damage = hazard.damageAmount, type = hazard.damageType, name = hazard.aura.aura.name}
                end
            end
        end

        for _,hazard in ipairs(damageHazards) do
            if hazard.type == "normal" or hazard.type == "untyped" then
                text = string.format("%s\n<color=#ff6666>%d damage from %s</color>", text, hazard.damage, hazard.name)
            else
                text = string.format("%s\n<color=#ff6666>%d %s damage from %s</color>", text, hazard.damage, hazard.type, hazard.name)
            end
        end
    end

    --Damaging-terrain advisory: a red warning when the path moves into terrain
    --flagged as damaging (Aura:IsDamaging -- an entry power roll like Lava,
    --per-tile move damage, or an explicit `damaging` flag on the aura). Auras
    --already itemized above with exact move-damage numbers are skipped, as are
    --friendly-only auras and an includeAdjacent aura's adjacent-extension
    --tiles (standing next to lava is not moving into it). Footprint-based like
    --the rest of the tooltip: vertical bands are ignored. pcall throughout --
    --scratch auras that do not implement the AuraInstance interface must not
    --take the tooltip down.
    do
        local reportedNames = {}
        for _,hazard in ipairs(damageHazards) do
            reportedNames[hazard.name] = true
        end

        local seenNames = {}
        local damagingNames = {}
        local steps = path.steps or {}
        for i = 2, #steps do
            local auras = game.GetAurasAtLoc(steps[i])
            if auras ~= nil then
                for _,aura in ipairs(auras) do
                    pcall(function()
                        local instance = aura.auraInstance
                        if instance == nil then
                            return
                        end

                        local auraDef = instance:try_get("aura")
                        if auraDef == nil or auraDef:IsDamaging() ~= true then
                            return
                        end

                        local name = auraDef:try_get("name", "Hazard")
                        if reportedNames[name] or seenNames[name] then
                            return
                        end

                        local applyto = instance:GetApplyTo()
                        if applyto == "friends" or applyto == "selfandfriends" then
                            return
                        end

                        if EnvironmentalKeyword.AuraLocOnlyAdjacent(aura, steps[i]) then
                            return
                        end

                        if auraDef:CreaturePassesFilter(token.properties, instance) == false then
                            return
                        end

                        seenNames[name] = true
                        damagingNames[#damagingNames+1] = name
                    end)
                end
            end
        end

        if #damagingNames > 0 then
            text = string.format(tr("%s\n<color=#ff0000>Moving into damaging terrain (%s)!</color>"), text, table.concat(damagingNames, ", "))
        end
    end

    --Illegal stop: Draw Steel forbids ending a move in another creature's space unless
    --creature:CanShareSpaceWith allows it. The drag still lands (the engine doesn't block
    --player moves); this only warns. Creatures above or below the mover's height don't count.
    if creature ~= nil and not path.forced and not path.mount then
        local destBottom = path.destination.altitude
        local destTop = destBottom + math.max(1, token.tileSize) - 1
        local blockedBy = nil
        for _,loc in ipairs(token:LocsOccupyingWhenAt(path.destination)) do
            for _,other in ipairs(game.GetTokensAtLoc(loc) or {}) do
                --a creature this client can't see gives no warning (the move stops in front of it).
                if other.charid ~= token.charid and other.properties ~= nil and not other.hiddenFromLocalViewer then
                    local otherBottom = other.loc.altitude
                    local otherTop = otherBottom + math.max(1, other.tileSize) - 1
                    if otherBottom <= destTop and otherTop >= destBottom and not creature:CanShareSpaceWith(other) then
                        blockedBy = other
                        break
                    end
                end
            end
            if blockedBy ~= nil then
                break
            end
        end
        if blockedBy ~= nil then
            statusText = statusText .. "\n" .. tr("<color=#ff0000>Can't end a move in another creature's space.</color>")
        end
    end

	if noPath and dmhub.isDM and cannotShift == nil then
		text = string.format('%s\nNo path found, move through walls or hold control to teleport.', text)
	end


    local modifiers = token.properties:GetActiveModifiers()
    for _,mod in ipairs(modifiers) do
        text = mod.mod:MovementAdvisoryText(token.properties, path, text)
        local callout = mod.mod:MovementCodexCallout(token.properties, path)
        if callout ~= nil then
            codexCallouts[#codexCallouts+1] = callout
        end
    end

    --Anything with Can Teleport (a feature, an animal trait, an innate teleport speed) can
    --hold Ctrl to teleport instead of moving -- shown while walking and while teleporting.
    --Not in the Teleport movement mode, where every drag already teleports.
    if creature ~= nil and creature:CanTeleport() and not path.forced and creature:CurrentMoveType() ~= "teleport" then
        codexCallouts[#codexCallouts+1] = UIText.T("movement.callout.hold_ctrl_to_teleport")
    end

    --Anyone who can currently move vertically is told which keys do it (Fly Token Up/Down).
    local verticalCallout = GameHud.VerticalMovementCallout(token, path)
    if verticalCallout ~= nil then
        codexCallouts[#codexCallouts+1] = verticalCallout
    end

    --A creature locked into its saddle can't be dragged off: grabbing it drags its mount
    --instead, so the token passed in here is the mount. The padlock on the rider's token is
    --what dismounts it, so whenever a mount carrying locked riders is dragged, say where the
    --lock is.
    local lockedRiders = GameHud.LockedRidersOf(token)
    if #lockedRiders > 0 then
        local riderName = lockedRiders[1].name
        if riderName == nil or riderName == "" then
            riderName = tr("this creature")
        end
        codexCallouts[#codexCallouts+1] = UIText.Plural("movement.callout.click_lock_to_dismount", #lockedRiders, {
            lock = GameHud.CodexCalloutLockMarker,
            name = riderName,
        })
    end

    --A feature may carry the same note as its own Codex Callout (Cinder Step); show it once.
    local seenCallouts = {}
    local uniqueCallouts = {}
    for _,callout in ipairs(codexCallouts) do
        if not seenCallouts[callout] then
            seenCallouts[callout] = true
            uniqueCallouts[#uniqueCallouts+1] = callout
        end
    end
    codexCallouts = uniqueCallouts

    text = text .. statusText

    --Everything after the movement line is written as a "\n"-prefixed continuation, so when
    --that line is suppressed (noPath) the tooltip would start with a blank line.
    text = string.gsub(text, "^\n+", "")

    if path.properties ~= nil and path.properties.overrideText then
        text = path.properties.overrideText
    end

	--Anchor the tooltip outside the path's bounding box so it never covers the mover, the
	--destination or the arrow. Shared with ability movement targeting; see GameHud.MovementTooltipPlacement.
	local anchor, halign, valign = GameHud.MovementTooltipPlacement(token, path)

	self.dialog.sheet:FireEvent("tiletooltip", {
		--a world-space point, which FloatTooltipNearTile accepts as well as a Loc;
		--halign/valign push the tooltip off that edge, away from the box.
		loc = anchor,
		text = text,
		halign = halign,
		valign = valign,
		floorDelta = floorDelta,
		codexCallouts = codexCallouts,

		--used by the movement cross-section diagram in the tooltip
		--(see CreateMovementDiagramPanel in GameHud.lua).
		movingToken = token,
		movingPath = path,
		movingPathDamages = { collision = diagramCollisionDamage, fall = diagramFallDamage },
	})
end