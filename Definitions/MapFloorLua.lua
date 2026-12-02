---@meta

--- @class MapFloorLua
--- @field isPrimaryLayerOnFloor boolean
--- @field parentFloor any
--- @field actualFloor any
--- @field preview boolean
--- @field valid boolean
--- @field mapFloor any
--- @field description any
--- @field objects any
--- @field supportsMarkupZones boolean Probe property: true on engine builds with the markup zone storage API (markupZones / SetMarkupZone / RemoveMarkupZone). Read inside pcall to detect older builds.
--- @field floorIndex number The index of this floor in the currently visible floor list, or -1 if this floor is not part of the current map.
--- @field markupZones table<string,table> The markup zone records stored on this floor, keyed by zone id. Treat the returned records as read-only; to modify a zone build a fresh table and call SetMarkupZone.
--- @field layerDescription any
--- @field invisible any
--- @field floorInvisible any
--- @field locked any
--- @field opacity any
--- @field opacityNoUpload any
--- @field floorOpacity any
--- @field floorOpacityNoUpload any
--- @field ceilingHeightInTiles number The floor's slab height in tiles above floor zero (the primary floor slab's height; layers report their parent floor's). Solid terrain or wall voxels stack no higher than this. Whether the plane caps the floor is 'hasCeiling'.
--- @field ceiling any The floor's ceiling override: 'auto' (default -- has a ceiling when another storey is above it (roof and canopy floors do not count; they cover only the squares under their art) or the floor is below ground level), 'yes' (always has a ceiling), or 'no' (open-topped). See hasCeiling for the resolved value.
--- @field hasCeiling boolean Read-only. Whether this floor is capped by a ceiling at its slab height, after resolving the 'ceiling' override and the automatic rule (another storey above it -- roof and canopy floors do not count -- or below ground level). Layers report their parent floor's value.
--- @field floorHeightInTiles number
--- @field shadowCasting any
--- @field renderOrder any
--- @field shareLighting any
--- @field shareVision any
--- @field roof any
--- @field canopy any
--- @field roofShowWhenInside any
--- @field visionMultiplierNoUpload number
--- @field visionMultiplier number
--- @field roofVisionExclusion number
--- @field roofVisionExclusionNoUpload any
--- @field roofMinimumOpacity number
--- @field roofMinimumOpacityNoUpload any
--- @field roofVisionExclusionFade number
--- @field roofVisionExclusionFadeNoUpload any
--- @field footprintCount number The number of footprints currently on this floor (on this client).
--- @field bloodSpatterCount number The number of blood spatters currently on this floor (on this client).
--- @field charactersOnFloor any
--- @field playerCharactersOnFloor any
--- @field playerCharactersOnLayer any
--- @field supportsSolidOperations boolean True when this engine build supports solid=true in ExecutePolygonOperation (solid block drawing) and invisible-only solid erasing. Callers drawing solids must check this: older engines treat a solid op as a plain floor draw.
--- @field floorid string
MapFloorLua = {}

--- AdjustParallaxPositionOnGround
--- @param x number
--- @param y number
--- @return Vector2
function MapFloorLua:AdjustParallaxPositionOnGround(x, y) end

--- HasObject
--- @param keyid? string
--- @return boolean
function MapFloorLua:HasObject(keyid) end

--- GetObject
--- @param keyid? string
--- @return any
function MapFloorLua:GetObject(keyid) end

--- Creates or replaces the markup zone record with the given id on this floor. Undoable; syncs to other clients; triggers an aura rebuild.
--- @param zoneid? string
--- @param data? any
function MapFloorLua:SetMarkupZone(zoneid, data) end

--- Deletes the markup zone record with the given id from this floor. Undoable; syncs to other clients; triggers an aura rebuild.
--- @param zoneid? string
function MapFloorLua:RemoveMarkupZone(zoneid) end

--- CreateObjectCopy
--- @param luaObjectInstance? any
--- @return any
function MapFloorLua:CreateObjectCopy(luaObjectInstance) end

--- Adds an object to this floor and returns it. obj is the object record: a table, or the JSON text an object's ToJson() returns. objid, if given, is the id the object gets: an object already on this floor with that id is replaced, and a deleted object comes back under its old id. Without it the object gets a new id.
--- @param obj? any
--- @param objid? any
--- @return any
function MapFloorLua:CreateObject(obj, objid) end

