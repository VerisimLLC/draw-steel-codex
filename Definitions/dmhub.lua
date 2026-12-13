---@meta

--- @class AppVersionStatus
--- @field version string This build's engine version.
--- @field status 'unknown'|'unsupported'|'behind'|'current'|'ahead' Where this build sits relative to the published channel versions. 'unknown' until the /AppVersions record has loaded. 'unsupported' means older than the 'previous' channel (which includes 'deprecated' builds): the titlescreen shows an update-required dialog whose only option is Quit.
--- @field loaded boolean True once a version record (cached or fresh) has been applied.
--- @field fresh boolean True once a record has been fetched from the server this session, as opposed to the on-disk cache.
--- @field outOfDate boolean True when an update is available for this build (status is 'behind' or 'unsupported').
--- @field latestVersion nil|string The version users are expected to be on: the retail channel's version.
--- @field channel nil|string The channel this build belongs to: the highest channel whose version is at or below this build's version ('deprecated', 'previous', 'retail', 'beta', 'dev').
--- @field channelVersion nil|string The version currently published on that channel.
--- @field channels table<string, {version: string, branch: nil|string}> Every published channel keyed by name.
--- @field updatedAt nil|number Server timestamp (ms) of the record, when present.

--- The main interface to dmhub.
--- @class dmhub
--- @field version string The current version of the DMHub engine.
--- @field perRollHoldOpen boolean (Read-only) True when dmhub.Roll accepts a per-roll holdOpen callback (see RollDefinition.holdOpen). Lua checks this so it can still run on older engines, where only the global HoldAmendableRollOpen hook exists.
--- @field versionStatus AppVersionStatus (Read-only) Where this build sits relative to the app versions published on each channel (/AppVersions). Available immediately from the on-disk cache when one exists; listen to versionStatusEvent to be told when it changes.
--- @field versionStatusEvent nil|EventSourceLua (Read-only) Event source that fires 'appVersionStatus' on listening panels whenever versionStatus is recomputed, i.e. when the cached or fresh /AppVersions record is applied. nil before the monitor exists.
--- @field safeMode boolean True if the app was launched with --safe-mode: the lobby game (the titlescreen) loads no module code, so a broken Hero module can be removed.
--- @field launchedIntoGame boolean True while the app, launched with --gameid, is still in the game it was launched into. The titlescreen is not built until it leaves that game.
--- @field commandLineArguments string[] The command line arguments passed to the app.
--- @field tokenAnimations TokenAnimationsLuaInterface Registry of token animations. RegisterTeleport / RegisterDeath / RegisterTransformation register category-specific animation functions.
--- @field tokenFrames TokenFramesLuaInterface Registry of premium token frame materials. Register{...} defines a frame (albedo + normal + roughness maps and lighting parameters); a token uses it by setting token.portraitFrameMaterial to the id (and token.portraitFrame to the material's albedo asset).
--- @field devImages DevImagesLuaInterface Client for the developer image repository: Request (JSON API), Image (thumbnail bgimage ids), UploadFile, SaveAs, Fetch, OpenWeb. Admin accounts only.
--- @field systemHardwareRating number The power level of the system hardware. 1 or greater is a relatively high power system.
--- @field loadingScreenHeld boolean (Read-only) True while a Lua hold keeps the game loading screen up. See HoldLoadingScreen.
--- @field gameLoadingProgress number Game loading progress. nil = not loading a game. 0 = just started loading, 1 = fully loaded.
--- @field whiteLabel WhiteLabel The current 'white label' version of the engine this is. May be 'dmhub' or 'mcdm'
--- @field gameSystem nil|string The game system id of the current game (an entry of dmhub.availableGameSystems, e.g. 'dmhub-legacy', 'dmhub-dnd2024'), with an empty record read as the white label's default ('mcdm-drawsteel' or 'dmhub-legacy'). Readable while code mods load, so rules code can branch on it at load time. nil when no game is loaded.
--- @field whiteLabelEntityName string The name of the publisher of the product the engine is running as.
--- @field whiteLabelAppName string The name of the app the engine is running as, suitable for showing to users.
--- @field cloudFunctionsBaseUrl string Base URL for Firebase cloud functions for the current whitelabel project (e.g. https://us-central1-mcdm-385cf.cloudfunctions.net). Append the function name with a leading slash.
--- @field platform string The platform the engine is running on. Returns 'windows', 'macOS', or 'linux'.
--- @field applicationsFolder string The default operating-system folder where applications/executables live: the Program Files folder on Windows, /Applications on macOS, /usr/bin on Linux. Useful as a starting directory for a file dialog that browses for an executable.
--- @field liveEditSessions {objid: string, name: string, imageId: string, changesPending: boolean}[]|nil The active image live-edit sessions, each as a table with 'objid' (the map object being edited), 'name' (a display label), 'imageId' (the live, updating image id, suitable as a thumbnail), and 'changesPending' (true once the external editor has saved a change that has not yet been uploaded). Returns nil when there are no active sessions.
--- @field nodiagonals boolean If true, the game rules are set up to have no pythagorean theorem when calculating diagonals.
--- @field betaBranch nil|string Which branch the app is opted-in to updating from. This is not relevant if the app is being updated from Steam, Itch, or similar.
--- @field GetSelectedCharacters fun(): string[]|nil A function that can be set to tell the engine which characters are currently selected. Returns a list of token ids.
--- @field GetSelectedMonster fun(): {monsterid: string, quantity: number}|string|nil A function that can be set to tell the engine which bestiary entry monster is selected. Returns a string representing the id of the bestiary entry.
--- @field GetSelectedObject fun(): string|nil A function that can be set to tell the engine which object asset id is selected in the UI.
--- @field GetSelectedTerrain fun(): string|nil A function that can be set to tell the engine which terrain asset id is selected in the UI.
--- @field GetSelectedFloor fun(): string|nil A function that can be set to tell the engine which floor asset id is selected in the UI.
--- @field GetSelectedWall fun(): string|nil A function that can be set to tell the engine which wall asset id is selected in the UI.
--- @field GetSelectedEffect fun(): string|nil A function that can be set to tell the engine which effect asset id is selected in the UI.
--- @field SelectTerrain fun(terrainid: string): nil A function that can be set to select a terrain asset by id in the UI.
--- @field SelectFloor fun(floorid: string): nil A function that can be set to select a floor asset by id in the UI.
--- @field SelectWall fun(wallid: string): nil A function that can be set to select a wall asset by id in the UI.
--- @field SelectEffect fun(effectid: string): nil A function that can be set to select an effect asset by id in the UI.
--- @field ObjectsSelected fun(objects: LuaObjectInstance[]): nil A function that is called when objects are selected on the map, receiving a list of object instances (see DMSheetHud.Update: each entry is a LuaObjectInstance with floorid/objid set). An empty list means the selection was cleared.
--- @field GetLightingInfo fun(floorid: string): {cacheable: boolean, indoors: Color, outdoors: Color, illumination: number, shadow: {dir: Vector2, color: Color} } A function that can be set to tell the engine what the current lighting looks like. It will be called every frame to set the lighting.
--- @field ObjectEditingEnabled fun(): boolean A function that returns whether object editing mode is currently enabled in the UI.
--- @field SelectionToolEnabled fun(): boolean A function that returns whether the selection tool is currently enabled in the UI.
--- @field GetActiveClipboardItem fun(): ClipboardItem|nil A function that returns the currently active clipboard item, if any.
--- @field TokenVisionUpdated fun(): nil A function that is called when token vision has been recalculated and updated.
--- @field GetFocus fun(): Panel|nil A function that returns the currently focused UI panel, or nil if nothing is focused.
--- @field CreateLootComponent fun(): table A function that creates a loot component table for attaching to an object.
--- @field CreateTextComponent fun(): table A function that creates a text component table for attaching to an object.
--- @field GetObjectInteractives fun(): table A function that returns the list of interactive components available for objects.
--- @field ShowObjectInteractive fun(objid: string, interactiveid: string): nil A function that is called to show the object interactive UI.
--- @field CreateObjectInteractive fun(): table A function that creates an interactive component table for attaching to an object.
--- @field CreateGameHud fun(container: SheetContainer, sheethud: SheetHud): GameHud
--- @field DataStreamed fun(eventName: string, path: string, payload: string): nil
--- @field DataTransmitted fun(method: string, path: string, payload: string): nil
--- @field DistanceDisplayFunction fun(distance: number): string Given a distance in the world, converts to a string ready to be displayed to the player.
--- @field RankPrimaryToken fun(creature: Creature): number|nil Given a creature, this function should return a score to reflect how likely this creature is to be a player character. It is used so if a player has control of multiple tokens, to determine which one, by default, is considered their primary character.
--- @field EditObjectDialog fun(objids: string[]): any (Undocumented: engine-internal, not part of the modding API.)
--- @field GetActiveWhiteboardTool fun(): { tool: string, color: Color, width: number } A function that returns the currently active whiteboard drawing tool and its settings.
--- @field CancelEditing fun(sheet: table): boolean A function that attempts to cancel editing a sheet, returning true if editing was successfully cancelled.
--- @field GetSymbolTypesDocumentation fun(typename: string): nil|{name: string, type: string, desc: string}[] A function that returns documentation for symbol types of the given type name, or nil if not found.
--- @field AddCustomTranslationString fun(label: Label, text: string): nil (Undocumented: engine-internal, not part of the modding API.)
--- @field IsDialogOpen fun(): boolean Function that can be used to communicate to the engine whether a modal dialog is currently open.
--- @field OpenDocument fun(url: string) (Undocumented: engine-internal, not part of the modding API.)
--- @field DescribeDocument fun(url: string): string (Undocumented: engine-internal, not part of the modding API.)
--- @field SetTokenSize fun(token: CharacterToken, sizeid: string): nil A function that sets the size of a token to the given size id.
--- @field ShowGameContextMenu fun(entries: {text: string, tooltip: string, icon: string, click: fun(): nil}[]): nil A function that displays a context menu with the given entries when right-clicking in the game.
--- @field CreateKeyFrameComponent fun(): table A function that creates a keyframe animation component table for attaching to an object.
--- @field CreateEventHandlerComponent fun(): table A function that creates an event handler component table for attaching to an object.
--- @field CreateEventTriggerComponent fun(): table A function that creates an event trigger component table for attaching to an object.
--- @field CreateDataInputComponent fun(): table A function that creates a data input component table for attaching to an object.
--- @field CreateDataOutputComponent fun(): table A function that creates a data output component table for attaching to an object.
--- @field TokensAreFriendly fun(a: CharacterToken, b: CharacterToken): boolean|nil A function that determines whether two tokens are considered friendly to each other. Returning nil (anything but a boolean) makes the engine fall back to its own default friendliness test.
--- @field DescribeToken fun(token: CharacterToken|MonsterAssetLua): string|nil A function that returns a human-readable description of the given token.
--- @field HoldAmendableRollOpen fun(): boolean (Undocumented: engine-internal, not part of the modding API.)
--- @field DataError fun(message: string): nil Function which is called by the engine when a networking error occurs allowing display of a message to the user.
--- @field GetHeightEditingInfo fun(): nil|{opacity: number, blend: number, height: number, directional: boolean} Editor callback function: Used to determine what height editing options the user has selected in the UI. Returning nil means height editing is off.
--- @field SelectHeight fun(height: number): nil Editor callback function: Used when the user uses the eyedropper tool to select a height to notify the interface what height they selected.
--- @field GetWallHeight fun(): number Editor callback function: Used to determine the height the user is currently editing walls at.
--- @field CreateTargetableComponent fun(): table A function that creates a targetable component table for attaching to an object.
--- @field CreateCorpseComponent fun(): table A function that creates a corpse component table for attaching to an object.
--- @field TokenMovingOnPath fun(args: {token: CharacterToken, path: LuaPath, position: Vector3, delta: Vector3, distanceMoved: number, stepIndex: number}): nil A function that is called each frame while a token is moving along a path, receiving movement details.
--- @field GetSelectedEncounter fun(): {groups: {monsters: table<string,number>}[]}|nil A function that can be set to tell the engine which encounter is currently selected. The selected encounter should be deployable onto the map.
--- @field CreateAuraComponent fun(): table A function that creates an aura component to attach to an object.
--- @field ObjectDirectImport fun(string, Vector3): nil A function that is called when we directly import an object.
--- @field LiveEditSessionsUpdated fun(): nil A function that is called when the set of active image live-edit sessions changes, or when a session's state changes (a change was detected, uploaded, reverted, or closed).
--- @field PromptImageEditorSetup fun(floorid: string, objid: string): nil Called when a live-edit is requested but the user's image editor isn't set up yet (first use) or the configured editor can't be found. The handler should show the image-editor setup UI, then call dmhub.StartLiveEditForObject(floorid, objid) once the user confirms.
--- @field GetBuildingSolid fun(): boolean Editor callback function: whether the building tool is in Solid draw mode (walls plus a floor rendered at the top of the wall height, forming a solid block).
--- @field GetWallPointsInvisibleOnly fun(): boolean Editor callback function: whether the wall Edit Points tool should restrict itself to walls with invisible assets. Set by the Map Markup panel while it drives the tool, so vertex editing from markup cannot disturb visible art walls.
--- @field GetMarkupZones fun(): {panelOpen: boolean, terrainZones: boolean, footstepsMode: boolean, wallsMode: boolean, elevationMode: boolean, revision: number, zones: {locs: Loc[], color: string, angleRadians: number, label: string, labelIcon: string|nil, seamKey: string|nil, playerVisible: boolean, difficultTerrain: boolean, water: boolean, concealment: boolean, floorIndex: number}[]}|nil Editor callback function: the Map Markup panel's zone overlay feed. Returns the markup zones to render as diagonal stripes + labels on the tile height overlay, or nil for none. The feed should already have filtered the zones by the user's per-zone-type visibility preferences - the engine renders whatever arrives (player clients additionally only render zones with playerVisible set). revision must change whenever the zone data changes (or the returned list is swapped) so the overlay mesh rebuilds. panelOpen forces the wall cover lines on regardless of the mapoverlay:walls preference; wallsMode (Walls tab) additionally forces the solid-block interiors; elevationMode (Elevation tab) forces the height contours + number labels regardless of mapoverlay:elevation; terrainZones (Zones tab) forces all four built-in terrain-rule stripe types regardless of the mapoverlay:shownbuiltins preference; footstepsMode instead restricts the built-in terrain-rule stripes to WATER ONLY (set while the Footsteps tab is open, when the feed returns the footstep-surface regions - plus any water rules zones - instead of the full rules zones; water stays visible because water tiles play water sounds over painted footstep surfaces). labelIcon is an optional icon id (e.g. 'phosphor/footprints-fill.png') drawn beside the zone's label, tinted like the label text. seamKey (optional, painted zone records only) groups records of one zone type: where two records with the same seamKey share a tile edge they are separate patches, and the Director's overlay draws a dashed seam along that edge.
--- @field GetMapAuras fun(): AuraInstance[]|nil Callback function: map-level aura instances (e.g. markup zones) to register with the aura system, re-polled on every aura rebuild. Each entry must be an AuraInstance whose GetArea() returns a shape (use dmhub.CalculateShape{shape='locations'} for arbitrary tile sets). Call dmhub.RefreshMapAuras() after changing the underlying data to force a rebuild.
--- @field GetObjectEditingFilter fun(): string|nil Editor callback function: keyword filter for markup-prop editing. When this returns a keyword, objects whose Core keywords include it are shown (even locked, invisible-to-players ones, DM only) and become the only objects the mouse can select or drag - locked filtered objects drag as if unlocked, and everything else on the map is inert to object selection. The Map Markup panel's Props tab sets this while it has focus. Return nil for normal object interaction rules.
--- @field ObjectPanelOpen fun(): boolean A function that returns whether the Objects panel is currently open and on screen, regardless of whether it holds UI focus. This drives the object wiring overlay (the trigger/action plug icons drawn on the map); ObjectEditingEnabled, which is focus-derived, still governs object editing mode itself.
--- @field GetAuraLabelTooltip fun(aura: AuraInstance, token: CharacterToken|nil): string|nil A function that can be set to supply the tooltip shown when the mouse hovers an aura's in-world name label on the map. Receives the AuraInstance the label belongs to and, for token-emitted auras, the emitting token (nil for object-emitted auras). Return the tooltip text (rich text allowed), or nil for no tooltip.
--- @field FileDragGameTarget fun(info: nil|{paths: string[], target: "token"|"map", token: nil|CharacterToken}): nil Called while files dragged from the operating system move over the map with no UI panel taking them, so Lua can preview the drop. target "token": releasing sets the files' image as the token's avatar (token is that token). target "map": releasing places the files on the map as objects (Director only). Called again with nil when that ends: the drag leaves, moves to a panel or another target, or drops. Called on changes only, not every frame; dmhub.mouseScreenPosition follows the drag meanwhile.
--- @field DeleteSelectionPressed fun(): boolean Called when the Director presses Delete with no text input focused and something selected (dmhub.selectedTokens is not empty). Return true to say Lua handled it -- the tabletop removes the selected creature cards when the selection was made from them -- and the engine then does not delete the selected map tokens.
--- @field ChooseTeleporterDestination fun(info: {floorid: string, objid: string, stairwell: boolean, tokens: string[], destinations: {id: string, mapid: string, floorid: string, label: string, sameMap: boolean}[]}): boolean Called when tokens use a map teleporter that leads to more than one place (several teleporters share its link name, e.g. one stairwell serving three floors), on the client that moved or clicked them. floorid/objid name the teleporter; tokens are the token ids going through (several for an Entire Party teleporter); destinations are the other teleporters, this map's first, top floor down, each with a label (its floor's name on this map, the map's name otherwise). Let the player pick one, then call dmhub.UseTeleporter. Return true to say Lua is asking; return false (or set no handler) and the tokens go to the first destination. While a handler is set, such a teleporter also stops a token walking onto it.
--- @field supportsObjectEditingFilter boolean True when this engine build honors the dmhub.GetObjectEditingFilter callback (markup-prop keyword filtering of object visibility, selection and dragging). Callers must gate on this: on older builds the callback is accepted but never polled, so filtered props would be placed but stay invisible and unselectable.
--- @field supportsMarkupHoles boolean True when this engine build supports markup Hole zones: map auras whose AuraInstance reports GetHole() cut a real hole in the map (tile rules, fall-through map geometry, and the excavation visual). Callers must gate hole painting on this; on older builds the aura registers but no hole appears.
--- @field tokensLoggedInAs nil|string[] If the GM is forcibly logged in as a token or set of tokens so they can view through their eyes, this returns a list of the token ids that the GM is logged in as.
--- @field tokenVision nil|string[] If the GM is viewing token vision this is equal to a list of the tokenids whose vision the GM is seeing through.
--- @field blockTokenSelection boolean Whether token selection via clicking is currently blocked.
--- @field tokenInfo SheetHud The SheetHud instance that displays token information in the UI.
--- @field markupZonesSeq number A sequence number that increments whenever any floor's markup zone records change, locally or remotely. Poll it to invalidate caches built from floor.markupZones.
--- @field logicalMapSeq number A sequence number that increments whenever the logical map is recalculated (any wall or solid-terrain change on a visible floor, floor changes, map load). Poll it to invalidate caches built from data the logical map derives, such as dmhub.GetWallClimbableTilesOnFloor.
--- @field terrainRulesSeq number Like tileRulesSeq, but not moved by rebuilds of the aura index, which happen on every game update that touches a character. Creature auras on a tile are per-token state (see CharacterToken.GetAurasTouching); poll this for everything else that feeds the tile rules -- floor data, walls and solids, tilesheet assets, the logical map, the water level. Only equality is meaningful; it is not monotonic.
--- @field tileRulesSeq number A change serial for the built-in tile rules on the current map: it moves whenever anything that feeds FloorController.GetTileRulesAtLoc could have changed -- floor data patches, building-layer polygon applies (walls, floors, solids), object aura rebuilds (object Floor components move, appear or change), tilesheet asset edits, and logical-map recalculations. Poll it to invalidate caches built from dmhub.GetBuiltinTerrainZonesOnFloor or dmhub.GetWallClimbableTilesOnFloor. Only equality is meaningful; it is not monotonic.
--- @field supportsDynamicLightZones boolean (read-only) True on engine builds that support dmhub.GetDarkTiles (deterministic map light sampling for dynamic-light markup zones). Probe this before calling it: on older builds unknown dmhub properties read as nil.
--- @field popoutChildWindowsSupported boolean (read-only) True when the live popout companion process has advertised support for desktop-level child surfaces (tooltip/popup-menu/modal-child native windows parented to a popout window via panel:MoveToNativeWindow{windowType=..., parentPanel=...}). Gate any child-surface promotion on this: false means an old companion (or none attached yet), and promotion must fall back to today's in-window behavior. On older engine builds unknown dmhub properties read as nil, which is equally falsy.
--- @field frostSharedStatus string (read-only) Diagnostics for shared frost (panel frostShared): the graphics API, whether the path is available, how many panels use it, the size of the shared blur and the frame it was last made. For checking the path is live; not for gating UI.
--- @field popoutCustomTitleBarSupported boolean (read-only) True when the live Windows popout companion advertises support for borderless normal windows whose title bars are rendered in Lua. A custom-titlebar panel should stay collapsed until this becomes true; old companions ignore the creation flag and retain their native frame.
--- @field supportsPopoutTooltipPlacement boolean (read-only) True on engine builds where popout-panel tooltip placement is mirror-correct: panel.distancesToScreenEdge returns true WINDOW pixels with correct left/right sides for panels in popout windows, and tooltip promote-on-overflow places the child window at visually-correct offsets. Gate SideTooltip-style popout placement (window-edge x offsets) on this AND popoutChildWindowsSupported; on older builds the values are screen-scaled and horizontally mirrored.
--- @field diagnosticStatus string (read-only) The most important diagnostic message to display to the user currently, or an empty string if there is none.
--- @field status string
--- @field uploadQuotaTotal number The amount of data this user can upload each month, in bytes.
--- @field uploadQuotaRemaining number The remaining data this user can upload this month, in bytes.
--- @field singleFileUploadQuota number The maximum size file the user can upload, in bytes.
--- @field singleFilePatreonUpgradeMessage string The message displayed to the user explaining how to upgrade their Patreon tier to get larger single-file uploads.
--- @field tokensAvailable number (Undocumented: engine-internal, not part of the modding API.)
--- @field currentTerrainFill string|nil The terrain background the map currently has set. Nil means no background.
--- @field MapExport MapExportCameraLua The MapExport interface which allows export of a map to an image or video.
--- @field LayerCamera LayerCameraLua (Undocumented: engine-internal, not part of the modding API.)
--- @field Selection LuaSelectionController (Undocumented: engine-internal, not part of the modding API.)
--- @field tablesUpdateId number A number which increases by 1 every time the compendium assets are updated. Can save this value and then compare to it later to see if the compendium has changed at all since we last checked.
--- @field ngameupdate integer (read-only) A sequential integer that is unique to the game being updated from the cloud. Anytime this value changes we have new data from the cloud and the game is in a different state.
--- @field gameContentUpdateSeq number (read-only) Like ngameupdate, but not advanced by session pings (the periodic /usersToSessions writes every connected client makes). It changes whenever game data that matters to play changes -- characters, initiative, shared documents, map objects -- so poll it to tell whether anything has happened since a value was last seen.
--- @field checkpointContentSeq number (read-only) Like gameContentUpdateSeq, but only advanced by game updates that touch what a combat checkpoint captures: characters, map objects, initiative, and the documents registered with RegisterDocumentForCheckpointBackups. Background writes to other shared documents (presence heartbeats, settings) leave it alone, so poll it to tell whether the board has changed since a checkpoint was taken.
--- @field characterUpdateSeq number (read-only) Changes whenever a game update touches any character record (including a character being added or removed). Compare against a saved value to tell whether any character has changed since then.
--- @field nonCharacterUpdateSeq number (read-only) Changes whenever a game update touches anything other than character records: initiative, shared documents, map objects, map manifests, settings, and so on. Session pings do not count. A value computed only from character records stays valid while this is unchanged and those records are (see CharacterRecordRevision).
--- @field recentNonCharacterPaths string[] (read-only) Diagnostics: the most recent game update paths (up to 16, newest last, each prefixed with its update number) that advanced nonCharacterUpdateSeq. Each of them makes every creature rebuild its cached modifiers, so look here when they rebuild more often than expected.
--- @field dependencyWildcardTrace boolean Diagnostics: when true, each dependency scope records the Lua stack of the first token query that made it wildcard, returned by EndDependencyScope as wildcardTrace. Slower; for finding what makes a cached value depend on every token.
--- @field gameupdateid string (read-only) A guid that is unique to the game being updated from the cloud. Anytime this value changes we have new data from the cloud and the game is in a different state.
--- @field tooltipsSuppressed boolean Tooltip Suppression Mode: while true, no tooltip is displayed anywhere on this client -- panel hover tooltips, map/tile tooltips, and the token-drag movement tooltip (and with it the movement cross-section diagram it carries). Any tooltip already on screen is dismissed the moment this is set. Client-only and session-scoped: it lives on the game session, so leaving the game always restores tooltips even if a mod forgets to clear it. Intended for a mod that needs an uncluttered phase of play; prefer the core codex wrapper GameHud.SetTooltipsSuppressed(key, value), which also stops the movement cross-section diagram from being rendered at all and lets several mods hold the suppression independently.
--- @field currentRollGuid nil|string (Read-only) The guid that has been assigned to the current roll that is being previewed.
--- @field debugLog (string|{message: string, trace: string})[] All debug log messages that have been recorded.
--- @field frozen boolean If the game state is frozen. Setting this value will upload the update to the cloud immediately.
--- @field game game (read-only) the game interface.
--- @field loginUserid string The userid the user logged in with.
--- @field userid string (read-only) the userid of the current user. Note that this may be the userid the game owner is impersonating within their game. @see loginUserid to get their true id.
--- @field userDisplayName string The display name of the current user. When written to, the new display name will be sent to the cloud. Remote users will take up to a minute to reflect the new name.
--- @field unitsPerSquare number (read-only) the measurement units per square. Typically this is 5.
--- @field titleBarContainer SheetContainer A UI container suitable for containing the title bar at the top of the screen.
--- @field floorid string (read-only) the id of the current floor.
--- @field isGameOwner boolean (read-only) true if the current user has ownership privileges in the game.
--- @field isDM boolean (read-only) true if the current user has GM status in the game.
--- @field isDMOrPlayerHost boolean (read-only) true if the current user has GM status in the game OR is a player host (see dmhub.playerHostMode). Read this instead of dmhub.isDM at sites that need hosting capability (running game setup, the Monster AI, host-only writes) rather than the Director experience.
--- @field directorlessGame boolean (read-only) true if this game is directorless -- nobody plays the Director. A property of the GAME (set when it is created), so it is the same for every client and is already true when the game loads. In such a game the host's machine keeps real hosting authority (dmhub.isDMOrPlayerHost) while their user is presented and treated as a player (see dmhub.playerHostMode).
--- @field playerHostMode boolean (read-only) Player-host mode: true when this is a directorless game AND this client has real hosting status. dmhub.isDM reads false here (player vision, rules enforcement, player UI) while dmhub.isDMOrPlayerHost keeps reporting the real hosting status. Derived from the game record, so it is correct from load with no arming step -- set GameInfo.directorless at creation (lobby:CreateGame{directorless = true}) rather than switching it on in-session. To let one client act as Director anyway for debugging, see dmhub.playerHostModeSuppressed; to make a Director play as a player host in an ordinary game, see dmhub.playerHostModeForced.
--- @field playerHostModeSuppressed boolean Debug/recovery escape hatch: while true, THIS client acts as the Director in a directorless game instead of as a player host. Client-only and session-scoped -- it does not touch the game record, so no other player is affected. Changing it flips dmhub.isDM, which forces the same full view-as-player refresh the Director's 'view as player' command uses, so expect the game to reload; it is a debugging action, not a normal-play one. Setting it has no effect (and causes no refresh) in a game that is not directorless. Starts true when the app was launched with the `--director` command-line flag (a debug Director window into a directorless game, e.g. New Director Window on a player host), so such a client is the Director from its first frame with no refresh.
--- @field playerHostModeForced boolean Testing switch: while true, THIS client plays as a player host (see dmhub.playerHostMode) even in a game that is not directorless -- the Director keeps real hosting authority (dmhub.isDMOrPlayerHost, the map-script election, host-permission elevation) but dmhub.isDM reads false, so they get player vision, player UI and rules enforcement. The Encounter of the Week authoring test uses it to play an encounter the way its players will. Client-only and session-scoped: it does not touch the game record, it survives the refresh it causes, and it resets when the game is left or the app restarts. Changing it forces the same full refresh as view-as-player when it changes dmhub.isDM (no refresh for a client without hosting status). dmhub.playerHostModeSuppressed still wins over it.
--- @field directorlessPlay boolean (read-only) true when this client is playing with nobody in the Director's chair: a directorless game (dmhub.directorlessGame), or one this client forced into player-host mode (dmhub.playerHostModeForced). For automation that would otherwise wait on a Director.
--- @field inGame boolean (read-only) true if we are currently in-game
--- @field isStandalone boolean (read-only) true when the app runs outside Steam (standalone mode: --standalone, or standalone.txt next to the executable) and signs in through Steam in the browser.
--- @field isLobbyGame boolean (read-only) true if in lobby
--- @field currentUserStatusMessage nil|string (Undocumented: engine-internal, not part of the modding API.)
--- @field gameid string (Read-only) The gameid of the current game.
--- @field screenSpaceCursorSurface nil|string Switches shared mouse cursors between world space and screen space. nil (the default) is normal map sharing: everyone's cursor is shared as a position on the current map. Set it to a surface id (any string, e.g. "eotwstage") while a full-screen UI surface is up and this client's cursor is shared as a position on the screen instead, and only other players' cursors on the same surface id are shown, drawn above the UI. Set it back to nil when the surface goes away. Honours the same settings as map cursors (Player/Director Mouse Cursors Shared, Hide Other Player's Cursors). Clients on an engine without this mode do not show screen-space cursors.
--- @field editorMode boolean (Read-only) returns true if the user is doing some kind of map/game editing, rather than in normal play mode.
--- @field undoState table (Read-only) Returns a table describing the current undo/redo state for user editing actions.
--- @field undoDisabled boolean True turns off the ordinary undo/redo stack for the rest of this game: no edit is recorded, and Ctrl+Z / Ctrl+Y, dmhub.Undo() and dmhub.Redo() reach nothing. Setting it true drops anything already on the stacks. Panels that listen for the undo/redo input events (such as Turn Rewind) still receive the keys. Resets when the game is left.
--- @field connectionErrorStatus ConnectionErrorStatus The current connection error status, if any. Used to display connection issues to the user.
--- @field writeErrors WriteReceipt[] A list of failed and unconfirmed write receipts that haven't been acknowledged. Each entry is a WriteReceipt with path, method, failureReason, isFailed, isUnconfirmed, and acknowledged fields.
--- @field pendingWriteCount number The number of writes currently pending (in-flight to the cloud).
--- @field durableObjectSeq number Latest sequence number stamped by the Durable Object game server on inbound messages. The DO resets this counter to 0 on every cold start/hibernation wake. Returns 0 if the current game is not DO-backed or no seq has been received yet.
--- @field gameServerConnected boolean True when the connection to the game server is healthy. Firebase-backed games always report true; WebSocket-backed games reflect the live socket state -- false while disconnected or mid-reconnect.
--- @field patronTier number The Patreon tier level of the current user. 0 means not a patron.
--- @field patreonUserId string The Patreon user id linked to this account, or nil if no Patreon account is linked. Mirrored live from /Patrons, so it is available immediately with no round trip. Use this -- NOT patronTier -- to tell whether a Patreon account is linked: patronTier is a hardcoded 3 on MCDM white-label builds.
--- @field patreonOrgEntitlements {orgid: string, entitled: boolean, active: boolean, cents: number, campaignId: string}[] A list of the creator organizations this account has Patreon entitlements to, each {orgid, entitled, active, cents, campaignId}. Mirrored live from /Patrons, so it updates within seconds of the user pledging -- no refresh call needed. Gate on `entitled`, not `active`: a lapsed patron of an org whose creator chose to let entitlements persist keeps entitled = true. Empty if no Patreon is linked.
--- @field patreonDevGrantActive boolean True while the hidden admin "patreondevgrant" preference is on AND this is an admin account: every creator organization then reads as a top-tier, entitled pledge (patreonOrgEntitlements, IsEntitledToOrg, map pack tiers, Patreon-included modules) and patronTier reports the top DMHub tier. Explicit SetPatreonOrgOverride entries still win for their org. Always false for non-admins, whatever the preference says.
--- @field patreonOrgOverrides table<string, integer> The session Patreon overrides in force, as a table of orgid -> cents (see SetPatreonOrgOverride). Empty when none.
--- @field patreonLinkedAt number Unix timestamp in milliseconds of when this account's Patreon was linked, or 0 if it is not linked.
--- @field patreonPledgeTier number The raw Patreon tier recorded for this account (0-4), ignoring the MCDM white-label override that makes patronTier always report 3. DMHub campaign only: this is the DMHub Patreon's patron ladder and says nothing about whether the user is a patron of any creator organization in the app -- for that, use patreonOrgEntitlements / IsEntitledToOrg. A user can be tier 4 here with no MCDM membership at all, and vice versa. Use for reporting the user's actual DMHub pledge; use patronTier to gate features.
--- @field subscriptionTier number The subscription tier level of the current user. 0 means no subscription.
--- @field isAdminAccount boolean True if the current user has admin privileges on their account.
--- @field isAdminGame boolean (Undocumented: engine-internal, not part of the modding API.)
--- @field hasStoreAccess boolean (Read-only) controls whether there is a store in this version of the app.
--- @field networkLogLevel number The log level we use for networking messages. 0 = all, 1 = information, 2 = warning, 3 = error, 4 = exception, 5 = none
--- @field activeObjectsPath string The game path pattern pointing to active objects. Can be used with monitorGame on a panel to monitor for object changes.
--- @field users string[] (Read-only) A list of userids of all users in the game. You may call @see GetSessionInfo to find more information about each of them.
--- @field despawnedTokens CharacterToken[] (Read-only) A list of all tokens that are on the current map but despawned from it.
--- @field despawnedTokensCount number (Read-only) The number of despawned tokens on this map.
--- @field allTokens CharacterToken[] (Read-only) A list of all tokens active and deployed on the map.
--- @field allTokensIncludingObjects CharacterToken[] (Read-only) A list of all tokens active and deployed on the map, including object tokens.
--- @field allObjectTokens CharacterToken[] (Read-only) A list of all object tokens active and deployed on the map.
--- @field selectedTokens CharacterToken[] The list of currently selected tokens. Can be set to change the selection. Besides tokens on the live map it can hold characters with no token there (a tabletop card's creature that is off every map, or on a map in another window): those come last, are the wrappers dmhub.GetCharacterById returns (no board presence; check dmhub.GetTokenById(tok.charid) when it matters), and move to the board selection when the creature arrives on the live map.
--- @field selectedTokensSeq integer (Read-only) A number that changes whenever the selection (dmhub.selectedTokens) changes, so a poller can tell cheaply when to re-read it.
--- @field currentToken nil|CharacterToken (Read-only) the token the player is assumed to be currently controlling -- the token they have control of and is selected, or their primary character. May return nil, though it won't if the player has a PC assigned to them. When the current token is a selected character with no token on the live map (see dmhub.selectedTokens), this is its off-board wrapper.
--- @field selectedOrPrimaryTokens CharacterToken[] (Read-only) a list consisting of the tokens selected, or the 'primary' token of the player if there is one. This can be used to get the token the player is presumably acting as if they perform an action. May return an empty list but does not return nil. Includes selected characters with no token on the live map (see dmhub.selectedTokens).
--- @field primaryCharacter CharacterToken|nil (Read-only) the primary character for the current player. This can be an off-map token.
--- @field tokenHovered nil|CharacterToken (Read-only) Gets the currently hovered token, or nil if there is none.
--- @field modMergeInfo nil|{numFiles: number, conflicts: nil|string[]} (Undocumented: engine-internal, not part of the modding API.)
--- @field modKeys {ctrl: nil|boolean, alt: nil|boolean, shift: nil|boolean} Returns which mod keys are currently depressed. While files dragged in from the operating system are over the window (and in their dropfiles handler) the keys are read from the OS, since the drag source has the keyboard focus.
--- @field mouseWheel number Returns a positive or negative number if the mousewheel has been moved this frame, based on the direction. Returns 0 if the mousewheel has not been moved this frame.
--- @field harnessMode nil|string (Read-only) The test-harness name passed via --harness on the command line, or nil when not launched in harness mode. Dev builds only. See TEST_HARNESS_PLAN.md.
--- @field harnessArgs nil|string (Read-only) The raw string passed via --harness-args on the command line, or nil. Interpretation (typically JSON) is up to the Lua harness.
--- @field screenDimensions Vector2 (Read-only) The current screen dimensions in pixels as a Vector2 (width, height). Each read makes a new Vector2; per-frame code should read screenWidth and screenHeight instead.
--- @field screenDimensionsBelowTitlebar Vector2 (Read-only) The screen dimensions in pixels below the title bar as a Vector2 (width, height). Each read makes a new Vector2; per-frame code should read screenWidth and screenHeightBelowTitlebar instead.
--- @field screenWidth number (Read-only) The screen width in pixels. Unlike screenDimensions, reading it allocates nothing.
--- @field screenHeight number (Read-only) The screen height in pixels. Unlike screenDimensions, reading it allocates nothing.
--- @field screenHeightBelowTitlebar number (Read-only) The screen height in pixels below the title bar (screenDimensionsBelowTitlebar.y). Reading it allocates nothing.
--- @field cursorIds string[] (Read-only) The ids of the registered mouse cursors, as an array of strings. Useful to feature-detect a cursor id before using it in hoverCursor: assigning an id not in this list silently falls back to the default cursor.
--- @field cameraPosition Vector2 (Read-only) The camera's center position in world coordinates as a Vector2 (x, y). This is the point in the game world that the camera is looking at.
--- @field cameraZoom number (Read-only) The camera's orthographic size (half the visible height in world units). Smaller values mean more zoomed in. The full visible height is cameraZoom * 2.
--- @field cameraBounds {x1: number, y1: number, x2: number, y2: number} (Read-only) The visible area of the screen in world coordinates as a table {x1, y1, x2, y2} where (x1,y1) is the bottom-left corner and (x2,y2) is the top-right corner.
--- @field cameraUsableBounds {x1: number, y1: number, x2: number, y2: number} (Read-only) The usable visible area (excluding HUD docks) in world coordinates as a table {x1, y1, x2, y2}. This is the 'world' area between the left and right docks.
--- @field uiVerticalScale number (Read-only) The vertical scale factor of the UI compared to a reference 1920x1080 resolution.
--- @field uiVerticalScaleBelowTitleBar number (Read-only) The vertical scale factor of the UI below the title bar compared to a reference 1920x1080 resolution.
--- @field uiscale number (Read-only) the amount the ui is being scaled by horizontally.
--- @field debugPixelValue number (Undocumented: engine-internal, not part of the modding API.)
--- @field serverTime number (Read-only) The server time in seconds. Server time is designed to be the same (or at least as close as possible) across all computers connected to the game.
--- @field serverTimeMilliseconds number (Read-only) The server time in milliseconds. Server time is designed to be the same (or at least as close as possible) across all computers connected to the game.
--- @field infoBubbles table<string, InfoBubbleHudLua> (Read-only) The info bubbles available on the current map.
--- @field initiativeQueue nil|InitiativeQueue The initiative queue. Note: check to make sure it's not nil and that the hidden member isn't set to check if initiative is active.
--- @field tabletopMode boolean Tabletop mode: the screen shows a table and the map is shown only inside map window panels, which display it with the bgimage "#MapView" (a panel showing it sees just the part of the map under it, and becomes the area the map takes input in, centres on and clamps to). With no such panel the map is hidden and takes no input. While on, leaving a map freezes its window into "#MapSnapshot:<mapid>" and remembers its view, floor and zoom, which entering the map again restores. Off restores the full-screen map. Client-only.
--- @field mapTransitionMapId nil|string (read-only) Tabletop mode: the map a map change shown inside the map windows is heading to, from the moment Travel() starts it until the window has been uncovered; nil otherwise. A change that falls back to the full-screen loading screen clears it. Before the map is current, the window waiting for it can show that it is loading; once it is current, see mapTransitionCovered.
--- @field mapTransitionCovered boolean (read-only) Tabletop mode: true while the window that has just taken the map named by mapTransitionMapId should stay covered by what it showed before (its snapshot), because the new map is still building or loading its images. When it turns false the window's cover should fade out over about 0.3 seconds; mapTransitionMapId clears when that is done.
--- @field mapWindowPictureVisit boolean (read-only) Tabletop mode: true while the engine is visiting maps behind a cover to take their windows' pictures (SetTabletopWindowMaps). A map change seen meanwhile is not the user's: the tabletop must not bring windows forward, flash or refocus them.
--- @field mapViewportActive boolean (read-only) Tabletop mode: true while a map window panel is showing the live map ("#MapView").
--- @field tabletopSurface string Tabletop mode: the table's surface. One of "leather" (the playmat with the debossed wordmark, the Codex's default), "stone" (DMHub's default: matte cleft slate with the DMHub dragon chiselled into it; DMHub only, leather in the Codex), "felt" (green card-table felt with the logo burnt into it), "stars" (Sea of Stars: a slowly drifting nebula and twinkling stars with the logo glowing in it), "marble" (polished white marble with the logo chiselled into it), "darkmarble" (the same in polished black marble), "llianar" (white marble veined with gold, the logo gilded, a glint sweeping across it now and then), "soulkiller" (spectral mist: teal fog drifting, souls rising, the logo as a ghost), "terransteel" (etched Damascus gunmetal, the logo engraved and heating to a forge glow now and then), "zodiakol" (molten obsidian: cracked black glass with heat glowing in the cracks and the logo as molten metal) or "custom" (the image in dmhub.tabletopSurfaceImage, scaled to cover the screen). "table:<id>" is a table made in the Table Studio and put live (dmhub.GetLiveTables), drawn as the default until its images load; a built-in put live from the studio draws its live version the same way. Any other value means the white label's default ("stone" in DMHub, "leather" in the Codex). Takes effect at once, frosted panels included. Client-only; not saved.
--- @field tabletopSurfaceImage nil|string Tabletop mode: the image the "custom" table surface shows, by image id (a cloud asset id, an "md5:" id or a built-in image path), or nil. Drawn to cover the screen: scaled to fill it with its aspect kept, centred and cropped. Until it has loaded, or if it can't be loaded (or is a video), the white label's default table is drawn. Client-only; not saved.
--- @field mouseOutsideMapView boolean (read-only) Tabletop mode: true while the mouse is outside the live map window, or no window shows the map, so the map under the mouse is hidden and takes no input. A creature dragged from a panel and dropped there fires the global event 'tabletopCreatureDropped' {monsterid, monsterids, charids, quantity, screenx, screeny}; a token dragged off the map fires 'tabletopTokenDropped' {charid, charids, screenx, screeny}. screenx/screeny are pixels from the top-left of the screen. Neither fires over a UI panel.
--- @field tabletopDragSurface nil|string (read-only) Tabletop mode: what a drag released now would land on. "map" while the placement preview (the ghost of a character or creature dragged from a panel or a table card) is showing in the live map window; "table" over the bare table: outside the live map window, with no UI panel under the mouse (the panel being dragged doesn't count), where a drop fires 'tabletopCreatureDropped'. nil otherwise: over a UI panel, inside the window with no preview showing, or with the view off.
--- @field tabletopTokenDrag nil|string[] (read-only) Tabletop mode: while tokens dragged off the live map window are over the bare table, their charids (the grabbed token first). A release now cancels the move and fires 'tabletopTokenDropped' with these ids, so this is where to show the cards that drop would make; the map shows no move preview meanwhile. nil whenever no token drag is over the table, including over a UI panel, where a release does nothing.
--- @field tokenDropTargetUnderMouse nil|Panel (read-only) The token drop target panel (a panel with tokenDropTarget = true) that a map token dragged and released at the mouse now would be dropped onto, or nil. Answers whether or not a drag is in progress. During a panel drag the dragged panel is looked past, so it also says which drop target a dragged panel is over (read it from the dragging event).
--- @field panelDropSurface nil|string (read-only) Where a panel being dragged (a journal row, say) would land if released now. "map" over the visible map: anywhere off the UI normally, or inside the live map window in tabletop mode. "table" over the bare table in tabletop mode. nil over any UI panel (the panel being dragged doesn't count), or when no game is showing. Unlike tabletopDragSurface it needs no placement preview, so it suits drags that are not creatures; read it from the drag's dragging/drag events.
--- @field panelDropPanel nil|Panel (read-only) The UI panel a panel being dragged would be released onto: the frontmost panel under the mouse, the one that makes panelDropSurface nil (the panel being dragged doesn't count). nil whenever panelDropSurface is not nil, when a popup is up, or when no game is showing. Walk its parents to ask which window a drop is over; read it from the drag's dragging/drag events.
--- @field mouseScreenPosition Vector2 (read-only) The mouse position in screen pixels from the top-left corner of the screen: the same measure as the screenx/screeny of the tabletop drop events.
--- @field companionChannel CompanionChannelLua The Codex <-> Companion channel: send events/requests to, and receive them from, the desktop Companion windows.
--- @field inCharacterSheet boolean If the player is viewing their character sheet.
--- @field useParallax boolean (Read-only) if true the app is using parallax features.
--- @field parallaxRatio number The current parallax ratio the game is using.
--- @field settingsChangesRequireRestart boolean If true, some important settings have been changed so the user should be urgently prompted to restart the app.
--- @field termsOfServiceUpToDate boolean (Undocumented: engine-internal, not part of the modding API.)
--- @field canSafelyYield boolean (Undocumented: engine-internal, not part of the modding API.)
--- @field inCoroutine boolean Returns true if we are currently running in a coroutine.
--- @field PlaceholderNil any A stand-in for nil when we want to put it in a table.
--- @field debugPropertyOutput string Engine debugging and performance information.
--- @field discordStatus {account: 'unsupported'|'off'|'notlinked'|'linking'|'connecting'|'ready'|'error', provisional: boolean|nil, provisionalUnavailable: boolean|nil, accountError: string|nil, displayName: string|nil, deviceCode: string|nil, deviceUrl: string|nil, deviceExpiresIn: number|nil, voice: 'off'|'joining'|'connecting'|'connected'|'disconnected', voiceGameId: string|nil, voiceError: string|nil, muted: boolean, pushToTalk: boolean|nil, deafened: boolean|nil, transmitting: boolean, inputVolume: number|nil, outputVolume: number|nil, noiseSuppression: boolean|nil, krisp: boolean|nil, autoGainControl: boolean|nil, echoCancellation: boolean|nil, sensitivityAutomatic: boolean|nil, sensitivity: number|nil, participants: {id: string, userid: string|nil, name: string, speaking: boolean, isSelf: boolean, volume: number|nil, localMute: boolean|nil}[], discordId: string|nil, avatar: string|nil, socialRevision: integer|nil, messageRevision: integer|nil, unreadTotal: integer|nil, joinable: boolean|nil, joinSecret: string|nil, inviteRevision: integer|nil} (read-only, PROTOTYPE) The Discord account link and voice state. account is 'unsupported' outside the MCDM white label on Windows/macOS and 'off' when the Discord integration is off; 'ready' means signed in to Discord. provisional is true when that is a provisional account (no Discord account linked; see DiscordUseProvisional), which can link Discord at any time; provisionalUnavailable is true once the server has said provisional accounts are not available. accountError can be set while 'ready' when a provisional player's link attempt failed. While a code sign-in (DiscordLinkWithCode) waits, deviceCode is the code to show, deviceUrl the page to enter it on, and deviceExpiresIn the seconds left. voice describes this game's Discord call, and voiceGameId names the game whose call it is (see DiscordJoinVoice). muted is the user's choice; pushToTalk is true while the Push to Talk key is held (the mic is open then even when muted); transmitting is true while our own voice is going out. inputVolume is 0-100, outputVolume 0-200. sensitivityAutomatic and sensitivity (dB, -100 to 0) are the input sensitivity. krisp is true when noise suppression uses Krisp noise cancellation (its library and models shipped with this build). participants are the people in the call: id is their Discord id, userid their Codex userid (when they joined with one), volume (0-200, 100 normal) and localMute are how this user hears them. Friends and messages: discordId and avatar (a bgimage) are the linked user's; socialRevision goes up whenever a friend, request, block or a friend's presence changes, and messageRevision whenever a direct message arrives or is sent, so a panel can poll them and re-read; unreadTotal counts direct messages not yet read (see DiscordMarkRead); joinable is true while our presence can be joined, which DiscordSendInvite needs, and joinSecret is then what friends get to join us (the Steam connect string: dshub1:<gameid> for a game, dshub2:<kind>:<payload> for a party Lua advertises). inviteRevision goes up whenever a Discord invite or Ask to Join request arrives, changes or is answered (DiscordGetInvites).
--- @field discordMicLevel number|nil (read-only, PROTOTYPE) The user's microphone level in dB, -100 (silence) to 0 (loudest), on the same scale as the input sensitivity threshold. Measured from the audio Discord captures, so it is nil when not in a call or while Discord is not capturing. Smoothed: it rises at once and falls at 60 dB a second.
--- @field steamFriendsRevision integer (read-only) Goes up whenever the Steam friends list changes: a friend added or removed, a friend's online state, name or game, their rich presence, or an avatar finishing loading. Poll it and re-read dmhub.GetSteamFriends() only when it moves. Stays 0 without Steam.
--- @field mergedTitleBarAvailable boolean True when this platform supports merging the native title bar into the app's own bar (Windows standalone, not under Wine/Proton). Gate all merged-title-bar UI on this.
--- @field titleBarChromeMode string Which merged-title-bar implementation is active: 'nccalcsize' (keep the captioned window style, reclaim the caption's pixels via WM_NCCALCSIZE -- the default) or 'strip' (legacy WS_CAPTION removal). 'unsupported' where merging is unavailable.
--- @field windowMaxButtonState string Interaction state of the native maximize-button zone registered via SetTitleBarHitRegions: 'none', 'hover' or 'pressed'. The engine fires the 'windowMaxButtonState' global event when this changes; read it there to drive the control's hover/press visuals, since the app's gui never receives mouse events over a native zone.
--- @field windowMaximized boolean True while the application window is maximized. Use to choose between the maximize and restore glyphs.
--- @field supportsWorldDistortions boolean (read-only) True on engine builds that support dmhub.CreateWorldDistortion and WorldDistortionHandleLua.
--- @field supportsWorldAtmosphere boolean (read-only) True on engine builds that support dmhub.CreateWorldAtmosphere and WorldAtmosphereHandleLua.
--- @field supportsWeatherShelter boolean (read-only) True on engine builds that support dmhub.CreateWeatherShelter and WeatherShelterHandleLua.
--- @field supportsParticleSystems boolean (read-only) True on engine builds that support dmhub.CreateParticleSystem and ParticleSystemHandleLua.
--- @field availableGameSystems table[] (Undocumented: engine-internal, not part of the modding API.)
--- @field rulerToolActive boolean Whether the ruler measurement tool is currently active.
--- @field rules table (Undocumented: engine-internal, not part of the modding API.)
--- @field forceRefreshLogin boolean When set to true, forces a refresh of the login state on the next frame.
dmhub = {}

--- TestFunction
function dmhub.TestFunction() end

--- Keep the game loading screen up past the point the game has finished loading. Call BEFORE entering the game (it survives the switch into the game and every codemod reload). While held, the engine runs the lobby:EnterGame arrival callback behind the loading screen instead of after it clears, and the screen stays until ReleaseLoadingScreen() -- or a 20s safety timeout, which each further call re-arms -- so arrival work (map travel, token placement, presenting a full-screen dialog) is never seen happening. Leaving the game clears the hold.
function dmhub.HoldLoadingScreen() end

--- Release a HoldLoadingScreen() hold: the loading screen fades out over whatever is on screen now. Harmless when nothing is held.
function dmhub.ReleaseLoadingScreen() end

--- Returns the image-editing applications detected as installed on the user's machine, each as a table with 'name' (friendly display name) and 'path' (full path to the executable on Windows, or the .app bundle on macOS), sorted by name. Detection works on Windows (via the registry uninstall and 'App Paths' keys) and macOS (by scanning /Applications and ~/Applications for known editor bundles); Linux returns an empty list. Intended to populate an editor chooser so the user can pick an installed editor without browsing for it.
--- @return {name: string, path: string}[]
function dmhub.DetectImageEditors() end

--- Uploads the pending changes for the given live-edit session (an object id, or a generic session id from dmhub.StartLiveEditImage). The session stays active so further edits can be made.
--- @param objid? string
function dmhub.UploadLiveEditChanges(objid) end

--- Aborts the given live-edit session (an object id, or a generic session id from dmhub.StartLiveEditImage), restoring the original image and discarding all changes made during the session.
--- @param objid? string
function dmhub.RevertLiveEditChanges(objid) end

--- Closes the given live-edit session (an object id, or a generic session id from dmhub.StartLiveEditImage), keeping the most recently uploaded image (or the original if nothing was uploaded).
--- @param objid? string
function dmhub.CloseLiveEditSession(objid) end

--- Starts a live-edit session for the object with the given floor/object id. Used by the image-editor setup prompt to begin live editing once the user has chosen an editor.
--- @param floorid? string
--- @param objid? string
function dmhub.StartLiveEditForObject(floorid, objid) end

--- Whether the user still needs to set up their image editor before live editing (true on first use, or when the configured editor can't be found). Use this to decide whether to show the editor-setup prompt (dmhub.PromptImageEditorSetup) before starting a custom live-edit session via dmhub.StartLiveEditImage.
--- @return boolean
function dmhub.ImageEditorNeedsSetup() end

--- Starts a generic live-edit session on the image with the given id ('guid'), opening it in the configured external editor and listing it in the live-edit dialog alongside object sessions. 'name' is the dialog label. When the user clicks Upload Changes, the edited image is uploaded and 'commit' is called with the new raw image id (prefix it with 'md5:' to use as a bgimage); the session stays active so further edits can be made. 'revert' (optional) is called when the user reverts (use it to restore the original image); 'close' (optional) when they close the session. 'id' optionally sets a stable session id (defaults to a fresh guid). Does nothing if the image cannot be opened for editing. Check dmhub.ImageEditorNeedsSetup() first and show dmhub.PromptImageEditorSetup if needed.
--- @param options {guid: string, name: nil|string, id: nil|string, commit: fun(newImageId: string), revert: nil|fun(), close: nil|fun()}
function dmhub.StartLiveEditImage(options) end

--- Recreates the title screen UI from scratch.
function dmhub.RecreateTitlescreen() end

--- Purges the player's app preferences. This will wipe all settings that are stored as 'preference' type settings.
function dmhub.PurgePrefs() end

--- This accepts a key and returns a possibly modified version of the key that makes it suitable to store in the database. All keys of tables must be safe if we are to store them in the cloud. '.', '$', '[', ']', '#', '/' and non standard ascii characters or non-printable characters are not allowed as keys that will be stored in the cloud.
--- @param key? string
--- @return string
function dmhub.SanitizeDatabaseKey(key) end

--- Unloads the mod with the given instance guid from the game.
--- @param instanceGuid? string
function dmhub.UnloadMod(instanceGuid) end

--- Sends tokens through a map teleporter to the destination the player picked: the second half of dmhub.ChooseTeleporterDestination. args.floorid and args.objid name the teleporter, args.tokens is a list of token ids, args.destination is the id of the chosen destination teleporter. Returns false if the teleporter or destination no longer exists.
--- @param args {floorid: string, objid: string, tokens: string[], destination: string}
--- @return boolean
function dmhub.UseTeleporter(args) end

--- Performs a polygon boolean operation (Clipper, even-odd fill -- the same library the floor editing pipeline uses). Each subject/clip polygon is either a flat {x1,y1,x2,y2,...} ring or a structured {points = ring, holes = {ring,...}} table; coordinates are in whatever space the caller uses (e.g. tile coordinates) and come back in the same space. operation defaults to 'difference' (subjects minus clips). Returns a list of structured {points, holes} polygons; islands nested inside holes come back as separate entries.
--- @param args {subjects: (number[]|{points: number[], holes: number[][]})[], clips: (number[]|{points: number[], holes: number[][]})[], operation: nil|"difference"|"intersection"|"union"|"xor"}
--- @return {points: number[], holes: number[][]}[]
function dmhub.ClipPolygons(args) end

--- Returns documentation for all public members of the given Lua type, including names, types, and descriptions, as {fields = {...}}. Types registered with RegisterGameType are answered by lua-core's GetRegisteredTypeDocumentation; nil if the type is unknown.
--- @param typeid string The name of the type to query information about.
--- @return nil|{fields: {name: string, type: 'Method'|'Property'|'Field', documentation: string|nil, typeSignature: string|nil}[]}
function dmhub.GetTypeDocumentation(typeid) end

--- Registers an event handler for the named global event that the engine can fire. Returns a unique id that can later be passed to @see DeregisterEventHandler to deregister and stop listening for this event.
--- @param eventName string The name of the event to respond to.
--- @param fn fun(...: any): boolean? Called with the event's arguments when it is raised. Returning true reports the event as handled (swallowed).
--- @return string The handler id, for DeregisterEventHandler.
function dmhub.RegisterEventHandler(eventName, fn) end

--- Deregisters an event handler, so that it is no longer managed by the event system.
--- @param guid? string
function dmhub.DeregisterEventHandler(guid) end

--- Fires the given global event
--- @param eventid string
--- @param arg any
function dmhub.FireGlobalEvent(eventid, arg) end

--- Renders any Lua value, including nested tables, as a readable string. Suitable for debug output.
--- @param val any
--- @return string
function dmhub.TableToString(val) end

--- Forces the character sheet to be re-built. This can be an expensive operation and is mostly designed to be used during development if you change the code driving the character sheet. Doing this unnecessarily will cause lots of character sheet slowdowns.
function dmhub.RefreshCharacterSheet() end

--- GetTextureLoadEvent
--- (Undocumented: engine-internal, not part of the modding API.)
--- @return EventSourceLua
function dmhub.GetTextureLoadEvent() end

--- Asynchronously retrieves the width and height of an image by its asset id, calling the callback with the result.
--- @param id string The image asset id to query.
--- @param callback fun(info: {width: number, height: number}|nil): nil Called with image info or nil if the image could not be loaded.
function dmhub.GetImageInfo(id, callback) end

--- Returns an array of numbers representing the current audio volume at each frequency. Can be used to visualize the sounds currently being emitted by the engine.
--- @return number[]
function dmhub.GetAudioSpectrum() end

--- UpdateGame
function dmhub.UpdateGame() end

--- This rebuilds the main user interface from scratch. It will be performance intensive and should usually only be done if we are loading and unloading mods during development.
function dmhub.RebuildGameHud() end

--- If we are currently loading a mod, returns that mod's interface. Otherwise will return nil.
--- @return CodeModInterface
function dmhub.GetModLoading() end

--- RegisterOnInitAssetsFunction
--- @deprecated
--- @param fn? any
function dmhub.RegisterOnInitAssetsFunction(fn) end

--- Makes it so fn will be called anytime a mod is unloaded.
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param fn fun(moduleid: string): nil
function dmhub.RegisterOnUnloadModFunction(fn) end

--- This rebuilds the token ui interfaces that show over tokens. Normally only used during development.
function dmhub.InvalidateTokenUI() end

--- Requests a rebuild of the aura index (object auras, creature auras, and the map auras polled from dmhub.GetMapAuras), and refreshes creature state that depends on it. Call after changing the data behind dmhub.GetMapAuras (e.g. markup zone edits).
function dmhub.RefreshMapAuras() end

--- Deterministic gameplay light sampling: returns the candidate tiles whose computed light level is at or below threshold (0..1), so threshold 0 means dark wherever no light reaches. A tile's level is the light ADDED by light sources -- the floor's ambient (day/night, indoor/outdoor) is ignored -- taken as the strongest single light reaching it (token settings lights, token Lua/wielded lights, object Light components; falloff to zero at each light's radius; shadowed by light-blocking walls and object occlusion), MINUS the strongest Darkness component reaching it (clamped at 0), with magical light then applied as a floor so it shines through darkness -- deliberately not the renderer's additive composition, which saturates at 1.0 and makes tiles threshold-immune. All animation (flicker, fades, transient light effects) is excluded so every client computes the same answer. Candidates come from either the inclusive tile rect x1,y1..x2,y2 or a flat interleaved locs array {x1,y1,x2,y2,...}. Returns {state=<hash string>, locs=<flat interleaved dark tiles>}, or nil when the result's state equals knownState (poll cheaply by passing the last state back). levels=true adds levels=<each candidate's light level 0..1, candidate order> and always returns a result (debug readout). Tokens hidden from players never contribute light (players' clients cannot see them); light-source OBJECTS contribute even when their gizmo sprite is player-invisible, matching the renderer.
--- @param args {floorIndex: number, threshold: number, x1: number|nil, y1: number|nil, x2: number|nil, y2: number|nil, locs: number[]|nil, knownState: string|nil, levels: boolean|nil}
--- @return nil|{state: string, locs: number[], levels: number[]|nil}
function dmhub.GetDarkTiles(args) end

--- Gets a UI container suitable for putting a UI into for the given floor. panelid is a unique id you can provide for your interface name.
--- @param floorid string
--- @param panelid string
--- @return SheetContainer
function dmhub.GetWorldSpacePanel(floorid, panelid) end

--- Creates an object importer that will handle uploading objects to the cloud. paths should specify paths to image files containing objects; imageids may be given instead to import already-uploaded images (ImageManager image ids, optionally md5:-prefixed, or image asset guids). If breakup is specified, the files will automatically be broken into sheets, otherwise an image will be treated as one object. Threshold controls the sensitivity of the breakup.
--- @param options {paths: string[]|nil, imageids: string[]|nil, threshold: number|nil, breakup: boolean|nil}
--- return ObjectImportLua
--- @return any
function dmhub.CreateObjectImporter(options) end

--- Import
--- @deprecated
--- @param value? any
function dmhub.Import(value) end

--- Captures a screenshot of the current frame and begins a new bug report. The callback is invoked with a BugReport object once the screenshot has been captured. Call this before showing any bug report dialog so the screenshot shows the screen as the user saw it.
--- @param callback fun(report: BugReportLua)
function dmhub.BeginBugReport(callback) end

--- Reads the user survey definition from the cloud and calls callback(survey, error). survey is a table with id, title, intro, completedMessage, thanks, and a questions list (each with id, type ('rating', 'select', 'multiselect' or 'text'), prompt and type-specific fields), or nil if no survey is published. error is nil on success.
--- @param callback fun(survey: nil|table, error: nil|string)
function dmhub.GetSurvey(callback) end

--- Reads the local user's survey response record from the cloud and calls callback(response, error). response is nil if the user has not completed the survey; otherwise a table with surveyId and answers (keyed by question id). error is nil on success.
--- @param callback fun(response: nil|table, error: nil|string)
function dmhub.GetSurveyResponse(callback) end

--- Uploads the local user's survey response, replacing any previous response. answers is a table keyed by question id; surveyId records which survey revision was answered. The record is stamped with the userid, app version, platform and server timestamp. complete is called on success; error is called with a message on failure (after which it may be called again).
--- @param options {surveyId: nil|string, answers: table, complete: nil|fun(), error: nil|fun(message: string)}
function dmhub.SubmitSurveyResponse(options) end

--- Reads the local user's bug tickets from the cloud and calls callback(tickets, error). tickets is a table keyed by reportId (nil when the user has none); each ticket has reportId, title, status ('open' or 'closed'), createdAt/updatedAt/userSeenAt (epoch ms), lastDevMessageAt (epoch ms, present once a developer has responded) and messages (a table of {from ('user' or 'dev'), name (dev messages), text, timestamp} keyed by a chronologically sortable string). A developer response the user has not viewed yet is indicated by lastDevMessageAt > userSeenAt. error is nil on success.
--- @param callback fun(tickets: nil|table, error: nil|string)
function dmhub.GetMyTickets(callback) end

--- Appends a message from the local user to one of their bug tickets (see GetMyTickets). complete is called on success; error is called with a message on failure (after which it may be called again).
--- @param options {reportId: string, text: string, complete: nil|fun(), error: nil|fun(message: string)}
function dmhub.AddTicketMessage(options) end

--- Records that the local user has viewed the given bug ticket, clearing its 'developer responded' marker. Fire-and-forget.
--- @param reportId? string
function dmhub.MarkTicketSeen(reportId) end

--- Closes or reopens one of the local user's own bug tickets (see GetMyTickets). status must be 'closed' or 'open'. A ticket the user closed themselves is marked with closedBy = 'user'; reopening clears that. complete is called on success; error is called with a message on failure (after which it may be called again).
--- @param options {reportId: string, status: string, complete: nil|fun(), error: nil|fun(message: string)}
function dmhub.SetTicketStatus(options) end

--- Opens a PDF file on the local disk (e.g. a path from OpenFileDialog) for reading, without uploading it anywhere. Returns nil if the file does not exist. The document's summary is nil until the file has been read, so poll it. RenderToData works on the returned document; page images ids (GetPageImageId) do not.
--- @param path string
--- @return PDFDocument|nil
function dmhub.OpenLocalPDF(path) end

--- Opens an operating system file dialog. id should uniquely identify this 'kind' of file open operation. The folder the user navigates to will be saved and future calls to this function with the same id will begin in that folder. The open callback will be called once for each file opened. If multiFiles is true, then openFiles will be called with a list of files opened. If the user cancels the interaction without opening a file, the cancel callback will be called. Extensions should contain possible file types that may be open, it should be in a format like {'wav', 'mp3', 'ogg'}
--- @param options {id: string, extensions: string[], multiFiles: boolean, prompt: string, open: nil|(fun(path: string): nil), openFiles: nil|(fun(paths: string[]): nil), cancel: nil|(fun(): nil)}
function dmhub.OpenFileDialog(options) end

--- Opens an operating system file dialog allowing the user to open a folder. id should uniquely identify this 'kind' of file open operation. The folder the user navigates to will be saved and future calls to this function with the same id will begin in that folder. The open callback will be called and will include the folder's path and then all files within that folder that have matching extensions. Extensions should contain possible file types that may be open, it should be in a format like {'wav', 'mp3', 'ogg'}
--- @param options {id: string, extensions: string[], prompt: string, open: nil|(fun(folderPath: string, filePaths: string[]): nil), cancel: nil|(fun(): nil)}
function dmhub.OpenFolderDialog(options) end

--- Parses a json file at the given path, returning its parsed contents. Will return nil if an error occurred.
--- @param path string The path to the file.
--- @param errorCallback nil|(fun(string): nil) A callback that will be called if there is an error parsing the file.
--- @return any
function dmhub.ParseJsonFile(path, errorCallback) end

--- During a native user action, opens an engine-owned temporary .txt file in the user's default text editor and watches for changes. Lua cannot choose the path or extension. Returns a file watcher object, or nil if the request is rejected.
--- @param contents string The initial contents to write to the file.
--- @param callback fun(newContents: string): nil Called when the file is modified externally.
--- @return LuaFileWatcher|nil
function dmhub.OpenTextFileInConnectedEditor(contents, callback) end

--- Reads a text file at the given path, returning its contents as a string. Will return nil if an error occurred.
--- @param path string The path to the file.
--- @param errorCallback nil|(fun(string): nil) A callback that will be called if there is an error parsing the file.
--- @return string|nil
function dmhub.ReadTextFile(path, errorCallback) end

--- Unpacks a .zip archive into a fresh engine-owned temporary folder on a worker thread, then calls back. Folder entries, macOS resource forks (__MACOSX) and entries that would land outside the folder are skipped. Archives with more than 5000 files or over 2 GB unpacked are refused. Unpacked folders are deleted a day later.
--- @param path string The .zip file.
--- @param callback fun(files: nil|{path: string, name: string}[], error: nil|string) Called on the main thread once the archive is unpacked: files lists every extracted file (path is where it now is on disk, name is its path inside the archive with / separators), or error says why the archive could not be read.
function dmhub.ExtractZip(path, callback) end

--- Writes a text file to the user data directory. Only .txt and .json files are allowed. Returns the full path of the written file, or nil if the write failed.
--- @param directory? string
--- @param filename? string
--- @param contents? string
--- @return string
function dmhub.WriteTextFile(directory, filename, contents) end

--- Returns a list of all .txt and .json file paths in the given user data subdirectory. Returns nil if the directory does not exist.
--- @param directory string The subdirectory within user data to search.
--- @return string[]|nil
function dmhub.GetTextFilePaths(directory) end

--- Parses a Word/docx file at the given path, returning its parsed contents as a string in an html-like form. Will return nil if an error occurred.
--- @param path string The path to the file.
--- @param errorCallback nil|(fun(string): nil) A callback that will be called if there is an error parsing the file.
--- @return string|nil
function dmhub.ParseDocxFile(path, errorCallback) end

--- Diagnostic: describes every Stairway (ObjectComponentStairs) object on the visible floors -- floor indices, position, scale, pivot, sprite and the computed portal segment -- and every Map Markup staircase (floors, width, top edge, up direction, ramp and hole tile counts), and, for the given square, which of its four edges the current logical map holds as walls, stairways up and stairways down (a directed markup stairway reports whether a step from the square across that edge is allowed). For tracing a staircase that does not move tokens between floors.
--- @param loc Loc The square to inspect.
--- @return string
function dmhub.DebugStairways(loc) end

--- Returns the tile game rules at the given location, or nil if the location has no terrain. This includes rules from auras with forced game rules.
--- @param loc Loc The location to query.
--- @return nil|TileGameRules
function dmhub.GetTileRulesAtLoc(loc) end

--- Returns true if the given location is difficult terrain. Checks both tile rules and auras. Pass a token to ask whether it is difficult terrain for that creature.
--- @param loc Loc The location to query.
--- @param token? CharacterToken The creature asking. When given, difficult terrain that creature ignores by keyword (e.g. Magic terrain for a Human's Can't Take Hold) and auras whose creature filter it fails do not count.
--- @return boolean
function dmhub.IsLocDifficultTerrain(loc, token) end

--- Returns true if the given location is currently inside the local viewer's vision. Always true for DM vision (including the DM not impersonating a player). Tests the same vision meshes that fog of war renders.
--- @param loc Loc The location to query.
--- @return boolean
function dmhub.IsLocInVision(loc) end

--- Scans the current map's visible floors for built-in terrain rules granted by the terrain tiles themselves - EXCLUDING additive aura contributions such as markup zones - and returns which of the four rule types are present anywhere. shallowWater: the map water level makes some tile shallow water (difficult terrain for creatures without a swim speed); its deep water counts as water. Non-DM viewers only scan tiles currently inside their vision. Used by the map overlay menu to list built-in terrain types distinct from the defined zone types.
--- @return {water: boolean, difficultTerrain: boolean, concealment: boolean, climbable: boolean, shallowWater: boolean}
function dmhub.GetBuiltinTerrainTypesOnMap() end

--- The tiles on the given floor that climbable WALLS make climbable: CalculateClimbableFromWalls stamps both tiles adjacent to every wall segment whose asset is climbable (and a climbable Solid object component stamps its outline the same way), and creatures standing on them may climb. These tiles are derived from the walls rather than painted, and do not show in GetTileRulesAtLoc. Grouped by the wall's climbable mode; each list may be empty. Returns nil when the floor is not currently visible (the logical map only covers visible floors). Changes whenever dmhub.tileRulesSeq changes.
--- @param floorid string The id of a floor on the current map.
--- @return nil|{AllCreatures: Loc[], ClimbersOnly: Loc[]}
function dmhub.GetWallClimbableTilesOnFloor(floorid) end

--- Every tile on the given floor whose BUILT-IN rules grant water, difficult terrain, concealment or climbing -- what the terrain tiles and object Floor components grant, EXCLUDING additive aura contributions such as markup zones (the same set the Zones tab's built-in stripes draw). One entry per flagged tile. When an object's Floor component forces the rules there, source is that object's display name and sourceid its object id; both are nil for rules the terrain tiles themselves carry. Returns nil when the floor is not currently visible. Changes whenever dmhub.tileRulesSeq changes. Scans the whole map extent: cache the result.
--- @param floorid string The id of a floor on the current map.
--- @return nil|{loc: Loc, water: boolean, difficultTerrain: boolean, concealment: boolean, climbable: boolean, climbersOnly: boolean, source: string|nil, sourceid: string|nil}[]
function dmhub.GetBuiltinTerrainZonesOnFloor(floorid) end

--- Sets the terrain background of the current map. Passing in nil will clear the background.
--- @param terrainid string|nil
function dmhub.FillTerrain(terrainid) end

--- @class MapToolInfo
--- @field tool 'free'|'objectpoints'|'forbidden' The name of the tool to use.
--- @field expires number The amount of time the tool will be set to, suggested to set to 0.5 or less.
--- @field closed boolean If true then the tool will be along a closed path.

--- Sets the map tool that is currently being used when the user is moused over the map.
--- @param toolInfo MapToolInfo
--- @return EventSourceLua
function dmhub.SetMapTool(toolInfo) end

--- Open a system file dialog inviting the user to save a file as an image. The named texture will be saved as a PNG. The texture can be any image id resolvable by the UI (e.g. "#MapExport" or a "#PDF:docid|page" page render); both RenderTexture and Texture2D backed images are supported. filename is the default filename offered in the dialog. error is called with a message if the texture is not available or cannot be saved, or if it is "#MapExport" while the current map is a Map Preview, which cannot be exported.
--- @param options {texture: string, filename: string|nil, error: (fun(message: string): nil)|nil}
function dmhub.SaveImageDialog(options) end

--- Opens a system file dialog inviting the user to save a file, then writes the given data to the chosen path. data is either a LuaByteArray (e.g. from PDFDocument:FillForm) or a string (written as UTF-8, e.g. JSON from dmhub.ToJson). filename is the default filename offered in the dialog; extensions lists the allowed file extensions (defaults to the filename's extension). callback is called with the saved path, or nil if the user canceled.
--- @param options {data: LuaByteArray|string, filename: string, extensions: nil|string[], title: nil|string, message: nil|string, callback: nil|fun(path: nil|string)}
function dmhub.SaveFileDialog(options) end

--- Developer texture browser: returns a report of all textures currently held by the ImageManager cache, sorted largest-footprint first. Shape: { budgetMegapixels=<GC budget>, summary={count, megapixels, vramMB, sysMB, totalMB, compressed, uncompressed, readable, pinned, video}, textures={ {id, trace, width, height, format, compressed, readable, pinned, liveedit, lowdef, video, status, idleSeconds, mips, vramBytes, sysBytes, totalBytes, megapixels}, ... } }. trace is the dev-mode-captured C#+Lua call stack that first requested the image (empty unless dev mode was on at load time). sysBytes is the system-memory copy and is always 0 -- textures are GPU-only (non-readable); vramBytes is the estimated GPU footprint from format+dimensions+mips; totalBytes = vram + sys (so == vram). Backs the TextureBrowser dev tool.
--- @return any
function dmhub.GetLoadedTextures() end

--- Developer texture browser, 'All textures' mode: every live texture in the process, not only the ImageManager cache that dmhub.GetLoadedTextures reports -- render targets, font atlases, sprite sheets shipped in the build, map raster/heightmap textures and so on. Sorted largest first. Shape: { summary={count, residentCount, vramMB (resident textures), notResidentMB (render targets defined but not allocated on the GPU), sources={ {source, count, vramMB}, ... } (largest first)}, textures={ {name, source, kind, imageId, width, height, depth, format, compressed, mips, msaa, resident, owner, vramBytes, instanceId}, ... } }. source is 'Image cache' (imageId set: the ImageManager key), 'Render target: <subsystem>' (owner = the camera rendering into it), 'Font atlas', 'Sprite' (UI art and atlases referenced by a Sprite) or 'Other'. vramBytes is estimated from format, dimensions, mips and MSAA, not reported by the driver; a render target that is not resident uses no GPU memory yet and is left out of vramMB. Walks every loaded object, so call it on demand, not per frame.
--- @return any
function dmhub.GetAllTextures() end

--- Developer texture browser: given an image id, scans live game objects -- character tokens (portrait/frame/ribbon/background), placed map objects, and UI panels (bgimage) -- and returns an array of usage entries describing where the image is currently in use. Token entries are { kind='token', charid, slot, onmap } (pass charid to dmhub.FocusToken to jump to it); object/panel entries are { kind='object'|'panel', label }. Complements the load trace (call stack at load time) with a 'who references this right now' answer. Resolves asset GUIDs / md5: / thumb: refs to the canonical image key before matching.
--- @param imageid? string
--- @return any
function dmhub.FindImageUsage(imageid) end

--- Developer helper (TextureBrowser usage scan): if the live token with the given id is on the current map, pan the camera to it; pulse-highlight it; and -- when controllable -- select it. Lets you jump to a token surfaced by FindImageUsage.
--- @param charid? string
function dmhub.FocusToken(charid) end

--- Developer texture browser (phase-1 image optimize): reports whether the image with the given md5 is backed by editable current-game ImageAssets that can be safely rescaled. Returns { width, height, assets={ {guid, name, type}, ... } } -- only ObjectAsset/GenericImageAsset in the editable store are included (dimension-sensitive types and read-only Core assets are excluded). width/height are the asset's recorded source dimensions (0 if unknown).
--- @param imageid? string
--- @return any
function dmhub.GetImageAssetOptimizeInfo(imageid) end

--- Developer texture browser (phase-1 image optimize): rescales the image with the given md5 to targetWidth x targetHeight (snapped to multiples of 4), uploads it as a new content-addressed image, then repoints + re-saves every editable ObjectAsset/GenericImageAsset that referenced the old image (and reloads their sprites). Source pixels are read from the on-disk cache. Returns { ok, error, newid, count }. WRITES TO THE CLOUD -- call only on a deliberate user action.
--- @param imageid? string
--- @param targetWidth? number
--- @param targetHeight? number
--- @return any
function dmhub.OptimizeImageAsset(imageid, targetWidth, targetHeight) end

--- Repoints the editable image asset with the given asset id at a newly committed image (imageid), persisting the change to the editable asset store and refreshing the asset's sprite. Used by the IconEditor live-edit feature to commit an 'edit in place': the asset keeps its id but now references the new image, so every use of it updates. Only the plain image-container types (ObjectAsset / GenericImageAsset) are repointed -- dimension-sensitive types (tilesheets/walls/atlases) are left untouched. Returns true if such an asset was found and repointed; false otherwise (e.g. the id is a raw image id rather than an asset, or the asset is read-only).
--- @param assetid? string
--- @param imageid? string
--- @return boolean
function dmhub.SetImageAssetImage(assetid, imageid) end

--- Diagnostic: logs the sorting layer/order of every WallMesh (including sprite-stack children) and every CharacterToken, plus the wall height fraction and the token's flying altitude. Used to debug flying-token vs wall draw-order problems (the 'Set Wall Height' feature sorts flying tokens into the WallsParallax band between wall layers). Reusable tool.
function dmhub.DumpWallSorting() end

--- Diagnostic: explains why the token whose name or charid contains the search string is or isn't visible. Logs the target's visibility state (canSee, vision-loc set membership, shader vision-min) and a verbose line-of-sight replay from every token that has line-of-sight data, showing the matched vision sweep entry and its wall height. Used to debug seeing tokens over height-limited walls. Call with an empty string to list all tokens. Reusable tool.
--- @param search? string
function dmhub.DebugTokenVisibility(search) end

--- Diagnostic: logs the billboard-glow state of every DiceController currently in the scene (live rolls, dock/cage preview dice, the shop/studio preview scenes) plus the dice camera + composite setup. Per die: the authored StudioDiceInfo billboard fields, any dice-script overrides, the effective enabled/active decision, image resolution status, die fade, and the live child renderer's enabled/layer/queue/transform. Used to tell 'the billboard never turns on' apart from 'it renders into the dice RT but is lost at composite'. Reusable tool.
function dmhub.DumpDiceBillboards() end

--- Diagnostic: switches the dice composite (the DiceRawImageShader drawing the dice RenderTexture over the UI, live + panel-embedded dice alike) into a debug view. 0 = normal; 1 = show the RT's ALPHA channel as opaque grayscale (what coverage the dice/glow actually wrote); 2 = show the RT's RGB with alpha forced opaque (what color is in the texture before the composite multiplies it by coverage -- the rest of the screen goes black). Used to diagnose dice elements that render into the RT but vanish at composite, e.g. glows over the transparent background. Reusable tool.
--- @param mode? number
function dmhub.SetDiceCompositeDebug(mode) end

--- Diagnostic: dumps a floor's camera/RT/overlay wiring to the console and optionally saves the floor's vision/lighting/world RenderTextures as PNGs into dir (pass '' to skip). Reports every camera under the floor's FloorLightingCameraInstance (active, enabled, target texture identity, and a render ticker showing whether it rendered this frame), the composite overlay quad's material texture bindings (to catch a quad displaying a stale/different RT than the camera writes), and every LightingMesh on the floor (lights, wall segment counts, mesh bounds, cache anchors). Built for the camera-dependent black-canopy investigation. Reusable tool.
--- @param floorIndex? number
--- @param dir? string
function dmhub.DumpFloorVisionDiag(floorIndex, dir) end

--- Diagnostic: logs every live RenderTexture to the console with a summary header: RESIDENT (created=GPU-realized) vs allocated-not-resident totals, a per-subsystem breakdown (Dice / Lighting-Shadow / Vision-Fog / Minimap / Shapes / World / Main-Post / Other), and a per-floor total (lighting/vision/world/minimap RTs are instanced per floor, so they scale with floor count). Then each RT's dimensions/format/MSAA/mips/owning-camera/name, sorted by size. Used to hunt large/unexpected render targets. Reusable tool.
function dmhub.DumpRenderTextures() end

--- Render the given token to a transparent-background PNG and prompt the user with a save dialog. Draws the token's frame backdrop plus its active spine or static art exactly as composed on the map, with fog-of-war dimming disabled. The camera is auto-framed around the token's world-space renderer bounds and expanded by the `padding` multiplier so weapons, hats, and parallax-shifted spine art aren't clipped.
---
--- Options:
---   token (required): a CharacterToken (e.g. dmhub.selectedTokens[1]).
---   filename: default filename suggested in the save dialog (default: token name + .png).
---   padding: multiplier on the rendered area beyond the token's tight bounds (default 1.5; 1.0 = no extra padding).
---   resolution: pixel dimension of the square output (default 1024; clamped to 64..4096).
---   error: optional callback invoked with a string message on failure.
--- @param options {token: CharacterToken, filename: string?, padding: number?, resolution: number?, error: (fun(message: string): nil)?}
function dmhub.ExportTokenImage(options) end

--- Begin a screen transition: captures a snapshot of the current screen into a RenderTexture and renders it as a fullscreen overlay on top of all UI. Returns a handle whose CrossFade(alpha) controls the snapshot's visibility (1 -> fully obscuring the live screen, 0 -> revealing it underneath). Call Destroy() on the handle when finished to free the RenderTexture. The snapshot is captured at the next end-of-frame; the handle's `ready` flag is true once it has been captured. The optional `onReady` function is invoked at that moment -- apply the visual change you want to fade *to* inside that callback (or after `ready` is true), then drive CrossFade(alpha) from 1 down to 0.
--- ScreenTransitionLua
--- @param onReady? any
--- @return any
function dmhub.StartScreenTransition(onReady) end

--- RemoveImageFromLibraryLocally
--- @deprecated
--- @param libraryName? string
--- @param imageid? string
function dmhub.RemoveImageFromLibraryLocally(libraryName, imageid) end

--- Remove an image from an image library. Changes will be synced to cloud.
--- @param libraryName? string
--- @param imageid? string
function dmhub.RemoveAndUploadImageFromLibrary(libraryName, imageid) end

--- AddImageToLibraryLocally
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param libraryName? string
--- @param imageid? string
function dmhub.AddImageToLibraryLocally(libraryName, imageid) end

--- Upload an image to the cloud.
--- @param libraryName? string
--- @param imageid? string
function dmhub.AddAndUploadImageToLibrary(libraryName, imageid) end

--- Searches available images for entries matching the given search string. If libraryName is provided, only that library is searched. Returns a list of matching image asset ids.
--- @param searchString string The string to search for.
--- @param libraryName string|nil The library to search for.
--- @return string[] A list of image id's which match the search.
function dmhub.SearchImages(searchString, libraryName) end

--- Searches all available audio assets for entries matching the given search string. Returns a list of matching audio asset ids.
--- @param searchString string The string to search for.
--- @return string[] A list of audio id's which match the search.
function dmhub.SearchSounds(searchString) end

--- This deletes an item from a table. If the item was created in this game, it will be completely removed and can't be undeleted. If it is from a module it will be hidden in this game.
--- @param tableName? string
--- @param id? string
function dmhub.ObliterateTableItem(tableName, id) end

--- Sets an item in the named data table and uploads it to the cloud. Returns the id of the item. If the item has no id, a new one is generated.
--- @param tableName string The name of the table the item is in.
--- @param item table The item to upload to the table.
--- @param options nil|{ deferUpload: boolean, success: (fun():nil), failure: (fun(message: string): nil) }
--- @return string
function dmhub.SetAndUploadTableItem(tableName, item, options) end

--- Get all of the data tables that have been registered. These are all the possible values that  can be passed as the tableName parameter to @see SetAndUploadTableItem and @see GetTable
--- @return string[]
function dmhub.GetTableTypes() end

--- Get the specified data table. Returns nil if the table does not exist or is empty. Note that the return table includes items that are 'hidden' -- have been deleted by the user.
--- @param tableName string
--- @return table<string, table>
function dmhub.GetTable(tableName) end

--- Get the specified data table. Returns nil if the table does not exist or is empty. Excludes table items that are 'hidden'.
--- @param tableName string
--- @return table<string, table>
function dmhub.GetTableVisible(tableName) end

--- Returns the absolute on-disk path to the compendium directory -- the base folder that holds the 'tables' and 'import' subfolders -- with an optional subdirectory appended. Pass 'import' to get the directory the YAML import commands read from. Returns nil if the path cannot be resolved (e.g. the subdir escapes the compendium root). Unlike ExportTable, this does not depend on any table having content.
--- @param subdir nil|string Optional subdirectory beneath the compendium folder (e.g. 'import' or 'tables').
--- @return string|nil
function dmhub.GetCompendiumPath(subdir) end

--- Exports a single object table to YAML files on disk. Creates a subdirectory named after the table containing _table.yaml (the whole table) and individual .yaml files per item. Returns nil if the table does not exist.
--- @param tableName string The name of the table to export.
--- @param options nil|{ directory: string, includeHidden: boolean, individualFiles: boolean }
--- @return { itemsExported: number, directory: string }|nil
function dmhub.ExportTable(tableName, options) end

--- Exports all object tables to YAML files on disk. Each table becomes a subdirectory with _table.yaml and per-item .yaml files. A _manifest.yaml is also written listing all table names.
--- @param options nil|{ directory: string, includeHidden: boolean, individualFiles: boolean }
--- @return { tablesExported: number, itemsExported: number, directory: string }
function dmhub.ExportAllTables(options) end

--- Exports ALL asset categories of the current game (compendium tables, monsters, images, audio, objects, tilesheets, etc.) to a YAML directory tree -- the format used by the local-assets developer feature. By default exports the game's own assets (the CurrentGame store); pass merged=true to export the fully merged view including core and module assets. The directory option is resolved beneath the compendium folder unless it is an absolute path (dev mode only); with no directory, exports to the active local-assets directory if local assets mode is on, else to the 'assets' compendium subfolder. Dev only.
--- @param options nil|{ directory: string, merged: boolean }
--- @return { categoriesExported: number, itemsExported: number, directory: string }|nil
function dmhub.ExportAllAssets(options) end

--- Returns information about a directory on disk: whether it exists and how many files it contains recursively (count capped at 10000). Available in dev mode only; returns nil otherwise. Used by the local-assets developer UI to warn before populating a non-empty directory.
--- @param path string The directory path to inspect.
--- @return { exists: boolean, fileCount: number }|nil
function dmhub.GetDirectoryInfo(path) end

--- Returns the status of the local-assets developer feature for the current game: whether local asset directories are active (replacing the game's cloud assets), the ordered directory list (top/highest-precedence first; 'directory' is the top one), how many items are shadowed by a higher directory, and whether the configured list differs from the active one (game reload required).
--- @return { active: boolean, directory: string|nil, directories: string[]|nil, shadowedCount: number|nil, reloadRequired: boolean|nil }
function dmhub.LocalAssetsStatus() end

--- Re-reads the localassets:dirs setting and applies it to the running local-assets instance when safe to do live (a pure reordering that changes no item's winning file). Returns 'inactive' when the feature is not running (the next game load picks the setting up), 'applied' when the change took effect immediately, or 'reload' when a game reload is required. Dev mode only.
--- @return string "inactive"|"applied"|"reload"
function dmhub.LocalAssetsApplyDirs() end

--- Returns the indexed contents of one local-assets directory as a tree: categories, then (for nested categories such as objectTables) containers, then items. Each item is { path, normPath, fileName, id, displayName, shadowed }; shadowed means a higher-precedence directory's copy of the same item wins; normPath is the normalized path git status is keyed by. Built from the live index, not a disk walk; categories, containers and items are sorted by display name. Dev mode only; returns nil when local assets mode is not active or dirIndex is out of range.
--- @param dirIndex number 1-based index into the directories list from LocalAssetsStatus.
--- @return { directory: string, categories: { name: string, items: table[], containers: { id: string, displayName: string|nil, metaPath: string|nil, items: table[] }[] }[] }|nil
function dmhub.LocalAssetsFileTree(dirIndex) end

--- Searches the local-assets index -- item ids, display names, container ids and filenames -- across every configured directory. Returns matching files (each copy of a multi-directory item, winner first) with directory attribution: dirIndex is a 1-based index into LocalAssetsStatus().directories. Capped at 200 results. Dev mode only; returns nil when local assets mode is not active.
--- @param text string Search text; case-insensitive substring match.
--- @return { path: string, fileName: string, id: string|nil, displayName: string|nil, category: string, tableid: string|nil, dirIndex: number, directory: string, shadowed: boolean }[]|nil
function dmhub.LocalAssetsSearch(text) end

--- Compares the game's LIVE cloud asset store against the local YAML tree that is masking it. Local assets mode is per-client: the cloud assets keep arriving and keep being updated by other people playing the game, they are just not used. Each reported item has a state of 'cloudOnly' (in the cloud, nowhere on disk -- invisible to you right now), 'differs' (in both, with different content) or 'localOnly' (on disk only; omitted unless includeLocalOnly). Items whose content matches are not reported. Categories and items are sorted by display name. Dev mode only; returns nil when local assets mode is not active.
--- @param includeLocalOnly nil|boolean Also report items that exist on disk but not in the cloud (off by default -- with a large overlay directory these dominate the list).
--- @return { available: boolean, directory: string|nil, counts: { cloudOnly: number, differs: number, localOnly: number }, categories: { name: string, items: { category: string, tableid: string|nil, id: string, displayName: string|nil, state: string, mtime: number|nil }[] }[] }|nil
function dmhub.LocalAssetsCloudDiff(includeLocalOnly) end

--- Copies the named items out of the game's live cloud asset store into the local YAML tree. An item that already has a file on disk is overwritten in place, wherever in the directory list it lives; a new one is created in the TOP directory. The items are applied to the running game as well, so they appear without a reload. Only 'cloudOnly' and 'differs' items make sense here -- a 'localOnly' item has nothing in the cloud to copy and is counted as failed. Dev mode only; returns nil when local assets mode is not active.
--- @param items { category: string, tableid: nil|string, id: string }[] Items to copy down, in the shape LocalAssetsCloudDiff returns them.
--- @return { imported: number, failed: number, directory: string }|nil
function dmhub.LocalAssetsImportFromCloud(items) end

--- Returns which git executable the local-assets git integration is using: the resolved path and its version (nil when no working git was found), where it came from (source 'setting' = the localassets:gitpath setting, 'auto' = auto-detected from PATH/common install locations), and the raw configured setting value. Resolution is cached per setting value. Dev mode only; nil otherwise.
--- @return { path: string|nil, version: string|nil, source: string|nil, configured: string|nil }|nil
function dmhub.LocalAssetsGitInfo() end

--- Validates a candidate git executable by running it with --version (a few seconds timeout). Returns the version string on success, nil on failure. Used by the Browse fallback in the local-assets git row before storing localassets:gitpath. Dev mode only.
--- @param path string Candidate git executable path.
--- @return string|nil # the 'git version ...' string, or nil when the path is not a working git.
function dmhub.LocalAssetsValidateGit(path) end

--- Kicks off a background git status refresh for one local-assets directory (rev-parse + status --porcelain on a worker thread; read-only). No-op while a refresh for that directory is already running. Poll LocalAssetsGitStatus for the result. Dev mode only; does nothing when local assets mode is not active.
--- @param dirIndex number 1-based index into the directories list from LocalAssetsStatus.
function dmhub.LocalAssetsGitRefresh(dirIndex) end

--- Returns the cached git status for one local-assets directory. 'available' is whether a git executable was resolved; 'hasResult' whether at least one refresh has completed (call LocalAssetsGitRefresh and poll while 'refreshing'). 'states' maps NORMALIZED file paths (full path, forward slashes, lowercase -- the normPath field of LocalAssetsFileTree/Search items) to a state: added, modified, deleted, renamed or untracked; unlisted files are unchanged. 'changes' lists every changed file (including deleted ones, which have no live tree row), sorted by path. Dev mode only; nil when local assets mode is not active or dirIndex is out of range.
--- @param dirIndex number 1-based index into the directories list from LocalAssetsStatus.
--- @return { available: boolean, hasResult: boolean, refreshing: boolean, isRepo: boolean, repoRoot: string|nil, error: string|nil, states: table<string,string>, counts: { added: number, modified: number, deleted: number, renamed: number, untracked: number, total: number }, changes: { path: string, normPath: string, fileName: string, state: string }[] }|nil
function dmhub.LocalAssetsGitStatus(dirIndex) end

--- Moves an indexed local-assets file into another configured directory, preserving its category/container subpath (and creating the container's _meta.yaml in the target when missing). Git-aware: same repo -> git mv; tracked across repos -> move + git rm + git add; untracked/no-git -> plain move (stages, never commits). When the target directory already holds a file for the same item, returns collision=true with collisionPath unless overwrite is true, in which case that copy is removed (git rm when tracked) and replaced. Routed through LocalAssetDirectory so the index updates, the resulting watcher events are echo-suppressed, and the item's winning file recomputes. Dev mode only; error when local assets mode is not active.
--- @param path string Full path of an indexed local-assets file.
--- @param targetDirIndex number 1-based index into the directories list from LocalAssetsStatus.
--- @param overwrite boolean Pass true after the user confirms overwriting the target directory's existing copy of the same item.
--- @return { success: boolean, collision: boolean, collisionPath: string|nil, targetPath: string|nil, error: string|nil }
function dmhub.LocalAssetsMoveFile(path, targetDirIndex, overwrite) end

--- Reverts one file's git changes: modified/deleted/renamed -> git checkout HEAD -- <file>; added -> git rm -f (un-stage and delete); untracked -> delete the file. Deliberately performs plain git/fs operations with NO echo suppression -- the restored content flows into the game through the normal hot-reload path (the sweep guarantees pickup within a couple of seconds). The UI must confirm with the user before calling. Dev mode only; error when local assets mode is not active or dirIndex is out of range.
--- @param dirIndex number 1-based index into the directories list from LocalAssetsStatus (the directory containing the file).
--- @param path string Full path of the file to revert.
--- @param state string The file's git state as reported by LocalAssetsGitStatus: modified, deleted, renamed, added or untracked.
--- @return string|nil # nil on success, else a human-readable error.
function dmhub.LocalAssetsRevertFile(dirIndex, path, state) end

--- Reveals the given file or directory in the operating system's file browser (Windows Explorer / macOS Finder). Dev mode only; does nothing otherwise.
--- @param path string The directory or file to reveal.
function dmhub.RevealInFileBrowser(path) end

--- Opens Explorer / Finder with this session's log file (Player.log) selected, the same as pressing F1. Available outside dev mode and before login, so the titlescreen can offer it when login fails and the user needs to send the log to support.
--- @return string|nil # The log file's path, or nil when there is no log file.
function dmhub.RevealLogFile() end

--- The path of this session's log file (Player.log). The previous session's log is Player-prev.log in the same folder.
--- @return string|nil # The log file's path, or nil when there is no log file.
function dmhub.GetLogFilePath() end

--- Imports a single object table from YAML files on disk into memory. Reads _table.yaml from the table's subdirectory. Does NOT upload to the cloud -- use UploadAllTables for that. Returns nil if no import source was found.
--- @param tableName string The name of the table to import into.
--- @param options nil|{ directory: string }
--- @return { itemsImported: number, errors: string[] }|nil
function dmhub.ImportTable(tableName, options) end

--- Imports all object tables from YAML files on disk into memory. Reads each subdirectory in the export directory as a table. Does NOT upload to the cloud -- use UploadAllTables for that.
--- @param options nil|{ directory: string }
--- @return { tablesImported: number, itemsImported: number, errors: string[] }
function dmhub.ImportAllTables(options) end

--- Uploads all in-memory object tables to the cloud. Optionally specify a list of table names to upload; by default uploads all tables.
--- @param options nil|{ tables: string[] }
--- @return { tablesUploaded: number, itemsUploaded: number }
function dmhub.UploadAllTables(options) end

--- Exports all bestiary monsters to YAML files on disk. Each monster becomes a separate .yaml file in the export directory, named after the monster. A _manifest.yaml listing all monsters is also written.
--- @param options nil|{ directory: string, includeHidden: boolean }
--- @return { monstersExported: number, directory: string }
function dmhub.ExportAllMonsters(options) end

--- Imports bestiary monsters from YAML files on disk into memory. Reads _manifest.yaml to find each monster file and its original ID, then deserializes each into the in-memory bestiary. Does NOT upload to the cloud -- use UploadAllMonsters for that.
--- @param options nil|{ directory: string }
--- @return { monstersImported: number, errors: string[] }|nil
function dmhub.ImportAllMonsters(options) end

--- Uploads all in-memory bestiary monsters to the cloud. Optionally specify a list of monster IDs to upload; by default uploads all monsters.
--- @param options nil|{ monsters: string[] }
--- @return { monstersUploaded: number }
function dmhub.UploadAllMonsters(options) end

--- Imports a single YAML file from the compendium/import/ directory. Detects whether the file contains a monster (has 'info' key), a table entry (has '__typeName' key with '_table' metadata), or a bundle (has '_bundle' key) and imports accordingly. Also uploads imported data to the cloud.
--- @param filename string The name of the YAML file to import from compendium/import/.
--- @return { monstersImported: number, itemsImported: number, errors: string[] }
function dmhub.ImportFile(filename) end

--- Searches items in a data table for entries whose string fields match the given search string. Returns a table of matching items keyed by id, excluding hidden entries; empty (never nil) when nothing matches or tableName is not a data table.
--- @param tableName string The name of the table
--- @param searchString string The string to search for.
--- @param options nil|{fields: string[]} Fields can specify a list of fields that will be searched, rather than searching all fields.
--- @return table<string, table>
function dmhub.SearchTable(tableName, searchString, options) end

--- The given function is run. While the function is running, the module provided will be the only whose assets are available to inspect.
--- @param moduleScope string The module id of the module.
--- @param fn (fun(): nil) A function to execute.
function dmhub.RunWithModuleAssets(moduleScope, fn) end

--- Creates a panel on the map at the given point.
--- @param options {point: Vector3Arg, sheet: Panel}
--- @return SheetContainer
function dmhub.CreateCanvasOnMap(options) end

--- Mark an area on the map. You can provide a set of locations to the center argument, and can also specify a radius if you want to expand out from those locations. Call Destroy() on the returned object when you want to destroy the marker.
--- @param radius number|nil Default=1
--- @param color ColorArg
--- @param center Loc[]
--- @return LuaObjectReference
function dmhub.MarkRadius(radius, color, center) end

--- Mark a set of locations on the map by outlining their perimeter. style: 'solid' draws a plain continuous line, 'dashed'/'dotted' draw a patterned line; nil keeps the legacy border strip with its inner fade. Call Destroy() on the returned object when you want to destroy the marker.
--- @param args {locs: Loc[], color: nil|ColorArg, style: nil|'solid'|'dashed'|'dotted'} color defaults to white; style nil keeps the legacy strip with inner fade.
--- @return LuaMultiObjectReference
function dmhub.MarkLocs(args) end

--- Create an object describing a shape on the map. If targetFloorIndex is provided, the shape's locs and visual marker are placed on that floor instead of the caster's floor (used for cross-floor targeting).
--- @param args {shape: SpellShapes, token: CharacterToken, objectTemplate: nil|string, targetPoint: nil|Vector3Arg, range: nil|number, radius: nil|number, locOverride: nil|Loc, requireEmpty: nil|boolean, checklos: nil|boolean, altitude: nil|number, targetFloorIndex: nil|number }
--- @return LuaShape
function dmhub.CalculateShape(args) end

--- Returns a number that changes whenever a game update touches the given character's record (its properties, location, appearance, ...). Equal values mean the record has not changed in between.
--- @param charid? string
--- @return number
function dmhub.CharacterRecordRevision(charid) end

--- Starts recording which tokens Lua reads, for caching a computed value until one of them changes. Every property read or method call on a CharacterToken records its charid, and every query over a set of tokens (all tokens, tokens at a location or in a radius, all characters) marks the scope as depending on every token. Scopes nest, each recording only its own reads. Always pair with EndDependencyScope, even when the computation errors.
function dmhub.BeginDependencyScope() end

--- Ends the innermost scope started by BeginDependencyScope and returns what it recorded: tokens is a set of the charids read, and wildcard is true if a token query ran, so the result may change when any token moves, appears or disappears. Returns nil if no scope is open (for example because a game update discarded a scope left open by an error).
--- @return nil|{wildcard: boolean, tokens: table<string, boolean>, wildcardTrace: nil|string}
function dmhub.EndDependencyScope() end

--- Registers a bonus type used with rolls, e.g. "Circumstance" for circumstance bonuses in pf2e. Once registered, dice rolls may use these identifiers as keywords to identify the type of a bonus.
--- @param name? string
function dmhub.RegisterRollBonusType(name) end

--- Clears all roll bonus types that have been registered. This would typically be done in a module where you want to clear out the game system and start fresh.
function dmhub.ClearRollBonusTypes() end

--- Builds (or updates) the offscreen movement cross-section diagram for a proposed move -- a token plus its movement path (LuaPath) -- and returns a table with the special bgimage key to display it (image) and the render texture's pixel dimensions (width, height), or nil if the path can't be drawn as a single cross-section (fewer than 2 steps, spans multiple floors, or there is no active map). token may be a character with no token on the map, such as a dead creature, once CharacterToken:CreateGhost has made a ghost of it; otherwise that gives nil. While active the diagram keeps rendering so the arrow animates; call dmhub.ClearMovementCrossSection to release it. Used by the token-drag movement tooltip. collisionDamage/fallDamage (optional) are predicted damage numbers computed by the caller; when > 0 they draw as red '-N' annotations at the collision stop point / beside the fall arrow, mirroring the map's forced-move targeting labels. others (optional) replays a move recorded earlier with the creatures around it where they stood then: a list of {token, x, y, floor, altitude}, drawn instead of the creatures on the map now (a dead creature once CreateGhost has made its ghost); objects are drawn as they are now. canFly (optional) says whether the mover could fly then; a flier is never drawn falling.
--- @param args {token: any, path: any, secondaryPaths: nil|{path: any, label: nil|string}[], collisionDamage: nil|number, fallDamage: nil|number, others: nil|{token: any, x: integer, y: integer, floor: integer, altitude: integer}[], canFly: nil|boolean}
--- @return nil|{image: string, width: number, height: number}
function dmhub.SetMovementCrossSection(args) end

--- Builds a path from a list of squares, such as a move recorded earlier, so it can be drawn again: pass it to CharacterToken:MarkMovementArrow as options.path, or to dmhub.SetMovementCrossSection. floor defaults to 0 and altitude to the ground there; fall marks a step the mover fell into (a fall to a lower floor). options.forced marks it forced movement (a push, pull or slide; the side view then keeps it airborne), options.flying makes it a flight, options.teleport a teleport (a purple arrow). Nothing moves. Returns nil with fewer than two steps.
--- @param steps {x: integer, y: integer, floor: nil|integer, altitude: nil|integer, fall: nil|boolean}[] The squares moved through, start first.
--- @param options nil|{forced: nil|boolean, flying: nil|boolean, teleport: nil|boolean}
--- @return nil|LuaPath
function dmhub.CreatePath(steps, options) end

--- Hides the movement cross-section diagram (see dmhub.SetMovementCrossSection) and releases its render texture so nothing stays resident while idle. Safe to call when nothing is active.
function dmhub.ClearMovementCrossSection() end

--- Whether this player has muted the map with the given id (the speaker button in a map window's titlebar). Muting is personal and saved on this machine only: a muted map's Audio objects play nothing and its door sounds are not heard by this player.
--- @param mapid string
--- @return boolean
function dmhub.IsMapMuted(mapid) end

--- Mutes or unmutes the map with the given id for this player only (see dmhub.IsMapMuted). Saved on this machine; never sent to the game.
--- @param mapid string
--- @param muted boolean
function dmhub.SetMapMuted(mapid, muted) end

--- Tells the engine which map is live while no window shows it (its window closed or minimized), or nil when the live map is on screen. That map plays no sound for this player, as if muted (see dmhub.IsMapMuted), but this is not saved and IsMapMuted does not report it. Called by the tabletop window manager.
--- @param mapid nil|string
function dmhub.SetHiddenLiveMap(mapid) end

--- Claims the mouse wheel over the map and returns the wheel notches turned there since the last call (positive = wheel up, 0 = none). While claimed the wheel does not zoom the camera; the claim lasts a quarter of a second, so call this every frame you want the wheel (e.g. from a think) and the camera zoom comes back on its own once you stop. Wheel turns over UI panels, outside the map, or with a modifier key held are not claimed.
--- @return number
function dmhub.ConsumeMapWheel() end

--- Builds (or updates) the offscreen attack cross-section diagram: the side-on terrain profile along the straight line from attacker to target, both creatures at their altitudes, and the sightline the cover calculation uses (green = clear, yellow = the target has cover, red = fully blocked; cut where it is blocked). Returns the special bgimage key (image), the render texture's pixel size (width, height), the cover result (cover: 0 none, 1 half, 2 three-quarters, 3 full -- the same value dmhub.GetCoverInfo reports), what blocks the line (description, e.g. 'wall', 'ridge', or 'floor' for a floor slab between storeys), whether there is anything vertical worth showing (interesting: false for a flat shot across open ground -- the caller normally hides the diagram then) and how much higher the target stands than the attacker in tiles (altitudeDelta; absolute across floors). Creatures on different floors get the floors between them stacked at their real altitudes. Returns nil when the pair can't be drawn (same tile, stacked directly above one another on different floors, no active map). Call dmhub.ClearAttackCrossSection to release it. Independent of the movement cross-section.
--- @param args {attacker: CharacterToken, target: CharacterToken}
--- @return nil|{image: string, width: number, height: number, cover: number, description: string, interesting: boolean, altitudeDelta: number}
function dmhub.SetAttackCrossSection(args) end

--- Hides the attack cross-section diagram (see dmhub.SetAttackCrossSection) and releases its render texture. Safe to call when nothing is active.
function dmhub.ClearAttackCrossSection() end

--- Installs a Movement Restriction Mode on this client: while installed, tokens can only be moved within the given tiles. Pathfinding treats any step ending outside the set as impassable, so the drag preview and movement-radius markers clip to the allowed area, and drops outside it are refused -- including for the DM (the dmillegalmoves setting does not bypass it). Forced movement (pushes/slides) is exempt. With teleportBetweenAreas = true, a token dragged onto an allowed tile that no walk inside the set reaches (the set can be several separate areas) teleports there instead of the drop being refused; no teleport events fire. The restriction applies to all tokens on this client until dmhub.ClearMovementRestriction is called or the game session ends. Calling again replaces the previous set.
--- @param args {locs: Loc[], teleportBetweenAreas?: boolean}
function dmhub.SetMovementRestriction(args) end

--- Clears the Movement Restriction Mode installed by dmhub.SetMovementRestriction, restoring normal token movement. Safe to call when no restriction is active.
function dmhub.ClearMovementRestriction() end

--- Execute a dice roll. Returns an object that manages the roll.
---
--- The rolldef table accepts a `forcedDice` field for integrations driving rolls from an
--- external source (e.g. Bluetooth GoDice, webcam dice readers). When supplied, the virtual
--- dice tumble normally but land showing the listed face values, which become the natural
--- roll. Each entry is `{ numFaces = <int>, result = <int 1..numFaces> }`, ordered
--- to match the dice in the roll expression. Out-of-range or unmatched entries are dropped
--- with a Debug.LogWarning. The resulting ChatMessageDiceRollInfo's `rolls`, `naturalRoll`,
--- `nat1`, `nat20`, and tier/crit detection populate exactly as if the engine had rolled
--- the dice itself, so OnBeforeRoll interceptors no longer have to collapse the dice
--- expression to a numeric literal. Example:
---
---     dmhub.Roll{
---         roll = '2d10 1 bane',
---         instant = true, silent = true,
---         forcedDice = {{numFaces=10, result=7}, {numFaces=10, result=4}},
---         complete = function(rollInfo) ... end,
---     }
--- @param rolldef RollDefinition
--- @return nil|ActiveRollLua
function dmhub.Roll(rolldef) end

--- Start the external physical-dice bridge process (the Bluetooth
--- dice bridge for GoDice/Pixels) if it isn't already running. The executable is resolved
--- engine-side -- from the 'externaldice:bridgepath' preference, falling back to
--- dice-bridge.exe next to the player executable -- so mods cannot launch arbitrary binaries. Returns true if the
--- bridge is running when the call returns. The bridge exits on its own if it stops
--- receiving /v1/heartbeat POSTs for 60 seconds, and is force-killed when DMHub exits.
--- @return boolean
function dmhub.StartDiceBridge() end

--- Stop the external physical-dice bridge process if it is running. See StartDiceBridge.
function dmhub.StopDiceBridge() end

--- True if the external physical-dice bridge process started by StartDiceBridge is currently running.
--- @return boolean
function dmhub.IsDiceBridgeRunning() end

--- Cancels out the current dice roll we are previewing. (Doesn't cancel rolls that have already begun)
function dmhub.CancelCurrentRoll() end

--- Clears the chat-driven roll-preview dice (a roll dialog's or typed '/roll' preview), leaving armed 'try dice' cages (the Dice dock, the shop) and rolls that have already begun untouched. Roll dialogs whose preview was seeded via chat.PreviewChat('/roll ...') must call this when they cancel: the empty-text chat path skips clearing while an unarmed dice cage is registered, which orphans the dialog's dice and leaves the action bar hidden (preview-dice mode) for the rest of the session.
function dmhub.ClearChatPreviewDice() end

--- @class ParsedRollGroup
--- @field numDice integer
--- @field numFaces integer
--- @field numKeep integer
--- @field subtract nil|boolean True when the group is subtracted from the total; absent otherwise.
--- @field multiply nil|number The group's multiplier, when it has one.
---
--- @class ParsedRollCategory
--- @field mod integer The flat modifier.
--- @field primary nil|boolean True for the primary category; absent otherwise.
--- @field typedMods nil|table<string, integer> Modifiers keyed by type, when there are any.
--- @field attr nil|table<string, integer> Roll attributes (advdice, disdice), when there are any.
--- @field groups ParsedRollGroup[]
---
--- @class ParsedRoll: RollDefinition
--- @field categories table<string, ParsedRollCategory> The roll's categories keyed by name ('default' when untyped).
--- @field dmonly boolean
--- @field dicetower boolean
--- @field nottierone nil|boolean
--- @field nottierthree nil|boolean

--- Parses a textual roll description into a structured table suitable for passing to Roll(). Never returns nil. Optional flags (exploding, reroll, critical, tiers, autosuccess, autofailure, minroll, boons, banes, ...) are present only when set.
--- @param text string
--- @param lookupFunction nil|function|table GoblinScript symbols to evaluate text with first: a lookup function, or an object with a LookupSymbol method such as a creature. Anything else is ignored.
--- @param options nil|string[] Option names, case-insensitive; the only one is 'NormalizeNegatives'.
--- @return ParsedRoll
function dmhub.ParseRoll(text, lookupFunction, options) end

--- Converts a structured roll table into a human-readable string such as '2d6 + 2 [slashing]'.
--- @param rollInfo? any
--- @return string
function dmhub.RollToString(rollInfo) end

--- Normalize a roll into a standard, human-readable format.
--- @param text string The roll text.
--- @param lookupFunction nil|function
--- @param reason nil|string
--- @param options nil|table
--- @return string
function dmhub.NormalizeRoll(text, lookupFunction, reason, options) end

--- Determines from a roll text string whether it has advantage, disadvantage, or normal rolling. Returns 'advantage', 'disadvantage', or 'normal'.
--- @param text? string
--- @return string
function dmhub.GetRollAdvantage(text) end

--- Modifies a roll text string to force the given advantage state. advantageState should be 'advantage', 'disadvantage', or 'normal'.
--- @param text? string
--- @param advantageState? string
--- @return string
function dmhub.ForceRollAdvantage(text, advantageState) end

--- Returns the expected (average) value of a roll described by the given text.
--- @param text? string
--- @return number
function dmhub.RollExpectedValue(text) end

--- Returns the minimum possible value of a roll described by the given text.
--- @param text? string
--- @return number
function dmhub.RollMinValue(text) end

--- Returns the maximum possible value of a roll described by the given text.
--- @param text? string
--- @return number
function dmhub.RollMaxValue(text) end

--- Registers a callback function to be invoked for GoblinScript debugging purposes.
--- @param callbackFunction? any
function dmhub.RegisterGoblinScriptDebugger(callbackFunction) end

--- Enables or disables per-expression debug instrumentation for a specific GoblinScript formula. The caller must flush any cached compilation of the formula for the change to take effect.
--- @param formula? string
--- @param enabled? boolean
function dmhub.SetGoblinScriptDebug(formula, enabled) end

--- Opens a Lua file from a mod in the user's default editor at the specified line. Returns true on success.
--- @param modName? string
--- @param fileName? string
--- @param lineNumber? number
--- @return boolean
function dmhub.OpenModFileAtLine(modName, fileName, lineNumber) end

--- Evaluates the given goblinscript as much as possible, looking up any strings and returns the script reduced to hopefully just a dice roll or even numeric result. Always returns a string with a best effort to reduce the formula.
--- @param goblinscript string|number|table A formula; a number is returned as its string; a table is a tiered formula {field=, entries=, upcastStyle=} whose field picks the entry script.
--- @param lookupFunction nil|function Symbol lookup; anything but a function leaves symbols unevaluated.
--- @param reason nil|string
--- @return string
function dmhub.EvalGoblinScript(goblinscript, lookupFunction, reason) end

--- This evaluates the given goblinscript string with the support of the lookup function which can be used to lookup the value of symbols. The goblinscript should not contain any dice rolls. It will evaluate to a Lua object containing the result. It might be, for instance, a creature or an ability.
--- @param goblinscript string
--- @param lookupFunction function
--- @param reason nil|string
--- @return any
function dmhub.EvalGoblinScriptToObject(goblinscript, lookupFunction, reason) end

--- Compiles a deterministic GoblinScript expression into a reusable Lua function for efficient repeated evaluation.
--- @param goblinscript string The GoblinScript to compile.
--- @param debugOut nil|table An optional table where debug info (lua code, errors) will be written.
--- @return function
function dmhub.CompileGoblinScriptDeterministic(goblinscript, debugOut) end

--- This evaluates the given goblinscript string with the support of the lookup function which can be used to lookup the value of symbols. The goblinscript should not contain any dice rolls. It will be forced to a numeric result even if there are errors or illicit dice rolls.
--- @param goblinscript string
--- @param lookupFunction function
--- @param defaultValue nil|number
--- @param reason nil|string
--- @return number
function dmhub.EvalGoblinScriptDeterministic(goblinscript, lookupFunction, defaultValue, reason) end

--- Evaluates a deterministic boolean GoblinScript expression and returns an explanation of each symbol's contribution using the explainFunction.
--- @param goblinscript string|number|table A number yields an empty list.
--- @param lookupFunction function
--- @param explainFunction fun(symbol: string, has: boolean): string|nil A non-string result omits that symbol.
--- @return string[]
function dmhub.ExplainDeterministicGoblinScript(goblinscript, lookupFunction, explainFunction) end

--- Given some goblin script generates possible completions for the code.
--- @param args {text: string, symbols: nil|table, deterministic: nil|boolean}
--- @return nil|({word: string, completion: string, type: string, desc: string}[])
function dmhub.AutoCompleteGoblinScript(args) end

--- Returns true if the given formula is deterministic, not involving any actual dice rolls.
--- @param text string
--- @param lookupFunction nil|function
--- @return boolean
function dmhub.IsRollDeterministic(text, lookupFunction) end

--- Makes an instant roll and returns the result. The lookupFunction will be used to evaluate any GoblinScript included in the text.
--- @param text string
--- @param lookupFunction nil|function
--- @return number
function dmhub.RollInstant(text, lookupFunction) end

--- Make a roll with an instant result. It won't be logged or visualized. The result is returned. It will be broken into categories (though most rolls will just have one category)
--- @param text string the dice roll to make. e.g. '1d6+4'
--- @return table<string,number>
function dmhub.RollInstantCategorized(text) end

--- Call this while the user is dragging the mouse. Indicates they are dragging dice and will spawn the given dice under their mouse with them dragging them.
--- @param roll? string
function dmhub.DragDice(roll) end

--- Log a debug message. A trace will be included with it. This is the main way to perform debug output (using the print() function calls this)
--- @param msg? string
function dmhub.Debug(msg) end

--- Log an error to the cloud for developers to review.
--- @param msg? string
function dmhub.CloudError(msg) end

--- Log an error message.
--- @param msg? string
function dmhub.Error(msg) end

--- Execute another instance of the app. By default the child connects to the same game; options.asplayer logs it in as the secondary (player) account, options.args appends verbatim extra command-line arguments, and options.connect = false boots the child to the titlescreen instead of into this game (it then relies on options.args to find its way).
--- @param options nil|{asplayer: nil|boolean, args: nil|string, connect: nil|boolean}
function dmhub.DuplicateWindowInNewProcess(options) end

--- Forces other user's cameras to move to this user's camera position.
--- @param options {speed: nil|number} The speed the camera should move (default=1)
function dmhub.SyncCamera(options) end

--- EvalWithErrorCode
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param text string
--- @return {success: boolean, data: any}
function dmhub.EvalWithErrorCode(text) end

--- Converts a Lua value to a raw JSON string, preserving list structures.
--- @param val? any
--- @return string
function dmhub.ToRawJson(val) end

--- Convert a lua value to json.
--- @param val? any
--- @return string
function dmhub.ToJson(val) end

--- FromJson
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param str string
--- @return any
function dmhub.FromJson(str) end

--- DebugObj
--- @deprecated
--- @param val? any
function dmhub.DebugObj(val) end

--- Makes a deep copy of val and returns it.
--- @param val? any
--- @return any
function dmhub.DeepCopy(val) end

--- Performs a deep comparison on a and b and returns true if they are completely equal.
--- @param a any
--- @param b any
--- @return boolean
function dmhub.DeepEqual(a, b) end

--- Creates a patch that is required to transfer 'a' to 'b' and returns it. Returns nil if the two values are identical.
--- @param a any
--- @param b any
--- @return any
function dmhub.GetDiff(a, b) end

--- Patches the first object with the second, returning true if any changes occurred, and false otherwise.
--- @param subject any
--- @param patch any
--- @return boolean
function dmhub.Patch(subject, patch) end

--- The number of seconds since the app started. @see serverTime for a time that will be consistent with other users.
--- @return number
function dmhub.Time() end

--- The number of frames the app has been running for.
--- @return number
function dmhub.FrameCount() end

--- Starts measuring frame times into a named window, for analytics (e.g. one per combat). Frames are timed on the real clock and only counted while the app is focused. Read it with dmhub.GetPerfWindow and close it with dmhub.EndPerfWindow.
--- @param key string A name for the window; beginning a window that is already open restarts it.
function dmhub.BeginPerfWindow(key) end

--- The frame-time summary of an open window, leaving it open, or nil if no window of that name is open. seconds is real time since the window began; focusedSeconds and frames cover focused frames only. Percentiles are in milliseconds (0.25ms resolution below 100ms). hitches counts frames of 100ms or more, hitchSeconds their total time; slowFrames counts frames below 30fps. refreshRate / vsyncCount / targetFrameRate are the current display settings, which cap the best frame time possible.
--- @param key string
--- @return nil|{seconds: number, focusedSeconds: number, frames: number, meanMs: number, p50Ms: number, p90Ms: number, p95Ms: number, p99Ms: number, maxMs: number, hitches: number, hitchSeconds: number, slowFrames: number, refreshRate: number, vsyncCount: number, targetFrameRate: number}
function dmhub.GetPerfWindow(key) end

--- Closes a window started with dmhub.BeginPerfWindow and returns its summary (see dmhub.GetPerfWindow), or nil if no window of that name is open.
--- @param key string
--- @return nil|{seconds: number, focusedSeconds: number, frames: number, meanMs: number, p50Ms: number, p90Ms: number, p95Ms: number, p99Ms: number, maxMs: number, hitches: number, hitchSeconds: number, slowFrames: number, refreshRate: number, vsyncCount: number, targetFrameRate: number}
function dmhub.EndPerfWindow(key) end

--- Log the given message locally to the chat panel.
--- @param msg? string
function dmhub.Log(msg) end

--- Downloads a cloud image into memory only -- it is never written to any disk cache -- and returns a '#transient:N' key usable as a bgimage once loaded. Poll dmhub.GetTransientImageStatus for progress, and call dmhub.ReleaseTransientImage when finished; an image that is neither displayed nor polled for 30 seconds is released automatically. For previewing gated content without leaving the file behind.
--- @param imageid string A content-addressed cloud image id (an R2 URL id or a bare md5), without any md5: prefix.
--- @return string
function dmhub.LoadTransientImage(imageid) end

--- The state of a dmhub.LoadTransientImage download: status, download progress (0-1), the decoded size once ready (0 before), and an error message when it failed. Returns nil for an unknown or released key. Polling keeps the image referenced.
--- @param key string A key returned by dmhub.LoadTransientImage.
--- @return nil|{status: "downloading"|"decoding"|"ready"|"failed", progress: number, width: number, height: number, error: nil|string}
function dmhub.GetTransientImageStatus(key) end

--- Frees a dmhub.LoadTransientImage image (cancelling its download if still running). Safe to call more than once.
--- @param key string A key returned by dmhub.LoadTransientImage.
function dmhub.ReleaseTransientImage(key) end

--- LoadLocalImage
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param imageid? string
--- @param guid? string
--- @return string
function dmhub.LoadLocalImage(imageid, guid) end

--- Executes the given command.
--- @param cmd? string
--- @return any
function dmhub.Execute(cmd) end

--- Broadcasts the given macro
--- @param target? string
--- @param cmd? string
function dmhub.Broadcast(target, cmd) end

--- Evaluates the given lua code.
--- @param cmd? string
function dmhub.Eval(cmd) end

--- Gets the default bindings used by the app.
--- @return table<string, {command: string, name: string, section: string, dmonly: boolean}>
function dmhub.GetBuiltinBindings() end

--- Get the keystroke that is bound to the given command. If the context is given it will only be within that context.
--- @param cmd string
--- @param context nil|string
--- @return nil|string
function dmhub.GetCommandBinding(cmd, context) end

--- Sets the given keystroke to be bound to the given command. If context is given it will only be set in the named context.
--- @param keystroke? string
--- @param cmd? string
--- @param context? string
function dmhub.SetCommandBinding(keystroke, cmd, context) end

--- Push a command context onto the input stack. While a context is active, command bindings set in that context (via SetCommandBinding with the same context) take priority over global bindings. Each Push must be balanced by a Pop with the same name; pushes/pops are reference counted. Commonly used to give a modal dialog its own keyboard shortcuts that override gameplay keys while it is open.
--- @param context? string
function dmhub.PushCommandContext(context) end

--- As PushCommandContext, but associates the context with the native popout window hosting the given panel (see Panel:MoveToNativeWindow). The context's bindings then apply to keys pressed IN that window, and stop applying to the main window's keyboard. Pop with the ordinary PopCommandContext. If the panel is not in a native window, this behaves exactly like PushCommandContext.
--- @param context string The command context name.
--- @param panel Panel A panel living in the native popout window that should own the context.
function dmhub.PushCommandContextForPanel(context, panel) end

--- Pop a command context previously pushed with PushCommandContext. Must be balanced with the matching Push.
--- @param context? string
function dmhub.PopCommandContext(context) end

--- If a bindable keystroke is currently depressed, returns it.
--- @return nil|string
function dmhub.DetectBindableKeystroke() end

--- Reset all keybindings to defaults.
function dmhub.ResetKeybindings() end

--- GetGiftNotifications
--- @deprecated
--- @return any
function dmhub.GetGiftNotifications() end

--- ClearGiftNotification
--- @deprecated
--- @param key? string
function dmhub.ClearGiftNotification(key) end

--- Gets a table full of users that the current user might be considered 'friends' with -- as in have shared a game with those users.
--- @return table<string,{games: string[], aliases: string[]}>
function dmhub.GetFriendsList() end

--- GetPref
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param symbol string
--- @return any
function dmhub.GetPref(symbol) end

--- SetPref
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param symbol string
--- @param val any
function dmhub.SetPref(symbol, val) end

--- After the given delay, recalculates the area of the screen that the map should be drawn in.
--- @param delay? number
function dmhub.UpdateScreenHudArea(delay) end

--- Sets the 'rich status' displayed for this user. Returns a value which can be passed to @see PopUserRichStatus to remove this rich status. Any number of rich status can be set, and the most recent one that hasn't been removed will display.
--- @param statusText string
--- @param previousid nil|string If given, will pop the rich status with this id before pushing the new status.
--- @return string
function dmhub.PushUserRichStatus(statusText, previousid) end

--- This removes the rich status message with the id previously returned from @PushUserRichStatus.
--- @param luaid nil|number
function dmhub.PopUserRichStatus(luaid) end

--- Gets the display name the user has chosen for themself.
--- @param userid string
--- @return string
function dmhub.GetDisplayName(userid) end

--- Check if the given user is the owner of the game.
--- @param userid string
--- @return boolean
function dmhub.IsUserOwner(userid) end

--- Check if the given user is a GM.
--- @param userid string
--- @return boolean
function dmhub.IsUserDM(userid) end

--- Sets whether the given user is a GM. Must have correct permissions for this to succeed.
--- @param userid? string
--- @param status? boolean
function dmhub.SetDMStatus(userid, status) end

--- Kicks the player with the given userid from the game. Must have permissions for this to be successful.
--- @param userid? string
function dmhub.KickPlayer(userid) end

--- Gets party information for the given party id.
--- @param partyid string
--- @return LuaPartyInfo
function dmhub.GetPartyInfo(partyid) end

--- Gets game information about the player with the given userid. If beginChanges is true, notifies that we intend to modify the returned value and then will use @see UploadPlayerInfo to upload changes to the cloud.
--- @param userid string
--- @param beginChanges nil|boolean (default=false)
--- @return LuaGamePlayerDetails
function dmhub.GetPlayerInfo(userid, beginChanges) end

--- After calling @see GetPlayerInfo() and modifying the player info this will upload the modified data to the cloud.
--- @param userid? string
function dmhub.UploadPlayerInfo(userid) end

--- Listens for the named eventid to be triggered, with the given callback being called when it is. @see BroadcastRemoteEvent for more details.
--- @param eventid string A unique eventid identifying the event.
--- @param callback function
function dmhub.RegisterRemoteEvent(eventid, callback) end

--- This broadcasts an event to connected computers using the peer-to-peer mechanism. By default delivery is best-effort UDP -- good for transient information like mouse positions or highlights where a dropped packet doesn't matter. If multiple messages using the same sessionid arrive out of order, the old messages will be discarded and not processed. Pass reliable = true to route via the game server's WebSocket when the event drives a state change that must not be lost. Only computers on the sender's current map receive the event unless allMaps is true.
--- @param eventid string A unique eventid identifying the event.
--- @param sessionid string A unique id identifying a 'session' which can receive multiple messages. If you want to broadcast multiple events concerning the same topic, use the same sessionid.
--- @param args any
--- @param reliable nil|boolean Optional. If true, route the message through the game server (TCP) so it can't be dropped by UDP. Requires a Durable Objects or Local game; silently ignored on Firebase-backed games (falls back to UDP). Defaults to false.
--- @param allMaps nil|boolean Optional. If true, the event reaches every connected computer whatever map it is on. By default it only reaches computers on the sender's current map.
function dmhub.BroadcastRemoteEvent(eventid, sessionid, args, reliable, allMaps) end

--- Registers a named priority for escape listening. The named key is associated with the given priority level.
--- @param key? string
--- @param value? number
function dmhub.RegisterEscapePriority(key, value) end

--- Given a command, returns a list of any hotkey presses that will trigger that command.
--- @param cmd string
--- @return string[]
function dmhub.GetInputForCommand(cmd) end

--- Opens the import dialog to allow the user to import objects from image files.
function dmhub.ImportObjects() end

--- Opens the import dialog to allow the user to import a battle map image.
function dmhub.ImportBattleMap() end

--- Adds a new object folder to the object palette and returns its id.
--- @return string
function dmhub.AddObjectFolder() end

--- Leaves the current game back to the titlescreen
function dmhub.LeaveGame() end

--- Opens the player settings dialog with the given arguments. args.tab opens straight on a named tab; args.search seeds the search box; args.onClose is called once when the settings close, however they close.
--- @param args? any
function dmhub.ShowPlayerSettings(args) end

--- Undo the last user editing action.
function dmhub.Undo() end

--- Redo the last user editing action.
function dmhub.Redo() end

--- Returns a Lua array of the last ~20 Durable Object messages, oldest first. Inbound entries carry a seq prefix (e.g. '42 put game/characters/abc' or '42 ack ok w-001 (123ms)'); outbound entries to the game store are prefixed with '>>' (e.g. '>> put game/characters/abc [w-001]').
--- @return string[]
function dmhub:GetDurableObjectSeqHistory() end

--- Diagnostics for the game-server pending-write overlay, which keeps this client's unacknowledged writes on top of incoming updates the server ordered before them (so an older echo can never briefly revert a newer local write). Returns {enabled, messagesRebased, keysRebased, resyncRequests, recent}, where recent lists the last ~20 rebases, newest last. Pass true to reset the counters after reading them.
--- @param reset? boolean
--- @return {enabled: boolean, messagesRebased: integer, keysRebased: integer, resyncRequests: integer, recent: string[]}
function dmhub:GetDurableObjectOverlayStats(reset) end

--- Turns the game-server pending-write overlay on or off for this session (on by default; the DMHUB_DO_PENDING_OVERLAY env var or the dmhub:do_pending_overlay preference set to off turns it off at startup). For diagnosing sync problems and A/B testing only.
--- @param enabled? boolean
function dmhub:SetDurableObjectOverlayEnabled(enabled) end

--- Acknowledges all current write errors so they are no longer returned by writeErrors.
function dmhub:AcknowledgeAllWriteErrors() end

--- Sets a short-lived rich-presence activity string (e.g. 'Building Orc Fury') that is pushed to both Steam and Discord. Pass nil or an empty string to clear. The activity auto-expires a few seconds after the last call, so panels should re-push from a think handler while open.
--- @param status? string
function dmhub:SetRichPresenceActivity(status) end

--- Logs what Steam currently has stored for the local user's rich presence, for debugging. Echoes back each key we sent plus the full server-side key list.
function dmhub:DumpSteamRichPresence() end

--- Returns true if the Steam overlay is currently running and available to the user. The overlay is required to confirm Steam Microtransaction purchases; it returns false if the game was launched outside Steam, or the overlay is disabled in the user's Steam settings, or it simply has not finished loading yet.
--- @return boolean
function dmhub.IsSteamOverlayRunning() end

--- Unlocks the Steam achievement with this API Name (as set up in Steamworks) for the local user. Returns true once Steam has it, including when it was already unlocked. Returns false, and does nothing, when not running under Steam, when Steam has not finished loading this user's stats yet, or when the name is not a known achievement; call it again later to retry.
--- @param apiName? string
--- @return boolean
function dmhub.UnlockSteamAchievement(apiName) end

--- Opens the Steam overlay's 'invite a friend' dialog so a Steam friend can be invited to join the given game. The friend sees a 'Join Game' button that drops them into the game (handled by SteamJoinHandler). No-op when not running under Steam (e.g. dev builds).
--- @param gameid? string
function dmhub.InviteToGameViaSteam(gameid) end

--- Opens the Steam overlay's 'invite a friend' dialog with an invite that Lua handles rather than a game to enter. kind names the feature that owns it (lowercase letters/digits, e.g. 'eotw'); payload is its data (letters, digits, '-', '_', ':'). A friend who accepts gets it from dmhub.TakeSteamInvite() at their titlescreen. Returns false when it could not be sent: not running under Steam, the overlay is unavailable, or kind/payload are invalid.
--- @param kind? string
--- @param payload? string
--- @return boolean
function dmhub.InviteViaSteam(kind, payload) end

--- Advertises an invite (same kind/payload rules as InviteViaSteam) as this player's Steam 'Join Game' target, so friends can join from the friends list without an explicit invite. group/groupSize show friends 'In a group of N' (groupSize 0 = no group). Lasts 10 seconds after the last call, so re-push from a think handler; pass nil to clear it. While set it replaces the in-game join target.
--- @param kind? string
--- @param payload? string
--- @param group? string
--- @param groupSize? number
function dmhub.SetSteamJoinTarget(kind, payload, group, groupSize) end

--- Takes (and clears) the Steam invite this player accepted, or returns nil. Set when a friend's InviteViaSteam / SetSteamJoinTarget invite is accepted, including one that launched the app; an invite accepted inside a game is held until the player has left it. Poll it at the titlescreen.
--- nil|{kind: string, payload: string}
--- @return any
function dmhub.TakeSteamInvite() end

--- Diagnostic: groups every live RenderTexture by name, size, format and depth, largest groups first, logs it as an RTCENSUS:: line and returns the same text. A leak shows as one group with a huge count.
--- @return string
function dmhub.DebugRenderTextureCensus() end

--- Testing aid: while hold is true, this client discards every message from the game server for the current game, as if the server had gone silent, so its writes stay unacknowledged. Pair with DebugGameServerDrop to exercise the resend-after-reconnect path. Returns false when the current game has no game-server connection.
--- @param hold? boolean
--- @return boolean
function dmhub.DebugGameServerHoldInbound(hold) end

--- Testing aid: drop this client's game-server socket for the current game exactly as a network failure does. Unacknowledged writes are queued, the client reconnects, and they are resent in the order they were first issued. Also releases DebugGameServerHoldInbound. Returns false when the current game has no game-server connection.
--- @return boolean
function dmhub.DebugGameServerDrop() end

--- Testing aid: handle a Steam connect string exactly as if a friend's 'Join Game' or invite had just been accepted ('dshub1:{gameid}' enters a game; 'dshub2:{kind}:{payload}' queues an invite for TakeSteamInvite). Works without Steam, so dev builds can exercise the receiving side.
--- @param connect? string
function dmhub.SimulateSteamJoin(connect) end

--- True if this account has a Patreon entitlement to the given creator organization. Honors the creator's persist-on-lapse policy.
--- @param orgid string The id of the creator organization.
--- @return boolean
function dmhub:IsEntitledToOrg(orgid) end

--- ADMIN ONLY testing aid: for the rest of this session, pretend this account's Patreon pledge to the given creator organization is `cents` per month. cents > 0 reads as an active, entitled patron at that pledge; cents = 0 reads as no entitlement at all, even if the real pledge exists. Every consumer honors it -- patreonOrgEntitlements, IsEntitledToOrg, map pack tier gating, Patreon-included modules -- but nothing is written to the server and it is forgotten on restart. Non-admin accounts get a DebugConsole error and no change. See also ClearPatreonOrgOverride and patreonOrgOverrides; the /patreon chat command wraps these.
--- @param orgid string The id of the creator organization.
--- @param cents integer The pretend monthly pledge in cents; 0 = pretend not entitled.
function dmhub:SetPatreonOrgOverride(orgid, cents) end

--- ADMIN ONLY testing aid: forget the session override set by SetPatreonOrgOverride for the given creator organization, or every override when orgid is nil, so the real /Patrons entitlements apply again.
--- @param orgid? string The id of the creator organization; nil clears all overrides.
function dmhub:ClearPatreonOrgOverride(orgid) end

--- Elevates the user to GM status or removes their GM status. Only works on admin accounts.
--- @param isDM? any
function dmhub.ElevateToDM(isDM) end

--- Open the tutorial video with the given id.
--- @param id? string
function dmhub.OpenTutorialVideo(id) end

--- OpenFloorData
--- @deprecated
--- @param floorid? string
function dmhub.OpenFloorData(floorid) end

--- Open the live data debug console for the current game, optionally focused on a given data path and store (e.g. '/characters/abc', 'game'). Admin/dev only. URL resolution matches the DO debug URL (with Firebase-JWT fragment for auth) for WebSocket backends, and falls through to the Firebase console for legacy Firebase-backed games.
--- @param path? string
--- @param store? string
function dmhub.OpenDebugConsole(path, store) end

--- Open the page for the given content creator's web page.
--- @param artist? string
function dmhub.OpenArtistPage(artist) end

--- Open the image asset with the given id in a web browser.
--- @param imageid? string
function dmhub.OpenImageAssetURL(imageid) end

--- Opens a known registered URL from the list of known url's.
--- @param urlName? string
--- @return boolean
function dmhub.OpenRegisteredURL(urlName) end

--- Opens the given character's sheet in the Draw Steel companion (draw-steel-codex.com) as a chromeless popout window, authenticated as the player via a one-time Steam ticket handoff. Requires Steam to be initialized and the player to be in an active game; the game id is taken implicitly from the current game. The success path is silent (the browser just opens). Extra query params can be passed via the extraParams table; values are coerced to strings and URL-encoded. The reserved keys n, gameId, and characterId cannot be overridden and are silently dropped if present.
--- @param characterId string The id of the character whose sheet should open.
--- @param extraParams nil|{[string]: string|number|boolean} Optional extra query parameters appended to the popout URL.
--- @param onError nil|function Optional callback invoked as onError(message:string) if the handoff fails.
function dmhub.OpenCharacterPopout(characterId, extraParams, onError) end

--- Opens a Draw Steel companion tool surface by route -- e.g. "/monsters" for the Monster Builder -- authenticated as the current user via the same one-time handoff OpenCharacterPopout uses. Prefers a new window in the bundled desktop companion (reusing a running instance when there is one) and falls back to opening the draw-steel-codex.com page, signed in, in the system browser. The route must be an absolute path of URL-safe segments (letters, digits, - and _); anything else fails to onError. Works with or without an active game. The success path is silent.
--- @param route string The companion route to open, e.g. "/monsters".
--- @param onError nil|function Optional callback invoked as onError(message:string) if the launch fails.
function dmhub.OpenCompanionTool(route, onError) end

--- ADMIN ONLY. Runs the Steam companion-popout handoff end-to-end against the live cloud function and reports every captured datapoint back to onComplete as a table. The engine rejects non-admin accounts before requesting a Steam ticket or starting any network work. Use this to diagnose why drawSteelCompanion authentication might be failing on a particular machine. The variant argument selects the test scenario; pass 0 for the happy path or 1-5 to deliberately break a specific step (see SteamHandoffVariant in LoginController.cs).
--- @param variant integer 0=HappyPath, 1=WrongIdentityCasing, 2=DashedHex, 3=Base64Ticket, 4=OldApiNoIdentity, 5=WrongAppId.
--- @param onComplete function Called with a single result table containing variant, steamInitialized, steamLoggedOn, steamId, personaName, appId, identityRequested, identityRequestedLength, methodUsed, ticketHandle, callbackFired, callbackResult, callbackElapsedSeconds, ticketSize, ticketEncoding, ticketEncodedLength, ticketEncodedFirst16, appIdSent, mintUrl, httpStatus, httpElapsedSeconds, responseBody, nonce, consumeUrl, ok, error, errorStep.
function dmhub.RunSteamHandoffDiagnostic(variant, onComplete) end

--- ADMIN ONLY. POSTs the given nonce to steamHandoffConsume and reports the server response. The engine rejects non-admin accounts before starting any network work. Use this to verify the browser-side leg of the popout handoff (without actually opening a browser) after RunSteamHandoffDiagnostic returns a nonce.
--- @param nonce string A nonce returned from a successful RunSteamHandoffDiagnostic call.
--- @param onComplete function Called with a result table containing nonce, consumeUrl, httpStatus, httpElapsedSeconds, responseBody, ok, error, errorStep, and on success also uid, steamid, tokenLength, tokenPrefix.
function dmhub.RunSteamHandoffConsume(nonce, onComplete) end

--- Reads a secret stored on this machine only with @see SetLocalSecret (Windows: DPAPI for this Windows user; macOS: the keychain). Returns nil when there is none. Keys are [a-z0-9_-], at most 64 characters.
--- @param key string
--- @return nil|string
function dmhub.GetLocalSecret(key) end

--- Stores a secret on this machine only, never in the cloud, logs or settings files: for credentials such as a partner's device token. nil or an empty string removes it. Returns false when it could not be stored.
--- @param key string
--- @param value nil|string
--- @return boolean
function dmhub.SetLocalSecret(key, value) end

--- Open the given URL in a web browser. Only links to certain approved domains will be allowed for security reasons.
--- @param url? string
function dmhub.OpenURL(url) end

--- Forces the mouse cursor to the given mouse cursor. Lasts for 'duration' time. You may call this again and again to refresh periodically.
--- @param cursorid MouseCursor|nil nil (with duration 0) clears the override.
--- @param duration number
function dmhub.OverrideMouseCursor(cursorid, duration) end

--- Force recalculation of map layout. This does not normally need to be called, though may be used for debugging purposes if the map doesn't update after making a change.
function dmhub.RefreshMapLayout() end

--- Gets session information for the given user, including connection status and ping data.
--- @param userid string The userid of the user to get session info concerning.
--- @return LuaGameSession
function dmhub.GetSessionInfo(userid) end

--- Pings a connected user to measure latency. Calls the callback (with no arguments) when the cloud round trip completes, and optionally the peer-to-peer callback with the direct connection time.
--- @param userid string The userid of the user to ping.
--- @param callback (fun(): any) The callback to call when the pong is received. This means a message will have been sent to the cloud, the cloud notified the other user, and the user responded via the cloud.
--- @param callbackPeerToPeer nil|(fun(time: number|nil, connectionType: nil|'direct'|'relay'): any) The call when the peer-to-peer pong is received; time and connectionType are nil when the ping did not complete. This means a direct message was sent from this computer to the other computer. Sometimes peer-to-peer connections don't work and this may not be called.
function dmhub.PingUser(userid, callback, callbackPeerToPeer) end

--- Returns all tokens that are at the given location. For tokens larger than one location, it will return them if any part of them is in the location.
--- @param loc Loc
--- @return nil|CharacterToken[]
function dmhub.GetTokensAtLoc(loc) end

--- If options is nil, this will return a list of all tokens on the map. Otherwise, will return all the tokens that meet the criteria given in the options. playerControlled = all tokens controlled by players. playerControlledNotShared = all tokens controlled by players, but doesn't include 'party controlled' tokens. haveProperties means tokens that have non-nil CharacterToken.properties. This is largely deprecated since all CharacterTokens should now have properties. unaffiliated means monsters, tokens not controlled by the players or any party. pending refers to tokens that are currently being added but may not have been transferred to the cloud yet (this state should be very brief, less than a second). If position is given, then only tokens within radius of the position will be returned. This function may return an empty list if there are no tokens that match the criteria, but it will not return nil.
--- @param options nil|{playerControlled: nil|boolean, playerControlledNotShared: nil|boolean, haveProperties: nil|boolean, unaffiliated: nil|boolean, pending: nil|boolean, position: {x: number, y: number, radius: number}}
--- @return CharacterToken[]
function dmhub.GetTokens(options) end

--- Given a token's Lua properties (the CharacterToken.properties member, which is most often a Creature) returns the CharacterToken if found.
--- @param properties nil|table
--- @return nil|CharacterToken
function dmhub.LookupToken(properties) end

--- Given a token's Lua properties (the CharacterToken.properties member, which is most often a Creature) returns the tokenid of the token if found.
--- @param properties nil|table
--- @return nil|string
function dmhub.LookupTokenId(properties) end

--- Gets the token associated with the given tokenid. This only searches live tokens that are currently spawned on the map, so it will have to be on the map that is currently loaded. Otherwise nil will be returned. @see GetCharacterById to get a token anywhere in the game.
--- @param tokenid string
--- @return nil|CharacterToken
function dmhub.GetTokenById(tokenid) end

--- Returns a list of all the tokenid's in the given party. Returns an empty list if the party is empty or if the party doesn't exist.
--- @param partyid string The id of the party to get token ids for.
--- @return string[]
function dmhub.GetCharacterIdsInParty(partyid) end

--- Returns a table of all characters in the game, keyed by their character id. Includes characters not currently on the map.
--- @return table<string, CharacterToken>
function dmhub.GetAllCharacters() end

--- Gets the token associated with the given tokenid. This retrieves the token as long as it is defined anywhere in the game, it need not be spawned in the map.
--- @param tokenid string
--- @return nil|CharacterToken
function dmhub.GetCharacterById(tokenid) end

--- Converts a creature size string (e.g. 'medium', 'large') to the corresponding token visual scale.
--- @param creatureSize string
--- @return number
function dmhub.CreatureSizeToTokenScale(creatureSize) end

--- Asserts that the given condition is true. Raises an error if false.
--- @param cond boolean
function dmhub.Assert(cond) end

--- Registers a new setting.
--- @param info {id: string, storage: SettingStorage, default: any, enum: nil|any[], format: nil|string, invalidatesStyles: nil|boolean}
function dmhub.RegisterSetting(info) end

--- ClearSettings
--- @deprecated
function dmhub.ClearSettings() end

--- Returns true if the given setting id exists.
--- @param settingid? string
--- @return boolean
function dmhub.HasSetting(settingid) end

--- Returns a table with 'description' and 'value' fields for the given setting, or nil if the setting does not exist.
--- @param settingid string
--- @return {description: string, value: string}|nil
function dmhub.GetSettingInfo(settingid) end

--- Get the value of a game setting.
--- @param settingid string The id of the setting.
--- @return any The setting's current value.
function dmhub.GetSettingValue(settingid) end

--- Copies the given token to the clipboard for later pasting.
--- @param token? any
function dmhub.CopyTokenToClipboard(token) end

--- Pastes a token from the clipboard at the given location, standing on the surface under it (the loc's altitude only picks which surface: the highest at or below it). Returns the token id of the pasted token, or nil if nothing was pasted.
--- @param loc nil|Loc The location to paste the token at.
--- @return nil|string
function dmhub.PasteTokenFromClipboard(loc) end

--- Copies a list of tokens to the clipboard together, replacing any previous clipboard contents. Paste them as a batch with PasteTokensFromClipboard.
--- @param tokens CharacterToken[] The tokens to copy.
function dmhub.CopyTokensToClipboard(tokens) end

--- Pastes every token on the clipboard at once, fanning out from the given location, each standing on the surface under its own tile (the loc's altitude only picks which surface: the highest at or below it). Returns the list of pasted token ids in the order they were copied; empty if the clipboard is empty.
--- @param loc nil|Loc The anchor location to paste the tokens around.
--- @return string[]
function dmhub.PasteTokensFromClipboard(loc) end

--- Serializes a character for storage outside any game (e.g. a City's hero roster). Returns a table: 'record' = the character as JSON text, exactly as games store it; 'assets' = JSON text {images = {...}, audio = {...}} of the asset records its appearances and summon looks reference, so another machine can render it. Both are text on purpose: send them on unchanged. Pair with ImportCharacter.
--- @param token CharacterToken The character to export.
--- @return nil|{record: string, assets: string}
function dmhub.ExportCharacter(token) end

--- Creates or replaces a character in the current game from ExportCharacter data (also accepts the record as a City returns it). Options: 'record' (JSON text, required), 'assets' (JSON text, optional -- asset records the game lacks are uploaded into it), 'charid' (optional -- replace this character; default a new id), 'name' (optional -- rename it). Returns the charid, or nil if the record could not be read or the game's assets have not loaded yet. The character resolves by id once the write echoes back, like a paste.
--- @param options {record: string, assets: nil|string, charid: nil|string, name: nil|string}
--- @return nil|string
function dmhub.ImportCharacter(options) end

--- Builds a detached, display-only character token from ExportCharacter data (also accepts the record as a City returns it) without writing anything to the current game. Options: 'record' (JSON text, required), 'assets' (JSON text, optional -- its image records are registered for this session only, so the portrait and frame render here without being uploaded). The token belongs to no game, like the characters module.DownloadModuleSnapshot returns: read its name, portrait and properties, but do not edit or place it. Returns nil if the record could not be read.
--- @param options {record: string, assets: nil|string}
--- @return nil|CharacterToken
function dmhub.CreateDetachedCharacter(options) end

--- Reset the given setting to its default value.
--- @param settingid? string
--- @return boolean
function dmhub.ResetSetting(settingid) end

--- Returns the established default value for a setting. For per-map settings this is the game-wide default (or the registered default if none has been established); for all other settings it is the registered default.
--- @param settingid string
--- @return any
function dmhub.GetSettingDefault(settingid) end

--- Returns the established default value of a setting formatted for display (enum text or formatted number), suitable for a 'Default Value: ...' label.
--- @param settingid? string
--- @return string
function dmhub.GetSettingDefaultFormatted(settingid) end

--- Returns true if the given per-map setting's value on the current map differs from its established default.
--- @param settingid? string
--- @return boolean
function dmhub.SettingVariesFromDefault(settingid) end

--- Resets a per-map setting on the current map to its established default by removing the map's explicit value, so it tracks the default. DM only. Returns true if a value was removed.
--- @param settingid? string
--- @return boolean
function dmhub.ResetSettingToDefault(settingid) end

--- Establishes the current map's value of a per-map setting as the game-wide default for all maps. DM only. Returns true on success.
--- @param settingid? string
--- @return boolean
function dmhub.ChangeSettingDefault(settingid) end

--- Sets the game setting to the given value.
--- @param settingid string
--- @param val any
--- @param lockValue nil|boolean
function dmhub.SetSettingValue(settingid, val, lockValue) end

--- Sets a game setting, but only locally, not transferring it yet. This is a good idea to do if e.g. the user is dragging a slider but hasn't committed to the change yet.
--- @param settingid? string
--- @param val? any
function dmhub.PreviewSettingValue(settingid, val) end

--- ClearMergeInfo
--- (Undocumented: engine-internal, not part of the modding API.)
function dmhub.ClearMergeInfo() end

--- Returns true if the given key is currently depressed. Keys held in native popout windows count: their keystrokes go to the companion process, so Unity's Input polling alone would report them as up.
--- @param keycode KeyCode
--- @return boolean
function dmhub.KeyPressed(keycode) end

--- Notifies the engine that an object is being dragged from the object palette. This will be cleared when the engine detects that the user releases the mouse.
function dmhub.SetDraggingObject() end

--- Notifies the engine that a monster is being dragged from the bestiary. This will be cleared when the engine detects that the user releases the mouse.
function dmhub.SetDraggingMonster() end

--- Generate a new guid -- a unique, random string.
--- @return string
function dmhub.GenerateGuid() end

--- Plays a brief full-screen effect over everything on this machine (map and UI), fading in and out over `duration` seconds (default 1). Only one plays at a time; a new one replaces it. Returns false if the effect is unknown or its shader is unavailable. Effects: 'vcrRewind' (a tape-rewind distortion).
--- @param effectId string
--- @param duration nil|number
--- @return boolean
function dmhub.PlayScreenEffect(effectId, duration) end

--- Shows a rectangle of the map as it is, with everything around it desaturated and dimmed, on this machine only (cosmetic, not networked). x1/y1/x2/y2 are tile coordinates with x2/y2 exclusive, the convention of a map's dimensions. mapid limits it to that map: it shows only while that map is current, and comes back when it is current again. saturation (default 0) and brightness (default 0.6) are what the area outside the rectangle is drawn with. Affects the map image only, not the HUD or the gizmos drawn over the map. Calling again replaces the region; pass nil to clear it. The encounter builder uses this to show an encounter's region.
--- @param args nil|{x1: number, y1: number, x2: number, y2: number, mapid: nil|string, saturation: nil|number, brightness: nil|number}
function dmhub.SetMapFocusRegion(args) end

--- Make the screen shake on this machine.
--- @param duration? any
--- @param strength? any
--- @param vibrato? any
--- @param randomness? any
function dmhub.ScreenShake(duration, strength, vibrato, randomness) end

--- Format a timestamp as an attractive display and returns it.
--- @param timestamp number
--- @param formatstr string|nil Defaults to 'yyyy-MM-dd HH:mm:ss'
--- @return string
function dmhub.FormatTimestamp(timestamp, formatstr) end

--- Creates a new info bubble on the current map floor at the given location. DM only. Returns the new bubble's id, or nil on failure. The bubble is applied asynchronously once the change round-trips; read it back via dmhub.infoBubbles[id] afterwards. Without options.link a new journal document is made for the bubble (Lua CreateInfoDocument); with it the bubble opens that existing entry.
--- @param loc Loc The map location to place the bubble at.
--- @param options nil|{icon: string, description: string, link: string} Optional icon glyph and description; auto-generated when omitted. link: the id of an existing journal entry (document, PDF, image or PDF bookmark) for the bubble to open, instead of a new document made for it.
--- @return nil|string
function dmhub:CreateInfoBubble(loc, options) end

--- Shows the given image as a modal that fills most of the screen.
--- @param imageid string
function dmhub.ViewSign(imageid) end

--- After delay seconds elapses, fn will be executed.
--- @param delay number
--- @param fn (fun(): any)
function dmhub.Schedule(delay, fn) end

--- Arranges for predicate to be called every frame. The first time it returns true, fn is executed.
--- @param predicate (fun(): boolean)
--- @param fn (fun(): any)
function dmhub.ScheduleWhen(predicate, fn) end

--- Center on the token with the given id, calling the callback when complete.
--- @param tokenid string
--- @param args nil|(fun(): any)|{smooth: nil|boolean, callback: nil|(fun(): any)} A completion callback, or a table of options.
--- @return boolean
function dmhub.CenterOnToken(tokenid, args) end

--- Center the camera on a tile location, switching map and floor first if needed. mapid defaults to the current map; a missing or deleted floorid falls back to the current or first floor. Returns false if the map could not be found.
--- @param args {x: number, y: number, mapid: nil|string, floorid: nil|string, smooth: nil|boolean, callback: nil|(fun(): nil)}
--- @return boolean
function dmhub.CenterOnLoc(args) end

--- Zooms and centres the current map's view so a rectangle of the map fills it -- the live tabletop map window, or the screen without one -- on this machine only. x1/y1/x2/y2 are tile coordinates with x2/y2 exclusive (the convention of a map's dimensions); without them, the whole map. world is instead a rectangle in world units, the shape dmhub.cameraUsableBounds returns, so a view read before a window resize can be put back exactly. margin (default 1.04, or 1 with world) is how much bigger than the rectangle the view is. A player can't zoom out past the game's player zoom limit.
--- @param args nil|{x1: nil|number, y1: nil|number, x2: nil|number, y2: nil|number, world: nil|{x1: number, y1: number, x2: number, y2: number}, margin: nil|number}
function dmhub.FrameMapArea(args) end

--- Select the token with the given id, clearing selection of other tokens. The token is only selected if the user controls it in their own right (see CharacterToken.canControlAsUser); the selection is cleared regardless. A character with no token on the live map is selected off the board (see dmhub.selectedTokens).
--- @param charid? string
function dmhub.SelectToken(charid) end

--- Add the token with the given id to the selection. Does nothing unless the user controls the token in their own right (see CharacterToken.canControlAsUser). A character with no token on the live map is selected off the board (see dmhub.selectedTokens).
--- @param tokenid? string
function dmhub.AddTokenToSelection(tokenid) end

--- Removes the token or character with the given id from the selection, if it is selected.
--- @param tokenid? string
function dmhub.RemoveTokenFromSelection(tokenid) end

--- Momentarily highlights the token with the given id.
--- @param tokenid? string
function dmhub.PulseHighlightToken(tokenid) end

--- The initiative queue of any map (initiative is per map; dmhub.initiativeQueue is the current map's). nil when that map has no initiative.
--- @param mapid string
--- @return nil|InitiativeQueue
function dmhub.GetMapInitiativeQueue(mapid) end

--- Tabletop mode: true if a frozen snapshot of the map's window exists this session (shown with the bgimage "#MapSnapshot:<mapid>").
--- @param mapid string
--- @return boolean
function dmhub.HasMapSnapshot(mapid) end

--- Lets this client view a map opened from a chat link: until the app closes, the map counts as Player Viewable for this player while they have no token of their own on it. Not saved and not sent to anyone; the map's own Player Viewable setting is not touched.
--- @param mapid? string
function dmhub.GrantLinkedMapView(mapid) end

--- Whether dmhub.GrantLinkedMapView was called for this map since the app started.
--- @param mapid? string
--- @return boolean
function dmhub.HasLinkedMapView(mapid) end

--- Diagnostic, tabletop mode: for the given number of seconds, every 0.1 s, logs (MAPTRACE lines) the live map window's mean brightness and what a map change is still waiting to load. Start it just before switching maps to see when the new map actually appears.
--- @param seconds? number
function dmhub.TraceMapLoad(seconds) end

--- Diagnostic, tabletop mode: saves each of the next count frames (at most 300) of the screen as drawn to a new folder under persistentDataPath/frame-capture, and returns that folder (nil outside tabletop mode). Start it just before a map switch to see a flicker frame by frame. The capture slows those frames down.
--- @param count integer
--- @return nil|string
function dmhub.RecordScreenFrames(count) end

--- Tabletop mode: what the map's frozen snapshot ("#MapSnapshot:<mapid>") shows, or nil if it has none. x1/y1/x2/y2 is the world rectangle it covers (x1,y1 its bottom-left corner), floor the floor index it shows. tokens, keyed by charid, are the tokens drawn in it (the ones this client could see) and where they were, in the same terms as GetMapTokens. hasTokenFree is true when "#MapSnapshotBase:<mapid>" exists: the same view with no tokens drawn, for drawing the map's tokens over where they are now.
--- @param mapid string
--- @return nil|{x1: number, y1: number, x2: number, y2: number, floor: integer, floorid: nil|string, hasTokenFree: boolean, tokens: table<string, {charid: string, x: number, y: number, floor: integer, scale: number}>}
function dmhub.GetMapSnapshotInfo(mapid) end

--- The tokens on a map, any map, where the game data says they are now: x/y the world position of the token's centre, floor its floor index on that map, scale the token's size in world units (tiles) as the map draws it. Leaves out tokens this client would not show at all (despawned or inactive). playerControlled as on CharacterToken. Used to draw a map's tokens over its frozen window (GetMapSnapshotInfo).
--- @param mapid string
--- @return {charid: string, x: number, y: number, floor: integer, scale: number, playerControlled: boolean}[]
function dmhub.GetMapTokens(mapid) end

--- Tabletop mode: refreshes the current map's frozen snapshot ("#MapSnapshot:<mapid>") from what its live window shows right now. Does nothing when no window shows the map. Used before a live window is minimized, so its button's preview and the collapse animation show the map as it was left.
function dmhub.CaptureMapSnapshot() end

--- Tabletop mode: shows one movement arrow drawn across the whole screen, over the table, the HUD and every map window (the map's own arrows only show inside the live window). It is the map's arrow (same look, at the map's zoom), arcing like a jump arrow. It runs from the token charid as drawn on the live map, or from the screen point fromx, fromy when charid is nil or not on the map, to the screen point tox, toy (pixels from the top-left, as dmhub.mouseScreenPosition). arc is how high it rises, as a fraction of its length (default 0.3; 0 is straight). image is the arrow's colour (default 'purple', the teleport arrow). Calling it again moves the arrow; call it every frame while it follows the mouse, as it hides itself if not called for half a second. Hide it with dmhub.HideTabletopArrow.
--- @param args {tox: number, toy: number, charid: nil|string, fromx: nil|number, fromy: nil|number, arc: nil|number, image: nil|'purple'|'red'|'blue'|'grey'|'normal'}
function dmhub.ShowTabletopArrow(args) end

--- Tabletop mode: hides the arrow shown by dmhub.ShowTabletopArrow. With seconds > 0, the arrow's tail first runs along the arc into its head over that time, so the arrow looks like it travels to where it points.
--- @param seconds nil|number
function dmhub.HideTabletopArrow(seconds) end

--- Diagnostic: describes tabletop mode -- the map window viewport, every rendering camera with its target and culling layers, and the layers the off-screen token indicators render on.
--- @return string
function dmhub.DescribeTabletop() end

--- Tabletop mode: the maps open in map windows on this table, minimized ones included. Leaving one of these maps keeps it loaded but hidden (up to three maps), so switching back to its window is quick; they are also kept synced first. needPictures lists the maps of shown, not-live windows that have no snapshot yet (never shown on this machine): the engine visits them behind a cover -- the loading screen at startup, else a brief freeze-frame of the screen -- so their windows get pictures, then returns to the current map. Each map is visited once a session. Call whenever the windows change.
--- @param mapids string[]
--- @param needPictures nil|string[]
function dmhub.SetTabletopWindowMaps(mapids, needPictures) end

--- Tabletop mode: the tables put live from the Table Studio, as a list of {id, builtin, name, access, dice, position, version}. id is what dmhub.tabletopSurface takes: a built-in's id ("soulkiller") for one that replaces that built-in, else "table:<id>". builtin is the built-in id it replaces, or nil. name is its name in the players' menu. access is "everyone", "dice" for the owners of the dice set dice (a dice asset id, or nil), or "nobody": unpublished, so players' menus leave it out (and leave out the built-in it replaces). position orders the menu (the built-ins are 1 to 9). Each is drawn once its images have loaded; a built-in's own drawing shows until then.
--- @return table
function dmhub.GetLiveTables() end

--- Admin only, for testing: feeds the main window an operating-system file drag step as if files were dragged in from the desktop. x and y are screen pixels from the top-left (the measure of dmhub.mouseScreenPosition). Send "over" steps while moving, then "drop" or "leave"; the drop runs exactly as a real one would (uploads included).
--- @param args {paths: string[], x: number, y: number, phase: "over"|"leave"|"drop"}
function dmhub:SimulateFileDrag(args) end

--- Tranmit changes to the initiative queue to the cloud.
function dmhub:UploadInitiativeQueue() end

--- Atomically add 'amount' to the numeric value stored at 'path' within the current map's initiative queue (where the live encounter lives). 'path' is relative to the initiative queue root, e.g. 'liveEncounter/stats/<tokenid>/kills' or a nested path 'liveEncounter/stats/<tokenid>/monsterDamage/<monsterid>'. Missing intermediate tables are created by the server. On Durable Object backends the increment is genuinely atomic, so concurrent writers can't lose updates. The resolved value rides back through the normal initiative-queue broadcast, so no local mutation is needed here.
--- @param path? string
--- @param amount? number
function dmhub:IncrementInitiativeData(path, amount) end

--- Query if there is a valid image in the system clipboard.
--- @return boolean
function dmhub.HaveImageInClipboard() end

--- The size of the image in the system clipboard, read from its header without decoding it: {width, height} in pixels, or nil when there is no image or its size can't be read cheaply.
--- @return nil|{width: number, height: number}
function dmhub.GetClipboardImageSize() end

--- Writes the image in the system clipboard to a new PNG file in the app's temporary folder and returns its full path, or nil when there is no image. name (optional, default 'Pasted Image') is the file's name without extension; each call writes to its own folder, so the name can repeat. Lets a pasted image go anywhere a dropped file can.
--- @param name? string
--- @return nil|string
function dmhub.SaveClipboardImageToFile(name) end

--- The files copied to the system clipboard (Copy on files in Explorer), as an array of full paths; empty when it holds none. Windows only for now: always empty elsewhere.
--- @return string[]
function dmhub.GetClipboardFiles() end

--- Copies the given text to the system clipboard.
--- @param text? string
function dmhub.CopyToClipboard(text) end

--- Sets the contents of the internal clipboard. Fires the 'internalClipboardChanged' event globally and recursively on all top-level SheetPanels.
--- @param obj? any
function dmhub.CopyToInternalClipboard(obj) end

--- The contents of the internal clipboard used when copying and pasting.
--- any
--- @return any
function dmhub.GetInternalClipboard() end

--- Closes the character sheet if it is currently open. Returns true if the sheet was closed, false if it was not open.
--- @return boolean
function dmhub.CloseCharacterSheet() end

--- Gets all pending player action requests in the current game.
--- @return table<string, LuaPlayerActionRequest>
function dmhub.GetPlayerActionRequests() end

--- Gets a specific player action request by its id. Returns nil if the request does not exist.
--- @param id string
--- @return nil|LuaPlayerActionRequest
function dmhub.GetPlayerActionRequest(id) end

--- Sends a new player action request to the cloud and returns its guid. Clears any existing requests from the same requester unless the request is silent.
--- @param info table The action request details.
--- @return string
function dmhub.SendActionRequest(info) end

--- Cancels a player action request with the given id.
--- @param id? any
function dmhub.CancelActionRequest(id) end

--- TermsOfServiceAccepted
--- (Undocumented: engine-internal, not part of the modding API.)
function dmhub.TermsOfServiceAccepted() end

--- Quit the application. Every quit -- this call, the window's close button, Alt+F4, Cmd+Q -- first calls the Lua global function OnQuitRequested() if it is defined. If that returns true, the quit is put on hold: the Lua code has taken over (typically to show its own confirmation) and must call @see ForceQuitApplication to really quit. Any other result, or an error, quits as normal.
function dmhub.QuitApplication() end

--- Quit the application now, without asking the Lua OnQuitRequested hook. Call this from a quit confirmation that hook put up.
function dmhub.ForceQuitApplication() end

--- Try to recover the user's password to the supplied email address.
--- @param email? string
function dmhub.SendRecoverPasswordEmail(email) end

--- RegisterAccount
--- @deprecated
--- @param displayName? string
--- @param username? string
--- @param password? string
--- @param remember? boolean
--- @param emailUpdatesOptin? boolean
function dmhub.RegisterAccount(displayName, username, password, remember, emailUpdatesOptin) end

--- Logs the user in with the supplied credentials.
--- @param username? string
--- @param password? string
--- @param remember? boolean
function dmhub.Login(username, password, remember) end

--- Logs the user out.
function dmhub.Logout() end

--- Forgets the saved sign-in and quits. The next launch asks the user to sign in. Used by the standalone (non-Steam) build; quitting goes through OnQuitRequested like @see QuitApplication.
function dmhub.LogOutAndQuit() end

--- Forgets the saved sign-in, quits, and starts the app again so the user can sign in with another account. Standalone (non-Steam) builds only; does nothing elsewhere. Quitting goes through OnQuitRequested like @see QuitApplication.
function dmhub.SignInAsSomeoneElse() end

--- Attempt to automatically login using saved credentials. Returns true if we have saved credentials to login with.
--- @return boolean
function dmhub.TryAutoLogin() end

--- Starts running 'fn' as a coroutine with the given arguments.
--- @param fn (fun(): nil)
--- @param ... any
function dmhub.Coroutine(fn, ...) end

--- Runs 'fn' with host permissions: for the duration of the call, dmhub.isDM reports this client's real hosting status even on a player host (dmhub.playerHostMode). Use it for automation that acts on behalf of the machine hosting the game -- the Monster AI moving monsters -- so that player rules enforcement (strict:movement and friends) does not bind it. Do NOT use it around UI or presentation code: it restores Director CAPABILITY, and Director chrome/vision on a player host is a bug. 'fn' must not yield; to elevate a whole coroutine, call dmhub.PushHostPermissions at the top of it instead.
--- @param fn (fun(): nil)
function dmhub.ExecuteWithHostPermissions(fn) end

--- Elevates the running coroutine to host permissions (see dmhub.ExecuteWithHostPermissions) until a matching dmhub.PopHostPermissions, or until the coroutine finishes -- whichever comes first. The elevation follows the coroutine: it is suspended while the coroutine is yielded and restored when it is resumed, so no other code ever observes it. Intended for use INSIDE a coroutine; for a synchronous block use dmhub.ExecuteWithHostPermissions instead.
function dmhub.PushHostPermissions() end

--- Drops one level of the elevation started by dmhub.PushHostPermissions.
function dmhub.PopHostPermissions() end

--- Internal: takes the current host-permission depth off and returns it, so the coroutine harness can park it while a coroutine is yielded.
--- @deprecated
--- @return number
function dmhub.SuspendHostPermissions() end

--- Internal: restores a host-permission depth parked by dmhub.SuspendHostPermissions.
--- @deprecated
--- @param depth? number
function dmhub.RestoreHostPermissions(depth) end

--- Starts running 'fn' as a coroutine with the given arguments. If already in a coroutine it will run synchronously. If we are inside a dmhub call (e.g. CharacterToken.ModifyProperties) it will wait until the end of the execution of that call before running the coroutine code immediately after.
--- @param fn (fun(): nil)
--- @param ... any
function dmhub.CoroutineSynchronous(fn, ...) end

--- PushNativeCCallCoroutineContext
--- @deprecated
function dmhub.PushNativeCCallCoroutineContext() end

--- PopNativeCCallCoroutineContext
--- @deprecated
--- @return any
function dmhub.PopNativeCCallCoroutineContext() end

--- Creates an empty cache for CharacterToken:FindChargeRoutes. Use one per planning pass: it remembers routes for the board as it was, so discard it once anything may have moved.
--- @return LuaChargeRouteCache
function dmhub.CreateChargeRouteCache() end

--- Creates a stopwatch object which can be used to measure time.
--- @return LuaStopwatch
function dmhub.Stopwatch() end

--- Create a marker for profiling purposes.
--- @return LuaProfileMarker
--- @param name? any
function dmhub.ProfileMarker(name) end

--- DebugFileWriteObject
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param path? string
--- @param value? any
function dmhub.DebugFileWriteObject(path, value) end

--- DebugFileReadObject
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param path string
--- @return any
function dmhub.DebugFileReadObject(path) end

--- DebugFileDump
--- @deprecated
--- @param value? any
function dmhub.DebugFileDump(value) end

--- Call this to signal an important network operation is occurring which should lock the app behind an unskippable dialog until it's complete. Set progress on the returned object to set the percentage complete. When set to 1 the operation will complete and UI disappear.
--- @return NetworkOperationStatus
function dmhub.CreateNetworkOperation() end

--- Clear all objects from being selected.
function dmhub.ClearSelectedObjects() end

--- Given an attacker and a target, gets information about how much cover exists between them. Optionally pass pierceSurfaces to ignore thin walls, and favorTarget to bias the calculation in the target's favor (for hiding checks).
--- @param attacker CharacterToken
--- @param target CharacterToken
--- @param pierceSurfaces number? Optional number of thin wall surfaces (thickness <= 1 square) to ignore.
--- @param favorTarget boolean? Optional; when true the cover bias is inverted in the target's favor: the target counts as having cover if ANY sampled sightline from the attacker is obstructed (normally the attacker gets the best ray, so one clear line means no cover). Use for hiding checks.
--- @return {cover: number, coverModifier: number, description: string}
function dmhub.GetCoverInfo(attacker, target, pierceSurfaces, favorTarget) end

--- Given an attack with a given outcome, will calculate a good path for a missile to go from the source to the target to make an appealing animation for the user.
--- @param attacker CharacterToken
--- @param target CharacterToken
--- @param sourcePos Vector2Arg
--- @param outcomeType AttackOutcome
--- @return {sourcePoint: Vector2, destPoint: Vector2, obstructionPoint: Vector2}
function dmhub.GetAttackTrajectory(attacker, target, sourcePos, outcomeType) end

--- Get the position of the mouse in world coordinates.
--- @return Vector2
function dmhub.GetMouseWorldPoint() end

--- Highlights the line between a and b. Call Destroy() on the returned reference to remove the highlighted line. Pass terrainParallax=true (with floorIndex) to project the line onto the floor/terrain with the same parallax as the wall skeleton, so it stays glued to a wall segment when the map has parallax.
--- @param options {color: nil|ColorArg, a: Vector2Arg, b: Vector2Arg, floorIndex: number?, terrainParallax: boolean?}
--- @return LuaTargetingMarkers
function dmhub.HighlightLine(options) end

--- Mark the line of sight between the attacker and target on the map. Call Destroy() on the returned reference to clear the marker. Optionally pass pierceSurfaces to ignore thin walls. arrowColor sets the arrow color: 'red' (enemies), 'green' (allies), 'black' (mixed), 'orange' (planned attacks). maxRange greys out the portion of the arrow past the range boundary (in tile units). fromLoc previews an attack from a square the attacker has not reached yet (the Monster AI's plan preview): that arrow is local to this client and not attached to the attacker.
--- @param attacker CharacterToken
--- @param target CharacterToken
--- @param pierceSurfaces number? Optional number of thin wall surfaces (thickness <= 1 square) to ignore.
--- @param arrowColor string? Arrow color: 'red' (default), 'green', 'black', or 'orange'.
--- @param maxRange number? Optional max range in tile units. If the target is beyond this distance, the portion of the arrow past the range boundary is greyed out.
--- @param fromLoc Loc? Optional square the attacker will attack from. The arrow starts there instead of at the attacker, is drawn on this client only, and stays put if the attacker moves.
--- @return LuaTargetingMarkers
function dmhub.MarkLineOfSight(attacker, target, pierceSurfaces, arrowColor, maxRange, fromLoc) end

--- Applies the given easing function to t and returns the result. Useful for animation interpolation.
--- @param t number A value between 0 and 1.
--- @param easing Easing The easing to use.
--- @return number
function dmhub.ease(t, easing) end

--- Returns true if a stylus of some kind is available as an input device.
--- @return boolean
function dmhub.HasStylus() end

--- Query what colors a dice set uses so we can draw a UI representation of it.
--- @param diceset nil|string The dice set to query the dice styling for. Default='default'
--- @param colorStr nil|string An optional color to style the dice with, if this dice set allows dice coloring.
--- @return {trimcolor: string, bgcolor: string, color: string}
function dmhub.GetDiceStyling(diceset, colorStr) end

--- Gets a raw image id from an iconid. An iconid can be an imageid, but can also be a reference to an image asset.
--- (Undocumented: engine-internal, not part of the modding API.)
--- @param iconid? string
--- @return string
function dmhub.GetRawImageId(iconid) end

--- Change the properties of several tokens and parties as one write that another client cannot race, such as moving items between a Hero and the party stash. execute changes the holders' properties in place, as in @see CharacterToken.ModifyProperties. Every holder's change is sent in one conditional write together with the values the change replaced: the game server applies all of it only if none of those values has changed meanwhile, otherwise none of it, and the local data is put back to the server's. onSuccess runs when the server accepts the change; onFail(error, step) when it refuses one, where error is "precondition" when another client changed the data first and step is "do", "undo" or "redo". Undo is refused the same way once someone has changed the data since. Firebase games apply the change without the check. Do not call ModifyProperties on the holders inside execute.
--- @param options {holders: (CharacterToken|LuaPartyInfo)[], execute: (fun():nil), description: nil|string, undoable: nil|boolean, onSuccess: nil|(fun():nil), onFail: nil|(fun(error: string, step: string):nil)}
function dmhub.AtomicChange(options) end

--- When called, all network changes will be delayed until @see EndTransaction is called and then all changes will be made at once.
function dmhub.BeginTransaction() end

--- Should be paired with a call to @see BeginTransaction. Will commit all changes since BeginTransaction was called.
function dmhub.EndTransaction() end

--- Translates the given string using the translation system, returning the translated string. If there is no translation available or we the language is set to English, the string will be returned unaltered.
--- @param text string
--- @return string
function dmhub.tr(text) end

--- Returns the creation trace for the panel with the given id. Useful for debugging panel lifecycle.
--- @param panelid? string
--- @return string
function dmhub.GetPanelTrace(panelid) end

--- Diagnostic: one-line summary of the SheetPanel recycling pool (rent hit rate, returns, parked/pending counts). See Assets/POOLING_REFERENCE.md.
--- @return string
function dmhub.PoolMetrics() end

--- Diagnostic: validates that every panel parked in the recycling pool is fully inert (no leftover static-list membership, Lua object, style state, or children). Returns 'OK (...)' or a list of violations.
--- @return string
function dmhub.PoolAudit() end

--- Diagnostic: compares parked panels in the recycling pool, field by field (every managed field plus RectTransform/Graphic/TMP/material state), against a pristine Instantiate of their prefab. Anything reported that is not deliberately kept is state a recycled panel would carry into its next use. Returns 'IDENTICAL (...)' or the differences. See Assets/POOLING_REFERENCE.md.
--- @param maxPanels? number How many parked panels to compare (default 400).
--- @param maxDiffs? number Cap on reported differences (default 60).
--- @return string
function dmhub.PoolFreshAudit(maxPanels, maxDiffs) end

--- Diagnostic: deep-compares two live panel trees -- every managed field of every panel and component, RectTransform geometry, Graphic/Image/TMP state and material uniforms -- pairing children by index. Build the same widgets twice, once fresh (pooling off) and once from recycled panels, and any difference is state that leaked across a recycle. Returns 'IDENTICAL (...)' or the differences.
--- @param a Panel
--- @param b Panel
--- @param maxDiffs? number Cap on reported differences (default 60).
--- @return string
function dmhub.PanelStateDiff(a, b, maxDiffs) end

--- Diagnostic: one line with the size of every static SheetPanel registry (active, top-level, thinkers, scheduled events, monitors, renderer queue, ...), the live/rebirth counters, every SheetPanel object in memory including parked ones, and the managed heap. Sample it across a long soak: a count that only grows is a leak. Not cheap.
--- @return string
function dmhub.PanelRegistryStats() end

--- Diagnostic: zeroes the SheetPanel pooling counters so a measurement can start from a clean slate.
function dmhub.PoolResetMetrics() end

--- Diagnostic: restores the pre-optimisation behaviour where becoming active, or moving, invalidated a panel's style cache and forced a full material rebuild. For A/B measuring DoUpdateMaterial cost against the current behaviour. See Assets/HANDOFF_DOUPDATEMATERIAL.md.
--- @param legacy? boolean
function dmhub.PanelMaterialLegacyInvalidate(legacy) end

--- Diagnostic: whether a pooled panel keeps its runtime material across a recycle (default true). Turning it off makes every rented panel reallocate its material, which is what pooling used to do.
--- @param keep? boolean
function dmhub.PanelPoolKeepMaterials(keep) end

--- Diagnostic: dumps the material state of live panels whose id contains the given string (pass '' for all). 'bgimage.mat=NULL' means the panel is rendering with the shared default UI material instead of its own -- the cause of a white/unstyled panel.
--- @param idFilter? string
--- @return string
function dmhub.PanelMaterialDebug(idFilter) end

--- Diagnostic: one-line summary of the panel material-cache switches.
--- @return string
function dmhub.PanelMaterialSettings() end

--- Diagnostic: when true (the default), a bgimage/mask/alpha-texture assignment only rebuilds the panel material if the texture actually differs from the one already in effect (compared against a per-panel snapshot). Pass false to restore the old behaviour where every such assignment forced a full rebuild.
--- @param enabled? boolean
function dmhub.PanelMaterialInputsGuard(enabled) end

--- Diagnostic: pass true to restore the legacy SheetPanel.SetParent behaviour (worldPositionStays=true plus a manual localScale restore, and an unconditional SetAsLastSibling). Default false uses the cheaper worldPositionStays=false reparent.
--- @param legacy? boolean
function dmhub.PanelSetParentLegacy(legacy) end

--- Diagnostic: how the style cascade finds the rules of each ancestor's styles list that match a panel. 0 = test every rule (the original walk), 1 = test only the rules an index says the panel could match (default), 2 = verify: do both, keep the original result and count any difference. Pass -1 to leave the mode as it is; pass reset=true to zero the counters. Returns the counters. --style-index off|on|verify at startup sets the same switch.
--- @param mode? integer
--- @param reset? boolean
--- @return string
function dmhub.StyleIndexMode(mode, reset) end

--- Diagnostic: how many plain panels and labels the widget pool is filled to at the title screen and behind the loading screen (before the game HUD is built), so building the HUD rents widgets instead of instantiating them. Pass -1 to leave a count as it is; 0, 0 turns prewarming off (--pool-prewarm off at startup does the same). Returns the settings and the current pool stock.
--- @param panels? integer
--- @param labels? integer
--- @return string
function dmhub.PoolPrewarm(panels, labels) end

--- Diagnostic: whether panels that look the same share one material (default on; --panel-material-share off at startup turns it off). Sharing is what lets UGUI batch panel backgrounds: each panel's colour, size, brightness, opacity and border colour go in its vertices, not its material. mode: 1 = on, 0 = off, -1 (default) = leave as it is; reset=true zeroes the cache counters. Returns a census of the live panels: how many draw a background, through a shared material or one of their own (and why), how many distinct materials and material+texture pairs they use, and the cache counters.
--- @param mode? integer
--- @param reset? boolean
--- @return string
function dmhub.PanelMaterialSharing(mode, reset) end

--- Diagnostic: the renderer's per-frame counters -- SetPass calls, draw calls, batches, vertices -- averaged over the frames recorded so far (up to the last 60). Recording starts on the first call, so call once, let a second pass, and call again.
--- @return string
function dmhub.RenderStats() end

--- Experimental: when true, new gui widgets are born under an inactive nursery root instead of inside the live canvas, so widget-tree assembly pays no per-child UGUI re-registration; the subtree registers once at final attach. Default true (since 2026-10-29); --nursery off at startup restores the legacy birth path.
--- @param enabled? boolean
function dmhub.PanelNursery(enabled) end

--- Diagnostic: turns on per-stage timing of gui widget construction (SheetController.InitWidget). Off by default. Read the breakdown with dmhub.PanelInitProfile().
--- @param enabled? boolean
function dmhub.PanelInitProfileEnable(enabled) end

--- Diagnostic: per-stage breakdown of gui widget construction cost -- Lua wrapper creation, reflective property sets, style fall-through, children assignment and Init(). Requires dmhub.PanelInitProfileEnable(true).
--- @return string
function dmhub.PanelInitProfile() end

--- Diagnostic: zeroes the widget-construction profile counters.
function dmhub.PanelInitProfileReset() end

--- Diagnostic: micro-benchmark comparing PropertyInfo.SetValue (what widget construction uses) against a compiled Expression setter and a direct delegate, on a real bridge property.
--- @param iterations? number
--- @return string
function dmhub.BenchmarkPropertySet(iterations) end

--- Diagnostic: measures the cost of one profiler timestamp, so a PanelInitProfile() report can state how much of itself the instrument accounts for.
--- @return string
function dmhub.PanelInitProfileCalibrate() end

--- Diagnostic: turns SheetPanel recycling on or off at runtime (same switch as the --pool-panels command line flag). Safe to flip mid-session: already-parked panels stay parked and untagged panels simply never enter the pool.
--- @param enabled? boolean
function dmhub.PoolSetEnabled(enabled) end

--- Diagnostic: turns the Lua bridge's typed call stubs on or off at runtime. On (the default), calls from Lua into engine methods, property setters and fields read and write their values straight from the Lua stack without boxing; off, every call takes the general object[] path. For A/B measurement, and as an escape hatch if a stub ever behaves differently from the general path.
--- @param enabled? boolean
function dmhub.LuaTypedStubsSetEnabled(enabled) end

--- DebugUserDataReport
--- (Undocumented: engine-internal, not part of the modding API.)
function dmhub:DebugUserDataReport() end

--- MigrateGameFormatV316
--- @deprecated
function dmhub.MigrateGameFormatV316() end

--- (PROTOTYPE) Starts linking the user's Discord account: Discord's approval screen opens (in the Discord app or a browser). Watch dmhub.discordStatus.account for the result. Calling it while still waiting for approval abandons that attempt and starts again. Returns false when linking cannot start (unsupported, or the approved link is being set up).
--- @return boolean
function dmhub.DiscordLink() end

--- (PROTOTYPE) Starts linking the user's Discord account with a code instead of a browser redirect: once the server has it, dmhub.discordStatus.deviceCode is the code to enter at deviceUrl (discord.com/activate) on any device, and account becomes 'ready' when it is approved, or 'error' when it is declined or expires (deviceExpiresIn counts down). For when the browser sign-in's approval never reaches Codex. Abandons a sign-in already waiting. Returns false when linking cannot start.
--- @return boolean
function dmhub.DiscordLinkWithCode() end

--- (PROTOTYPE) Stops waiting for a Discord sign-in (browser or code). A signed-in account stays signed in. Returns false when no sign-in was waiting.
--- @return boolean
function dmhub.DiscordCancelLink() end

--- (PROTOTYPE) Opens the code sign-in's Discord page in the browser, with the code filled in. Returns false when no code sign-in is waiting.
--- @return boolean
function dmhub.DiscordOpenLinkCodePage() end

--- (PROTOTYPE) Unlinks the user's Discord account: leaves voice, disconnects, and revokes the link on the server, then signs in to a provisional account (the server unmerges the link, so the player keeps their game friends). Returns false when Discord is not available or the account is provisional.
--- @return boolean
function dmhub.DiscordUnlink() end

--- (PROTOTYPE) Signs a player who has not linked Discord in to a provisional Discord account (created for their Codex account the first time, named after their Codex display name), so voice, direct messages and game friends work without a Discord account. Call it on the first use of a Discord feature; after that it reconnects at every login on its own. Linking Discord later merges it into the real account. Watch dmhub.discordStatus.account (and .provisional). Returns false when there is nothing to start: already signed in or signing in, not logged in, or provisional accounts unavailable.
--- @return boolean
function dmhub.DiscordUseProvisional() end

--- (PROTOTYPE) Joins this game's Discord voice call (needs a linked account). With a gameid, from the titlescreen, joins that game's call before entering it (an Encounter of the Week party forming in town); the call carries on when the user enters that game. Outside a game such a call lasts 15 seconds unless this is called again for it, which renews it and returns nil. Returns nil when joining started, or a message saying why it cannot.
--- @param gameid string|nil
--- @return string|nil
function dmhub.DiscordJoinVoice(gameid) end

--- (PROTOTYPE) Leaves the Discord voice call. Leaving the game does this too.
function dmhub.DiscordLeaveVoice() end

--- Testing aid: makes this client's Discord voice fail on purpose, to see how failures look. 'lobby' fails every voice lobby join; 'call' fails every call start as if Discord's voice server could not be reached (the error a real call that never connects gets). It lasts until called with nil, so the automatic retries fail too. Only this client is affected.
--- @param kind 'lobby'|'call'|nil
function dmhub.DiscordSimulateVoiceFailure(kind) end

--- Testing aid: plays a 16-bit PCM WAV file into this client's Discord voice in place of the microphone, once (or over and over with loop), so a call can be tested with nobody talking. The other people in the call hear it and see this client speaking. nil stops it. Returns nil on success, or why it could not.
--- @param path string|nil
--- @param loop boolean|nil
--- @return string|nil
function dmhub.DiscordSimulateVoiceInput(path, loop) end

--- (PROTOTYPE) Mutes or unmutes the user's microphone in Discord voice. Saved for next time. While the Push to Talk key is held the mic is open anyway.
--- @param muted? boolean
function dmhub.DiscordSetVoiceMuted(muted) end

--- (PROTOTYPE) Deafens (hear nobody) or undeafens the user in Discord voice.
--- @param deafened? boolean
function dmhub.DiscordSetVoiceDeafened(deafened) end

--- (PROTOTYPE) Sets the microphone volume, 0-100. Saved for next time.
--- @param volume? number
function dmhub.DiscordSetVoiceInputVolume(volume) end

--- (PROTOTYPE) Sets the volume of everyone in the call, 0-200 (100 normal). Saved for next time.
--- @param volume? number
function dmhub.DiscordSetVoiceOutputVolume(volume) end

--- (PROTOTYPE) Turns background noise suppression on or off: Krisp noise cancellation when it shipped with this build (discordStatus.krisp), else Discord's basic suppression. Saved for next time.
--- @param on? boolean
function dmhub.DiscordSetVoiceNoiseSuppression(on) end

--- (PROTOTYPE) Sets the input sensitivity: how loud the user must be before Discord sends their voice. automatic lets Discord decide; otherwise threshold is used, in dB from -100 (picks up everything) to 0 (Discord's usual manual value is -60). Saved for next time.
--- @param automatic? boolean
--- @param threshold? number
function dmhub.DiscordSetVoiceSensitivity(automatic, threshold) end

--- (PROTOTYPE) Turns Discord's automatic gain control (evening out the mic volume) on or off. Saved for next time.
--- @param on? boolean
function dmhub.DiscordSetVoiceAutoGainControl(on) end

--- (PROTOTYPE) Turns Discord's echo cancellation on or off. Saved for next time.
--- @param on? boolean
function dmhub.DiscordSetVoiceEchoCancellation(on) end

--- (PROTOTYPE) Sets how loud one call participant is for this user only, 0-200 (100 normal). discordId is a participant id from dmhub.discordStatus. Saved for next time.
--- @param discordId? string
--- @param volume? number
function dmhub.DiscordSetParticipantVolume(discordId, volume) end

--- (PROTOTYPE) Mutes or unmutes one call participant for this user only. Saved for next time.
--- @param discordId? string
--- @param mute? boolean
function dmhub.DiscordSetParticipantLocalMute(discordId, mute) end

--- (PROTOTYPE) Lists the microphones and speakers Discord can use and the ones in use, calling callback when ready. Returns false (and never calls back) when Discord is not available.
--- @param callback fun(devices: {inputs: {id: string, name: string, isDefault: boolean}[], outputs: {id: string, name: string, isDefault: boolean}[], input: string|nil, output: string|nil})
--- @return boolean
function dmhub.DiscordGetAudioDevices(callback) end

--- (PROTOTYPE) Switches Discord voice to the given microphone ('input') or speakers ('output'), a device id from DiscordGetAudioDevices. Saved for next time.
--- @param kind 'input'|'output'
--- @param deviceId string
function dmhub.DiscordSetAudioDevice(kind, deviceId) end

--- (PROTOTYPE) The linked user's Discord friends, friend requests and blocked users, read live from Discord (nothing is stored). Friends come first in Discord's own groups and order: group 'playing' (online in the Codex), 'online' (online elsewhere), 'offline'; then incoming and outgoing requests and blocked users. avatar is a bgimage that shows their Discord profile picture. activity is their presence in the Codex only (Discord does not share activity in other games). spam marks a request Discord flagged as likely spam; unread counts their direct messages not yet read. Empty when no Discord account is linked. Re-read when dmhub.discordStatus.socialRevision changes.
--- @return {id: string, relationship: 'friend'|'incoming'|'outgoing'|'blocked', group: 'playing'|'online'|'offline'|nil, username: string, displayName: string, status: 'online'|'idle'|'dnd'|'streaming'|'offline'|'blocked', avatar: string|nil, spam: boolean|nil, unread: integer|nil, activity: {name: string, details: string|nil, state: string|nil, joinable: boolean|nil}|nil}[]
function dmhub.DiscordGetRelationships() end

--- (PROTOTYPE) Changes the relationship with a Discord user: 'accept' or 'reject' their friend request, 'cancel' ours, 'remove' them as a friend, 'block' or 'unblock' them. callback gets nil on success or Discord's error message. Returns false (and never calls back) when no Discord account is ready or the action is unknown.
--- @param action 'accept'|'reject'|'cancel'|'remove'|'block'|'unblock'
--- @param userId string
--- @param callback nil|fun(error: string|nil)
--- @return boolean
function dmhub.DiscordRelationshipAction(action, userId, callback) end

--- (PROTOTYPE) Sends a Discord friend request to a Discord username. callback gets nil on success or Discord's error message (no such user, already friends, ...). Returns false when no Discord account is ready or the name is empty.
--- @param username string
--- @param callback nil|fun(error: string|nil)
--- @return boolean
function dmhub.DiscordSendFriendRequest(username, callback) end

--- (PROTOTYPE) Invites a Discord friend to join us, with an optional message. Only works while dmhub.discordStatus.joinable is true (we are in a game, or Lua advertises a party). Accepting uses the same path as Ask to Join. callback gets nil on success or Discord's error message.
--- @param userId string
--- @param message string|nil
--- @param callback nil|fun(error: string|nil)
--- @return boolean
function dmhub.DiscordSendInvite(userId, message, callback) end

--- (PROTOTYPE) Asks to join a Discord friend who is in a joinable Codex game or party (their DiscordGetRelationships activity.joinable). They get the request as an invite to accept; when they do, we join them automatically (within 10 minutes of asking). callback gets nil once the request is sent, or Discord's error message.
--- @param userId string
--- @param callback nil|fun(error: string|nil)
--- @return boolean
function dmhub.DiscordSendJoinRequest(userId, callback) end

--- (PROTOTYPE) Invites and Ask to Join requests received from Discord friends since the app started, oldest first, not yet accepted or dismissed. type 'invite' is a friend inviting us to their game; 'joinrequest' is a friend asking to join ours. valid is false while the sender is offline or has left the game they invited us to. age is seconds since it arrived. Re-read when dmhub.discordStatus.inviteRevision changes.
--- @return {id: integer, type: 'invite'|'joinrequest', senderId: string, senderName: string, avatar: string|nil, valid: boolean, age: number}[]
function dmhub.DiscordGetInvites() end

--- (PROTOTYPE) Accepts a received invite or Ask to Join request (an id from DiscordGetInvites). Accepting an invite joins the sender's game or party, the same way as a Steam join (asking first when in another game, unless leaveCurrentGame is true because the player already agreed to leave it); accepting a request lets the friend join us. It is removed from the list either way. callback gets nil on success or Discord's error message. Returns false when the id is unknown or no Discord account is ready.
--- @param id integer
--- @param callback nil|fun(error: string|nil)
--- @param leaveCurrentGame nil|boolean
--- @return boolean
function dmhub.DiscordAcceptInvite(id, callback, leaveCurrentGame) end

--- (PROTOTYPE) Drops a received invite or Ask to Join request (an id from DiscordGetInvites) without answering it. Discord tells the sender nothing.
--- @param id integer
function dmhub.DiscordDismissInvite(id) end

--- (PROTOTYPE) Accepts an invite the Codex stored for us (the discordInvitesList cloud function): enters its connect string exactly as an accepted Steam or Discord join does. 'dshub1:<gameid>' enters that game; 'dshub2:<kind>:<payload>' hands the invite to the Lua feature that owns kind (dmhub.TakeSteamInvite). From inside another game it asks first, unless leaveCurrentGame is true because the player already agreed to leave it. Returns false for anything that is not a connect string.
--- @param connect string
--- @param leaveCurrentGame nil|boolean
--- @return boolean
function dmhub.DiscordJoin(connect, leaveCurrentGame) end

--- (PROTOTYPE) Fetches the most recent direct messages with a Discord user (up to limit, at most 200), oldest first. sent is in seconds since the epoch (for os.date). sentFromGame is false for messages written in Discord itself; disclosure marks Discord's notice that these messages are visible in Discord; hasAttachment marks content the game cannot show (images, embeds), which canOpenInDiscord messages can open in Discord (DiscordOpenMessageInDiscord). Returns false when no Discord account is ready.
--- @param userId string
--- @param limit integer
--- @param callback fun(messages: {id: string, authorId: string, fromSelf: boolean, content: string, sent: number, sentFromGame: boolean, disclosure: boolean|nil, hasAttachment: boolean|nil, canOpenInDiscord: boolean|nil}[]|nil, error: string|nil)
--- @return boolean
function dmhub.DiscordGetMessages(userId, limit, callback) end

--- (PROTOTYPE) Sends a direct message to a Discord friend; it also appears in their (and our) Discord DMs. callback gets nil on success or Discord's error message. Returns false when no Discord account is ready or the text is empty.
--- @param userId string
--- @param text string
--- @param callback nil|fun(error: string|nil)
--- @return boolean
function dmhub.DiscordSendMessage(userId, text, callback) end

--- (PROTOTYPE) Unread direct messages per Discord user id. Counted since the app started; messages read in Discord itself are not known to us.
--- @return table<string, integer>
function dmhub.DiscordUnreadCounts() end

--- (PROTOTYPE) Marks a Discord user's direct messages as read.
--- @param userId? string
function dmhub.DiscordMarkRead(userId) end

--- (PROTOTYPE) Tells the engine which conversation is on screen, so its new messages do not count as unread; nil when none is.
--- @param userId string|nil
function dmhub.DiscordSetOpenConversation(userId) end

--- (PROTOTYPE) Opens a direct message in the Discord app (for content the Codex cannot show). Returns false when it cannot.
--- @param messageId? string
--- @return boolean
function dmhub.DiscordOpenMessageInDiscord(messageId) end

--- The player's Steam friends (immediate friends only), read live from Steam (nothing is stored), in Steam's order. steamId is the SteamID64 as a decimal string. name is the nickname the player gave them, else their Steam name. state is their Steam status ('Looking to Trade/Play' count as 'online'). playingCodex is true while they are in the Codex, playingOther while they are in some other game. Only while playingCodex: status is their Codex presence line, connect what joining them enters (see JoinSteamFriend), groupSize how many are in their game or party. avatar is a bgimage of their Steam avatar (empty while it loads or when they have none). Empty without Steam. Re-read when dmhub.steamFriendsRevision changes.
--- @return {steamId: string, name: string, state: 'online'|'away'|'busy'|'snooze'|'offline', playingCodex: boolean, playingOther: boolean, status: string|nil, connect: string|nil, groupSize: integer|nil, avatar: string}[]
function dmhub.GetSteamFriends() end

--- Joins a Steam friend who is in the Codex exactly as clicking 'Join Game' on them in Steam does: their connect string 'dshub1:<gameid>' enters that game, 'dshub2:<kind>:<payload>' hands the invite to the Lua feature that owns kind (dmhub.TakeSteamInvite). From inside another game it asks first. steamId is one from GetSteamFriends. Returns false when Steam is unavailable or the friend is not in the Codex or has nothing to join.
--- @param steamId string
--- @return boolean
function dmhub.JoinSteamFriend(steamId) end

--- Strip (true) or restore (false) the native Windows caption bar, merging the app's title bar with the window chrome. The app bar must supply drag and window buttons while merged. No-op where unsupported.
--- @param merged? boolean
function dmhub.SetMergedTitleBar(merged) end

--- PROTOTYPE A/B switch between the merged-title-bar implementations: 'nccalcsize' (default) or 'strip' (legacy). Tears the chrome down to native under the old mode and re-applies under the new one if the merge is active. No-op when unchanged or unsupported.
--- @param mode? string
function dmhub.SetTitleBarChromeMode(mode) end

--- Diagnostic snapshot of the main window: outer rect, client rect, zoomed/captioned/subclassed flags, Unity's Screen size and fullscreen state, and the active chrome mode. Human-readable, for merged-title-bar testing; the format may change.
--- string
--- @return string
function dmhub.GetWindowMetrics() end

--- Enable or disable verbose window-chrome geometry logging (clamp / align / re-assert-cancel lines in the log). Off by default; turn on when diagnosing window sizing or title-bar behavior, alongside the tools/pollwin.ps1 external poller. No-op where unsupported.
--- @param verbose? boolean
function dmhub.SetWindowChromeLogging(verbose) end

--- Register the merged title bar's exact hit regions from the bar's real layout. args.bar: the bar panel -- its on-screen rect defines the native caption band. args.exclusions: panels that must stay clickable by the app (menu clusters, search, window buttons, ...); everything else in the band becomes native caption (drag / snap / double-click). args.maximizeButton: the maximize control's panel -- it becomes the native HTMAXBUTTON zone, enabling the Windows 11 Snap Layouts hover flyout; its hover/press state and clicks are then relayed back through the 'windowMaxButtonState' / 'windowMaxButtonClick' global events and the windowMaxButtonState property. Rects are snapshotted at call time: re-send after layout changes (calling from the bar's think is the intended pattern). Pass nil to clear back to the built-in approximate regions. No-op where unsupported.
--- @param args nil|{bar: Panel, exclusions: Panel[], maximizeButton: nil|Panel}
--- @return nil
function dmhub.SetTitleBarHitRegions(args) end

--- Dead-man heartbeat for the merged title bar: the title bar's think calls this every few hundred ms while merged. If heartbeats stop for ~10s of running frames (a broken/unloaded title bar), the engine restores the native caption so the window is never left without drag or close controls.
function dmhub.WindowChromeHeartbeat() end

--- Begin a native window drag, as if the user grabbed the title bar. Call from a press event on the app title bar's empty surface; native snap-to-edge works during the drag.
function dmhub.BeginWindowDrag() end

--- Minimize the application window.
function dmhub.MinimizeWindow() end

--- Toggle the application window between maximized and restored.
function dmhub.ToggleMaximizeWindow() end

--- Close the application window through the normal window-close path (same as Alt+F4), running the app's usual shutdown.
function dmhub.CloseWindow() end

--- Creates a client-local distortion of the rendered map and tokens. heatwave uses exact logical tile polygons in locs and rising, irregular plumes controlled by direction, plumeWidth, plumeHeight, turbulence, and shimmer; strength and haze are screen pixels, speed is tiles per second, frequency is fine-detail cycles per tile, and edgeFade feathers inward from exposed edges. haze is a plume-masked three-tap blur clamped to 0..4 and defaults to zero. Radial types use loc (or center) plus radius in tiles; pinch/bulge use fractional radial strength, vortex uses radians, ripple uses fractional strength, and radial accepts strength plus swirl. duration=0 (the default) lasts until Stop(), and changing maps removes the effect. The effect belongs to the floor of its first loc (or its center) and only shows while that floor is the one being viewed and its layer is drawn; it stays alive and reappears when the viewer returns to that floor. This API does not network effects; call it on every client that should see one.
--- @param options {type: 'heatwave'|'pinch'|'bulge'|'vortex'|'ripple'|'radial', locs: Loc[]|nil, loc: Loc|nil, center: Loc|nil, strength: number|nil, edgeFade: number|nil, radius: number|nil, frequency: number|nil, speed: number|nil, phase: number|nil, swirl: number|nil, direction: Vector2Arg|nil, plumeWidth: number|nil, plumeHeight: number|nil, turbulence: number|nil, shimmer: number|nil, haze: number|nil, duration: number|nil, fadeIn: number|nil, fadeOut: number|nil}
--- @return WorldDistortionHandleLua|nil
function dmhub.CreateWorldDistortion(options) end

--- Creates a client-local, map-wide atmosphere over the rendered map and tokens: a colour grade, drifting fog and a whole-view heat shimmer. Dice and the UI are not affected. tint multiplies the image's colour; saturation, brightness and contrast are multipliers where 1 leaves the image alone. fogDensity (0..1) lays fog of fogColor over the map; fogScale is the size of its patches in tiles, fogPatchiness (0..1) goes from an even veil to separate banks, and fogVelocity drifts it in tiles per second. heatStrength is a shimmer in screen pixels, heatFrequency its detail in cycles per tile and heatSpeed how fast it rises. fadeIn is in seconds (default 1). Several atmospheres can be alive at once and combine. It lasts until Stop() or a map change. This API does not network effects; call it on every client that should see one.
--- @param options WorldAtmosphereOptions
--- @return WorldAtmosphereHandleLua|nil
function dmhub.CreateWorldAtmosphere(options) end

--- Marks tiles as sheltered from the weather on this client: indoors, in a cave, under a roof. While the floor of the first loc is the one being viewed, every world atmosphere (dmhub.CreateWorldAtmosphere) fades out over those tiles, and so does every particle system created with shelterMask = true; the edge is softened over about half a tile. Several shelters combine. It lasts until Destroy() or a map change. The Sheltered zone type creates one per zone from its zone script. This API does not network; call it on every client.
--- @param options {locs: Loc[]}
--- @return WeatherShelterHandleLua|nil
function dmhub.CreateWeatherShelter(options) end

--- Creates a client-local particle system over the exact tile polygons in locs, at loc, or at the exact world-space position on floorIndex. locs takes precedence and automatically uses a Mesh producer; rate is particles per second per map-area unit, so a tile mask naturally scales emission with its area. It exposes the same fields as an object's Particles component: a ParticleSystemValueArg is either a fixed number or {val=minimum, maxVal=maximum}; shape points are relative to the particle-system position; producerAssetId supplies the object sprite used by the Sprite producer shape. followToken (a token or its charid) makes the system ride that token, following its movement and floor, and stop when the token leaves the map; with worldSpace on, particles already emitted trail behind. rotation and rotationOverLifetime are in radians (rotationOverLifetime is radians per second). type = Additive blends additively (fire, sparks) and also glows into the lighting pass on dark maps. sortLayer names a map sorting layer (e.g. "EffectsAboveObjects", "EffectsAboveTokens") to draw in, with sortingOrder as an offset within it; a token-following system without sortLayer draws just above its token; otherwise sortingOrder is an absolute sorting order. followView = true makes the system cover whatever part of the map is on screen, on the floor being viewed, for map-wide effects such as rain: its producer becomes a rectangle the size of the view plus viewMargin tiles (default 2) on every side, and rate is particles per second per map-area unit, so the density on screen is the same at any zoom and does not depend on the size of the map. velocity is a constant drift across the map in tiles per second, added to the emission speed. aspect makes each particle that many times longer than it is wide, a streak whose long side follows rotation. onMapOnly = true keeps a Default-type system from drawing over the empty space around the map (Additive systems never do). shelterMask = true fades the particles out over sheltered tiles (dmhub.CreateWeatherShelter), for weather. fallHeight makes the particles fall: each is born that many tiles above the ground and reaches it at the end of its lifetime, shown through parallax, so it starts pushed out from the center of the view (and larger) and closes in on the spot where it lands. streak (seconds) draws a falling particle as a streak that long of its apparent movement; velocity is then the wind. splash (seconds) makes a falling particle spend that last part of its lifetime on the ground where it landed, as a ring that spreads to splashSize tiles across and fades, its opacity multiplied by splashOpacity; the fall takes the rest of the lifetime. With parallax turned off nothing can fall, and the system uses flatVelocity, rotation and aspect instead. duration=0 (the default) lasts until Stop(). The API does not network effects; call it on every client that should see one.
--- @param options ParticleSystemOptions
--- @return ParticleSystemHandleLua|nil
function dmhub.CreateParticleSystem(options) end

--- Spawns a named particle effect (any effect in the token or dice effect libraries, e.g. "Fire Loop sim 3") at a map location, not attached to any token. Args: id (effect name), loc (Loc; the effect sits at the square's center on the Loc's floor), pos (optional Vector2 world position, e.g. token.pos, to place the effect exactly there instead of at the square's center; loc still gives the floor), scale (number, default 1), rotation (degrees about Z, or an {x,y,z} euler table), tint (Color), looping (boolean), ttl (seconds; a looping effect with a ttl stops itself after it), sortingOrder (number added to the effect's authored order, default 0). The effect draws above map objects and below tokens. A looping effect whose prefab is not loaded yet spawns as soon as it loads. The effect is client-local (call it on every client that should see it) and is removed by handle:Stop(), its natural end, or when this client changes maps.
--- @param args {id: string, loc: Loc, pos: nil|Vector2Arg, scale: nil|number, rotation: nil|number|{x: number, y: number, z: number}, tint: nil|ColorArg, looping: nil|boolean, ttl: nil|number, sortingOrder: nil|number}
--- @return EffectHandleLua
function dmhub.PlayEffect(args) end
