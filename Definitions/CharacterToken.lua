---@meta

--- @class CharacterToken
--- @field debugFlag boolean (Undocumented: engine-internal, not part of the modding API.)
--- @field charid string The charid (also known as tokenid) of the token/character. Uniquely identifies this token.
--- @field debugInfo string A summary of this token suitable for outputting to a debug log.
--- @field monitorPath string (Read-only) The 'path' within the game's cloud storage that this token resides at. If you want to see if this token has changed, you can monitor that path. @see Panel.monitorGame
--- @field isCorpse boolean If this token is a corpse
--- @field isObject boolean If this token is an object, not a creature
--- @field isAttackableObject boolean If this token is an attackable object, as opposed to e.g. a corpse.
--- @field objectInvisibleToPlayers boolean If this token is an object whose sprite is invisible to players (e.g. a hidden trap). The object still exists and works for everyone, but players cannot see it. Always false for creatures; use invisibleToPlayers for those.
--- @field objectComponent any
--- @field onBoard boolean (Read-only) True if this character has a live token on the board right now (the live map), so board-only members -- loc and pos, movement, distance, line of sight, sheet -- work. False for a character with no token there, such as a tabletop card's creature selected off the board (dmhub.selectedTokens). Unlike hasTokenOnThisMap, this asks whether the token actually exists, not what the character's data says.
--- @field hasTokenOnThisMap boolean If this token is deployed on the current map.
--- @field hasTokenOnAnyMap boolean If this token is deployed on a map somewhere.
--- @field summonerid nil|string (Read-only) the tokenid of the token that summoned this token, if there is one.
--- @field bestiaryId nil|string (Read-only) The id of this token's entry in the bestiary, if it was spawned from or added to the bestiary. nil for tokens with no bestiary entry. Used to key per-monster-type state such as what players have learned about the monster.
--- @field mountObject nil|LuaObjectComponentMount The object that this token is mounted on. e.g. sitting on a chair.
--- @field mountedOn nil|string The tokenid of the token this token is mounted on.
--- @field saddleUnlocked boolean If mounted on a saddle, returns true if that saddle is in the 'unlocked' state.
--- @field selfOrMount CharacterToken (Read-only) If mounted on a token, returns the token mounted on. Otherwise is equal to this token itself.
--- @field mount nil|CharacterToken The token we are mounted on, if there is one.
--- @field saddleMount nil|CharacterToken (Read-only) The creature whose saddle this token is sitting in, if any. Unlike mount, which walks the whole chain to the creature at the bottom of it, this is the creature directly underneath us.
--- @field mountedSaddle nil|number (Read-only) Which saddle this token is sitting in on the creature or object it is mounted on, as an index into that creature's saddles. nil when it is not mounted on anything. Pass it back to ClimbOntoCreature to seat the creature in the same saddle again -- restoring a remembered arrangement, for instance.
--- @field riders CharacterToken[] (Read-only) The creatures currently sitting in this token's saddles -- riders and creatures that have climbed it. Empty if nothing is riding it.
--- @field valid boolean (Read-only) true if this token is still valid. If saving a reference to a CharacterToken between frames, this should be checked before using it. It will become invalid if the token is deleted.
--- @field uploadable boolean (Read-only) If true, this is a normal CharacterToken that can be uploaded to the cloud service.
--- @field appearanceChangedFromBestiary boolean
--- @field appearanceVariationIndex number Which appearance variation the token is currently using.
--- @field numAppearanceVariations number The number of appearance variations this token has.
--- @field alternateAppearanceOverride string
--- @field hideShadow boolean When true, the token does not cast a drop shadow on the ground.
--- @field saddlePositions Vector2[]
--- @field tokenScale number
--- @field saddles number
--- @field saddleSize string
--- @field saddleSizeNumber number
--- @field dataPath string Synonym for @see monitorPath
--- @field playerNameOrNil nil|string (Read-only) The name of trhe player controlling this token, or nil if there is none.
--- @field playerName string (Read-only) The name of the player controling this token. Will result in 'NPC Ally' or 'NPC/Monster' if not controlled by a player.
--- @field ownerId nil|string The userid of the player who owns this token, 'PARTY' if the token is owned by a party, nil if the token is GM-controlled. If 'PARTY' then @see partyId to get the partyid of the controlling party.
--- @field partyId nil|string The id of the party that controls this token, if they are controlled by a party.
--- @field partyid nil|string The id of the party that controls this token, or nil (an empty id reads as nil). Setting it only has an effect when the token is already party-owned, and only changes the local token: upload it afterwards. Use @see partyId to make a token party-owned. (Undocumented: engine-internal, not part of the modding API.)
--- @field playerColor Color (Read-only) the color of the player who owns this token. White if not controlled by a player.
--- @field playerControlled boolean (Read-only) True if this token is controlled by a player, or by the player's party.
--- @field playerControlledNotShared boolean (Read-only) True if this token is controlled directly by a player.
--- @field canControl boolean (Read-only) True if the current user has permissions to control this token (either because they own it, it is in their party, or they are the GM)
--- @field canControlAsUser boolean (Read-only) True if the current user has permissions to control this token in their own right -- they own it, it is in their party, or they are the GM. Unlike canControl, control that a player host (see dmhub.playerHostMode) has only because its machine hosts the game does NOT count -- so this is the check for UI asking 'is this token mine to drive?'. Identical to canControl in every other game. @see canControl
--- @field primaryCharacter boolean (Read-only) True if this is the primary character of the current user.
--- @field playerControlledAndPrimary boolean (Read-only) True if this is the primary character of a player.
--- @field activeControllerId nil|string (Read-only) the userid of the user who is best suited to responding to prompts on this token right now. Will return nil if the current user is the best suited to responding to prompts on this character.
--- @field canSee boolean (Read-only) True if the current user can see this token (it's in their vision). False for a token that is not spawned on the current map, e.g. one from dmhub.GetCharacterById that lives on another map.
--- @field hiddenFromLocalViewer boolean (Read-only) True if this client must not show this token at all because it is hidden from players: the creature's RefreshToken set _tmp_hiddenFromPlayers, and the current user is neither the Director nor in control of it in their own right (a player host counts as a player). While true the token fades out and then canSee reads false, so its sprite, HUD, auras and target reticules are not shown. The token object still exists on every client, so game logic and the Monster AI keep working. Use it to suppress other evidence of the creature (footprints, sounds).
--- @field sheet Panel The panel that is attached to this token to display their UI.
--- @field topsheet Panel The panel that is attached to this token to display their UI.
--- @field bottomsheet Panel The panel that is attached to this token to display their UI.
--- @field canRotate boolean
--- @field name string
--- @field namePrivate boolean Whether the name of the token is hidden from players.
--- @field canLocalPlayerSeeName boolean
--- @field description string
--- @field squeezed boolean If the token is currently squeezed in a tight spot.
--- @field tileSize number
--- @field posWithLean Vector2 (Read-only) Where the token should be positioned accounting for how it might be 'leaning' to get line of sight.
--- @field isMoving boolean (Read-only) True while this token is visually moving along a path.
--- @field lastMovePath nil|LuaPath (Read-only) The path of this token's latest move: the one stored with its location, which every client receives and animates along (a walk, shift, jump, forced move or teleport). nil when the token has no stored path, e.g. it was placed or its location was set directly. A new move replaces it; compare guid to tell one move from the next. Match replays record movement arrows from it.
--- @field altitudeInDeciTiles integer (Read-only) The altitude of the token in tenths of a tile. This is the altitude above the bottom of the bottom floor on the map.
--- @field altitude integer (Read-only) The altitude of the token in tiles. This is the altitude above the bottom of the bottom floor on the map.
--- @field floorAltitude integer (Read-only) The altitude of the token in tiles. This is relative to the 'zero point' altitude on the current floor.
--- @field distanceBelowGround integer (Read-only) How many tiles below the ground surface the token is. 0 if at or above ground.
--- @field characterHeight number (read-only) the number of tiles tall the token is.
--- @field loc Loc (Read-only) The location the token is at.
--- @field locsOccupying Loc[] (Read-only) An array of locations the token is occupying. The number of items in this array will be based on the token's creature size.
--- @field hasConcealment boolean Is true if the token is in a location that has concealment. A creature bigger than one tile is only concealed when every tile it occupies has concealment.
--- @field hasTerrainConcealment boolean Is true if the terrain at the token's location grants concealment by itself, ignoring any concealment contributed by auras or zones.
--- @field mapid string (Read-only) the id of the map the token is currently on.
--- @field floorid string (Read-only) the id of the floor the token is currently on.
--- @field canCurrentlyClimb boolean True if the creature can climb in the current location it is in now.
--- @field isCeilingClinging boolean True while the creature is clinging upside down to the ceiling. Starts when a climber (Lua creature:CanClingToCeiling) already at the ceiling moves up again; ends when it moves down, is force-moved or teleported, or goes prone.
--- @field isFriendOfPlayer boolean
--- @field objectInstance LuaObjectInstance|nil
--- @field properties Creature The token's lua properties representing game-specific character information. Often this is of type @see Creature
--- @field anthem nil|string
--- @field anthemVolume number
--- @field portraitFrameHueShift number
--- @field portraitFrameSaturation number
--- @field portraitFrameBrightness number
--- @field portraitFrame nil|string
--- @field portraitFrameMaterial nil|string Id of a premium frame material registered with dmhub.tokenFrames:Register that lights this token's frame ring (normal map, roughness/metallic, sheen). nil or empty = plain frame texture. This does not change portraitFrame: set portraitFrame to the material's albedo asset as well, so clients and UI that only know the flat frame still show it. Upload with UploadAppearance.
--- @field frameOverride nil|string Client-local: the id of a premium frame registered with dmhub.tokenFrames to draw on this token's map token instead of its own frame (its albedo, its material, no hue/saturation/brightness tint), or nil to draw the token's own. Display only: it is never saved or sent to other clients, and portraitFrame / portraitFrameMaterial keep the token's real appearance, so every client sets it for itself, e.g. from the creature's modifiers. An id that is not registered draws the token's own frame. nil while the token is not on the map.
--- @field portraitRibbon nil|string (Undocumented: engine-internal, not part of the modding API.)
--- @field teleportAnimation string The id of the registered token animation (see dmhub.tokenAnimations:RegisterTeleport) played when this token teleports. Empty string -> no animation, logical teleport only.
--- @field animation CharacterTokenAnimationLua The per-token animation interface used inside a token-animation callback. Provides Light / Billboard / PlayEffect / Tween / SetVisible primitives plus a sound passthrough. Spawns made while a scripted animation is running are tracked and stopped automatically when the animation ends.
--- @field offTokenPortrait string
--- @field inspectPortrait string Up-close 'inspect' variant of offTokenPortrait. For tokens rendering via a spine animation this returns the '#spineinspect:tokenid' image id, which renders a separate live spine portrait framed with the registry's inspectZoom / inspectXOffset / inspectYOffset (independent of the regular portrait* fields). For non-spine tokens this returns the same value as offTokenPortrait, so callers can use it uniformly.
--- @field portrait string
--- @field hasSpineAnimation boolean True if this token currently has an active spine animation (i.e. its portraitid resolved to a spine registry entry and the spine renderer was instantiated).
--- @field popoutPortrait boolean
--- @field popoutScale number
--- @field popoutMode number Whether this look's portrait pops out of the frame: 0 follows the image's library type (an AvatarPopout image pops out), 1 always pops out, 2 never does. popoutPortrait reports the result.
--- @field hasCardFraming boolean (Read-only) True when this look has its own card framing (cardZoom above 0). Without one, GetCardRectForAspect falls back to the token framing.
--- @field cardZoom number This look's card framing zoom, with the same meaning as portraitZoom. 0 means the look has no card framing; set it to 0 to clear one.
--- @field cardOffset Vector2 This look's card framing offset, with the same meaning as portraitOffset. Only used while cardZoom is above 0.
--- @field portraitBackground nil|string
--- @field appearance CharacterAppearance (Read-only) Information about the character's appearance.
--- @field wieldedObjectsOverride nil|{mainhand: nil|string, offhand: nil|string, belt: nil|string}
--- @field despawned boolean
--- @field invisibleToPlayers boolean
--- @field portraitRect Vector4 The rectangle within the portrait to display for this token.
--- @field radiusInTiles number The radius of the token, in tiles.
--- @field pos Vector2 (Read-only) The world position the token is at.
--- @field lookAt nil|Vector2 (Read-only) The world position this token is currently 'looking at', or nil if it isn't looking at anything. Priority: (1) if the token is actively being dragged, the mouse cursor; (2) else if the token is moving along a path, the path's final destination; (3) else if an ability is being cast (see spine.setCurrentCastingToken / setCurrentCastingTargets), then if this token is the caster, the first target's position, else the caster's position; (4) otherwise nil. If the token has a spine animation with an eye IK bone (see spine.register's eyeik option), the bone is driven toward this point each frame, scaled by eyeMult and clamped by eyeRange.
--- @field posWithParallax Vector2 (Read-only) The world position the token is at, including adjustments due to parallax.
--- @field portraitZoom number
--- @field portraitOffset Vector2
--- @field creatureSize string (Read-only) the size of the creature.
--- @field creatureSizeNumber number (Read-only) the creature size as a 1-based number.
--- @field creatureDimensions Vector2 (Read-only) The width/height of the token.
--- @field chargeDistance number
--- @field lookAtMouse boolean
--- @field floorIndex number
--- @field initiativeStatus InitiativeStatus (Read-only) the initiative status of the token.
--- @field countFloorsWithVisionAbove number The number of floors above this token that the token can 'look up' at. Generally this requires there being a hole directly above the token.
--- @field coveredOverhead boolean (Read-only) True if something is overhead between this token and the sky: the ground of a floor above any square it occupies (a roof's art or an upper storey; canopies don't count), or else its floor's ceiling setting or being underground. Per square, so a token in a courtyard beside a roofed building is not covered.
--- @field countFloorsAbove number The number of floors above this token, regardless of whether there are holes above them.
CharacterToken = {}

--- Returns true if this token id is not a 'real' in game token but instead a preview token shown to an in app camera.
--- @param id? string
--- @return boolean
function CharacterToken.IsPreviewToken(id) end

--- GetToken
--- @deprecated
--- @return CharacterToken
function CharacterToken:GetToken() end

--- Finds the corpse object for this creature
--- @return any
function CharacterToken:FindCorpse() end

--- Put this token into a saddle on another creature, as though it had been dragged onto one -- this is how a creature climbs another creature. A free saddle is used if the creature has one; otherwise an AD-HOC saddle is created for the climber, so a creature with no saddles at all can still be climbed. The ad-hoc saddle exists only while the climber is in it. Pass saddleIndex (as read from the climber's mountedSaddle) to ask for a particular saddle -- restoring a remembered arrangement -- and the first free saddle is used instead if that one is out of range or taken. Returns false if the creature cannot be climbed (it is this token, it is already riding this token, or every saddle is taken).
--- @param mountToken CharacterToken
--- @param saddleIndex nil|number
--- @return boolean
function CharacterToken:ClimbOntoCreature(mountToken, saddleIndex) end

--- Get out of the saddle this token is in (on a creature or an object) and stand at loc. Pass a loc at the height of the saddle to have the creature drop from there -- the usual falling rules then apply -- or a loc on the ground for it to climb down safely. When slide is true the token climbs down over the usual movement animation instead of appearing at loc; leave it false for a fall, where the drop is the animation. Returns false if the token was not in a saddle.
--- @param loc Loc
--- @param slide nil|boolean
--- @return boolean
function CharacterToken:DismountTo(loc, slide) end

--- ModifyPropertiesInternal
--- @deprecated
--- @param options? any
function CharacterToken:ModifyPropertiesInternal(options) end

--- (Deprecated): @see ModifyProperties instead.
--- @param reentrant? any
function CharacterToken:BeginChanges(reentrant) end

--- (Deprecated): @see ModifyProperties instead.
--- @param description? string
--- @param options? any
function CharacterToken:CompleteChanges(description, options) end

--- Upload any changes to the token to the cloud. Note that if you are only modifying @see properties you should use @see ModifyProperties instead.
--- @param description? string
function CharacterToken:UploadToken(description) end

--- Upload
--- @deprecated
--- @param description? string
function CharacterToken:Upload(description) end

--- Refresh the appearance if it has changed. This should happen automatically so only use for debugging purposes if a token isn't updating the way you expect.
function CharacterToken:RefreshAppearanceLocally() end

--- SerializeAppearanceToString
--- @return string
function CharacterToken:SerializeAppearanceToString() end

--- SerializeAppearanceFromString
--- @param s? string
function CharacterToken:SerializeAppearanceFromString(s) end

--- Capture the current appearance and size of the token as a snapshot that can be passed to @see UploadAppearance to make the change undoable.
--- @return any
function CharacterToken:PrepareUploadAppearance() end

--- Upload the @see appearance section of the token. If a snapshot from @see PrepareUploadAppearance is provided, the change will be undoable.
--- @param snapshot? string A snapshot from @see PrepareUploadAppearance representing the previous appearance to restore on undo.
function CharacterToken:UploadAppearance(snapshot) end

--- Stores a disguise look under key, built like DisguiseAs: the token's saved alternate appearance named disguiseName if it has one, otherwise otherToken's current look. The look shows while the creature's Lua sets _tmp_disguiseKey to key. Keys not in liveKeys (a list of strings) are deleted in the same upload, so pass the keys of every disguise still in use. The change is uploaded.
--- @param key? string
--- @param otherToken? any
--- @param disguiseName? any
--- @param liveKeys? any
function CharacterToken:AddDisguise(key, otherToken, disguiseName, liveKeys) end

--- LEGACY: disguise as another token using the single disguise slot, shown while the creature's disguised attribute is above 0. New code uses AddDisguise. The disguise will be uploaded.
--- @param otherToken? any
--- @param disguiseName? any
function CharacterToken:DisguiseAs(otherToken, disguiseName) end

--- ClearAlternateAppearance
--- @param appearanceid? string
function CharacterToken:ClearAlternateAppearance(appearanceid) end

--- OverrideAlternateAppearance
--- @param appearanceid? string
--- @param defaultToken? any
function CharacterToken:OverrideAlternateAppearance(appearanceid, defaultToken) end

--- SwitchAppearanceVariation
--- @param nindex? number
function CharacterToken:SwitchAppearanceVariation(nindex) end

--- DeleteAppearanceVariation
--- @param index? number
function CharacterToken:DeleteAppearanceVariation(index) end

--- GetVariationInfo
--- @param index integer The index of the appearance variation to query.
--- @return {portrait: string, portraitFrame: string, portraitFrameHueShift: number, portraitFrameSaturation: number, portraitFrameBrightness: number, portraitBackground: nil|string, anthem: nil|string, anthemVolume: number}
function CharacterToken:GetVariationInfo(index) end

--- GetAlternateAppearanceInfo
--- @param id string The key for the alternative appearance.
--- @return {portrait: string, portraitFrame: string, portraitFrameHueShift: number, portraitFrameSaturation: number, portraitFrameBrightness: number, portraitBackground: nil|string, anthem: nil|string, anthemVolume: number}
function CharacterToken:GetAlternateAppearanceInfo(id) end

--- UpdateAuras
function CharacterToken:UpdateAuras() end

--- Recalculate the token's elevation based on map changes.
function CharacterToken:RecalculateElevation() end

--- Flip the direction the token is facing horizontally.
function CharacterToken:Flip() end

--- GetNameMaxLength
--- @param maxLen number
--- @return nil|string The name, shortened to at most maxLen characters, or nil if the token has no name.
function CharacterToken:GetNameMaxLength(maxLen) end

--- DescribeRollAgainst
--- @param rollStr? string
--- @return string
function CharacterToken:DescribeRollAgainst(rollStr) end

--- Where the token should be positioned if it's standing at the given location.
--- @param loc? Loc Defaults to the token's current location.
--- @return Vector3
function CharacterToken:PosAtLoc(loc) end

--- Create a local map tag using the targeting modifier label renderer. Destroy the returned marker when the preview ends.
--- @param location Loc
--- @param text string
--- @param category? string
--- @param offsetY? number
--- @return LuaTargetingMarkers
function CharacterToken:CreateMapTag(location, text, category, offsetY) end

--- Given a location and a function will execute the function with the token at that location.
--- @param loc Loc The hypothetical location to execute the function from.
--- @param fn function The function to execute.
function CharacterToken:ExecuteWithTheoreticalLoc(loc, fn) end

--- GetLocsWithinRadius
--- @param radius number The radius to search
--- @return Loc[] A list of locs within the radius of this token. This includes the locs the token occupies
function CharacterToken:GetLocsWithinRadius(radius) end

--- The locations this token would occupy if it was at the given location.
--- @param loc Loc
--- @return Loc[]
function CharacterToken:LocsOccupyingWhenAt(loc) end

--- Given a location this token wants to move to, returns nil if the token wouldn't fall when moving there, otherwise returns information about the fall.
--- @param location Loc
--- @return nil|{floorIndex: number, label: string, loc: Loc}
function CharacterToken:GetFallInfoFromLoc(location) end

--- Begin dragging this token.
--- @param args? any
function CharacterToken:BeginDragMovement(args) end

--- Move the token vertically to the new altitude.
--- @param newAltitude? number
function CharacterToken:MoveVertical(newAltitude) end

--- Make the character fall if they are in mid air.
function CharacterToken:TryFall() end

--- Move
--- @param loc Loc The location to move to.
--- @param options {maxCost: nil|number, straightline: nil|boolean, ignorecreatures: nil|boolean, moveThroughFriends: nil|boolean, ignoreFalling: nil|boolean, movementType: nil|MovementType, jumpHeight: nil|number, freeMovement: nil|boolean, playerMovement: nil|boolean, chargeDistance: nil|number, chargeJumpLanding: nil|boolean, chargeJumpOutcome: nil|boolean, chargeJumpDistance: nil|number, objectSpeed: nil|number, objectEase: nil|'linear'|'in'|'out'|'inout', flightAltitude: nil|number, avoidOpportunityAttacks: nil|{attackers: CharacterToken[], penalty: nil|number, budget: nil|number}}
--- jumpHeight (only meaningful with movementType='jump'): the jump distance in tiles; the mover clears height-limited walls up to this many tiles tall.
--- avoidOpportunityAttacks (a walk that is not a shift or forced): route around the reach of these enemies, taking the route that provokes the fewest opportunity attacks, then the cheapest. budget (tenths of a square) is the most movement that route may spend; without it, no more than the shortest route. penalty is as in CalculatePathfindingArea. With no route within the budget, the shortest route is taken.
--- flightAltitude: the absolute altitude a creature that is flying, or can fly and is walking, climbs or descends to over the move (the action bar's flight wheel). On a pathfound move it is spread across the squares crossed; on a straight-line walk or shift (a Charge) the line rises or falls to it evenly and stops short at the ground, a wall or the ceiling. Clamped to the ground and ceiling at the destination; a walker whose move ends in the air takes off. Ignored for forced moves.
--- freeMovement: this move is not the creature's move action, so it is exempt from the strict:movement remaining-budget clamp. Set it for ability-granted shifts and moves.
--- playerMovement: the move was initiated directly by the user (e.g. the arrow keys). It is subject to the same gates as a mouse drag: the user must control the token, the game must not be frozen (unless the user is the Director), and under Strictly Enforce Movement Rules it must be this token's turn in combat. Returns nil when blocked.
--- objectSpeed (map object tokens only): how fast the object slides to the destination, in tiles per second (default 20). Every client animates the same slide; the returned path's objectSlideDuration says how number it lasts.
--- objectEase (map object tokens only): the slide's easing -- 'linear' (default), 'in' (starts at rest, fastest on arrival), 'out' (leaves at full speed, comes to rest) or 'inout'. Sine curves, so 'out' then 'in' legs make a pendulum swing.
--- @return nil|LuaPath
function CharacterToken:Move(loc, options) end

--- Teleport the token to the target location. A token riding in a saddle dismounts as part of the teleport (unless teleportMount is true, which brings the mount along instead).
--- @param loc Loc
--- @param teleportMount? boolean Teleport the mount also if this creature is mounted.
function CharacterToken:Teleport(loc, teleportMount) end

--- Immediately relocate creature to target location
--- @param loc Loc
function CharacterToken:ChangeLocation(loc) end

--- Make the token swap positions with the target token.
--- @param targetToken CharacterToken
function CharacterToken:SwapPositions(targetToken) end

--- IsFriend
--- @param other CharacterToken
--- @return boolean
function CharacterToken:IsFriend(other) end

--- GetCreature
--- @deprecated
--- @return any
function CharacterToken:GetCreature() end

--- Plays a named particle effect (any effect in the token or dice effect libraries -- the names the Dice Studio particle picker lists) on this token for EVERY client on the map, not just this one. Args are those of token.animation:PlayEffect except pos: id, scale, rotation (degrees about Z, or an {x,y,z} euler table), tint, looping, ttl (a looping effect with a ttl stops itself after it -- recommended, as a safety net), delay. Each client plays it only while it can see the token, and loads the effect first if it isn't loaded yet. Transient: clients that arrive on the map later do not see it. handle:Stop() on this client stops it everywhere. Do not call it from inside a token animation (those already run on every client); use token.animation:PlayEffect there.
--- @param args {id: string, scale: nil|number, rotation: nil|number|{x: number, y: number, z: number}, tint: nil|ColorArg, looping: nil|boolean, ttl: nil|number, delay: nil|number}
--- @return NetworkedEffectHandleLua
function CharacterToken:BroadcastEffect(args) end

--- Set the spine animation playing on this token. id is the animation name (required); transition is the cross-fade duration in seconds (optional); loop defaults to true; track defaults to 0. No-op if the token doesn't have an active spine animation or if the named animation isn't found in the skeleton.
--- @param options {id: string, transition: nil|number, loop: nil|boolean, track: nil|number}
function CharacterToken:SetSpineAnimation(options) end

--- Configure idle-fidget animations on this token's spine. Pass a list of animation names to interrupt the current loop with periodically; pass nil or an empty list to disable. period is the base interval in seconds (default 30); each token's actual period is jittered +/-10% based on its tokenid hash so identical creatures don't fidget in unison. Timing runs against the synced server clock so all clients trigger the same fidget at the same wall-clock instant. Fidgets only trigger while the current animation is a loop, so explicit non-loop one-shots (attacks, etc.) won't be interrupted.
--- @param options nil|{animations: nil|string[], period: nil|number}
function CharacterToken:SetSpineIdleFidgets(options) end

--- Disable idle-fidget animations on this token's spine. Equivalent to SetSpineIdleFidgets(nil).
function CharacterToken:ClearSpineIdleFidgets() end

--- Returns the name of the currently-playing spine animation on track 0, or nil if no spine animation is active on this token.
--- @return string
function CharacterToken:GetSpineAnimation() end

--- Set the active skin on this token's spine. Skins control which attachment images are bound to slots, independent of which animation is playing -- e.g. swap a 'winded' skin to expose injury attachments without changing the running animation. Pass nil to revert to the skeleton's first declared skin (typically 'default'). No-op if the token doesn't have an active spine animation. Logs a warning and is a no-op if the named skin doesn't exist on this skeleton.
--- @param skinName nil|string
function CharacterToken:SetSpineSkin(skinName) end

--- Returns the name of the active skin on this token's spine, or nil if no spine animation is active.
--- @return string
function CharacterToken:GetSpineSkin() end

--- Refresh any objects attached to the token.
function CharacterToken:InvalidateObjects() end

--- aspect is the width as a percentage of the height. e.g. 0.5 = width is half of height.
--- @param aspect number
--- @param portrait nil|string The image id of the portrait to fit. Defaults to the token's own portrait.
--- @return Vector4
function CharacterToken:GetPortraitRectForAspect(aspect, portrait) end

--- Like GetPortraitRectForAspect, but uses this look's card framing (cardZoom, cardOffset). A look with no card framing gets exactly what GetPortraitRectForAspect returns.
--- @param aspect number
--- @param portrait nil|string The image id of the portrait to fit. Defaults to the token's own portrait.
--- @return Vector4
function CharacterToken:GetCardRectForAspect(aspect, portrait) end

--- Returns walk of swim depending on the type of movement the creature will have to move on the ground. preferWater is used if the token straddles water and land and chooses the preferred type for the token.
--- @param preferWater boolean
--- @return 'walk'|'swim'
function CharacterToken:GetGroundMoveType(preferWater) end

--- Reveals the token's character sheet, going to the given tab by default
--- @param tabid? string
function CharacterToken:ShowSheet(tabid) end

--- The vision of the other token you have. 1 = full vision. 0 = complete occlusion. 0.5 = half visible, 0.25 = three-quarters cover. Optionally pass pierceSurfaces to ignore thin walls. The mode argument is "full" (default) to use the full token-aware targeting calculation that samples multiple rays across token footprints, or "basic" to cast a single center-to-center ray (faster but less accurate for large tokens or intervening creatures).
--- @param otherToken? any
--- @param pierceSurfacesArg? any
--- @param modeArg? any
--- @return number
function CharacterToken:GetLineOfSight(otherToken, pierceSurfacesArg, modeArg) end

--- Line of effect from this creature to the space its own body would fill at loc: the teleport destination check. Uses the same altitude-aware targeting as GetLineOfSight between two tokens -- terrain profile (pits, ridges, raised blocks), height-limited walls and other floors -- with this creature's footprint and height placed at loc. Returns 1 = clear, 0.5 = half cover, 0.25 = three-quarters cover, 0 = no line of effect. GetLineOfSight(loc) is a flat single ray that ignores altitude.
--- @param loc Loc Where this creature's body would stand, with its absolute altitude (a space in the air is allowed).
--- @param pierceSurfacesArg? number How many thin walls the line may pass through.
--- @return number
function CharacterToken:GetLineOfSightToSpace(loc, pierceSurfacesArg) end

--- GetLineOfSightToSpace with where the line is blocked. cover is the same 1 / 0.5 / 0.25 / 0 value; obstructionDist is how far (0-1) along the line from this creature to the space the obstacle that hides it lies, 1 when nothing does. A movement arrow can pass it as MarkMovementArrow's errorFrom. description names that obstacle (wall, ridge, or an aura's GetCoverDescription such as its name) and is nil when the line is clear.
--- @param loc Loc Where this creature's body would stand, with its absolute altitude (a space in the air is allowed).
--- @param pierceSurfacesArg? number How many thin walls the line may pass through.
--- @return {cover: number, obstructionDist: number, description: string|nil}
function CharacterToken:GetLineOfSightToSpaceInfo(loc, pierceSurfacesArg) end

--- The distance in native units to a loc, path, or another token. nil when either token no longer has a map token (deleted, or not built yet).
--- @param otherTokenOrLoc CharacterToken|LuaPath|Loc
--- @return number
function CharacterToken:Distance(otherTokenOrLoc) end

--- Returns true if this token's occupied footprint is adjacent to wall collision on its current floor and at its current altitude.
--- @return boolean
function CharacterToken:IsAdjacentToWall() end

--- DistanceInFeet
--- @deprecated
--- @param otherTokenOrLoc? any
--- @return any
function CharacterToken:DistanceInFeet(otherTokenOrLoc) end

--- The tokens within the radius of this token, measured in 3D: a creature far enough above or below is not nearby even when it stands over the same squares. A radius of 0 means sharing this token's space.
--- @param radius number Radius in native units (default=one tile)
--- @return CharacterToken[]
function CharacterToken:GetNearbyTokens(radius) end

--- GetAurasTouching
--- @return Aura[]
function CharacterToken:GetAurasTouching() end

--- ForcedPush
--- @param pushingToken? any
--- @param distanceInFeet? number
function CharacterToken:ForcedPush(pushingToken, distanceInFeet) end

--- RunFunctionAtLoc
--- @param lualoc? any
--- @param fn? any
--- @return any
function CharacterToken:RunFunctionAtLoc(lualoc, fn) end

--- Every square this token can reach with the given movement, and what reaching it costs. options.avoidOpportunityAttacks: attackers are the enemies who could make an opportunity attack on this token (the caller decides who can); each square's route is then the one provoking the fewest of them, then the cheapest, and its provokes says how many it provokes. penalty (default 1000, in tenths of a square) is what each attack weighs against movement when routes are ranked; it is never spent as movement. Ignored for shifts and forced movement.
--- @param movementAllowanceDecis number The movement allowance in tenths of a tile.
--- @param luaFlags nil|table
--- @param options nil|{avoidOpportunityAttacks: nil|{attackers: CharacterToken[], penalty: nil|number}}
--- @return table<{x: number, y: number}, {loc: Loc, cost: number, provokes: nil|number}>
function CharacterToken:CalculatePathfindingArea(movementAllowanceDecis, luaFlags, options) end

--- AnimateAttack
--- @param options {targetid: string, rollid: string, damage: integer, outcome: AttackAnimOutcome}
function CharacterToken:AnimateAttack(options) end

--- ConsumeClick
function CharacterToken:ConsumeClick() end

--- Renders this token's creature into a tooltip panel and returns it.
--- @param args table
--- @param options? table
--- @return nil|Panel
function CharacterToken:Render(args, options) end

--- Renders a movement radius marker showing how far the token can move. Returns a reference controlling it. Remember to call Destroy on it when you want the radius to disappear!
--- @param movementAllowance number movement allowance in decitiles.
--- @param args nil|{waypoints: nil|Loc[], mask: nil|Loc[], filter: nil|function, moveFlags: nil|('IgnoreMovementType'|'CannotMoveThroughFriends'|'CanFly'|'IgnoreOtherCreatures'|'Shifting'|'IgnoreWalls')[] }
--- @return LuaMultiObjectReference
function CharacterToken:MarkMovementRadius(movementAllowance, args) end

--- Returns the exact list of tiles that MarkMovementRadius would highlight, given the same arguments. Uses identical underlying logic, so callers can confine targeting to exactly the tiles the movement radius draws.
--- @param movementAllowance number movement allowance in decitiles.
--- @param args nil|{waypoints: nil|Loc[], mask: nil|Loc[], filter: nil|function, moveFlags: nil|('IgnoreMovementType'|'CannotMoveThroughFriends'|'CanFly'|'IgnoreOtherCreatures'|'Shifting'|'IgnoreWalls')[] }
--- @return Loc[]
function CharacterToken:CalculateMovementPerimeter(movementAllowance, args) end

--- Returns every tile a straight-line jump of the given distance and jump height could land on: within distance of the token, no full-height wall or too-tall height-limited wall/block on the line, and no ground along the line rising more than jumpHeight above the takeoff ground. Landing lower is always allowed. Mirrors Move with movementType='jump', so the set matches where such a jump can actually go.
--- @param distance number jump distance in tiles (Chebyshev).
--- @param jumpHeight number the height in tiles the jump clears; also the most the ground may rise above the takeoff along the line or at the landing tile.
--- @return Loc[]
function CharacterToken:CalculateJumpReachable(distance, jumpHeight) end

--- The path MarkMovementArrow(targetLoc, {}) would find and draw, found without drawing anything: the same search, from this token's location, nil where it finds none. With a cache, searches from the same spot share the move costs they have worked out; the cache must not outlive the board state it was filled from. Does not move the token.
--- @param targetLoc Loc
--- @param cache nil|LuaChargeRouteCache Move costs remembered between calls (dmhub.CreateChargeRouteCache).
--- @return nil|LuaPath
function CharacterToken:FindPreviewPath(targetLoc, cache) end

--- Draw a movement arrow. options.errorFrom (0-1) draws the arrow in the error color from that fraction of its length on (e.g. where a teleport loses line of effect). options.separate draws a new arrow of its own instead of replacing the one shared movement arrow, so several can show at once; Destroy() the result's marker to remove it (ClearMovementArrow does not). options.flightAltitude (a token that is flying, or can fly and is walking -- that one previews the take-off): the absolute altitude to climb or descend to over the move, clamped to the ground and ceiling at the destination, and path.destination carries the altitude it ends at. On a pathfound move it is spread across the squares crossed and the path costs one extra square per square of climb beyond one per square moved; on a straight-line walk or shift given options.movementType (a Charge) the line rises or falls to it evenly and stops short at the ground, a wall or the ceiling. options.movementType with options.straightline (not teleport, jump or rebound): plan the line exactly as Move with the same options does (its movementType, moveThroughFriends, forced, ignorecreatures, forcedMovementDistance and slide, and the target's altitude as the vertical part), so the arrow shows the move that will happen; waypoints are ignored, as Move ignores them on a straight line. options.path (a LuaPath, e.g. from dmhub.CreatePath) draws the arrow along that path exactly as given, with no pathfinding; targetLoc may be nil then. @see ClearMovementArrow to clear the movement arrow.
--- @param targetLoc Loc
--- @param options nil|table
--- @return nil|{path: LuaPath, marker: nil|LuaMultiObjectReference, collideWith: nil|CharacterToken[], bounceCollisions: nil|{speed: number, collideWith: CharacterToken[], destination: Loc}[]}
function CharacterToken:MarkMovementArrow(targetLoc, options) end

--- Plan a same-floor straight charge with at most one jump. Prefer guaranteed routes; optional tier capabilities permit a roll-dependent route with fixed takeoff/landing and per-tier outcomes. Does not move the token.
--- @param targetLoc Loc
--- @param options {chargeJumpDistance: number, chargeJumpHeight: number, chargeDistance: number, chargeJumpTierDistances: nil|number[], chargeJumpTierHeights: nil|number[], chargeJumpGuaranteedTier: nil|number}
--- @return nil|table
function CharacterToken:PlanCharge(targetLoc, options) end

--- Plans a straight charge with no jump from this token's location to every square around the enemy that is within range of it -- what PlanCharge would find for each of those squares -- and returns the routes that work, cheapest first, ties in Loc:LocsInRadius order. dest is where a route ends, with its ground altitude. With a cache, a route already planned (from the same spot, perhaps toward another enemy beside the same square) is not planned again; the cache must not outlive the board state it was filled from. Does not move the token.
--- @param enemy CharacterToken The creature being charged.
--- @param radius integer How far around the enemy to look for landing squares, in tiles (as Loc:LocsInRadius).
--- @param range number The strike's reach in native units: a landing square must be this close to the enemy (as CharacterToken:Distance).
--- @param distance number The charge distance in tiles.
--- @param cache nil|LuaChargeRouteCache Routes remembered between calls (dmhub.CreateChargeRouteCache).
--- @return {dest: Loc, cost: integer}[]
function CharacterToken:FindChargeRoutes(enemy, radius, range, distance, cache) end

--- Preview one charge jump from a fixed takeoff toward its original landing with the rolled distance and height. Returns native target, projected landing and fall, preserving the original straight line even on a shortfall. Does not move the token or resolve reactions.
--- @param sourceLoc Loc
--- @param targetLoc Loc
--- @param distance number
--- @param jumpHeight number
--- @return nil|table
function CharacterToken:PlanChargeJumpOutcome(sourceLoc, targetLoc, distance, jumpHeight) end

--- Show a translucent ghost of this token standing at loc, like the one a drag shows, until Destroy() is called on the result. Only a picture on this client: the token does not move. The Monster AI's plan preview uses it to show where a monster will move to. Also works for a character with no token on this map, such as a dead creature or one on another map (dmhub.GetCharacterById): the ghost is drawn from its character data, and dmhub.SetMovementCrossSection given that character draws it with this ghost's picture.
--- @param loc Loc
--- @return nil|LuaMultiObjectReference
function CharacterToken:CreateGhost(loc) end

--- ClearMovementArrow
function CharacterToken:ClearMovementArrow() end

--- This allows you to modify the @see properties of this token and upload it to the cloud. Inside the execute function you supply you should modify the properties of the token. This will observe the changes you make and upload only the diffs. If combine is true the upload will try to occur as a transaction with any other uploads happening this frame. Note that this only uploads the @see properties of the token. It doesn't upload the rest of the token details such as appearance. @see UploadToken to upload the full token.
--- @param options {execute: (fun():nil), undoable: nil|boolean, combine: nil|boolean, description: nil|string}
function CharacterToken:ModifyProperties(options) end