--- CreateLocalObjectFromBlueprint
--- @param options? any
--- @return any
function MapFloorLua:CreateLocalObjectFromBlueprint(options) end

--- SpawnEphemeralLevelObject
--- @param options? any
--- @return any
function MapFloorLua:SpawnEphemeralLevelObject(options) end

--- Leaves a fading footprint on this floor. x/y are in token position space; angle is the direction the print faces in degrees counterclockwise from +x (default 90). image is an image asset id or a built-in image path such as 'footprints/boots.png', drawn toe-up (the top of the image points the way the creature walks); omit it for the generated boot print. length is the print's length in tiles (default 0.3) and width its width (default: follow the image's proportions); scale multiplies both (default 1). mirror flips it to the other foot; color tints it (default black at 40% opacity, a faint darkening of the ground); lifetime is the seconds it takes to fade away (default 60). Client-local: not saved or synced, so every client adds its own prints from the same token movement. Does nothing if the floor is not currently shown.
--- @param options {x: number, y: number, angle: number|nil, image: string|nil, length: number|nil, width: number|nil, scale: number|nil, mirror: boolean|nil, color: ColorArg|string|nil, lifetime: number|nil}
function MapFloorLua:AddFootprint(options) end

--- Removes every footprint on this floor immediately, on this client only.
function MapFloorLua:ClearFootprints() end

--- Throws a spatter of blood onto this floor. It leaves (fromx, fromy) as a droplet, flies for 'flight' seconds (default 0.3; 0 = it just appears) to land at (x, y), splats out into its image and then fades away over 'lifetime' seconds (default 60). Positions are in token position space; fromx/fromy default to x/y. image is an image asset id or a built-in image path such as 'blood/splatter-1.png' (required). angle rotates the image in degrees counterclockwise (default 0); size is its longer side in tiles (default 1); mirror flips it; color multiplies it (default white: the image's own colors). recolor repaints the image in that color while keeping its light and dark shading, e.g. green ichor from the red blood art (default: the image's own colors). delay holds the throw back that many seconds (default 0). remain is the opacity the spatter keeps once its lifetime is up (default 0: it fades away and is removed; above 0 it fades down to that and stays until cleared). tag names a group the spatter belongs to, so ClearBloodSpatter(tag) can remove the group together (default: none). Client-local: not saved or synced, so every client throws its own blood from the same synced event, seeded the same way. Does nothing if the floor is not currently shown.
--- @param options {x: number, y: number, image: string, fromx: number|nil, fromy: number|nil, angle: number|nil, size: number|nil, mirror: boolean|nil, color: ColorArg|string|nil, recolor: ColorArg|string|nil, delay: number|nil, flight: number|nil, lifetime: number|nil}
function MapFloorLua:AddBloodSpatter(options) end

--- Removes blood spatter on this floor immediately, on this client only: every spatter added with the given tag, or all of it when tag is nil.
--- @param tag? any
function MapFloorLua:ClearBloodSpatter(tag) end

--- GetNumberOfProjectiles
--- @param tokenid? string
--- @return number
function MapFloorLua:GetNumberOfProjectiles(tokenid) end

--- GetProjectiles
--- @param tokenid? string
--- @return any
function MapFloorLua:GetProjectiles(tokenid) end

--- ChangeElevation
--- @param options {type: 'rectangle'|'ellipse'|'polygon', center: nil|Vector2Arg, radius: nil|number|Vector2Arg, p1: nil|Vector2Arg, p2: nil|Vector2Arg, points: nil|(Vector2Arg[]), opacity: number, blend: nil|number, add: nil|boolean, height: number|string, recalculateTokenElevation: nil|boolean}
function MapFloorLua:ChangeElevation(options) end

--- ScaleMapElevations
--- @param factorValue? any
--- @param optionsValue? any
function MapFloorLua:ScaleMapElevations(factorValue, optionsValue) end

--- SpawnObjectLocal
--- @param objectid? any
--- @param options? any
--- @return any
function MapFloorLua:SpawnObjectLocal(objectid, options) end

--- GetAltitudeAtLoc
--- @param loc? any
--- @return number
function MapFloorLua:GetAltitudeAtLoc(loc) end

--- The map water level at a tile of this floor: nil when it is dry (or this floor has no water level), else {state = 'deep'|'shallow', depth = tiles of water above the ground, platform or solid top}. Deep water (depth 1 or more) is swimming water: creatures float at its surface and may dive to the bed. Shallow water is difficult terrain (keyword 'Shallow Water') for creatures without a swim speed. Painted Water terrain and water zones are not reported here -- use dmhub.GetTileRulesAtLoc for 'is this water at all'.
--- @param loc Loc
--- @return nil|{state: 'deep'|'shallow', depth: number}
function MapFloorLua:GetWaterAtLoc(loc) end

--- The ground under the water at a tile of this floor, ignoring the map water level: the altitude a diver can swim down to. Equals the ordinary ground altitude where there is no deep water.
--- @param loc Loc
--- @return number
function MapFloorLua:GetBedAltitudeAtLoc(loc) end

--- SampleHeightmapAt
--- @param xv? any
--- @param yv? any
--- @return number
function MapFloorLua:SampleHeightmapAt(xv, yv) end

--- DumpHeightmap
--- @return any
function MapFloorLua:DumpHeightmap() end

--- ClearHeightmapPreviousSamples
function MapFloorLua:ClearHeightmapPreviousSamples() end

--- SetHeightmapZoneSkipDisabled
--- @param disabledVal? any
function MapFloorLua:SetHeightmapZoneSkipDisabled(disabledVal) end

--- Draws (or erases) map geometry on this floor as one undoable building operation. Options: points (required: a list of paths, each an interleaved {x1, y1, x2, y2, ...} list in floor tiles), tileid (floor tilesheet; sets floor=true), wallid (wall asset; sets walls=true), wallheight (tiles, 0 = full), erase, eraseInvisibleOnly (erase only markup walls/solids), walls, floor, solid (filled block, see supportsSolidOperations), closed (default true), terrain (draw on the Ground layer), layer (TileLayer name, default Building), fade. Door state for an op drawn with an OPENABLE wall type (WallAsset.openable): doorOpen, doorLocked, doorSecret (all default false; a secret door is hidden from players in every state until the Director reveals it). Use SetDoorState to change door state afterwards.
--- @param options {points: number[][], tileid: nil|string, wallid: nil|string, wallheight: nil|number, erase: nil|boolean, eraseInvisibleOnly: nil|boolean, walls: nil|boolean, floor: nil|boolean, solid: nil|boolean, closed: nil|boolean, terrain: nil|boolean, layer: nil|string, fade: nil|number, doorOpen: nil|boolean, doorLocked: nil|boolean, doorSecret: nil|boolean}
function MapFloorLua:ExecutePolygonOperation(options) end

--- Finds the drawn wall geometry nearest to a point on this floor's building layer. Options: x, y (world coords), maxDistance (tiles, default 1), invisibleOnly (default false: when true only walls with invisible assets are considered), atMouse (default false: when true x/y are ignored, the current mouse position is used, and walls are matched in projected screen space -- each vertex projected by its surface-altitude parallax like wall rendering -- so the result is what is visually under the cursor even on steep slopes or raised/lowered ground). Returns nil, or a table with wallid, wallheight, distance, points (interleaved x,y list of the wall's full path, suitable for passing to ExecutePolygonOperation), segmentIndex (1-based index of the nearest edge within the path) and segment (interleaved x,y of that nearest edge's two endpoints, in floor space).
--- @param options {x: nil|number, y: nil|number, maxDistance: nil|number, invisibleOnly: nil|boolean, atMouse: nil|boolean}
--- @return nil|{wallid: string, wallheight: number, distance: number, points: number[], segmentIndex: number, segment: number[]}
function MapFloorLua:GetNearestWallSegment(options) end

--- Lists the door operations on this floor: every building operation drawn with an OPENABLE wall type (WallAsset.openable), i.e. the wall-native markup doors MarkupDoorController floats icons over. Each entry: layer (terrain layer key, e.g. 'Building'), opid, wallid, open, locked, secret (the op's doorOpen / doorLocked / doorSecret), closed, and paths (one interleaved {x1, y1, x2, y2, ...} floor-space list per drawn path, with a closed path's first point repeated at its end, so consecutive pairs are exactly the door's edges). Open doors are included even though they contribute no walls. Director tooling: every client holds the map data, so this is not a secrecy boundary.
--- @return {layer: string, opid: string, wallid: string, open: boolean, locked: boolean, secret: boolean, closed: boolean, paths: number[][]}[]
function MapFloorLua:GetDoorOperations() end

--- Sets the door state of one door operation on this floor (an op drawn with an OPENABLE wall type - see GetDoorOperations). Options: opid (required), layer (terrain layer key, default 'Building'), and any of open, locked, secret (each nil = leave unchanged; a secret door is hidden from players in every state until revealed with secret=false). Like the door icon, this clones the operation with a fresh timestamp and swaps it in under a NEW id (old id deleted) as one undoable command, which is what makes every client rebuild its walls; when open changes, the wall type's open/close sound plays for everyone unless silent=true. Returns the new opid, or nil if the op was not found or is not a door. Director tooling.
--- @param options {opid: string, layer: nil|string, open: nil|boolean, locked: nil|boolean, secret: nil|boolean, silent: nil|boolean}
--- @return nil|string
function MapFloorLua:SetDoorState(options) end

--- Changes the wall type of drawn markup wall geometry on this floor. Options: wallid (required, the new wall asset id) plus exactly one selection: segment = {ax, ay, bx, by} (floor-space endpoints of one drawn edge, e.g. GetNearestWallSegment's segment result - every operation with an edge coincident with it is retyped WHOLE, the click-a-wall gesture) or rect = {x1, y1, x2, y2} (floor-space axis-aligned rectangle - every operation edge intersecting it, boundary inclusive, is retyped at EDGE granularity). Only non-erase, non-solid wall operations whose current wall asset is invisible are considered (markup scope; art walls are never touched). In rect mode an operation with only some edges caught is split at its own vertices into a kept part and a retyped part - no polygon clipping is involved - and every replacement keeps the original operation's timestamp (so it re-applies in the same order relative to erases) under a new id, which is what makes clients rebuild. One undoable command per call. Returns the number of edges retyped. Probe inside pcall: older engine builds lack this method.
--- @param options {wallid: string, segment: nil|number[], rect: nil|number[]}
--- @return number
function MapFloorLua:RetypeWallEdges(options) end

--- Read-only companion to RetypeWallEdges' rect mode, for live previews: returns the drawn markup wall edges a rect-mode call with the same rectangle would retype, as a flat interleaved list {a1x, a1y, b1x, b1y, a2x, ...} of floor-space edge endpoints. Options: rect = {x1, y1, x2, y2} (required); wallid (optional - edges of operations already of this type are omitted, matching what a retype to that type would skip). Same eligibility as RetypeWallEdges: non-erase, non-solid wall operations with an invisible wall asset. Capped at 300 edges. Probe inside pcall: older engine builds lack this method.
--- @param options {rect: number[], wallid: nil|string}
--- @return number[]
function MapFloorLua:GetWallEdgesInRect(options) end

--- Break a wall segment, removing it from the map and optionally spawning a rubble object found by keyword.
--- @param segLocVal? any
--- @param segDirVal? any
--- @param rubbleKeywordVal? any
function MapFloorLua:BreakWallSegment(segLocVal, segDirVal, rubbleKeywordVal) end

--- Get the wall-voxel objects (ObjectComponentWallVoxel) stacked on the given tile, ordered bottom to top. Returns an array of object instances; empty if the tile has no wall voxels.
--- @param locVal? any
--- @return any
function MapFloorLua:GetWallVoxelsAt(locVal) end

--- The altitude (tiles above floor zero) of the ground the wall-voxel column on the given tile stands on. A column rises from the ground under it, so its cubes span [base, base + count) and its top is at base + count.
--- @param locVal? any
--- @return number
function MapFloorLua:GetWallVoxelColumnBase(locVal) end

--- Reconcile the wall-voxel column on the given tile with its solid building operation. Call after spawning wall-voxel objects locally (SpawnObjectLocal) and BEFORE uploading them: this assigns stack ordering to new voxels, snaps them to the tile center, and rewrites the column's map operation. Also safe to call any time to repair a desynced column.
--- @param locVal? any
function MapFloorLua:SyncWallVoxelColumn(locVal) end

--- Destroy the wall voxel occupying the given altitude (in tiles above floor zero) on the given tile. The column collapses by one cube. Returns true if a voxel was destroyed, false if the tile has no wall voxels.
--- @param locVal? any
--- @param altitudeVal? any
--- @return boolean
function MapFloorLua:DestroyWallVoxel(locVal, altitudeVal) end
