local mod = dmhub.GetModLoading()

--This file implements Environmental Keywords: named environmental conditions
--(e.g. "Dark", "Lava") that are known to the game and attach one or more
--CharacterModifiers to any creature affected by them. They are authored in the
--Compendium under Rules and stored in the "environmentalKeywords" object table.
--
--An EnvironmentalKeyword derives from CharacterFeature, so it carries a list of
--modifiers plus the shared modifier editor (CharacterFeature:EditorPanel). This
--is the same relationship CharacterCondition has with CharacterFeature.

--- @class EnvironmentalKeyword:CharacterFeature
--- @field new fun(o?: table): EnvironmentalKeyword
--- @field id string Key of this row in its data table; SetAndUploadTableItem sets it.
--- @field name string Display name of the keyword (e.g. "Dark", "Lava"). Class default "New Environmental Keyword" applies when absent.
--- @field description string Rules text shown to players. Class default "" applies when absent.
--- @field tableName "environmentalKeywords" Name of the data table this keyword is stored in ("environmentalKeywords"). Class-level default; often absent on serialized instances.
--- @field source string Source label ("Environmental Keyword"). Class-level default; often absent on serialized instances.
--- @field iconid string Icon shown in the UI. Class-level default applies when absent.
--- @field display table Icon display settings (bgcolor/hueshift/saturation/brightness).
--- @field difficultTerrain boolean If true, an area marked with this keyword counts as difficult terrain. Uses the same terrain rule flag name as tiles (asset.rules.difficultTerrain).
--- @field terrainKeywords table<string, boolean>|nil Ability keywords (keyword -> true, e.g. {Magic = true}) attached to the difficult terrain of areas marked with this keyword. Folded onto the aura's difficultTerrainKeywords by ApplyToAura; a creature whose Ignore Difficult Terrain modifier names any of them ignores that difficult terrain. No class default: absent = none.
--- @field fastTerrain boolean If true, an area marked with this keyword is Fast Terrain: entering its squares on foot or swimming costs half, and half a square left over at the end of a move is lost. Engine: Aura.fastTerrain, read by CharacterToken.GetMoveCostFn.
--- @field water boolean If true, an area marked with this keyword counts as water. Uses the same terrain rule flag name as tiles (asset.rules.water).
--- @field concealmentKeywords table<string, boolean>|nil Ability keywords (keyword -> true, e.g. {Magic = true}) saying where this keyword's concealment comes from. Folded onto the aura's concealmentKeywords by ApplyToAura; Magic or Psionic makes it supernatural concealment, which Ignore Supernatural Concealment ignores. No class default: absent = mundane.
--- @field concealment boolean If true, an area marked with this keyword grants concealment. Uses the same terrain rule flag name as tiles (asset.rules.concealment).
--- @field coversSky boolean If true, an area marked with this keyword shelters creatures from the sky (a tree canopy, an awning): a creature in it is not "Exposed To Sky" even on a floor with no ceiling, and weather (rain, snow) is not drawn over it. No terrain effect of its own.
--- @field climbable boolean If true, an area marked with this keyword can be climbed, like a climbable wall: creatures in it may climb up to the ceiling of the floor.
--- @field climbersOnly boolean Only meaningful when climbable is true: restricts climbing to natural climbers (climb speed >= walk speed), matching walls' "Climbable (Climbers Only)". Uses the same terrain rule flag name as tiles (rules.climbersOnly).
--- @field stepped boolean "Stepped Terrain": a 1-square change in ground height whose HIGHER tile is in an area marked with this keyword is a sharp step, not a slope. Forced movement bangs into the step going up (a collision) and is carried out over it going down (falling at the end), exactly like a cliff. Walking is unaffected. Solid building blocks are always stepped without it. Engine: Aura.stepped -> TileGameRules.stepped, read by CharacterToken.FindStraightLinePath.
--- @field dynamicLight boolean If true, the Map Markup zone palette offers the "Dynamic Light" option for this keyword (its zones/blanket apply only where the light added by light sources is at or below a per-map threshold; ambient light is ignored). Purely a UI/eligibility gate: the sampling and carving live in MapMarkupPanel.lua; unchecking disables an already-configured threshold without deleting it.
--- @field dispels string[]|nil Ids (environmentalKeywords table keys) of keywords this keyword dispels. Painting a zone of this keyword deletes the overlap from zones of a dispelled keyword (and a dispelled keyword cannot be painted over this one); an aura carrying this keyword suppresses zones of dispelled keywords beneath it for as long as the aura covers them. No class default: assigned per instance by the editor (a class-level default table would be shared-mutable).
--- @field movedamage string Damage type dealt to creatures moving through an area with this keyword, or "none" for no damage. Uses the same field names as Aura so the values copy straight onto zone auras.
--- @field damage number Damage dealt per tile of the area a creature moves through (only meaningful when movedamage is not "none").
--- @field movementDamageFilter string Which movement the damage applies to: "all", "nonshift" (shifting avoids it), "forced" (forced movement only), or "willing" (anything but forced movement or a teleport).
--- @field powerRollEnabled boolean If true, a 2d10 + powerRollBonus power roll is made against any creature entering the area or starting its turn there. Same field names as Aura; copied onto zone auras.
--- @field powerRollBonus number The X in the 2d10 + X power roll.
--- @field powerRollTiers string[]|nil The three power table tier texts (tier 1 = 11 or less, tier 2 = 12-16, tier 3 = 17+). No class default: assigned per instance by the editor.
--- @field powerRollShiftEntryMode "normal"|"bane"|"ignore" How the simple power roll handles entry during a Shift: normal rolls normally, bane adds one non-stacking bane, and ignore suppresses only the simple power roll for that entry. Same field name as Aura; a non-normal keyword mode is copied additively onto zone auras that do not already have a non-normal mode.
--- @field powerRollEnterOnly boolean If true, the entry power roll fires only when a creature enters the area, not at the start of a turn spent in it. Same field name as Aura; copied onto zone auras along with the roll.
--- @field includeAdjacent boolean If true, areas marked with this keyword extend one tile outward (8-way): creatures adjacent to the area count as touching it for enter/start-of-turn triggers (the entry power roll fires for them at the start of their turn, with a bane), but adjacent tiles do not take the keyword's terrain rules, move damage, or modifiers. Same field name as Aura; copied onto zone auras.
--- @field creatureFilter string GoblinScript evaluated against each creature to decide whether the keyword affects it at all. Empty (the class default) affects everyone. Applies to the whole keyword -- modifiers, triggers, the entry power roll, the move damage, AND the terrain rules (difficult terrain, water, concealment, climbable). The terrain half needs the engine: an aura reporting a filter is left out of FloorController.GetTileRulesAtLoc unless the caller names the creature it is asking about, and Aura.ApplyTo consults the filter for everything else, evaluating this script through AuraInstance:CreaturePassesFilterForToken and caching the verdict per creature per game update. Merged onto an aura's own creatureFilter with an "and" rather than skipped like the other fields, because a filter is a restriction -- dropping it would WIDEN who the keyword affects.
--- @field defaultHeight number|nil Default vertical extent, in tiles above the ground, stamped onto new zones painted with this keyword from the Map Markup panel. 0 = ground only (affects creatures standing in the zone but not flyers above it); N = up to N tiles above the ground; absent = unlimited height. Zone bands are ground-relative, so this follows the terrain over ledges and pits. Only a DEFAULT: each painted zone stores its own height and can be re-set in the Edit Zone dialog. No class default: absent = unlimited.
--- @field appearance table|nil Optional visual representation drawn on the map for zones of this keyword (beyond the overlay stripes), edited in the Edit Appearance dialog. mode = "floor": {mode, tileid = tilesheet asset id filling the tiles, edgeWallId = wall asset id drawn as a decorative ring around the boundary (nil = none), alpha = fill opacity, fractalEdge = deterministic organic-boundary strength from 0 to 1 (nil = 0), edgeFade = inward fill fade in tiles from 0 to 0.35 (nil = 0), tileImageId/edgeImageId = source image asset ids shown in the dialog's IconEditors (nil when the asset was copied from an existing tilesheet/wall), tileOwned/edgeOwned = true when the asset was created/forked for this keyword (replaced assets are Delete()d)}. Floor fills force the private tilesheet asset to oneLargeTile so the whole image is the repeating unit. mode = "sprites": {mode, sprites = image asset ids, spriteScale = quad size within the tile, spriteAlpha}. Texture scale/hue/saturation/brightness live on the referenced ASSETS, exactly like real floors and walls. MapMarkupPanel stamps this onto zone aura instances (AuraInstance:GetAppearance); the engine's MarkupZoneVisuals renders it resting on the ground, terrain-conformed and parallax-correct. No class default: absent = no visual.
--- @field appearanceDefaultOff boolean|nil When true, new zones painted with this keyword from the Map Markup panel start with their visual representation hidden (record field hideAppearance; stripes only). Toggled by the "Visuals" pill on the zone palette chip. Only a DEFAULT stamped at paint time: each painted zone owns its own flag afterward (the Visuals badge on its zone-list row), so flipping this never disturbs existing zones. Only meaningful when appearance is set. No class default: absent = visuals shown.
--- @field defaultPlayerVisible boolean|nil When false, new zones painted with this keyword from the Map Markup panel start hidden from players (record field playerVisible). Set by the "New Zones Visible to Players" check in the keyword editor. Only a DEFAULT stamped at paint time: each painted zone owns its own flag afterward (the Edit Zone dialog), so flipping this never disturbs existing zones. No class default: absent = visible.
--- @field script string|nil Optional Lua zone-script source, edited in the Edit Script dialog. When set, one instance of the script runs on EVERY client for each zone of this keyword on the current map (Entire Map blankets included). The source must RETURN a table of handlers, all optional: create(zone), destroy(zone), locsChanged(zone), think(zone), and thinkInterval (seconds between think calls, default 1). destroy is guaranteed to run when the zone is de-instantiated: erased or deleted, its keyword deleted, the map changed, the script edited, or mods reloaded. If locsChanged is absent the script is restarted (destroy then create) whenever the zone's tiles change. The zone object passed to handlers carries zoneid/floorid/floorIndex/mapid, name, keyword (type name), keywordid, color, altitude, height (nil = unlimited), entireMap, locs (list of Loc userdata, ready for e.g. dmhub.CreateWorldDistortion), locsAndAdjacent (locs plus every tile 8-way adjacent to the zone; computed lazily on first read and refreshed when the zone's tiles change) and data (an empty scratch table for script state). No class default: absent = no script.
--- @field entryEffectRule string|nil A rules-engine rule string (the same syntax as a power table tier, e.g. "3 fire damage; burning (save ends)") applied, with no roll, to any creature entering the area or starting its turn there. Same field name as Aura; copied onto zone auras (Aura:GetSimpleEntryEffectTrigger). Never applies to adjacent-only contact. No class default: absent = no entry effect.
--- @field spreadsInto string|nil Id (environmentalKeywords key) of the keyword this keyword spreads into. At the end of each combat round, every zone record of that keyword sharing an edge (4-adjacency; corners do not count) with a zone of this keyword on the same floor becomes this keyword, is revealed to players, and each creature in it takes this keyword's entryEffectRule. Zones are snapshotted first, so the spread advances one zone per round (EnvironmentalKeyword.SpreadZonesAtEndOfRound). No class default: absent = no spread.
--- @field objectKeyword string|nil An object keyword (the Core keywords on a map object, matched ignoring case, e.g. "burning"). When a Targetable object with it is in a zone of this keyword, the zone record becomes objectKeywordBecomes and is revealed to players, e.g. a burning Candelabra thrown into Flammable Oil setting it alight. Checked by the elected host every 0.7s, so it catches however the object got there (EnvironmentalKeyword.ObjectKeywordZoneTick). Only meaningful with objectKeywordBecomes. No class default: absent = none.
--- @field objectKeywordBecomes string|nil Id (environmentalKeywords key) of the keyword a zone of this keyword becomes when an object with objectKeyword is in it. No class default: absent = none.
--- @field mapFeature CharacterFeature|nil Map-wide features: modifiers granted to every creature on a map that has at least one zone of this keyword, anywhere on any floor (e.g. a trap's "Allied Awareness" ability). Each modifier's own filter decides which creatures take it. A player-controlled creature only counts zones that are visible to players, so a concealed trap never tips off the heroes. No class default: absent = none.
--- @field aiDirectiveList {directive: string, filter: string|nil}[]|nil Special instructions to the Monster AI for zones of this keyword, edited under "Monster AI Directives": one entry per directive, applying only to the AI-driven creatures its filter accepts (GoblinScript on the creature; absent = every one). The same directive may appear more than once with different filters. directive = "avoid": the creature never voluntarily enters a zone of this keyword, paths around it, and leaves one it stands in. "forceInto": the creature strongly prefers pushing, pulling or sliding enemies into a zone of this keyword, and picks where it attacks from to make that possible. "hold": a zone of this keyword is the creature's post: it ends its movement inside whenever it can reach it, and heads back when driven out. Read with EnvironmentalKeyword:GetAIDirectives. No class default: absent = no directives.
--- @field aiDirectives {enabled: boolean|nil, avoid: boolean|nil, forceInto: boolean|nil, hold: boolean|nil, holdFilter: string|nil}|nil Legacy (before 2026-10-24) form of aiDirectiveList: an on/off switch plus one flag per directive, with holdFilter the Hold filter. GetAIDirectives converts it while aiDirectiveList is absent (directives switched off are dropped), and the editor clears it on its first edit. No class default: absent = none.
--- @field mapid string|nil When set, this keyword is a map-scoped zone type: it was created from that map's Zone Types palette and is hidden from the compendium, other maps' palettes, and keyword dropdowns until promoted ("Make Available to All Maps" clears the field). No class default: absent = a full keyword.
--- @field hidden? boolean Soft-delete flag (unhidden_pairs skips it); set when an unused map-scoped zone type is retired.
EnvironmentalKeyword = RegisterGameType("EnvironmentalKeyword", "CharacterFeature")

EnvironmentalKeyword.name = "New Environmental Keyword"
EnvironmentalKeyword.description = ""
EnvironmentalKeyword.tableName = "environmentalKeywords"
EnvironmentalKeyword.source = "Environmental Keyword"
EnvironmentalKeyword.iconid = "ui-icons/skills/1.png"
EnvironmentalKeyword.difficultTerrain = false
EnvironmentalKeyword.fastTerrain = false
EnvironmentalKeyword.water = false
EnvironmentalKeyword.concealment = false
EnvironmentalKeyword.coversSky = false
EnvironmentalKeyword.climbable = false
EnvironmentalKeyword.climbersOnly = false
EnvironmentalKeyword.stepped = false
EnvironmentalKeyword.dynamicLight = false
EnvironmentalKeyword.movedamage = "none"
EnvironmentalKeyword.damage = 0
EnvironmentalKeyword.movementDamageFilter = "all"
EnvironmentalKeyword.powerRollEnabled = false
EnvironmentalKeyword.powerRollBonus = 0
EnvironmentalKeyword.powerRollShiftEntryMode = "normal"
EnvironmentalKeyword.powerRollEnterOnly = false
EnvironmentalKeyword.includeAdjacent = false
EnvironmentalKeyword.creatureFilter = ""

--Index of keywords by lower-case name, rebuilt whenever tables refresh. Used by
--runtime code that needs to resolve a keyword from its name.
EnvironmentalKeyword.keywordsByName = {}

function EnvironmentalKeyword.OnDeserialize(self)
	if not self:has_key("guid") then
		self.guid = dmhub.GenerateGuid()
	end
end

--The Monster AI directives a zone type can carry, in the editor's order.
EnvironmentalKeyword.aiDirectiveTypes = {
	{
		id = "avoid",
		text = "Avoid",
		tooltip = "Creatures the Monster AI controls never voluntarily enter a zone of this type. They path around it, and one that starts its turn inside moves out. Forced movement still puts them there.",
		filterHelp = "Which creatures avoid zones of this type. Leave it empty for every creature the Monster AI controls.",
	},
	{
		id = "forceInto",
		text = "Force Into",
		tooltip = "The Monster AI strongly prefers to push, pull or slide enemies into zones of this type, and picks where it attacks from to give itself the best chance of doing so.",
		filterHelp = "Which creatures try to force enemies into zones of this type. Leave it empty for every creature the Monster AI controls.",
	},
	{
		id = "hold",
		text = "Hold",
		tooltip = "Creatures the Monster AI controls treat a zone of this type as their post: when they can reach it they always end their movement inside it, and one that is driven out heads back before doing anything else.",
		filterHelp = "Which creatures hold zones of this type. Leave it empty for every creature the Monster AI controls.",
	},
	{
		id = "retreat",
		text = "Retreat",
		tooltip = "Where creatures the Monster AI controls run to once they want to retreat (an Encounter Script decides when). A retreating creature flees here, avoiding opportunity attacks where it can, and leaves the map once it reaches the zone. Monsters never retreat unless a script says so.",
		filterHelp = "Which creatures may escape through zones of this type. Leave it empty for every creature the Monster AI controls.",
	},
}

--- This keyword's Monster AI directives. A keyword saved before the list
--- existed has its old on/off flags converted (switched-off ones dropped).
--- Read-only: the editor is what changes them.
--- @return {directive: string, filter: string|nil}[]
function EnvironmentalKeyword:GetAIDirectives()
	local list = self:try_get("aiDirectiveList")
	if list ~= nil then
		return list
	end
	local legacy = self:try_get("aiDirectives")
	local result = {}
	if legacy == nil or legacy.enabled ~= true then
		return result
	end
	for _,info in ipairs(EnvironmentalKeyword.aiDirectiveTypes) do
		if legacy[info.id] == true then
			result[#result+1] = {directive = info.id, filter = cond(info.id == "hold", legacy.holdFilter, nil)}
		end
	end
	return result
end

--- @return EnvironmentalKeyword
function EnvironmentalKeyword.CreateNew()
	return EnvironmentalKeyword.new{
		guid = dmhub.GenerateGuid(),
		name = "New Environmental Keyword",
		source = "Environmental Keyword",
		description = "",
		modifiers = {},
		iconid = "ui-icons/skills/1.png",
		display = {
			bgcolor = "white",
			hueshift = 0,
			saturation = 1,
			brightness = 1,
		},
	}
end

--- Folds an Environmental Keyword's mechanical effects into an aura definition.
---
--- This is the single place that knows what "an area marked with this keyword"
--- means mechanically. Both aura-creation paths call it, so a keyword means the
--- same thing however the area was made:
---   * painted map-markup zones (MapMarkup BuildZoneAuraInstance), and
---   * ability auras that name a keyword (ActivatedAbilityAuraBehavior:CastOnArea).
---
--- The merge is ADDITIVE ONLY: a keyword can switch an effect on but never off,
--- and never overwrites a value the aura already specifies. That keeps auras that
--- spell out their own flags behaving exactly as before (e.g. the shadow elf
--- darkness auras, which already set concealment directly), and means attaching a
--- keyword to an existing aura can only ever add to it.
---
--- Deliberately NOT copied: name, iconid, display. Those are the aura's own
--- identity -- an ability aura keeps the ability's icon and colour, and a zone
--- aura takes the keyword's separately in BuildZoneAuraInstance.
---
--- @param auraDef Aura The aura definition to mutate. nil is a no-op.
--- @param keywordid string|nil Id in the environmentalKeywords table. nil, or an id
---        that no longer resolves (deleted keyword), is a no-op.
--- @return Aura|nil auraDef The same definition, for call chaining.
function EnvironmentalKeyword.ApplyToAura(auraDef, keywordid)
	if auraDef == nil or keywordid == nil then
		return auraDef
	end

	local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	local keyword = dataTable[keywordid]
	if keyword == nil then
		return auraDef
	end

	--Stamp the id so runtime code can tell which keyword this area came from:
	--the creature and Loc "Environment" symbols, and the darkness test in
	--creature:HasConcealmentIgnoringDarkness, both resolve it against this table.
	auraDef.environmentalKeywordId = keywordid

	--The aura's author can make the keyword a label only.
	if auraDef:try_get("applyKeywordEffects", true) == false then
		return auraDef
	end

	--Terrain rule flags, sharing the tile-rule flag names. try_get throughout:
	--older serialized keywords predate some fields, and game-typed instances
	--raise on unknown-field reads.
	pcall(function()
		if keyword:try_get("difficultTerrain", false) == true then
			auraDef.difficult_terrain = true
		end
		--keywords on the terrain (e.g. Magic), matched by Ignore Difficult Terrain modifiers.
		Aura.AddDifficultTerrainKeywords(auraDef, keyword:try_get("terrainKeywords"))
		if keyword:try_get("fastTerrain", false) == true then
			auraDef.fastTerrain = true
		end
		if keyword:try_get("water", false) == true then
			auraDef.water = true
		end
		if keyword:try_get("concealment", false) == true then
			auraDef.concealment = true
			--keywords on the concealment (e.g. Magic), read by creature:HasConcealmentIgnoringSupernatural.
			Aura.AddConcealmentKeywords(auraDef, keyword:try_get("concealmentKeywords"))
		end
		--climbersOnly rides along only when this keyword is the one turning
		--climbable on: it is a restriction, so it must never tighten an aura
		--that already declared itself climbable for all creatures.
		if keyword:try_get("climbable", false) == true and auraDef:try_get("climbable", false) ~= true then
			auraDef.climbable = true
			if keyword:try_get("climbersOnly", false) == true then
				auraDef.climbersOnly = true
			end
		end
		if keyword:try_get("stepped", false) == true then
			auraDef.stepped = true
		end
		--the area extends one tile outward for enter/start-of-turn trigger
		--contact (adjacent tiles never take terrain rules or modifiers, so
		--this is additive-safe like the other flags).
		if keyword:try_get("includeAdjacent", false) == true then
			auraDef.includeAdjacent = true
		end
		local keywordShiftEntryMode = keyword:try_get("powerRollShiftEntryMode", "normal")
		local auraShiftEntryMode = auraDef:try_get("powerRollShiftEntryMode", "normal")
		if (keywordShiftEntryMode == "bane" or keywordShiftEntryMode == "ignore") and auraShiftEntryMode == "normal" then
			auraDef.powerRollShiftEntryMode = keywordShiftEntryMode
		end
	end)

	--Modifiers applied to creatures inside the area. Deep-copied because
	--GetModifiers stamps transient symbol state onto modifier objects, and the
	--table's own copies are shared with the compendium editor and every other
	--area built from this keyword. Appended to a FRESH list rather than mutated
	--in place: CharacterFeature.modifiers is a class-level default table, so an
	--aura that never set its own would otherwise append into the shared default.
	pcall(function()
		local keywordModifiers = keyword:try_get("modifiers")
		if keywordModifiers ~= nil and #keywordModifiers > 0 then
			local modifiers = {}
			for _,m in ipairs(auraDef:try_get("modifiers", {})) do
				modifiers[#modifiers+1] = m
			end
			for _,m in ipairs(keywordModifiers) do
				modifiers[#modifiers+1] = dmhub.DeepCopy(m)
			end
			auraDef.modifiers = modifiers
		end
	end)

	--Damage per tile of the area a creature moves through. Skipped when the
	--aura already defines its own move damage, so the two can't compound.
	pcall(function()
		local movedamage = keyword:try_get("movedamage", "none")
		if movedamage ~= nil and movedamage ~= "none" and auraDef:try_get("movedamage", "none") == "none" then
			auraDef.movedamage = movedamage
			auraDef.damage = keyword:try_get("damage", 0)
			auraDef.movementDamageFilter = keyword:try_get("movementDamageFilter", "all")
		end
	end)

	--Power roll against creatures entering the area or starting a turn in it
	--(creature:EnterAura -> Aura:GetSimplePowerRollTrigger). Skipped when the
	--aura already rolls its own, since only one roll can fire per entry.
	pcall(function()
		if keyword:try_get("powerRollEnabled", false) and auraDef:try_get("powerRollEnabled", false) == false then
			local tiers = keyword:try_get("powerRollTiers")
			if tiers ~= nil then
				auraDef.powerRollEnabled = true
				auraDef.powerRollBonus = keyword:try_get("powerRollBonus", 0)
				auraDef.powerRollTiers = dmhub.DeepCopy(tiers)
				if keyword:try_get("powerRollEnterOnly", false) == true then
					auraDef.powerRollEnterOnly = true
				end
			end
		end
	end)

	--Flat effect on creatures entering the area or starting a turn in it
	--(creature:EnterAura -> Aura:GetSimpleEntryEffectTrigger). Skipped when the
	--aura already has its own.
	pcall(function()
		local rule = keyword:try_get("entryEffectRule", "")
		if type(rule) == "string" and trim(rule) ~= "" and trim(auraDef:try_get("entryEffectRule", "") or "") == "" then
			auraDef.entryEffectRule = rule
		end
	end)

	--Creature filter: only creatures matching this GoblinScript are affected.
	--Unlike every other field here this one MERGES rather than defers to the aura,
	--because it is a restriction, not an addition: skipping it because the aura
	--already carries a filter of its own would quietly let the keyword affect
	--creatures its author excluded. Two filters therefore "and" together, and the
	--plain-text containment check keeps a second application of the same keyword
	--(re-merging an aura def that was already merged) from growing the string.
	pcall(function()
		local keywordFilter = keyword:try_get("creatureFilter", "")
		if type(keywordFilter) == "string" and keywordFilter ~= "" then
			local auraFilter = auraDef:try_get("creatureFilter", "")
			if auraFilter == nil or auraFilter == "" then
				auraDef.creatureFilter = keywordFilter
			elseif type(auraFilter) == "string" then
				if string.find(auraFilter, keywordFilter, 1, true) == nil then
					auraDef.creatureFilter = string.format("(%s) and (%s)", auraFilter, keywordFilter)
				end
			--an aura carrying the level-tiered table form of a filter cannot be
			--text-merged with. Leave it alone rather than clobber a restriction
			--the aura's own author wrote: an aura the keyword cannot narrow is a
			--better outcome than one whose own filter silently disappeared.
			end
		end
	end)

	return auraDef
end

--- True if this aura definition, or any of its sub-auras, names an Environmental
--- Keyword. Callers that share an aura definition rather than owning it (e.g. the
--- token-attached aura modifier, whose auras are regenerated on every creature
--- invalidation) use this to decide whether making a copy is worth it at all.
--- @param auraDef Aura|nil
--- @return boolean
function EnvironmentalKeyword.AuraNamesKeyword(auraDef)
	if auraDef == nil then
		return false
	end

	if auraDef:try_get("environmentalKeywordId") ~= nil then
		return true
	end

	for _,childDef in ipairs(auraDef:try_get("subauras", {})) do
		if childDef:try_get("environmentalKeywordId") ~= nil then
			return true
		end
	end

	return false
end

--- Applies each keyword named in an aura definition to the payload that names it:
--- the parent's keyword to the parent, and each sub-aura's own keyword to that
--- sub-aura. Sub-auras carry their own terrain flags, modifiers, and move damage,
--- so they merge independently rather than inheriting the parent's keyword.
---
--- Mutates auraDef in place -- pass a copy if you do not own it.
--- @param auraDef Aura|nil
--- @return Aura|nil auraDef The same definition, for call chaining.
function EnvironmentalKeyword.ApplyToAuraTree(auraDef)
	if auraDef == nil then
		return auraDef
	end

	EnvironmentalKeyword.ApplyToAura(auraDef, auraDef:try_get("environmentalKeywordId"))

	for _,childDef in ipairs(auraDef:try_get("subauras", {})) do
		EnvironmentalKeyword.ApplyToAura(childDef, childDef:try_get("environmentalKeywordId"))
	end

	return auraDef
end

--- Appends {id, text} entries for all environmental keywords into options (sorted by name).
--- Map-scoped zone types (mapid set) are included only when they belong to the current map.
--- @param options DropdownOption[]
function EnvironmentalKeyword.FillDropdownOptions(options)
	local result = {}
	local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	for k,keyword in unhidden_pairs(dataTable) do
		local mapid = keyword:try_get("mapid")
		if mapid == nil or mapid == game.currentMapId then
			result[#result+1] = {
				id = k,
				text = keyword.name,
			}
		end
	end

	table.sort(result, function(a,b) return a.text < b.text end)
	for i,item in ipairs(result) do
		options[#options+1] = item
	end
end

local UploadKeywordWithId = function(id)
	local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	dmhub.SetAndUploadTableItem(EnvironmentalKeyword.tableName, dataTable[id])
end

--=== Zone appearance (visual representation) =================================
--Zones of a keyword can optionally draw a real visual on the map beyond the
--overlay stripes: either a floor-texture fill with an optional wall "edge
--brush" around the boundary (drawn exactly like floors and walls, resting on
--the ground and following the terrain), or one pseudo-randomly chosen square
--sprite per tile. The config lives on the keyword as `appearance`;
--MapMarkupPanel stamps it onto each zone's aura instance and the engine's
--MarkupZoneVisuals renders it.
--
--The floor/edge appearance knobs (texture scale, hue shift, saturation,
--brightness) live on tilesheet/wall ASSETS owned by this keyword: uploading a
--texture creates a private asset, and picking an existing floor tile or wall
--forks a private copy first (assets:DuplicateTilesheet/DuplicateWall, the
--markup-wall-types pattern), so slider edits never disturb art that real
--floors or walls are drawn with. Owned assets are Delete()d (hidden) when
--replaced.

local DescribeAppearance = function(keyword)
	local appearance = keyword:try_get("appearance")
	if appearance == nil or appearance.mode == nil or appearance.mode == "none" then
		return "None"
	end
	if appearance.mode == "floor" then
		if appearance.tileid ~= nil and appearance.edgeWallId ~= nil then
			return "Floor texture with edge"
		end
		if appearance.edgeWallId ~= nil then
			return "Edge brush only"
		end
		if appearance.tileid ~= nil then
			return "Floor texture"
		end
		return "Floor (no texture chosen)"
	end
	if appearance.mode == "sprites" then
		local numSprites = 0
		if appearance.sprites ~= nil then
			numSprites = #appearance.sprites
		end
		if numSprites == 1 then
			return "1 sprite"
		end
		return string.format("%d sprites", numSprites)
	end
	return "None"
end

--Opens the appearance editor in its own modal layer (the keyword editor may
--itself be inside ShowEditDialog's modal when opened from the Map Markup
--panel's zone chips -- same dialog-over-dialog pattern as the markup panel's
--zone height dialog). Changes save as they are made; Close just dismisses.
local ShowAppearanceDialog = function(keyword, UploadKeyword, onChanged)
	--work on the keyword's stored table directly, creating it on first edit.
	--Mode "none" removes the field entirely (nil-assignment drops it from
	--serialization).
	local appearance = keyword:try_get("appearance")
	if appearance == nil then
		appearance = { mode = "none", alpha = 1, fractalEdge = 0, edgeFade = 0, spriteScale = 1, spriteAlpha = 1 }
	end

	local modalLayer = nil
	--assigned below, before the dialog is shown or any handler can run.
	---@type Panel
	local dialogPanel = nil

	local Commit = function()
		--Remove the retired midpoint-displacement detail setting from any
		--appearance authored while that prototype was being tested.
		appearance.fractalDetail = nil
		if appearance.mode == nil or appearance.mode == "none" then
			keyword.appearance = nil
		else
			keyword.appearance = appearance
		end
		UploadKeyword()
		if onChanged ~= nil then
			onChanged()
		end
	end

	local GetFillAsset = function()
		if appearance.tileid == nil then
			return nil
		end
		return assets.tilesheets[appearance.tileid]
	end

	local GetEdgeAsset = function()
		if appearance.edgeWallId == nil then
			return nil
		end
		return assets.walls[appearance.edgeWallId]
	end

	local EnsureFillUsesOneLargeTile = function()
		local asset = GetFillAsset()
		if asset ~= nil and asset.oneLargeTile ~= true then
			--Zone floor textures use the same tiling mode as the terrain
			--editor's "One Large Tile" option: the complete image is one
			--repeating unit rather than an atlas of 128px tiles.
			asset.oneLargeTile = true
			asset:Upload()
		end
	end

	--Migrate private fill assets saved by older versions when their appearance
	--is next edited. Never mutate a legacy shared asset that this keyword does
	--not explicitly own.
	if appearance.tileOwned == true then
		EnsureFillUsesOneLargeTile()
	end

	--when replacing an asset this keyword owns (uploaded or forked here), hide
	--the old one so the floor/wall palettes don't accumulate orphans.
	local ReleaseFillAsset = function()
		if appearance.tileOwned == true then
			local old = GetFillAsset()
			if old ~= nil then
				old:Delete()
			end
		end
		appearance.tileid = nil
		appearance.tileOwned = nil
	end

	local ReleaseEdgeAsset = function()
		if appearance.edgeOwned == true then
			local old = GetEdgeAsset()
			if old ~= nil then
				old:Delete()
			end
		end
		appearance.edgeWallId = nil
		appearance.edgeOwned = nil
	end

	--adoption can arrive from an async upload callback after the dialog was
	--closed; the commit still applies, only the visual refresh is skipped.
	local AdoptFillAsset = function(tileid, owned)
		ReleaseFillAsset()
		appearance.tileid = tileid
		appearance.tileOwned = cond(owned, true)
		EnsureFillUsesOneLargeTile()
		Commit()
		if dialogPanel ~= nil and dialogPanel.valid then
			dialogPanel:FireEventTree("refreshAppearance")
		end
	end

	local AdoptEdgeAsset = function(wallid, owned)
		ReleaseEdgeAsset()
		appearance.edgeWallId = wallid
		appearance.edgeOwned = cond(owned, true)
		Commit()
		if dialogPanel ~= nil and dialogPanel.valid then
			dialogPanel:FireEventTree("refreshAppearance")
		end
	end

	--pick an existing floor tile / wall: fork a private copy so the sliders
	--below never edit art that real floors/walls use.
	local PickExistingFill = function(tileid)
		local forkid = assets:DuplicateTilesheet(tileid)
		if forkid == nil then
			return
		end
		local fork = assets.tilesheets[forkid]
		if fork ~= nil then
			fork.description = string.format("%s Zone", keyword.name)
		end
		--a copied tilesheet has no single source image; the icon editor
		--shows empty for it.
		appearance.tileImageId = nil
		AdoptFillAsset(forkid, true)
	end

	local PickExistingEdge = function(wallid)
		local forkid = assets:DuplicateWall(wallid)
		if forkid == nil then
			return
		end
		local fork = assets.walls[forkid]
		if fork ~= nil then
			fork.description = string.format("%s Zone Edge", keyword.name)
			fork:Upload()
		end
		appearance.edgeImageId = nil
		AdoptEdgeAsset(forkid, true)
	end

	local FillPickerOptions = function()
		local options = {}
		for tileid,tilesheet in pairs(assets.tilesheets) do
			local include = false
			pcall(function()
				include = tilesheet.isfloor and tilesheet.hidden ~= true
			end)
			if include then
				options[#options+1] = { id = tileid, text = tilesheet.description }
			end
		end
		table.sort(options, function(a, b)
			return string.lower(a.text or "") < string.lower(b.text or "")
		end)
		table.insert(options, 1, { id = "none", text = "Copy Existing Floor Tile..." })
		return options
	end

	local EdgePickerOptions = function()
		local options = {}
		for wallid,wall in pairs(assets.walls) do
			local include = false
			pcall(function()
				include = wall.hidden ~= true and wall.invisible ~= true
			end)
			if include then
				options[#options+1] = { id = wallid, text = wall.description }
			end
		end
		table.sort(options, function(a, b)
			return string.lower(a.text or "") < string.lower(b.text or "")
		end)
		table.insert(options, 1, { id = "none", text = "Copy Existing Wall..." })
		return options
	end

	--explicit pixel height: the slider's drag handle sizes itself to 100% of
	--the slider's height, and these rows are auto-height under ThemeEngine --
	--a percentage here resolves against the wrong ancestor and blows the
	--handle up to fill the dialog (the Tilesheet dialog this styling came
	--from gives its rows fixed heights, which is why '50%' worked there).
	local sliderStyle = {
		fontSize = '80%',
		valign = 'center',
		halign = 'right',
		height = 26,
		width = '100%',
		borderWidth = 0,
	}

	--A labeled slider bound to an asset/appearance value through get/set
	--closures. change = live preview on the in-memory value; confirm (drag
	--released) additionally persists. Hidden while getAsset() is nil.
	local AppearanceSlider = function(args)
		return gui.Panel{
			classes = {"formStackedRow"},
			refreshAppearance = function(element)
				element:SetClass("collapsed", args.visible ~= nil and not args.visible())
			end,
			gui.Label{
				classes = {"formStacked"},
				text = args.text,
			},
			gui.Slider{
				value = args.get(),
				minValue = args.minValue,
				maxValue = args.maxValue,
				sliderWidth = 200,
				labelWidth = 50,
				formatFunction = args.formatFunction,
				deformatFunction = args.deformatFunction,
				refreshAppearance = function(element)
					element.value = args.get()
				end,
				change = function(element)
					args.set(element.value, false)
				end,
				confirm = function(element)
					args.set(element.value, true)
				end,
				style = sliderStyle,
			},
		}
	end

	local percentFormat = function(num)
		return string.format('%d%%', round(num*100))
	end
	local percentDeformat = function(num)
		return num*0.01
	end

	--=== floor mode section ===

	local fillNameLabel = gui.Label{
		classes = {"formStacked"},
		text = "No texture chosen",
		refreshAppearance = function(element)
			local asset = GetFillAsset()
			if asset ~= nil then
				element.text = asset.description
			elseif appearance.tileid ~= nil then
				element.text = "(texture missing)"
			else
				element.text = "No texture chosen"
			end
		end,
	}

	--The standard image widget (gui.IconEditor, Zone Art library) owns
	--browse/upload/paste for the fill and edge textures. Picking an image
	--builds a private tilesheet/wall asset from it via
	--assets:CreateTilesheetFromImage / CreateWallFromImage -- synchronous,
	--since the image is already uploaded (no async-registration gap like the
	--old file-based flow). appearance.tileImageId/edgeImageId remember the
	--source image so the widget shows the current choice; assets adopted from
	--the Copy Existing dropdowns have no source image and show empty.
	--
	--NOTE: IconEditor value ASSIGNMENT fires change on a real difference
	--(unlike gui.Slider), so both the refresh sync and the change handler
	--carry echo guards against loops and duplicate asset creation.
	local fillIconEditor
	fillIconEditor = gui.IconEditor{
		library = "zoneart",
		allowNone = true,
		allowPaste = true,
		width = 64,
		height = 64,
		halign = "left",
		valign = "center",
		hmargin = 4,
		value = appearance.tileImageId,
		refreshAppearance = function(element)
			if element.value ~= appearance.tileImageId then
				element.value = appearance.tileImageId
			end
		end,
		change = function(element)
			local imageid = element.value
			if imageid == "" then
				imageid = nil
			end
			if imageid == appearance.tileImageId then
				return
			end
			if imageid == nil then
				--cleared from the picker: drop the fill texture.
				ReleaseFillAsset()
				appearance.tileImageId = nil
				Commit()
				if dialogPanel ~= nil and dialogPanel.valid then
					dialogPanel:FireEventTree("refreshAppearance")
				end
				return
			end

			local tileid = assets:CreateTilesheetFromImage{
				imageid = imageid,
				floor = true,
				description = string.format("%s Zone", keyword.name),
				error = function(text)
					gui.ModalMessage{
						title = "Error creating zone texture",
						message = text,
					}
				end,
			}
			if tileid == nil then
				--invalid image: snap the picker back.
				element.value = appearance.tileImageId
				return
			end

			appearance.tileImageId = imageid
			AdoptFillAsset(tileid, true)
		end,
	}

	local edgeIconEditor
	edgeIconEditor = gui.IconEditor{
		library = "zoneart",
		allowNone = true,
		allowPaste = true,
		width = 64,
		height = 64,
		halign = "left",
		valign = "center",
		hmargin = 4,
		value = appearance.edgeImageId,
		refreshAppearance = function(element)
			if element.value ~= appearance.edgeImageId then
				element.value = appearance.edgeImageId
			end
		end,
		change = function(element)
			local imageid = element.value
			if imageid == "" then
				imageid = nil
			end
			if imageid == appearance.edgeImageId then
				return
			end
			if imageid == nil then
				ReleaseEdgeAsset()
				appearance.edgeImageId = nil
				Commit()
				if dialogPanel ~= nil and dialogPanel.valid then
					dialogPanel:FireEventTree("refreshAppearance")
				end
				return
			end

			local wallid = assets:CreateWallFromImage{
				imageid = imageid,
				description = string.format("%s Zone Edge", keyword.name),
				error = function(text)
					gui.ModalMessage{
						title = "Error creating zone edge",
						message = text,
					}
				end,
			}
			if wallid == nil then
				element.value = appearance.edgeImageId
				return
			end

			appearance.edgeImageId = imageid
			AdoptEdgeAsset(wallid, true)
		end,
	}

	local floorSection = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
		refreshAppearance = function(element)
			element:SetClass("collapsed", appearance.mode ~= "floor")
		end,

		gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Fill Texture:",
			},
			fillIconEditor,
			fillNameLabel,
		},

		gui.Panel{
			classes = {"formStackedRow"},
			gui.Dropdown{
				classes = {"formStacked"},
				idChosen = "none",
				options = FillPickerOptions(),
				change = function(element)
					if element.idChosen ~= "none" then
						PickExistingFill(element.idChosen)
						element.idChosen = "none"
					end
				end,
			},
		},

		AppearanceSlider{
			text = "Texture Scale:",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = -4,
			maxValue = 4,
			get = function()
				local asset = GetFillAsset()
				return cond(asset ~= nil, -(asset or {scale=0}).scale, 0)
			end,
			set = function(value, upload)
				local asset = GetFillAsset()
				if asset ~= nil then
					asset.scale = -value
					if upload then
						asset:Upload()
					end
				end
			end,
			formatFunction = function(num)
				return string.format('%d%%', round((2^num)*100))
			end,
			deformatFunction = function(num)
				local n = num*0.01
				return math.log(n)/math.log(2)
			end,
		},

		AppearanceSlider{
			text = "Hue Shift:",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = 0,
			maxValue = 1,
			get = function()
				local asset = GetFillAsset()
				return cond(asset ~= nil, (asset or {hueshift=0}).hueshift, 0)
			end,
			set = function(value, upload)
				local asset = GetFillAsset()
				if asset ~= nil then
					asset.hueshift = value
					if upload then
						asset:Upload()
					end
				end
			end,
		},

		AppearanceSlider{
			text = "Saturation:",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = -1,
			maxValue = 1,
			get = function()
				local asset = GetFillAsset()
				return cond(asset ~= nil, (asset or {saturation=0}).saturation, 0)
			end,
			set = function(value, upload)
				local asset = GetFillAsset()
				if asset ~= nil then
					asset.saturation = value
					if upload then
						asset:Upload()
					end
				end
			end,
		},

		AppearanceSlider{
			text = "Brightness:",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = -1,
			maxValue = 1,
			get = function()
				local asset = GetFillAsset()
				return cond(asset ~= nil, (asset or {brightness=0}).brightness, 0)
			end,
			set = function(value, upload)
				local asset = GetFillAsset()
				if asset ~= nil then
					asset.brightness = value
					if upload then
						asset:Upload()
					end
				end
			end,
		},

		AppearanceSlider{
			text = "Opacity:",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = 0.05,
			maxValue = 1,
			get = function()
				return appearance.alpha or 1
			end,
			set = function(value, upload)
				appearance.alpha = value
				if upload then
					Commit()
				end
			end,
			formatFunction = percentFormat,
			deformatFunction = percentDeformat,
		},

		AppearanceSlider{
			text = "Organic Edge:",
			visible = function() return GetFillAsset() ~= nil or GetEdgeAsset() ~= nil end,
			minValue = 0,
			maxValue = 1,
			get = function()
				return appearance.fractalEdge or 0
			end,
			set = function(value, upload)
				appearance.fractalEdge = value
				if upload then
					Commit()
				end
			end,
			formatFunction = percentFormat,
			deformatFunction = percentDeformat,
		},

		AppearanceSlider{
			text = "Edge Fade (tiles):",
			visible = function() return GetFillAsset() ~= nil end,
			minValue = 0,
			maxValue = 0.35,
			get = function()
				return appearance.edgeFade or 0
			end,
			set = function(value, upload)
				appearance.edgeFade = value
				if upload then
					Commit()
				end
			end,
			formatFunction = function(num)
				return string.format('%.2f', num)
			end,
			deformatFunction = function(num)
				return num
			end,
		},

		--edge brush: a wall drawn around the boundary of each zone.
		gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "Edge Brush:",
			},
			edgeIconEditor,
			gui.Label{
				classes = {"formStacked"},
				text = "None",
				refreshAppearance = function(element)
					local asset = GetEdgeAsset()
					if asset ~= nil then
						element.text = asset.description
					elseif appearance.edgeWallId ~= nil then
						element.text = "(edge missing)"
					else
						element.text = "None"
					end
				end,
			},
			gui.Button{
				classes = {"sizeM", cond(appearance.edgeWallId == nil, "collapsed")},
				text = "Remove",
				refreshAppearance = function(element)
					element:SetClass("collapsed", appearance.edgeWallId == nil)
				end,
				click = function(element)
					ReleaseEdgeAsset()
					appearance.edgeImageId = nil
					Commit()
					dialogPanel:FireEventTree("refreshAppearance")
				end,
			},
		},

		gui.Panel{
			classes = {"formStackedRow"},
			gui.Dropdown{
				classes = {"formStacked"},
				idChosen = "none",
				options = EdgePickerOptions(),
				change = function(element)
					if element.idChosen ~= "none" then
						PickExistingEdge(element.idChosen)
						element.idChosen = "none"
					end
				end,
			},
		},

		AppearanceSlider{
			text = "Edge Scale:",
			visible = function() return GetEdgeAsset() ~= nil end,
			minValue = 0,
			maxValue = 2,
			get = function()
				local asset = GetEdgeAsset()
				return cond(asset ~= nil, (asset or {scale=1}).scale, 1)
			end,
			set = function(value, upload)
				local asset = GetEdgeAsset()
				if asset ~= nil then
					asset.scale = value
					if upload then
						asset:Upload()
					end
				end
			end,
		},

		AppearanceSlider{
			text = "Edge Hue Shift:",
			visible = function() return GetEdgeAsset() ~= nil end,
			minValue = 0,
			maxValue = 1,
			get = function()
				local asset = GetEdgeAsset()
				return cond(asset ~= nil, (asset or {hueshift=0}).hueshift, 0)
			end,
			set = function(value, upload)
				local asset = GetEdgeAsset()
				if asset ~= nil then
					asset.hueshift = value
					if upload then
						asset:Upload()
					end
				end
			end,
		},
	}

	--=== sprites mode section ===

	--one gui.IconEditor chip per sprite (browse/upload/paste all built in),
	--plus a trailing empty chip that appends a new sprite when set. The grid
	--rebuilds its children on every refreshAppearance, so the chips are
	--always constructed with their current values (no assignment echoes) and
	--the add-chip resets naturally after an append.
	local spriteGrid = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "horizontal",
		wrap = true,
		halign = "left",
		refreshAppearance = function(element)
			local children = {}
			local sprites = appearance.sprites or {}
			for i,imageid in ipairs(sprites) do
				children[#children+1] = gui.IconEditor{
					library = "zoneart",
					allowNone = true,
					allowPaste = true,
					width = 48,
					height = 48,
					margin = 4,
					value = imageid,
					hover = gui.Tooltip("Click to change this sprite; choose None to remove it"),
					change = function(child)
						if child.value == nil or child.value == "" then
							table.remove(appearance.sprites, i)
						else
							appearance.sprites[i] = child.value
						end
						Commit()
						dialogPanel:FireEventTree("refreshAppearance")
					end,
				}
			end

			children[#children+1] = gui.IconEditor{
				library = "zoneart",
				allowPaste = true,
				width = 48,
				height = 48,
				margin = 4,
				value = nil,
				hover = gui.Tooltip("Add a sprite"),
				change = function(child)
					if child.value ~= nil and child.value ~= "" then
						appearance.sprites = appearance.sprites or {}
						appearance.sprites[#appearance.sprites+1] = child.value
						Commit()
						dialogPanel:FireEventTree("refreshAppearance")
					end
				end,
			}

			element.children = children
		end,
	}

	local spritesSection = gui.Panel{
		width = "100%",
		height = "auto",
		flow = "vertical",
		refreshAppearance = function(element)
			element:SetClass("collapsed", appearance.mode ~= "sprites")
		end,

		gui.Label{
			classes = {"formStacked", "fgMuted"},
			width = "94%",
			height = "auto",
			text = "Each tile of a zone shows one of these sprites, chosen and rotated pseudo-randomly but consistently: the same tile always shows the same sprite, on every screen.",
		},

		spriteGrid,

		AppearanceSlider{
			text = "Sprite Size:",
			minValue = 0.3,
			maxValue = 1.5,
			get = function()
				return appearance.spriteScale or 1
			end,
			set = function(value, upload)
				appearance.spriteScale = value
				if upload then
					Commit()
				end
			end,
			formatFunction = percentFormat,
			deformatFunction = percentDeformat,
		},

		AppearanceSlider{
			text = "Opacity:",
			minValue = 0.05,
			maxValue = 1,
			get = function()
				return appearance.spriteAlpha or 1
			end,
			set = function(value, upload)
				appearance.spriteAlpha = value
				if upload then
					Commit()
				end
			end,
			formatFunction = percentFormat,
			deformatFunction = percentDeformat,
		},
	}

	--=== dialog shell ===

	---@type Panel[]
	local children = {
		gui.Label{
			classes = {"dialogTitle"},
			text = "Zone Appearance",
		},
	}

	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Appearance:",
		},
		gui.Dropdown{
			classes = {"formStacked"},
			idChosen = cond(appearance.mode == nil, "none", appearance.mode),
			options = {
				{ id = "none", text = "None" },
				{ id = "floor", text = "Floor Texture" },
				{ id = "sprites", text = "Sprites" },
			},
			change = function(element)
				---@cast element Dropdown
				appearance.mode = element.idChosen
				Commit()
				dialogPanel:FireEventTree("refreshAppearance")
			end,
		},
	}

	children[#children+1] = gui.Panel{
		width = "100%",
		height = "100%-140",
		flow = "vertical",
		vscroll = true,
		floorSection,
		spritesSection,
	}

	children[#children+1] = gui.Button{
		classes = {"sizeM"},
		text = "Close",
		halign = "center",
		valign = "bottom",
		vmargin = 8,
		click = function(element)
			dialogPanel:FireEvent("escape")
		end,
	}

	dialogPanel = gui.Panel{
		id = "ZoneAppearanceDialog",
		classes = {"framedPanel"},
		styles = ThemeEngine.GetStyles(),
		width = 700,
		height = "85%",
		pad = 16,
		borderBox = true,
		flow = "vertical",
		halign = "center",
		valign = "center",

		captureEscape = true,
		escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
		escape = function(element)
			--persist any slider edits that only previewed (change without a
			--confirm, e.g. keyboard-nudged values) before dismissing.
			if appearance.tileOwned == true then
				local fill = GetFillAsset()
				if fill ~= nil then
					fill:Upload()
				end
			end
			if appearance.edgeOwned == true then
				local edge = GetEdgeAsset()
				if edge ~= nil then
					edge:Upload()
				end
			end
			gui.CloseModalInLayer(modalLayer)
		end,

		children = children,
	}

	modalLayer = gui.ShowModal(dialogPanel)
	dialogPanel:FireEventTree("refreshAppearance")
end

--=== Zone scripts ===========================================================
--A keyword may carry Lua source (keyword.script) that runs once per zone of
--that keyword on the current map, on every client - the zone-visuals of code.
--The source RETURNS a table of handlers (the AbilityScript/EncounterScript
--load-with-env precedent): create/destroy/locsChanged/think + thinkInterval.
--
--MapMarkupPanel calls EnvironmentalKeyword.SyncZoneScripts at the end of
--every zone-cache rebuild (which runs on every client via the map-aura feed,
--panel open or not). The manager diffs the rebuilt zone list against its
--running instances: zones that appeared instantiate, zones that vanished run
--their exit routine. destroy is HARD-GUARANTEED at de-instantiation through
--three layered mechanisms:
--  1. the sync diff - erasing/deleting the zone, deleting its keyword,
--     breaking or editing the script, hiding the floor, and map changes all
--     land here, because every one of them triggers a cache rebuild;
--  2. a heartbeat (which also drives think) that destroys any instance whose
--     map is no longer the current map, for teardowns whose rebuild the feed
--     never polled;
--  3. mod.unloadHandlers, for Lua reloads.
--Every handler call is pcall-wrapped: a script error is reported (once per
--handler per instance) and never breaks the zone cache or another script.

local ZoneScripts = {
	--key "mapid|floorid|zoneid" -> running instance {key, code, def, zone,
	--locsSig, created, destroyed, nextThink, errorReported}
	instances = {},
	heartbeatActive = false,
	--compiled-definition cache keyed by the exact source string. Definitions
	--are pure (no side effects at load), so identical source always yields
	--the same definition; treat cached defs as read-only.
	definitionCache = {},
}

ZoneScripts.starterTemplate = [[--Zone script: runs on every client, one instance per zone of this type
--on the current map. Return a table of handlers; all are optional.
--
--Handlers receive the zone object:
--  zone.locs        the Loc tiles the zone currently covers
--  zone.locsAndAdjacent  zone.locs plus every tile adjacent to it (8-way)
--  zone.color       the zone type's color, e.g. "#3373d9"
--  zone.name        this zone's display name
--  zone.keyword     the zone type's name
--  zone.zoneid, zone.floorid, zone.floorIndex, zone.mapid
--  zone.altitude    tiles above the ground the zone starts at
--  zone.height      tiles of vertical extent, or nil for unlimited
--  zone.entireMap   true for an "Entire Map" blanket
--  zone.data        an empty table for your own state
--
--destroy is guaranteed to run when the zone is erased, the map changes,
--the script is edited, or mods reload. If locsChanged is omitted, the
--script restarts (destroy then create) whenever the zone's tiles change.
--think(zone) runs every thinkInterval seconds while the zone exists.

local def = {}

def.create = function(zone)
	--example: shimmer the air over the zone for as long as it exists.
	zone.data.heat = dmhub.CreateWorldDistortion{
		type = "heatwave",
		locs = zone.locs,
		strength = 4,
		speed = 0.9,
		fadeIn = 0.5,
		fadeOut = 0.5,
	}
end

def.locsChanged = function(zone)
	if zone.data.heat ~= nil then
		zone.data.heat:SetLocs(zone.locs)
	end
end

def.destroy = function(zone)
	if zone.data.heat ~= nil then
		zone.data.heat:Stop()
	end
end

return def]]

--Compile zone-script source into a normalized definition table, or nil plus
--an error string. Follows EncounterScript.CompileDefinition: load(code, name,
--"t", env) with an environment that reads globals but keeps writes local to
--the chunk.
ZoneScripts.Compile = function(code)
	if code == nil or code == "" then
		return nil, "The script is empty"
	end

	local cached = ZoneScripts.definitionCache[code]
	if cached ~= nil then
		return cached.def, cached.error
	end

	local result = { def = nil, error = nil }
	ZoneScripts.definitionCache[code] = result

	local env = setmetatable({}, { __index = _G })
	local chunk, err = load(code, "ZoneScript", "t", env)
	if chunk == nil then
		result.error = "Compile error: " .. tostring(err)
		return nil, result.error
	end

	local ok, def = pcall(chunk)
	if not ok then
		result.error = "Error running script: " .. tostring(def)
		return nil, result.error
	end
	if type(def) ~= "table" then
		result.error = "The script must return a table of handlers"
		return nil, result.error
	end

	local norm = {}
	for _,handler in ipairs({"create", "destroy", "locsChanged", "think"}) do
		local fn = def[handler]
		if fn ~= nil and type(fn) ~= "function" then
			result.error = string.format("Invalid definition: %s must be a function", handler)
			return nil, result.error
		end
		norm[handler] = fn
	end

	local interval = tonumber(def.thinkInterval) or 1
	if interval < 0.25 then
		interval = 0.25
	end
	norm.thinkInterval = interval

	result.def = norm
	return norm, nil
end

--Human-readable summary for editor status rows.
ZoneScripts.DescribeDefinition = function(def)
	local handlers = {}
	for _,handler in ipairs({"create", "think", "locsChanged", "destroy"}) do
		if def[handler] ~= nil then
			handlers[#handlers+1] = handler
		end
	end
	if #handlers == 0 then
		return "Script OK (declares no handlers yet)"
	end
	return "Runs " .. table.concat(handlers, ", ")
end

ZoneScripts.Describe = function(keyword)
	local code = keyword:try_get("script")
	if code == nil or code == "" then
		return "None"
	end
	local def, err = ZoneScripts.Compile(code)
	if def == nil then
		return "Script has errors"
	end
	return ZoneScripts.DescribeDefinition(def)
end

--Report a handler error once per handler per instance: a broken think would
--otherwise spam an error every tick. The flag doubles as the "stop calling
--think" gate below.
ZoneScripts.ReportError = function(instance, handler, err)
	if instance.errorReported[handler] then
		return
	end
	instance.errorReported[handler] = true
	dmhub.CloudError(string.format("Zone script (%s, zone %s): error in %s: %s",
		tostring(instance.zone.keyword), tostring(instance.zone.name), handler, tostring(err)))
end

--Order-independent signature of a zone's active tiles, used to detect
--geometry changes across rebuilds. locs are Loc userdata built from integer
--tile coords; round defensively like the dispel carve does.
ZoneScripts.LocsSignature = function(locs)
	local parts = {}
	for _,loc in ipairs(locs or {}) do
		parts[#parts+1] = string.format("%d,%d", math.floor(loc.x + 0.5), math.floor(loc.y + 0.5))
	end
	table.sort(parts)
	return table.concat(parts, ";")
end

--zone.locs dilated one tile outward, 8-way: the zone plus its adjacent ring,
--deduped. The ring tiles are fresh core.Loc userdata on the zone's floor;
--coords are rounded defensively like LocsSignature.
ZoneScripts.DilateLocs = function(locs, floorIndex)
	local seen = {}
	local result = {}
	for _,loc in ipairs(locs or {}) do
		local x = math.floor(loc.x + 0.5)
		local y = math.floor(loc.y + 0.5)
		local key = x .. "," .. y
		if seen[key] == nil then
			seen[key] = true
			result[#result+1] = loc
		end
	end

	--walk only the original tiles; result grows past numOriginal as the ring
	--is appended.
	local numOriginal = #result
	for i = 1,numOriginal do
		local loc = result[i]
		local x = math.floor(loc.x + 0.5)
		local y = math.floor(loc.y + 0.5)
		for dy = -1,1 do
			for dx = -1,1 do
				if dx ~= 0 or dy ~= 0 then
					local key = (x+dx) .. "," .. (y+dy)
					if seen[key] == nil then
						seen[key] = true
						result[#result+1] = core.Loc{
							x = x + dx,
							y = y + dy,
							floorIndex = floorIndex,
						}
					end
				end
			end
		end
	end
	return result
end

ZoneScripts.BuildZoneObject = function(entry)
	local zone = {
		zoneid = entry.zoneid,
		floorid = entry.floorid,
		floorIndex = entry.floorIndex,
		mapid = game.currentMapId,
		name = entry.name,
		keyword = entry.keywordName,
		keywordid = entry.keywordid,
		color = entry.patternColor,
		altitude = entry.altitude or 0,
		height = entry.height,
		entireMap = entry.entireMap == true,
		locs = entry.locsUserdata,
		data = {},
		destroyed = false,
	}
	--zone.locsAndAdjacent computes lazily on first read and then caches as a
	--real field, so blanket-sized zones never pay for a dilation no script
	--asks for. UpdateInstance nil-assigns the field when locs change, which
	--routes the next read back through here against the fresh locs.
	setmetatable(zone, {
		__index = function(t, key)
			if key == "locsAndAdjacent" then
				local value = ZoneScripts.DilateLocs(rawget(t, "locs"), rawget(t, "floorIndex"))
				rawset(t, "locsAndAdjacent", value)
				return value
			end
			return nil
		end,
	})
	return zone
end

--Runs the exit routine and unregisters the instance. Reentrant-safe: the
--destroyed flag is set BEFORE the handler runs, so a destroy that somehow
--triggers a sync cannot double-fire.
ZoneScripts.DestroyInstance = function(instance)
	if instance.destroyed then
		return
	end
	instance.destroyed = true
	instance.zone.destroyed = true
	ZoneScripts.instances[instance.key] = nil
	if instance.created and instance.def.destroy ~= nil then
		local ok, err = pcall(instance.def.destroy, instance.zone)
		if not ok then
			ZoneScripts.ReportError(instance, "destroy", err)
		end
	end
end

ZoneScripts.CreateInstance = function(key, entry, code, def)
	local instance = {
		key = key,
		code = code,
		def = def,
		zone = ZoneScripts.BuildZoneObject(entry),
		locsSig = ZoneScripts.LocsSignature(entry.locsUserdata),
		--created is set before create runs: if create errors partway it may
		--already hold resources, so destroy must still fire for it.
		created = true,
		destroyed = false,
		nextThink = dmhub.Time() + def.thinkInterval,
		errorReported = {},
	}
	ZoneScripts.instances[key] = instance
	if def.create ~= nil then
		local ok, err = pcall(def.create, instance.zone)
		if not ok then
			ZoneScripts.ReportError(instance, "create", err)
		end
	end
	ZoneScripts.EnsureHeartbeat()
end

--Reconciles a retained instance with its freshly rebuilt cache entry: name
--and color updates apply in place; a floor or vertical-band change restarts
--the script; a tile change goes to locsChanged when the script declares it
--and restarts the script otherwise.
ZoneScripts.UpdateInstance = function(instance, entry)
	local zone = instance.zone
	zone.name = entry.name
	zone.keyword = entry.keywordName
	zone.keywordid = entry.keywordid
	zone.color = entry.patternColor

	local altitude = entry.altitude or 0
	if zone.floorIndex ~= entry.floorIndex or zone.altitude ~= altitude or zone.height ~= entry.height then
		ZoneScripts.DestroyInstance(instance)
		ZoneScripts.CreateInstance(instance.key, entry, instance.code, instance.def)
		return
	end

	local sig = ZoneScripts.LocsSignature(entry.locsUserdata)
	if sig == instance.locsSig then
		return
	end
	instance.locsSig = sig
	zone.locs = entry.locsUserdata
	--drop the cached dilation; the next locsAndAdjacent read recomputes it
	--against the fresh locs via the zone metatable.
	zone.locsAndAdjacent = nil
	if instance.def.locsChanged ~= nil then
		local ok, err = pcall(instance.def.locsChanged, zone)
		if not ok then
			ZoneScripts.ReportError(instance, "locsChanged", err)
		end
	else
		ZoneScripts.DestroyInstance(instance)
		ZoneScripts.CreateInstance(instance.key, entry, instance.code, instance.def)
	end
end

ZoneScripts.StopAll = function()
	local all = {}
	for _,instance in pairs(ZoneScripts.instances) do
		all[#all+1] = instance
	end
	for _,instance in ipairs(all) do
		ZoneScripts.DestroyInstance(instance)
	end
end

--The heartbeat runs only while instances exist: it destroys any instance
--whose map is no longer current (the backstop for teardowns whose cache
--rebuild never got polled) and drives think handlers.
ZoneScripts.EnsureHeartbeat = function()
	if ZoneScripts.heartbeatActive then
		return
	end
	ZoneScripts.heartbeatActive = true

	local Tick
	Tick = function()
		if mod.unloaded then
			ZoneScripts.heartbeatActive = false
			ZoneScripts.StopAll()
			return
		end
		if next(ZoneScripts.instances) == nil then
			ZoneScripts.heartbeatActive = false
			return
		end

		local mapid = game.currentMapId
		local now = dmhub.Time()
		local stale = nil
		for _,instance in pairs(ZoneScripts.instances) do
			if instance.zone.mapid ~= mapid then
				stale = stale or {}
				stale[#stale+1] = instance
			elseif instance.def.think ~= nil and (not instance.errorReported.think) and now >= instance.nextThink then
				instance.nextThink = now + instance.def.thinkInterval
				local ok, err = pcall(instance.def.think, instance.zone)
				if not ok then
					ZoneScripts.ReportError(instance, "think", err)
				end
			end
		end
		for _,instance in ipairs(stale or {}) do
			ZoneScripts.DestroyInstance(instance)
		end

		dmhub.Schedule(0.25, Tick)
	end

	dmhub.Schedule(0.25, Tick)
end

mod.unloadHandlers[#mod.unloadHandlers+1] = function()
	ZoneScripts.StopAll()
end

--Every zone whose type has "Covers the Sky" also keeps weather off its tiles
--(rain stops at a tree canopy's edge), the way Sheltered zones do. It runs as
--a built-in zone script beside the keyword's own one, so it shares the same
--create/locsChanged/destroy guarantees.
ZoneScripts.skyCoverCode = [[
local def = {}

def.create = function(zone)
	zone.data.shelter = dmhub.CreateWeatherShelter{ locs = zone.locs }
end

def.locsChanged = function(zone)
	if zone.data.shelter ~= nil then
		zone.data.shelter:SetLocs(zone.locs)
	end
end

def.destroy = function(zone)
	if zone.data.shelter ~= nil then
		zone.data.shelter:Destroy()
		zone.data.shelter = nil
	end
end

return def]]

--- Called by MapMarkupPanel at the end of every zone-cache rebuild with the
--- rebuilt entry lists (painted zones and Entire Map blankets); {} tears
--- everything down (no map). Instances are keyed by mapid|floorid|zoneid, so
--- a map change naturally retires the old map's instances. Only entries that
--- are live on a visible floor (non-empty locsUserdata) and whose keyword
--- carries a compilable script are instantiated; everything else - including
--- an instance whose script broke or changed - is destroyed, with the exit
--- routine run.
--- @param entryLists table[] lists of zone-cache entries
function EnvironmentalKeyword.SyncZoneScripts(entryLists)
	if mod.unloaded then
		ZoneScripts.StopAll()
		return
	end

	local mapid = game.currentMapId
	local desired = {}
	for _,entries in ipairs(entryLists or {}) do
		for _,entry in ipairs(entries) do
			if entry.floorIndex ~= nil and entry.floorIndex >= 0
				and entry.locsUserdata ~= nil and #entry.locsUserdata > 0
				and entry.keywordInfo ~= nil then

				local key = string.format("%s|%s|%s", tostring(mapid), tostring(entry.floorid), tostring(entry.zoneid))
				local code = entry.keywordInfo:try_get("script")
				if code ~= nil and code ~= "" then
					local def = ZoneScripts.Compile(code)
					if def ~= nil then
						desired[key] = { entry = entry, code = code, def = def }
					end
				end
				if entry.keywordInfo:try_get("coversSky", false) then
					local def = ZoneScripts.Compile(ZoneScripts.skyCoverCode)
					if def ~= nil then
						desired[key .. "|sky"] = { entry = entry, code = ZoneScripts.skyCoverCode, def = def }
					end
				end
			end
		end
	end

	--destroy first, in a collected list (DestroyInstance mutates instances):
	--anything not desired anymore, and anything whose script text changed
	--(the edit restarts the instance against the new definition).
	local stale = nil
	for key,instance in pairs(ZoneScripts.instances) do
		local want = desired[key]
		if want == nil or want.code ~= instance.code then
			stale = stale or {}
			stale[#stale+1] = instance
		end
	end
	for _,instance in ipairs(stale or {}) do
		ZoneScripts.DestroyInstance(instance)
	end

	for key,want in pairs(desired) do
		local instance = ZoneScripts.instances[key]
		if instance == nil then
			ZoneScripts.CreateInstance(key, want.entry, want.code, want.def)
		else
			ZoneScripts.UpdateInstance(instance, want.entry)
		end
	end
end

--Opens the script editor in its own modal layer (dialog-over-dialog, same as
--the appearance dialog above). The script saves on commit (deselect/close);
--an unedited starter template is never saved.
ZoneScripts.ShowDialog = function(keyword, UploadKeyword, onChanged)
	local modalLayer = nil
	--assigned below, before the dialog is shown or any handler can run.
	---@type Panel
	local dialogPanel = nil

	local Commit = function(text)
		if text == nil or text:match("^%s*$") ~= nil then
			--nil-assignment removes the field from serialization.
			keyword.script = nil
		else
			keyword.script = text
		end
		UploadKeyword()
		if onChanged ~= nil then
			onChanged()
		end
	end

	local initialText = keyword:try_get("script")
	if initialText == nil or initialText == "" then
		initialText = ZoneScripts.starterTemplate
	end

	local statusLabel = gui.Label{
		classes = {"formLabel"},
		width = "100%",
		height = "auto",
		halign = "left",
		vmargin = 6,
		refreshStatus = function(element, text)
			if text == nil or text:match("^%s*$") ~= nil then
				element.text = "No script."
				return
			end
			local def, err = ZoneScripts.Compile(text)
			if def == nil then
				element.text = tostring(err)
			else
				element.text = ZoneScripts.DescribeDefinition(def)
			end
		end,
	}

	local codeInput = gui.Input{
		width = "100%",
		height = "auto",
		minHeight = 420,
		fontFace = "Courier",
		fontSize = 14,
		multiline = true,
		textAlignment = "topleft",
		characterLimit = 20000,
		text = initialText,
		--keep the compile status live while typing, coalesced by editlag.
		editlag = 0.25,
		edit = function(element)
			statusLabel:FireEvent("refreshStatus", element.text)
		end,
		change = function(element)
			statusLabel:FireEvent("refreshStatus", element.text)
			Commit(element.text)
		end,
	}

	local children = {
		gui.Label{
			classes = {"dialogTitle"},
			text = "Zone Script",
		},

		gui.Panel{
			width = "100%",
			height = "100%-140",
			flow = "vertical",
			vscroll = true,
			codeInput,
		},

		statusLabel,

		gui.Button{
			classes = {"sizeM"},
			text = "Close",
			halign = "center",
			valign = "bottom",
			vmargin = 8,
			click = function(element)
				dialogPanel:FireEvent("escape")
			end,
		},
	}

	dialogPanel = gui.Panel{
		id = "ZoneScriptDialog",
		classes = {"framedPanel"},
		styles = ThemeEngine.GetStyles(),
		width = 780,
		height = "85%",
		pad = 16,
		borderBox = true,
		flow = "vertical",
		halign = "center",
		valign = "center",

		captureEscape = true,
		escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
		escape = function(element)
			--commit any edit still sitting uncommitted in the input, but
			--never save a starter template the user did not touch.
			local stored = keyword:try_get("script")
			local baseline = stored
			if baseline == nil or baseline == "" then
				baseline = ZoneScripts.starterTemplate
			end
			if codeInput.text ~= baseline then
				Commit(codeInput.text)
			end
			gui.CloseModalInLayer(modalLayer)
		end,

		children = children,
	}

	modalLayer = gui.ShowModal(dialogPanel)
	statusLabel:FireEvent("refreshStatus", initialText)
end

local SetData = function(tableName, keywordPanel, keyid)
	local dataTable = dmhub.GetTable(tableName) or {}
	local keyword = dataTable[keyid] --[[@as EnvironmentalKeyword]]

	--guard: the id may be stale (e.g. an old palette entry stranded on an id
	--that is not in the table). Leave the panel as-is rather than erroring.
	if keyword == nil then
		dmhub.Debug(string.format("EnvironmentalKeyword:: SetData: no keyword with id %s", tostring(keyid)))
		return
	end

	local UploadKeyword = function()
		dmhub.SetAndUploadTableItem(tableName, keyword)
	end

	--if we were displaying a different keyword and it has unsaved changes, flush it.
	if keywordPanel.data.keyid ~= "" and keywordPanel.data.keyid ~= keyid and dmhub.ToJson(dataTable[keywordPanel.data.keyid]) ~= keywordPanel.data.keywordjson then
		UploadKeywordWithId(keywordPanel.data.keyid)
	end

	keywordPanel.data.keyid = keyid
	keywordPanel.data.keywordjson = dmhub.ToJson(keyword)

	--make sure the icon display info exists (older items may predate it).
	keyword:get_or_add("display", {
		bgcolor = "white",
		hueshift = 0,
		saturation = 1,
		brightness = 1,
	})

	local children = {}

	if devmode() then
		--the id of the keyword.
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "ID:",
			},
			gui.Input{
				classes = {"formStacked"},
				text = keyword.id,
				editable = false,
			},
		}
	end

	--the name of the keyword.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Name:",
		},
		gui.Input{
			classes = {"formStacked"},
			text = keyword.name,
			change = function(element)
				keyword.name = element.text
				UploadKeyword()
			end,
		},
	}

	--map-scoped zone types: created from a map's Zone Types palette and hidden
	--from the compendium and other maps until promoted to a full keyword.
	if keyword:try_get("mapid") ~= nil then
		children[#children+1] = gui.Panel{
			classes = {"formStackedRow"},
			gui.Label{
				classes = {"formStacked"},
				text = "This zone type is only available on this map.",
			},
			gui.Button{
				classes = {"sizeM"},
				halign = "left",
				text = "Make Available to All Maps",
				click = function(element)
					keyword.mapid = nil
					UploadKeyword()
					element.parent:SetClass("collapsed", true)
				end,
			},
		}
	end

	--the keyword's icon.
	local iconEditor = gui.IconEditor{
		library = "ongoingEffects",
		bgcolor = keyword.display['bgcolor'] or "white",
		margin = 20,
		width = 64,
		height = 64,
		halign = "left",
		value = keyword.iconid,
		change = function(element)
			keyword.iconid = element.value
			UploadKeyword()
		end,
		create = function(element)
			element.selfStyle.hueshift = keyword.display['hueshift']
			element.selfStyle.saturation = keyword.display['saturation']
			element.selfStyle.brightness = keyword.display['brightness']
		end,
	}

	local iconColorPicker = gui.ColorPicker{
		value = keyword.display['bgcolor'] or "white",
		hmargin = 8,
		width = 24,
		height = 24,
		valign = 'center',

		confirm = function(element)
			iconEditor.selfStyle.bgcolor = element.value
			keyword.display['bgcolor'] = element.value
			UploadKeyword()
		end,

		change = function(element)
			iconEditor.selfStyle.bgcolor = element.value
		end,
	}

	children[#children+1] = gui.Panel{
		width = 'auto',
		height = 'auto',
		flow = 'horizontal',
		halign = 'left',
		iconEditor,
		iconColorPicker,
	}

	--keyword description.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Details:",
		},
		gui.Input{
			classes = {"formStacked"},
			text = keyword.description,
			multiline = true,
			textAlignment = "topLeft",
			height = 60,
			characterLimit = 600,
			change = function(element)
				keyword.description = element.text
				UploadKeyword()
			end,
		}
	}

	--keywords on this keyword's difficult terrain (e.g. Magic), which Ignore Difficult
	--Terrain modifiers can match. Only shown while the keyword is difficult terrain.
	local terrainKeywordsRow = gui.Panel{
		classes = {"formStackedRow", cond(keyword:try_get("difficultTerrain", false), nil, "collapsed")},
		gui.Label{
			classes = {"formStacked"},
			text = "Difficult Terrain Keywords:",
		},
		CharacterModifier.CreateKeywordSetEditor{
			get = function()
				return keyword:try_get("terrainKeywords")
			end,
			set = function(keywords)
				keyword.terrainKeywords = keywords
				UploadKeyword()
			end,
		},
	}

	--an area marked with this keyword is difficult terrain.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("difficultTerrain", false),
			text = "Difficult Terrain",
			change = function(element)
				keyword.difficultTerrain = element.value
				terrainKeywordsRow:SetClass("collapsed", not element.value)
				UploadKeyword()
			end,
		},
	}

	children[#children+1] = terrainKeywordsRow

	--an area marked with this keyword is fast terrain.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("fastTerrain", false),
			text = "Fast Terrain",
			change = function(element)
				keyword.fastTerrain = element.value
				UploadKeyword()
			end,
		},
	}

	--an area marked with this keyword is water.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("water", false),
			text = "Water",
			change = function(element)
				keyword.water = element.value
				UploadKeyword()
			end,
		},
	}

	--keywords on this keyword's concealment (e.g. Magic): Magic or Psionic makes
	--it supernatural. Only shown while the keyword grants concealment.
	local concealmentKeywordsRow = gui.Panel{
		classes = {"formStackedRow", cond(keyword:try_get("concealment", false), nil, "collapsed")},
		gui.Label{
			classes = {"formStacked"},
			text = "Concealment Keywords:",
		},
		CharacterModifier.CreateKeywordSetEditor{
			get = function()
				return keyword:try_get("concealmentKeywords")
			end,
			set = function(keywords)
				keyword.concealmentKeywords = keywords
				UploadKeyword()
			end,
		},
	}

	--an area marked with this keyword grants concealment.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("concealment", false),
			text = "Concealment",
			change = function(element)
				keyword.concealment = element.value
				concealmentKeywordsRow:SetClass("collapsed", not element.value)
				UploadKeyword()
			end,
		},
	}

	children[#children+1] = concealmentKeywordsRow

	--creatures in an area marked with this keyword are sheltered from the
	--sky (the "Exposed To Sky" symbol), e.g. under a tree canopy, and weather
	--stays off it (ZoneScripts.skyCoverCode).
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("coversSky", false),
			text = "Covers the Sky",
			change = function(element)
				keyword.coversSky = element.value
				UploadKeyword()
			end,
		},
	}

	--an area marked with this keyword can be climbed (like a climbable wall:
	--creatures in it may climb up to the ceiling of the floor). The second
	--checkbox restricts it to natural climbers (climb speed >= walk speed),
	--matching walls' "Climbable (Climbers Only)"; it only shows while
	--Climbable is checked.
	local climbersOnlyCheck
	climbersOnlyCheck = gui.Check{
		value = keyword:try_get("climbersOnly", false),
		text = "Climbers Only",
		hmargin = 24,
		change = function(element)
			keyword.climbersOnly = element.value
			UploadKeyword()
		end,
	}
	if keyword:try_get("climbable", false) ~= true then
		climbersOnlyCheck:SetClass("collapsed", true)
	end

	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("climbable", false),
			text = "Climbable",
			change = function(element)
				keyword.climbable = element.value
				climbersOnlyCheck:SetClass("collapsed", not element.value)
				UploadKeyword()
			end,
		},
		climbersOnlyCheck,
	}

	--Stepped Terrain: 1-square height changes at the edge of this area are
	--sharp steps rather than slopes, but only for forced movement.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("stepped", false),
			text = "Stepped Terrain",
			hover = gui.Tooltip("A 1-square rise or drop whose higher side is in this area is a sharp step, not a slope. A creature force moved into the step collides with it, and one force moved off it is carried out over the edge and falls, as at a cliff. Walking is unaffected. Solid blocks are always stepped."),
			change = function(element)
				keyword.stepped = element.value
				UploadKeyword()
			end,
		},
	}

	--How far up a zone painted with this keyword reaches, by default. Zone bands
	--are ground-relative (AuraInstance:GetGroundRelative), so this follows the
	--terrain: "Ground Only" covers a creature standing in the zone whether the
	--zone is on flat ground, in a pit, or up on a ledge, and excludes anything
	--flying over it. Only a DEFAULT -- it is stamped onto zones as they are
	--painted (MapMarkupPanel CreateZone), and each zone keeps its own height
	--afterwards, editable in the Edit Zone dialog. Changing it here does not
	--touch zones already on a map.
	local defaultHeightMode = "infinite"
	local storedDefaultHeight = keyword:try_get("defaultHeight")
	if storedDefaultHeight ~= nil then
		defaultHeightMode = cond(storedDefaultHeight <= 0, "ground", "amount")
	end

	--the amount box keeps a usable number even in the modes that hide it, so
	--switching to Set Amount never lands on a value the change handler rejects.
	--Its units caption collapses with it: "tiles above the ground" reads as a
	--claim about the mode when it is left hanging next to Unlimited/Ground Only.
	local defaultHeightUnits = gui.Label{
		classes = {"formStacked", "fgMuted", cond(defaultHeightMode ~= "amount", "collapsed")},
		text = "tiles above the ground",
	}

	local defaultHeightAmount
	defaultHeightAmount = gui.Input{
		classes = {"formStacked", cond(defaultHeightMode ~= "amount", "collapsed")},
		text = tostring(cond(storedDefaultHeight ~= nil and storedDefaultHeight >= 1, storedDefaultHeight, 2)),
		characterLimit = 3,
		change = function(element)
			local num = tonumber(element.text)
			if num == nil or num < 1 then
				element.text = tostring(math.max(1, keyword:try_get("defaultHeight", 2)))
			else
				keyword.defaultHeight = math.floor(num)
				UploadKeyword()
			end
		end,
	}

	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Default Height:",
		},
		gui.Dropdown{
			classes = {"formStacked"},
			idChosen = defaultHeightMode,
			options = {
				{id = "infinite", text = "Unlimited"},
				{id = "ground", text = "Ground Only"},
				{id = "amount", text = "Set Amount"},
			},
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == "infinite" then
					keyword.defaultHeight = nil
				elseif element.idChosen == "ground" then
					keyword.defaultHeight = 0
				else
					local num = tonumber(defaultHeightAmount.text)
					if num == nil or num < 1 then
						num = 2
						defaultHeightAmount.text = "2"
					end
					keyword.defaultHeight = math.floor(num)
				end
				defaultHeightAmount:SetClass("collapsed", element.idChosen ~= "amount")
				defaultHeightUnits:SetClass("collapsed", element.idChosen ~= "amount")
				UploadKeyword()
			end,
		},
		defaultHeightAmount,
		defaultHeightUnits,
	}

	--Whether zones painted with this keyword start visible to players. Scenery
	--the table can see anyway (water, difficult ground) stays checked; a type
	--that is a secret hazard is unchecked once here instead of per zone. Only a
	--DEFAULT stamped at paint time (MapMarkupPanel CreateZone) -- each zone owns
	--its flag afterward, in the Edit Zone dialog -- so changing it here never
	--touches zones already on a map. Visible is the default and stays off the
	--record, so keywords serialized before this field keep behaving as they did.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("defaultPlayerVisible", true),
			text = "New Zones Visible to Players",
			change = function(element)
				if element.value then
					keyword.defaultPlayerVisible = nil
				else
					keyword.defaultPlayerVisible = false
				end
				UploadKeyword()
			end,
		},
	}

	children[#children+1] = gui.Label{
		classes = {"formStacked", "fgMuted"},
		width = "94%",
		height = "auto",
		text = "Unchecked, zones you paint with this type start hidden from players. Each zone keeps its own setting afterward, in the Edit Zone dialog.",
	}

	--optional visual representation drawn on the map for zones of this type:
	--a floor-texture fill with an optional edge brush, or per-tile sprites.
	--Configured in its own dialog; the label summarizes what is set up.
	local appearanceSummary = gui.Label{
		classes = {"formStacked", "fgMuted"},
		text = DescribeAppearance(keyword),
	}
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Appearance:",
		},
		appearanceSummary,
		gui.Button{
			classes = {"sizeM"},
			halign = "left",
			text = "Edit Appearance...",
			click = function(element)
				ShowAppearanceDialog(keyword, UploadKeyword, function()
					if appearanceSummary ~= nil and appearanceSummary.valid then
						appearanceSummary.text = DescribeAppearance(keyword)
					end
				end)
			end,
		},
	}

	--optional Lua script: one instance runs on every client for each zone of
	--this type on the map, with a guaranteed exit routine when the zone goes
	--away. Edited in its own dialog; the label summarizes what is declared.
	local scriptSummary = gui.Label{
		classes = {"formStacked", "fgMuted"},
		text = ZoneScripts.Describe(keyword),
	}
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Script:",
		},
		scriptSummary,
		gui.Button{
			classes = {"sizeM"},
			halign = "left",
			text = "Edit Script...",
			click = function(element)
				ZoneScripts.ShowDialog(keyword, UploadKeyword, function()
					if scriptSummary ~= nil and scriptSummary.valid then
						scriptSummary.text = ZoneScripts.Describe(keyword)
					end
				end)
			end,
		},
	}

	--the area extends one tile outward: creatures adjacent to it count as
	--touching it for enter/start-of-turn triggers (the entry power roll fires
	--for them at the start of their turn, with a bane), but adjacent tiles do
	--not take the keyword's terrain rules, move damage, or modifiers.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("includeAdjacent", false),
			text = "Affects Adjacent Squares",
			tooltip = "The area extends one square outward. Creatures adjacent to the area count as touching it for enter and start-of-turn triggers - the entry power roll fires for them at the start of their turn, with a bane - but adjacent squares do not take the keyword's terrain rules, movement damage, or modifiers.",
			change = function(element)
				keyword.includeAdjacent = element.value
				UploadKeyword()
			end,
		},
	}

	--whether the Map Markup zone palette offers the "Dynamic Light" option for
	--this keyword (zones are dispelled where light sources reach).
	--Eligibility only: most keywords (Water, Difficult Terrain) have no use for
	--it, so the palette stays uncluttered unless a keyword opts in.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Check{
			value = keyword:try_get("dynamicLight", false),
			text = "Can Use Dynamic Light",
			tooltip = "Zones of this type can be set (in the map's Zone Types palette) to be dispelled by light sources (torches, lanterns, placed lights; the map's ambient light never dispels them) - e.g. Darkness that recedes around a carried torch. Unchecking hides the option and disables any configured threshold without deleting it.",
			change = function(element)
				keyword.dynamicLight = element.value
				UploadKeyword()
			end,
		},
	}

	--keywords this keyword dispels. Painting this keyword over a zone of a
	--dispelled keyword deletes the overlap (and a dispelled keyword cannot be
	--painted over this one); an aura carrying this keyword suppresses zones
	--of dispelled keywords beneath it until the aura moves on or expires.
	--The list and its add-dropdown live in a self-refreshing sub-panel.
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Dispels:",
		},
		gui.Panel{
			classes = {"formStacked"},
			flow = "vertical",
			height = "auto",

			create = function(element)
				element:FireEvent("refreshDispels")
			end,

			refreshDispels = function(element)
				local listPanel = element
				local liveTable = dmhub.GetTable(tableName) or {}
				local rows = {}
				local dispels = keyword:try_get("dispels", {})

				for i,dispelledId in ipairs(dispels) do
					local target = liveTable[dispelledId]
					local targetName = "(deleted keyword)"
					if target ~= nil and target.name ~= nil then
						targetName = target.name
					end

					local index = i
					rows[#rows+1] = gui.Panel{
						flow = "horizontal",
						width = "100%",
						height = "auto",
						vmargin = 2,
						gui.Label{
							fontSize = 18,
							width = "80%",
							height = "auto",
							halign = "left",
							valign = "center",
							text = targetName,
						},
						gui.DeleteItemButton{
							width = 16,
							height = 16,
							halign = "right",
							valign = "center",
							click = function()
								local items = keyword:try_get("dispels", {})
								table.remove(items, index)
								if #items == 0 then
									--nil-assignment removes the field from serialization.
									keyword.dispels = nil
								else
									keyword.dispels = items
								end
								UploadKeyword()
								listPanel:FireEvent("refreshDispels")
							end,
						},
					}
				end

				--keywords that can be added: everything except this keyword,
				--those already listed, and zone types scoped to another map.
				local have = {}
				for _,dispelledId in ipairs(dispels) do
					have[dispelledId] = true
				end

				local options = {}
				for k,other in unhidden_pairs(liveTable) do
					local mapid = other:try_get("mapid")
					if k ~= keyid and have[k] == nil and (mapid == nil or mapid == game.currentMapId) then
						options[#options+1] = { id = k, text = other.name }
					end
				end
				table.sort(options, function(a,b) return a.text < b.text end)

				if #options > 0 then
					table.insert(options, 1, { id = "none", text = "Add Keyword..." })
					rows[#rows+1] = gui.Dropdown{
						classes = {"formStacked"},
						vmargin = 2,
						idChosen = "none",
						options = options,
						change = function(dropdown)
							---@cast dropdown Dropdown
							if dropdown.idChosen == "none" then
								return
							end
							local items = keyword:get_or_add("dispels", {})
							items[#items+1] = dropdown.idChosen
							keyword.dispels = items
							UploadKeyword()
							listPanel:FireEvent("refreshDispels")
						end,
					}
				elseif #rows == 0 then
					rows[#rows+1] = gui.Label{
						classes = {"formStacked"},
						fontSize = 14,
						text = "No other keywords available.",
					}
				end

				listPanel.children = rows
			end,
		},
	}

	--damage dealt to creatures that move through an area with this keyword.
	--The amount/filter rows only show while a damage type is chosen.
	local moveDamageDetails
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Move Damage:",
		},
		gui.Dropdown{
			classes = {"formStacked"},
			idChosen = keyword:try_get("movedamage", "none"),
			options = table.append_arrays({{id = "none", text = "none"}}, map(rules.damageTypesAvailable, function(a) return {id = a, text = a} end)),
			change = function(element)
				---@cast element Dropdown
				keyword.movedamage = element.idChosen --[[@as string]]
				moveDamageDetails:SetClass("collapsed", element.idChosen == "none")
				UploadKeyword()
			end,
		},
	}

	moveDamageDetails = gui.Panel{
		classes = {"formStackedRow", cond(keyword:try_get("movedamage", "none") == "none", "collapsed")},
		gui.Label{
			classes = {"formStacked"},
			text = "Damage Per Tile:",
		},
		gui.Input{
			classes = {"formStacked"},
			text = tostring(keyword:try_get("damage", 0)),
			characterLimit = 4,
			change = function(element)
				local num = tonumber(element.text)
				if num == nil then
					element.text = tostring(keyword:try_get("damage", 0))
				else
					keyword.damage = num
					UploadKeyword()
				end
			end,
		},
		gui.Label{
			classes = {"formStacked"},
			text = "Applies To:",
		},
		gui.Dropdown{
			classes = {"formStacked"},
			idChosen = keyword:try_get("movementDamageFilter", "all"),
			options = {
				{id = "all", text = "All Movement"},
				{id = "nonshift", text = "Non-Shifting Movement"},
				{id = "forced", text = "Forced Movement Only"},
				{id = "willing", text = "Willing Movement Only"},
			},
			change = function(element)
				---@cast element Dropdown
				keyword.movementDamageFilter = element.idChosen --[[@as string]]
				UploadKeyword()
			end,
		},
	}
	children[#children+1] = moveDamageDetails

	--optional GoblinScript restricting who the keyword affects. Covers the whole
	--keyword, terrain rules included: the engine keeps a filtered aura out of the
	--per-tile rules lookup and decides it per creature instead (Aura.ApplyTo ->
	--AuraInstance:CreaturePassesFilterForToken).
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Affects Only:",
			hover = gui.Tooltip("Optional filter. When set, only creatures this GoblinScript returns true for are affected by the keyword at all - its terrain rules, movement damage, power roll and modifiers alike. Leave it empty to affect everyone."),
		},
		gui.GoblinScriptInput{
			classes = {"formStacked"},
			value = keyword:try_get("creatureFilter", ""),
			--plain text only: the widget's right-click menu otherwise offers the
			--level-tiered table form, which means nothing for an environmental
			--keyword (there is no level context) and would break the string merge
			--in ApplyToAura.
			displayTypes = "none",
			change = function(element)
				keyword.creatureFilter = element.value
				UploadKeyword()
			end,
			documentation = {
				help = "This GoblinScript determines which creatures this environmental keyword affects. It is evaluated for each creature in an area marked with the keyword, and none of the keyword takes hold unless it returns true - terrain rules, movement damage, power roll and modifiers alike. An empty script affects every creature.",
				output = "boolean",
				examples = {
					{
						script = 'not (Keywords has "Fire")',
						text = "Only creatures that are not themselves Fire creatures are affected -- a fire elemental wades through its own element unharmed.",
					},
					{
						script = 'OnGround',
						text = "Only creatures on the ground are affected; anything flying, burrowing, or climbing over the area is not.",
					},
				},
				subject = creature.helpSymbols,
				subjectDescription = "Creature in the area marked with this keyword.",
				symbols = {
					target = {
						name = "Target",
						type = "creature",
						desc = "The creature being tested. A synonym for 'Self' in this script.",
					},
					caster = {
						name = "Caster",
						type = "creature",
						desc = "The creature that created the area, when it came from an ability. Painted map zones have no caster.",
					},
					aura = {
						name = "Aura",
						type = "aura",
						desc = "The area applying this keyword.",
					},
				},
			},
		},
	}

	--optional power roll made against any creature that enters the area or
	--starts its turn there (shared editor section with the Aura dialog).
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		Aura.CreateSimplePowerRollEditor{
			obj = keyword,
			change = UploadKeyword,
		},
	}

	--optional flat effect (no roll) applied to any creature that enters the area
	--or starts its turn there. Uses the power table rule syntax; the preview
	--below dims anything the rules engine would not understand.
	local entryEffectPreview = gui.Label{
		classes = {"formStacked"},
		width = "100%",
		height = "auto",
		fontSize = 14,
		text = ActivatedAbilityDrawSteelCommandBehavior.FormatRuleValidation(keyword:try_get("entryEffectRule", "") or ""),
	}
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Effect on Enter:",
			hover = gui.Tooltip("Optional. A rule applied with no roll to any creature that enters the area or starts its turn there, written like a power table tier (e.g. 3 fire damage; burning (save ends)). Leave empty for none."),
		},
		gui.Input{
			classes = {"formStacked"},
			width = "100%",
			text = keyword:try_get("entryEffectRule", "") or "",
			placeholderText = "e.g. 3 fire damage; burning (save ends)",
			characterLimit = 200,
			edit = function(element)
				entryEffectPreview.text = ActivatedAbilityDrawSteelCommandBehavior.FormatRuleValidation(element.text)
			end,
			change = function(element)
				local text = trim(element.text)
				if text == "" then
					keyword.entryEffectRule = nil
				else
					keyword.entryEffectRule = text
				end
				entryEffectPreview.text = ActivatedAbilityDrawSteelCommandBehavior.FormatRuleValidation(text)
				UploadKeyword()
			end,
		},
		entryEffectPreview,
	}

	--optional end-of-round spread: at the end of each combat round, zones of
	--the chosen keyword that share an edge with a zone of this keyword become
	--this keyword (e.g. Burning Oil consuming neighbouring Flammable Oil).
	local spreadOptions = { { id = "none", text = "(None)" } }
	for k,other in unhidden_pairs(dmhub.GetTable(tableName) or {}) do
		local mapid = other:try_get("mapid")
		if k ~= keyid and (mapid == nil or mapid == game.currentMapId) then
			spreadOptions[#spreadOptions+1] = { id = k, text = other.name }
		end
	end
	table.sort(spreadOptions, function(a,b)
		if a.id == "none" or b.id == "none" then
			return a.id == "none" and b.id ~= "none"
		end
		return a.text < b.text
	end)
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Spreads at End of Round Into:",
			hover = gui.Tooltip("Optional. At the end of each combat round, every zone of the chosen type that shares an edge with a zone of this type (corners do not count) becomes this type, and creatures in it take this type's Effect on Enter. Spreads one zone per round."),
		},
		gui.Dropdown{
			classes = {"formStacked"},
			options = spreadOptions,
			idChosen = keyword:try_get("spreadsInto") or "none",
			hasSearch = true,
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == "none" or element.idChosen == nil then
					--nil-assignment removes the field from serialization.
					keyword.spreadsInto = nil
				else
					keyword.spreadsInto = element.idChosen --[[@as string]]
				end
				UploadKeyword()
			end,
		},
	}

	--optional object trigger: a zone of this keyword with an object carrying
	--the given object keyword in it becomes another keyword (e.g. a burning
	--Candelabra setting Flammable Oil alight).
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Changes When an Object With This Keyword Is In It:",
			hover = gui.Tooltip("Optional. An object keyword (e.g. burning). When a targetable object with that keyword is in a zone of this type, however it got there, the zone becomes the type chosen below and is revealed to players."),
		},
		gui.Input{
			classes = {"formStacked"},
			width = "100%",
			text = keyword:try_get("objectKeyword", "") or "",
			placeholderText = "e.g. burning",
			characterLimit = 64,
			change = function(element)
				local text = trim(element.text)
				if text == "" then
					keyword.objectKeyword = nil
				else
					keyword.objectKeyword = text
				end
				UploadKeyword()
			end,
		},
	}
	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "...and Becomes:",
		},
		gui.Dropdown{
			classes = {"formStacked"},
			options = spreadOptions,
			idChosen = keyword:try_get("objectKeywordBecomes") or "none",
			hasSearch = true,
			change = function(element)
				---@cast element Dropdown
				if element.idChosen == "none" or element.idChosen == nil then
					keyword.objectKeywordBecomes = nil
				else
					keyword.objectKeywordBecomes = element.idChosen --[[@as string]]
				end
				UploadKeyword()
			end,
		},
	}

	--Monster AI Directives: special instructions to the Monster AI for zones of
	--this type, one entry per directive, each limited to the creatures its
	--filter accepts. The list and its add-dropdown live in a self-refreshing
	--sub-panel, like Dispels.
	local directiveTypesById = {}
	for _,info in ipairs(EnvironmentalKeyword.aiDirectiveTypes) do
		directiveTypesById[info.id] = info
	end

	--Saves the edited list in the current format; a legacy aiDirectives
	--record is replaced the first time anything here changes.
	local function SaveAIDirectives(list)
		if #list == 0 then
			--nil-assignment removes the field from serialization.
			keyword.aiDirectiveList = nil
		else
			keyword.aiDirectiveList = list
		end
		keyword.aiDirectives = nil
		UploadKeyword()
	end

	children[#children+1] = gui.Panel{
		classes = {"formStackedRow"},
		gui.Label{
			classes = {"formStacked"},
			text = "Monster AI Directives:",
			hover = gui.Tooltip("Give the Monster AI special instructions for how to handle zones of this type. Each directive can be limited to some creatures with its filter."),
		},
		gui.Panel{
			classes = {"formStacked"},
			flow = "vertical",
			height = "auto",

			create = function(element)
				element:FireEvent("refreshDirectives")
			end,

			refreshDirectives = function(element)
				local listPanel = element
				local rows = {}

				for i,entry in ipairs(keyword:GetAIDirectives()) do
					local index = i
					local info = directiveTypesById[entry.directive]
					local name = info ~= nil and info.text or entry.directive
					rows[#rows+1] = gui.Panel{
						flow = "vertical",
						width = "100%",
						height = "auto",
						vmargin = 4,
						gui.Panel{
							flow = "horizontal",
							width = "100%",
							height = "auto",
							gui.Label{
								fontSize = 18,
								bold = true,
								width = "80%",
								height = "auto",
								halign = "left",
								valign = "center",
								text = name,
								hover = info ~= nil and gui.Tooltip(info.tooltip) or nil,
							},
							gui.DeleteItemButton{
								width = 16,
								height = 16,
								halign = "right",
								valign = "center",
								click = function()
									local list = keyword:GetAIDirectives()
									table.remove(list, index)
									SaveAIDirectives(list)
									listPanel:FireEvent("refreshDirectives")
								end,
							},
						},
						gui.Panel{
							classes = {"formPanel"},
							gui.Label{
								classes = {"formLabel"},
								--formLabel's fixed width clips this caption under the input.
								width = "auto",
								minWidth = 0,
								rmargin = 8,
								text = "Applies To:",
							},
							gui.GoblinScriptInput{
								value = entry.filter or "",
								change = function(input)
									local value = trim(input.value or "")
									local list = keyword:GetAIDirectives()
									if list[index] ~= nil then
										list[index].filter = cond(value == "", nil, value)
										SaveAIDirectives(list)
									end
								end,
								documentation = {
									help = info ~= nil and info.filterHelp or "Which creatures this directive applies to. Leave it empty for every creature the Monster AI controls.",
									output = "boolean",
									subject = creature.helpSymbols,
									subjectDescription = "The creature the Monster AI is controlling",
									examples = {
										{
											script = 'Name is "Angulotl Daybringer"',
											text = "Only the Angulotl Daybringer.",
										},
										{
											script = 'Leader and Keywords has "Angulotl"',
											text = "Only an angulotl leader.",
										},
									},
								},
							},
						},
					}
				end

				local options = {{id = "none", text = "Add Monster AI Directive..."}}
				for _,info in ipairs(EnvironmentalKeyword.aiDirectiveTypes) do
					options[#options+1] = {id = info.id, text = info.text}
				end
				rows[#rows+1] = gui.Dropdown{
					classes = {"formStacked"},
					vmargin = 2,
					idChosen = "none",
					options = options,
					change = function(dropdown)
						---@cast dropdown Dropdown
						if dropdown.idChosen == "none" or dropdown.idChosen == nil then
							return
						end
						local list = keyword:GetAIDirectives()
						list[#list+1] = {directive = dropdown.idChosen --[[@as string]]}
						SaveAIDirectives(list)
						listPanel:FireEvent("refreshDirectives")
					end,
				}

				listPanel.children = rows
			end,
		},
	}

	--list of modifiers that this keyword applies to affected creatures.
	children[#children+1] = gui.Panel{
		width = 800,
		height = "auto",
		halign = "left",
		styles = {
			{
				selectors = {"namePanel"},
				collapsed = 1,
			},
			{
				selectors = {"sourcePanel"},
				collapsed = 1,
			},
			{
				selectors = {"descriptionPanel"},
				collapsed = 1,
			},
		},

		keyword:EditorPanel{
			noscroll = true,
			modifierRefreshed = function(element)
				UploadKeyword()
			end,
		},
	}

	--map-wide features: modifiers granted to every creature on a map that has a
	--zone of this keyword (e.g. a trap's Allied Awareness ability). The feature
	--object is created on first edit so untouched keywords stay lean.
	if keyword:try_get("mapFeature") == nil then
		keyword.mapFeature = CharacterFeature.Create{
			name = keyword.name,
			source = "Environmental Keyword",
		}
	end
	children[#children+1] = gui.Label{
		classes = {"formStacked"},
		width = "auto",
		height = "auto",
		fontSize = 18,
		bold = true,
		text = "Map-Wide Features",
		hover = gui.Tooltip("Granted to every creature on a map that has at least one zone of this type, not just creatures inside it. Use each modifier's filter to pick who gets it (e.g. not Hero). Heroes and other player-controlled creatures only count zones that players can see."),
	}
	children[#children+1] = gui.Panel{
		width = 800,
		height = "auto",
		halign = "left",
		styles = {
			{
				selectors = {"namePanel"},
				collapsed = 1,
			},
			{
				selectors = {"sourcePanel"},
				collapsed = 1,
			},
			{
				selectors = {"descriptionPanel"},
				collapsed = 1,
			},
		},

		keyword.mapFeature:EditorPanel{
			noscroll = true,
			modifierRefreshed = function(element)
				UploadKeyword()
			end,
		},
	}

	keywordPanel.children = children
end

--- @param options nil|{width: number|string, height: number|string} Optional size overrides (the compendium default is 1200 x 90%).
function EnvironmentalKeyword.CreateEditor(options)
	options = options or {}
	local keywordPanel
	keywordPanel = gui.Panel{
		data = {
			SetData = function(tableName, keyid)
				SetData(tableName, keywordPanel, keyid)
			end,
			keyid = "",
			keywordjson = "",
		},
		destroy = function(element)
			local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}

			--if the keyword changed, then upload it.
			if element.data.keyid ~= "" and dmhub.ToJson(dataTable[element.data.keyid]) ~= element.data.keywordjson then
				UploadKeywordWithId(element.data.keyid)
			end
		end,
		vscroll = true,
		width = options.width or 1200,
		height = options.height or "90%",
		halign = "left",
		flow = "vertical",
		pad = 20,
		borderBox = true,
	}

	return keywordPanel
end

--- Opens the keyword editor in a modal dialog: the same editor the compendium
--- shows, framed for use outside the compendium (the Map Markup panel's Zone
--- Types interface uses this for its settings cog). Changes save as they are
--- made; Close just dismisses.
--- @param keyid string Id of the keyword in the environmentalKeywords table.
function EnvironmentalKeyword.ShowEditDialog(keyid)
	local keywordPanel = EnvironmentalKeyword.CreateEditor{
		width = "100%",
		height = "100%-110",
	}

	local dialogPanel = gui.Panel{
		id = "EnvironmentalKeywordDialog",
		classes = {"framedPanel"},
		styles = ThemeEngine.GetStyles(),
		width = 900,
		height = "90%",
		pad = 16,
		borderBox = true,
		flow = "vertical",
		halign = "center",
		valign = "center",

		captureEscape = true,
		escapePriority = EscapePriority.EXIT_MODAL_DIALOG,
		escape = function(element)
			gui.CloseModal()
		end,

		gui.Label{
			classes = {"dialogTitle"},
			text = "Edit Zone Type",
		},

		keywordPanel,

		gui.Button{
			classes = {"sizeM"},
			text = "Close",
			halign = "center",
			valign = "bottom",
			vmargin = 8,
			click = function(element)
				gui.CloseModal()
			end,
		},
	}

	--attach the dialog before populating it: if SetData ever errors, the
	--panel must not be left orphaned.
	gui.ShowModal(dialogPanel)

	keywordPanel.data.SetData(EnvironmentalKeyword.tableName, keyid)
end

--- @param contentPanel Panel
local ShowEnvironmentalKeywordsPanel = function(contentPanel)
	local keywordPanel = EnvironmentalKeyword.CreateEditor()
	local SetData = keywordPanel.data.SetData

	local listItems = {}

	local itemsListPanel
	itemsListPanel = gui.Panel{
		classes = {'list-panel'},
		vscroll = true,
		monitorAssets = true,
		refreshAssets = function(element)
			local children = {}
			local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
			local newListItems = {}

			for k,item in pairs(dataTable) do
				--map-scoped zone types stay out of the compendium until promoted.
				if item:try_get("mapid") == nil then
					newListItems[k] = listItems[k] or Compendium.CreateListItem{
						select = element.aliveTime > 0.2,
						tableName = EnvironmentalKeyword.tableName,
						key = k,
						click = function()
							SetData(EnvironmentalKeyword.tableName, k)
						end,
					}

					newListItems[k].text = item.name

					children[#children+1] = newListItems[k]
				end
			end

			table.sort(children, function(a,b) return a.text < b.text end)

			listItems = newListItems
			itemsListPanel.children = children
		end,
	}

	itemsListPanel:FireEvent('refreshAssets')

	local leftPanel = gui.Panel{
		selfStyle = {
			flow = 'vertical',
			height = '100%',
			width = 'auto',
		},

		itemsListPanel,
		Compendium.AddButton{
			click = function(element)
				dmhub.SetAndUploadTableItem(EnvironmentalKeyword.tableName, EnvironmentalKeyword.CreateNew())
			end,
		}
	}

	contentPanel.children = {leftPanel, keywordPanel}
end

Compendium.Register{
	section = "Rules",
	text = "Environmental Keywords",
	contentType = EnvironmentalKeyword.tableName,
	click = function(contentPanel)
		ShowEnvironmentalKeywordsPanel(contentPanel)
	end,
}

dmhub.RegisterEventHandler("refreshTables", function()
	local byName = {}
	local dataTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	for k,v in unhidden_pairs(dataTable) do
		byName[string.lower(v.name)] = v
	end
	EnvironmentalKeyword.keywordsByName = byName
end)

--------------------------------------------------------------------------------
--Per-square GoblinScript symbols on Loc.
--
--Abilities with targetType "emptyspace"/"anyspace" evaluate their targetFilter
--once per candidate destination square, with the square bound to the "target"
--symbol as a Loc (see ActivatedAbility:TargetLocPassesFilterPredicate). These
--symbols let such filters interrogate the map zones covering a square, e.g. a
--teleport restricted to areas of darkness:
--
--  targetFilter: 'target.Environment has "Darkness"'
--
--Aura membership for a bare square mirrors how a standing size-1 creature on
--the square would be tested by the engine (AuraManager.GetAurasAtLoc +
--Aura.ApplyTo): the aura index is footprint-based (keyed by x/y/floor with
--altitude stripped), and an aura carrying a finite vertical band
--[altitude, altitude + height] only applies when the square's ground altitude
--falls inside the band. A standing size-1 creature occupies exactly its
--ground altitude, so the creature band-overlap test reduces to a point test
--at ground level. Creature-relative aura filters (friends/enemies/applyto)
--are NOT applied: there is no creature standing on the square to test.
--------------------------------------------------------------------------------

--True if the aura instance's vertical band overlaps the vertical span
--[spanBottom, spanTop] (inclusive). groundAltitude is the ground a
--ground-relative band is measured from. Mirrors the engine's
--Aura.ApplyToIgnoringCreatureFilter overlap test. nil height means unlimited
--height (the engine skips the vertical test entirely in that case too).
--- @param auraInstance any
--- @param groundAltitude number
--- @param spanBottom number
--- @param spanTop number
--- @return boolean
local function AuraBandOverlapsSpan(auraInstance, groundAltitude, spanBottom, spanTop)
	local height = auraInstance:GetHeight()
	if height == nil then
		return true
	end

	local base = auraInstance:GetAltitude() or 0

	--A ground-relative aura (markup zones) measures its band from the ground
	--under each tile, so GetAltitude() is an offset above the square's ground
	--rather than an absolute floor-relative altitude. Own pcall: aura instances
	--that predate the method (or do not implement the interface) must fall back
	--to the absolute reading rather than drop out of the Environment entirely.
	local groundRelative = false
	pcall(function() groundRelative = auraInstance:GetGroundRelative() == true end)
	if groundRelative then
		base = groundAltitude + base
	end

	return spanBottom <= base + height and spanTop >= base
end

--Aura.LocOnlyAdjacent is a newer engine method (includeAdjacent auras); on an
--older engine build the member read raises. Probe once and fall back to
--"never adjacent-only", which matches such builds: they never build adjacent
--extensions either.
local g_hasLocOnlyAdjacent = nil
local function AuraLocOnlyAdjacent(aura, engineLoc)
	if g_hasLocOnlyAdjacent == nil then
		local ok, result = pcall(function() return aura:LocOnlyAdjacent(engineLoc) end)
		g_hasLocOnlyAdjacent = ok
		return ok and result == true
	end

	if g_hasLocOnlyAdjacent then
		return aura:LocOnlyAdjacent(engineLoc) == true
	end

	return false
end

EnvironmentalKeyword.AuraLocOnlyAdjacent = AuraLocOnlyAdjacent

--Returns the (Lua) AuraInstances covering a single square. engineLoc is an
--engine Loc userdata. By default each aura is band-tested at the square's
--ground altitude (what a size-1 creature standing there would occupy; used by
--square targeting). Pass span to test a creature's actual vertical extent
--instead: span.bottom/span.top (inclusive altitudes) and optionally
--span.ground, the ground a ground-relative band is measured from (defaults to
--the square's own ground).
--- @param engineLoc Loc
--- @param span? {bottom: number, top: number, ground?: number}
--- @return table[]
local function AuraInstancesCoveringSquare(engineLoc, span)
	local result = {}

	--normalize the query the way the engine does for tokens: the aura index
	--is keyed by x/y/floor with tiny-size and altitude stripped.
	local queryLoc = engineLoc.xyfloorOnly
	local auras = game.GetAurasAtLoc(queryLoc)
	if auras == nil then
		return result
	end

	local refAltitude = engineLoc.withGroundAltitude.altitude
	local groundAltitude, spanBottom, spanTop = refAltitude, refAltitude, refAltitude
	if span ~= nil then
		groundAltitude = span.ground or refAltitude
		spanBottom = span.bottom
		spanTop = span.top
	end

	for _,aura in ipairs(auras) do
		local instance = aura.auraInstance
		--squares on an aura's adjacent extension (includeAdjacent) are next to
		--the area, not covered by it, so they are not part of its Environment.
		if instance ~= nil and not AuraLocOnlyAdjacent(aura, queryLoc) then
			--tolerate aura instances that do not implement the AuraInstance
			--interface: skip them rather than erroring the whole filter.
			local ok, covers = pcall(AuraBandOverlapsSpan, instance, groundAltitude, spanBottom, spanTop)
			if ok and covers then
				result[#result+1] = instance
			end
		end
	end

	return result
end

GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "Environment",
	type = "set",
	desc = "The names of the Environmental Keywords of the map zones covering this location. Mirrors the creature symbol of the same name: zone display names do not matter; the underlying keyword's name is what appears in the set.",
	seealso = {"Concealment"},
	examples = {"target.Environment has \"Darkness\""},
	calculate = function(c)
		local result = {}
		local engineLoc = rawget(c, "_tmp_loc")
		if engineLoc == nil then
			return StringSet.new{ strings = result }
		end

		--Map-markup zone auras carry the id of the Environmental Keyword they
		--were built from (see MapMarkup BuildZoneAuraInstance); resolve each
		--id to the keyword's live name, the same way the creature-side
		--"Environment" symbol in MCDMCreature.lua does. A deleted or
		--unresolvable keyword contributes nothing; multiple zones of the same
		--keyword contribute its name once.
		local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
		local seenIds = {}
		local seenNames = {}
		for _,instance in ipairs(AuraInstancesCoveringSquare(engineLoc)) do
			local auraDef = instance:try_get("aura")
			local keywordid = nil
			if auraDef ~= nil then
				keywordid = auraDef:try_get("environmentalKeywordId")
			end
			if keywordid ~= nil and seenIds[keywordid] == nil then
				seenIds[keywordid] = true
				local keyword = keywordsTable[keywordid]
				if keyword ~= nil and (not keyword:try_get("hidden", false)) then
					local name = keyword.name
					if name ~= nil and seenNames[string.lower(name)] == nil then
						seenNames[string.lower(name)] = true
						result[#result+1] = name
					end
				end
			end
		end

		return StringSet.new{ strings = result }
	end,
}

GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "Concealment",
	type = "boolean",
	desc = "True if a creature standing at this location would have concealment from the terrain: tiles flagged as granting concealment, or a concealment area (a marked zone or aura) covering the location.",
	seealso = {"Environment"},
	examples = {"target.Concealment"},
	calculate = function(c)
		local engineLoc = rawget(c, "_tmp_loc")
		if engineLoc == nil then
			return false
		end

		--Tile rules: tile art flagged with concealment. The engine also merges
		--"apply to all" auras (markup zones) into this result, matching the
		--tile-rules half of the engine's token hasConcealment check.
		local rules = dmhub.GetTileRulesAtLoc(engineLoc)
		if rules ~= nil and rules.concealment then
			return true
		end

		--Auras: any concealment aura covering the square, band-tested at
		--ground altitude (catches auras that are not "apply to all" and so
		--are absent from the merged tile rules). Per-creature applyto
		--filters are not evaluated for a bare square.
		for _,instance in ipairs(AuraInstancesCoveringSquare(engineLoc)) do
			local ok, concealed = pcall(function() return instance:GetConcealment() end)
			if ok and concealed then
				return true
			end
		end

		return false
	end,
}

EnvironmentalKeyword.AuraInstancesCoveringSquare = AuraInstancesCoveringSquare

--- Returns the keyword ids (environmentalKeywords keys) of the map zones
--- covering any square the token occupies or any square 8-adjacent to one, as a
--- set {keywordid = true}. A zone only counts when its vertical band overlaps
--- the token's own vertical extent, so a creature flying above a ground-only
--- zone is not at or next to it (zones with unlimited height still count).
--- @param token CharacterToken
--- @return table<string, boolean>
function EnvironmentalKeyword.KeywordIdsAtOrAdjacentToToken(token)
	local result = {}
	if token == nil or not token.valid then
		return result
	end

	local tokenLoc = token.loc
	if tokenLoc == nil then
		return result
	end

	--The token's vertical extent, as the engine's Aura.ApplyTo reads it
	--(altitudeBottom .. altitudeTop).
	local tokenBottom = tokenLoc.altitude
	local tokenTop = tokenBottom + (token.tileSize or 1) - 1

	--Squares the token stands on measure a ground-relative band from the
	--HIGHEST ground under the token (engine Aura.BandBaseForToken), so a
	--creature straddling a ledge counts as on the ledge. Neighbouring squares
	--measure from their own ground, where the zone actually lies.
	local occupiedKeys = {}
	local tokenGround = nil
	local locsOccupying = token.locsOccupying or {}
	for _,occupied in ipairs(locsOccupying) do
		occupiedKeys[string.format("%d,%d,%d", occupied.x, occupied.y, occupied.floor or 0)] = true
		local ground = occupied.withGroundAltitude.altitude
		if tokenGround == nil or ground > tokenGround then
			tokenGround = ground
		end
	end

	local seenSquares = {}
	for _,occupied in ipairs(locsOccupying) do
		for dy = -1,1 do
			for dx = -1,1 do
				local loc = occupied:dir(dx, dy)
				local key = string.format("%d,%d,%d", loc.x, loc.y, loc.floor or 0)
				if seenSquares[key] == nil then
					seenSquares[key] = true
					local span = { bottom = tokenBottom, top = tokenTop }
					if occupiedKeys[key] then
						span.ground = tokenGround
					end
					for _,instance in ipairs(AuraInstancesCoveringSquare(loc, span)) do
						local auraDef = instance:try_get("aura")
						local keywordid = auraDef ~= nil and auraDef:try_get("environmentalKeywordId") or nil
						if keywordid ~= nil then
							result[keywordid] = true
						end
					end
				end
			end
		end
	end
	return result
end

--- End-of-round zone spread (EnvironmentalKeyword.spreadsInto), e.g. fire in a
--- Burning Oil patch consuming every Flammable Oil patch that shares an edge
--- with it. Converts those whole zone records into the spreading keyword
--- (revealed to players), then hits each creature standing in a converted zone
--- with the spreading keyword's entryEffectRule, exactly as entering it would.
--- Every conversion is decided from a snapshot taken before any write, so the
--- spread advances one zone per round rather than chaining across the map.
--- Runs once per round end on the elected host (see the round watcher
--- below), which is the client that sees hidden tokens. Covers every floor of
--- the current map.
function EnvironmentalKeyword.SpreadZonesAtEndOfRound()
	local map = game.currentMap
	if map == nil or rawget(_G, "ActivatedAbilityTransformZoneBehavior") == nil then
		return
	end

	--spreading keyword id -> id of the keyword it consumes.
	local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	local spreads = {}
	for k,keyword in unhidden_pairs(keywordsTable) do
		local into = keyword:try_get("spreadsInto")
		if type(into) == "string" and into ~= "" and into ~= k and keywordsTable[into] ~= nil then
			spreads[k] = into
		end
	end
	if next(spreads) == nil then
		return
	end

	local function SquareKey(x, y)
		return string.format("%d,%d", x, y)
	end

	--4-adjacency only: a zone touching the spreading squares at a corner does
	--not catch. An overlapping square counts as touching.
	local function RecordTouchesSquares(record, squares)
		for _,l in ipairs(record.locs or {}) do
			if type(l) == "table" and l.x ~= nil and l.y ~= nil then
				local x = math.floor(l.x)
				local y = math.floor(l.y)
				if squares[SquareKey(x, y)] or squares[SquareKey(x+1, y)] or squares[SquareKey(x-1, y)]
					or squares[SquareKey(x, y+1)] or squares[SquareKey(x, y-1)] then
					return true
				end
			end
		end
		return false
	end

	--the snapshot: which records convert into which keyword. Adjacency only
	--counts within one floor.
	local conversions = {}   --"from|to" -> {fromKeyword, toKeyword, zoneids}
	local zoneFloors = {}    --zoneid -> floor
	for _,floor in ipairs(map.floors or {}) do
		local zones = nil
		pcall(function()
			zones = floor.markupZones
		end)
		if zones ~= nil then
			local spreadSquares = {}   --spreading keyword id -> set of "x,y"
			for _,record in pairs(zones) do
				if type(record) == "table" and record.category == nil and spreads[record.keyword] ~= nil then
					local squares = spreadSquares[record.keyword] or {}
					spreadSquares[record.keyword] = squares
					for _,l in ipairs(record.locs or {}) do
						if type(l) == "table" and l.x ~= nil and l.y ~= nil then
							squares[SquareKey(math.floor(l.x), math.floor(l.y))] = true
						end
					end
				end
			end

			for zoneid,record in pairs(zones) do
				if type(record) == "table" and record.category == nil and record.keyword ~= nil then
					for spreadingId,squares in pairs(spreadSquares) do
						if spreads[spreadingId] == record.keyword and RecordTouchesSquares(record, squares) then
							local key = record.keyword .. "|" .. spreadingId
							local entry = conversions[key]
							if entry == nil then
								entry = { fromKeyword = record.keyword, toKeyword = spreadingId, zoneids = {} }
								conversions[key] = entry
							end
							entry.zoneids[#entry.zoneids+1] = zoneid
							zoneFloors[zoneid] = floor
							break
						end
					end
				end
			end
		end
	end

	if next(conversions) == nil then
		return
	end

	--write the conversions, then note which zones actually changed (the
	--rewrite skips a record whose keyword changed under us) and so need their
	--entry effect applied.
	local converted = {}   --zoneid -> new keyword id
	local anyConverted = false
	for _,entry in pairs(conversions) do
		ActivatedAbilityTransformZoneBehavior.RewriteZoneRecords(entry.zoneids, entry.fromKeyword, entry.toKeyword, true)
		local rule = trim(keywordsTable[entry.toKeyword]:try_get("entryEffectRule", "") or "")
		for _,zoneid in ipairs(entry.zoneids) do
			local stored = zoneFloors[zoneid].markupZones[zoneid]
			if rule ~= "" and stored ~= nil and stored.keyword == entry.toKeyword then
				converted[zoneid] = entry.toKeyword
				anyConverted = true
			end
		end
	end

	if not anyConverted then
		return
	end

	--The engine rebuilds zone auras from the records a frame or so after the
	--write; the entry effect must come from the REBUILT aura (it carries the
	--new keyword's rule, filter and height band), so wait for it.
	local function AuraRebuilt(zoneid, keywordid)
		local floor = zoneFloors[zoneid]
		if floor.floorIndex == nil or floor.floorIndex < 0 then
			--a floor that is not currently shown builds no zone auras at all.
			return true
		end
		local stored = floor.markupZones[zoneid]
		local first = stored ~= nil and stored.locs ~= nil and stored.locs[1] or nil
		if first == nil or first.x == nil or first.y == nil then
			return true
		end
		local loc = core.Loc{ x = math.floor(first.x), y = math.floor(first.y), floorIndex = floor.floorIndex }
		for _,aura in ipairs(game.GetAurasAtLoc(loc) or {}) do
			local instance = aura.auraInstance
			if instance ~= nil and instance:try_get("guid") == zoneid then
				local auraDef = instance:try_get("aura")
				return auraDef ~= nil and auraDef:try_get("environmentalKeywordId") == keywordid
			end
		end
		return false
	end

	dmhub.Coroutine(function()
		local deadline = dmhub.Time() + 5
		while true do
			if mod.unloaded then
				return
			end
			local ready = true
			for zoneid,keywordid in pairs(converted) do
				local okCheck, rebuilt = pcall(AuraRebuilt, zoneid, keywordid)
				if okCheck and not rebuilt then
					ready = false
					break
				end
			end
			if ready then
				break
			end
			if dmhub.Time() >= deadline then
				print("ZONESPREAD:: zone auras not rebuilt after 5s; applying entry effects to what is there")
				break
			end
			coroutine.yield(0.1)
		end

		--each creature takes the effect once, however many converted squares
		--or zones it stands in. Adjacent-only contact is excluded, as on entry.
		local tokens = dmhub.allTokensIncludingObjects or dmhub.allTokens or {}
		for _,tok in ipairs(tokens) do
			if tok.valid and tok.properties ~= nil then
				local ok, err = pcall(function()
					for _,auraInfo in ipairs(tok.properties:GetAurasAffecting(tok) or {}) do
						local instance = auraInfo.auraInstance
						local keywordid = instance ~= nil and converted[instance:try_get("guid") or ""] or nil
						local auraDef = keywordid ~= nil and instance:try_get("aura") or nil
						if auraDef ~= nil and auraDef:try_get("environmentalKeywordId") == keywordid then
							local trigger = auraDef:GetSimpleEntryEffectTrigger()
							if trigger ~= nil then
								instance:FireTriggeredAbility(trigger.ability, tok.properties, tok)
							end
							return
						end
					end
				end)
				if not ok then
					print("ZONESPREAD:: entry effect failed:", tostring(err))
				end
			end
		end
	end)
end

--Round watcher for the zone spread. Every client polls the initiative round;
--only the elected host (LiveEncounter.IsElectedMapHost: Director or player host
--on this map, the same election encounter scripts use) acts. The last round
--handled is kept per map in a shared document with the combat's queue guid, so
--combats on two maps stay apart and the spread fires once per round boundary
--even across a host handover or a reload, and the client that advanced the
--round never runs it itself.
local g_zoneSpreadDocId = "zoneSpreadRounds"

function EnvironmentalKeyword.ZoneSpreadRoundTick()
	local q = dmhub.initiativeQueue
	if q == nil or q.hidden then
		return
	end
	--MCDMEncounter loads after this file; resolve at call time.
	local electedHost = rawget(rawget(_G, "LiveEncounter") or {}, "IsElectedMapHost")
	if electedHost == nil or not electedHost() then
		return
	end

	local mapid = game.currentMapId
	local queueGuid = tostring(q:try_get("guid"))
	local round = q.round or 0
	local doc = mod:GetDocumentSnapshot(g_zoneSpreadDocId)
	local seen = type(doc.data.maps) == "table" and doc.data.maps[mapid] or {}
	local seenGuid = seen.queueGuid
	local seenRound = seen.round
	if seenGuid == queueGuid and seenRound == round then
		return
	end

	--a new combat (or first sight of this one) only records the round: no
	--round has ended that we know of. A round that went backwards (a turn
	--revert restoring a checkpoint) is re-recorded so it can fire again.
	local fire = seenGuid == queueGuid and type(seenRound) == "number" and round > seenRound

	--watermark first, so an error in the spread cannot refire it every tick.
	doc:BeginChange()
	if type(doc.data.maps) ~= "table" then
		doc.data.maps = {}
	end
	doc.data.maps[mapid] = { queueGuid = queueGuid, round = round }
	doc:CompleteChange("Zone spread round", { undoable = false })

	if fire then
		EnvironmentalKeyword.SpreadZonesAtEndOfRound()
	end
end

--- Object-triggered zone changes (EnvironmentalKeyword.objectKeyword /
--- objectKeywordBecomes), e.g. a burning Candelabra thrown, dragged or pushed
--- into Flammable Oil turning the whole patch into Burning Oil. Polled rather
--- than hooked because nothing reports an object's moves to Lua. Runs on the
--- elected host, in or out of combat; converting a record is idempotent
--- (RewriteZoneRecords skips a record that already changed). Only Targetable
--- objects count: they are the ones with tokens.
function EnvironmentalKeyword.ObjectKeywordZoneTick()
	if game.currentMap == nil or rawget(_G, "ActivatedAbilityTransformZoneBehavior") == nil then
		return
	end

	--zone keyword id -> {objectKeyword (lower case), into}
	local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	local rules = nil
	for k,keyword in unhidden_pairs(keywordsTable) do
		local objectKeyword = trim(keyword:try_get("objectKeyword", "") or "")
		local into = keyword:try_get("objectKeywordBecomes")
		if objectKeyword ~= "" and type(into) == "string" and into ~= k and keywordsTable[into] ~= nil then
			rules = rules or {}
			rules[k] = { objectKeyword = string.lower(objectKeyword), into = into }
		end
	end
	if rules == nil then
		return
	end

	local electedHost = rawget(rawget(_G, "LiveEncounter") or {}, "IsElectedMapHost")
	if electedHost == nil or not electedHost() then
		return
	end

	local conversions = {}   --"from|to" -> {fromKeyword, toKeyword, zoneids, seen}
	for _,tok in ipairs(dmhub.allTokensIncludingObjects or {}) do
		if tok.valid and tok.isObject then
			local component = tok.objectComponent
			local levelObject = component ~= nil and component.levelObject or nil
			local objectKeywords = levelObject ~= nil and levelObject.keywords or nil
			if objectKeywords ~= nil then
				local lowered = {}
				for kw,_ in pairs(objectKeywords) do
					lowered[string.lower(kw)] = true
				end
				for _,loc in ipairs(tok.locsOccupying or {}) do
					for _,instance in ipairs(AuraInstancesCoveringSquare(loc)) do
						local auraDef = instance:try_get("aura")
						local fromId = auraDef ~= nil and auraDef:try_get("environmentalKeywordId") or nil
						local rule = fromId ~= nil and rules[fromId] or nil
						local zoneid = instance:try_get("guid")
						if rule ~= nil and zoneid ~= nil and lowered[rule.objectKeyword] then
							local key = fromId .. "|" .. rule.into
							local entry = conversions[key]
							if entry == nil then
								entry = { fromKeyword = fromId, toKeyword = rule.into, zoneids = {}, seen = {} }
								conversions[key] = entry
							end
							if not entry.seen[zoneid] then
								entry.seen[zoneid] = true
								entry.zoneids[#entry.zoneids+1] = zoneid
							end
						end
					end
				end
			end
		end
	end

	for _,entry in pairs(conversions) do
		ActivatedAbilityTransformZoneBehavior.RewriteZoneRecords(entry.zoneids, entry.fromKeyword, entry.toKeyword, true)
	end
end

--0.7s heartbeat, like the encounter-script driver. The Schedule chain never
--overlaps itself and stops on hot reload via mod.unloaded.
local function ScheduleZoneSpreadWatcher()
	dmhub.Schedule(0.7, function()
		if mod.unloaded then
			return
		end
		local ok, err = pcall(EnvironmentalKeyword.ZoneSpreadRoundTick)
		if not ok then
			print("ZONESPREAD:: round watcher failed:", tostring(err))
		end
		ok, err = pcall(EnvironmentalKeyword.ObjectKeywordZoneTick)
		if not ok then
			print("ZONESPREAD:: object keyword watcher failed:", tostring(err))
		end
		ScheduleZoneSpreadWatcher()
	end)
end
ScheduleZoneSpreadWatcher()

creature.RegisterSymbol {
	symbol = "adjacentenvironment",
	lookup = function(c)
		local result = {}
		local token = dmhub.LookupToken(c)
		if token == nil then
			return StringSet.new{ strings = result }
		end

		local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
		local seenNames = {}
		for keywordid,_ in pairs(EnvironmentalKeyword.KeywordIdsAtOrAdjacentToToken(token)) do
			local keyword = keywordsTable[keywordid]
			if keyword ~= nil and (not keyword:try_get("hidden", false)) then
				local name = keyword.name
				if name ~= nil and seenNames[string.lower(name)] == nil then
					seenNames[string.lower(name)] = true
					result[#result+1] = name
				end
			end
		end

		return StringSet.new{ strings = result }
	end,
	help = {
		name = "Adjacent Environment",
		type = "set",
		desc = "The names of the Environmental Keywords of the map zones the creature is inside or adjacent to (any of the 8 surrounding squares). Use it for things a creature can do next to a zone, like deactivating a trap.",
		seealso = {"Environment"},
		examples = {"AdjacentEnvironment has \"Flammable Oil\""},
	},
}

--True if something is overhead: a roof's art or an upper storey over any square
--the token occupies, or its floor's ceiling setting. Decided per square by the
--engine, so a token in a courtyard beside a roofed building is under open sky.
--- @param token CharacterToken
--- @return boolean
local function TokenFloorHasCeiling(token)
	if game.currentMap == nil or token.loc == nil then
		return true
	end
	return token.coveredOverhead == true
end

--True if a zone over the squares the token occupies shelters it from the sky:
--its keyword has coversSky, its band overlaps the token's vertical extent, and
--its creature filter (e.g. "Size <= 4" on a tree canopy) admits the token.
--- @param token CharacterToken
--- @return boolean
local function TokenUnderSkyCover(token)
	local tokenLoc = token.loc
	if tokenLoc == nil then
		return false
	end

	local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
	local tokenBottom = tokenLoc.altitude
	local tokenTop = tokenBottom + (token.tileSize or 1) - 1
	local locsOccupying = token.locsOccupying or {}

	--measure ground-relative bands from the highest ground under the token,
	--as the engine's Aura.BandBaseForToken does.
	local tokenGround = nil
	for _,occupied in ipairs(locsOccupying) do
		local ground = occupied.withGroundAltitude.altitude
		if tokenGround == nil or ground > tokenGround then
			tokenGround = ground
		end
	end

	for _,occupied in ipairs(locsOccupying) do
		local span = { bottom = tokenBottom, top = tokenTop, ground = tokenGround }
		for _,instance in ipairs(AuraInstancesCoveringSquare(occupied, span)) do
			local auraDef = instance:try_get("aura")
			local keywordid = auraDef ~= nil and auraDef:try_get("environmentalKeywordId") or nil
			local keyword = keywordid ~= nil and keywordsTable[keywordid] or nil
			if keyword ~= nil and keyword:try_get("coversSky", false) then
				local passes = true
				pcall(function() passes = instance:CreaturePassesFilterForToken(token) ~= false end)
				if passes then
					return true
				end
			end
		end
	end
	return false
end

creature.RegisterSymbol {
	symbol = "exposedtosky",
	lookup = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil or not token.valid then
			return false
		end
		if TokenFloorHasCeiling(token) then
			return false
		end
		return not TokenUnderSkyCover(token)
	end,
	help = {
		name = "Exposed To Sky",
		type = "boolean",
		desc = "True if nothing is between the creature and the sky: no roof or upper floor is over the squares it occupies, its floor's Ceiling setting doesn't cover it, and it is not in a map zone whose type covers the sky, such as a Tree Canopy.",
		seealso = {"Environment"},
		examples = {"Exposed To Sky"},
	},
}

--------------------------------------------------------------------------------
-- Map-wide features.
--
-- A keyword's mapFeature holds modifiers granted to every creature on a map
-- that has at least one zone of the keyword, wherever the creature stands (a
-- trap's "Allied Awareness" torch, a "Deactivate" maneuver). Each modifier's
-- own filter picks who gets it. A player-controlled creature only counts zones
-- visible to players, so concealed traps stay secret from the heroes.
--------------------------------------------------------------------------------

--cache of the keywords present on the current map, rebuilt when the map or
--any zone record changes. anyZone = some zone exists; visibleZone = some zone
--of that keyword is visible to players.
local g_mapKeywordCache = { mapid = nil, seq = nil, keywords = {} }

local function KeywordsOnCurrentMap()
	local mapid = game.currentMapId
	local seq = dmhub.markupZonesSeq
	if g_mapKeywordCache.mapid == mapid and g_mapKeywordCache.seq == seq then
		return g_mapKeywordCache.keywords
	end

	local keywords = {}
	local map = game.currentMap
	if map ~= nil then
		for _,floor in ipairs(map.floors) do
			for _,record in pairs(floor.markupZones or {}) do
				if record.category == nil and record.keyword ~= nil and #(record.locs or {}) > 0 then
					local entry = keywords[record.keyword]
					if entry == nil then
						entry = { anyZone = true, visibleZone = false }
						keywords[record.keyword] = entry
					end
					if record.playerVisible ~= false then
						entry.visibleZone = true
					end
				end
			end
		end
	end

	g_mapKeywordCache = { mapid = mapid, seq = seq, keywords = keywords }
	return keywords
end

creature.RegisterFeatureCalculation{
	id = "environmentalKeywordMapFeatures",
	FillFeatures = function(c, result)
		local present = KeywordsOnCurrentMap()
		if next(present) == nil then
			return
		end

		--only creatures actually standing on this map get map features.
		local token = dmhub.LookupToken(c)
		if token == nil or not token.valid then
			return
		end

		local playerSide = token.playerControlled
		local keywordsTable = dmhub.GetTable(EnvironmentalKeyword.tableName) or {}
		for keywordid,info in pairs(present) do
			if info.visibleZone or not playerSide then
				local keyword = keywordsTable[keywordid]
				if keyword ~= nil and (not keyword:try_get("hidden", false)) then
					local feature = keyword:try_get("mapFeature")
					if feature ~= nil and #feature.modifiers > 0 then
						result[#result+1] = feature
					end
				end
			end
		end
	end,
}

--------------------------------------------------------------------------------
-- AdjacentToWater: Water Weird support.
--
-- A location is "adjacent to water" when the square itself or any square
-- within 1 of it is a body of water (tile rules flagged as water; the engine
-- merges apply-to-all water markup zones into those rules), OR when a creature
-- that counts as a water elemental occupies the square or an adjacent square.
--
-- "Water elemental" rule as implemented: the creature's keywords include
-- "Elemental" AND the creature has a swim speed. This deliberately covers the
-- Water Wolves (keywords Water Wolf + Elemental, swim 6/8) while excluding
-- elementals with no affinity for water (a fire elemental has no swim speed).
-- Dead or dying creatures do not count as bodies of water.
--
-- The casting creature itself never counts as the qualifying elemental: the
-- Water Weird rule says "any OTHER water elemental", and while a teleport
-- filtered on this symbol is being targeted the caster's own token is still
-- standing on the map, so without an exclusion every square within 2 of the
-- caster would qualify. ActivatedAbility:TargetLocPassesFilterPredicate stamps
-- the caster's token id onto the symbolized Loc as _tmp_casterid; the Loc
-- field honors that here. The creature-side field excludes its own token.
--------------------------------------------------------------------------------

local function IsWaterElementalToken(tok, excludeCharid)
	if tok == nil or not tok.valid then
		return false
	end
	if excludeCharid ~= nil and tok.charid == excludeCharid then
		return false
	end

	local props = tok.properties
	if props == nil then
		return false
	end

	--a dead or dying elemental is not a body of water. pcall guards: token
	--properties are not guaranteed to bind as a full creature type, and
	--reading a missing method on a game-typed instance raises.
	local dead = false
	pcall(function() dead = props:IsDeadOrDying() end)
	if dead then
		return false
	end

	local isElemental = false
	pcall(function()
		for keyword,_ in pairs(props:Keywords() or {}) do
			if string.lower(keyword) == "elemental" then
				isElemental = true
				break
			end
		end
	end)
	if not isElemental then
		return false
	end

	local canSwim = false
	pcall(function() canSwim = props:CanSwim() end)
	return canSwim
end

--True if engineLoc itself, or any square within radius 1 of it, is water
--terrain or holds a water elemental (other than excludeCharid's token).
local function LocTouchesWater(engineLoc, excludeCharid)
	local locs = { engineLoc }
	for _,adj in ipairs(engineLoc:LocsInRadius(1) or {}) do
		locs[#locs+1] = adj
	end

	for _,loc in ipairs(locs) do
		--GetTileRulesAtLoc returns nil off-map / where there is no terrain.
		local rules = dmhub.GetTileRulesAtLoc(loc)
		if rules ~= nil and rules.water then
			return true
		end

		for _,tok in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
			if IsWaterElementalToken(tok, excludeCharid) then
				return true
			end
		end
	end

	return false
end

GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "AdjacentToWater",
	type = "boolean",
	desc = "True if this location is, or is within 1 square of, a body of water (water terrain or a water markup zone), or is within 1 square of a water elemental creature. A creature casting an ability filtered on this never counts itself as the water elemental.",
	seealso = {"Environment", "Concealment"},
	examples = {"target.AdjacentToWater"},
	calculate = function(c)
		local engineLoc = rawget(c, "_tmp_loc")
		if engineLoc == nil then
			return false
		end

		return LocTouchesWater(engineLoc, rawget(c, "_tmp_casterid"))
	end,
}

--Cordewln's Shadow Stalk ("a space in the shadow of a creature or object"):
--read as a square adjacent to a creature or object token other than the
--caster. Map objects that are not tokens and walls do not count.
GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "AdjacentToCreatureOrObject",
	type = "boolean",
	desc = "True if a creature or object token other than the caster occupies a square adjacent to this location.",
	seealso = {"Environment", "Concealment"},
	examples = {"target.AdjacentToCreatureOrObject"},
	calculate = function(c)
		local engineLoc = rawget(c, "_tmp_loc")
		if engineLoc == nil then
			return false
		end
		local casterid = rawget(c, "_tmp_casterid")
		for _,loc in ipairs(engineLoc:LocsInRadius(1) or {}) do
			if not (loc.x == engineLoc.x and loc.y == engineLoc.y) then
				for _,tok in ipairs(dmhub.GetTokensAtLoc(loc) or {}) do
					if tok.valid and tok.charid ~= casterid then
						return true
					end
				end
			end
		end
		return false
	end,
}

--Creature-side twin used for the caster gate ("the wolf can enter an ADJACENT
--body of water"): true when the creature's own square touches water by the
--same rule, never counting the creature's own token as the water elemental.
GameSystem.RegisterGoblinScriptField{
	name = "AdjacentToWater",
	type = "boolean",
	desc = "True if this creature is in or adjacent to a body of water (water terrain or a water markup zone), or adjacent to another water elemental creature. The creature's own token never counts as the water elemental.",
	seealso = {"Keywords"},
	examples = {"self.AdjacentToWater"},
	calculate = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil or token.loc == nil then
			return false
		end

		return LocTouchesWater(token.loc, token.charid)
	end,
}

--------------------------------------------------------------------------------
-- OnWaterSpace: "starts their turn in a space containing water" (e.g. the
-- Essence of Tides' Water Glide). Unlike AdjacentToWater it looks only at the
-- squares the creature itself occupies -- never neighbours, never other
-- creatures -- and any one square of a large creature's footprint is enough.
--
-- Water is whatever the tile rules call water: water tile art, the map's deep
-- water level, and apply-to-all auras flagged water (markup water zones and
-- ability or creature auras carrying the Water environmental keyword). The
-- Lua tile-rules bridge passes no altitude and no creature, so a creature
-- flying over water still counts, and an aura with its own creature filter
-- does not.
--------------------------------------------------------------------------------
GameSystem.RegisterGoblinScriptField{
	name = "OnWaterSpace",
	type = "boolean",
	desc = "True if any square this creature occupies contains water (water terrain, deep map water, a water markup zone, or an aura with the Water keyword). Adjacent squares and nearby water elementals do not count; see AdjacentToWater for that.",
	seealso = {"AdjacentToWater", "InWater"},
	examples = {"self.OnWaterSpace"},
	calculate = function(c)
		local token = dmhub.LookupToken(c)
		if token == nil or not token.valid or token.loc == nil then
			return false
		end

		local locs = token.locsOccupying
		if locs == nil or #locs == 0 then
			locs = { token.loc }
		end

		for _,loc in ipairs(locs) do
			--GetTileRulesAtLoc returns nil off-map / where there is no terrain.
			local rules = dmhub.GetTileRulesAtLoc(loc)
			if rules ~= nil and rules.water then
				return true
			end

			--Image maps have no terrain tiles, so the tile rules above are nil
			--everywhere and never merge in water auras. Ask the auras directly.
			for _,instance in ipairs(AuraInstancesCoveringSquare(loc)) do
				local ok, water = pcall(function() return instance:GetWater() end)
				if ok and water then
					return true
				end
			end
		end

		return false
	end,
}

--------------------------------------------------------------------------------
-- WaterSpace: true when a square is water. Water from the caster's own aura
-- doesn't count, so a nixie can't teleport into its own pool.
--------------------------------------------------------------------------------
GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "WaterSpace",
	type = "boolean",
	desc = "True if this location contains water (water terrain, deep map water, a water markup zone, or an aura with the Water keyword). Water from an aura owned by the creature using the ability does not count.",
	seealso = {"AdjacentToWater", "Environment"},
	examples = {"target.WaterSpace"},
	calculate = function(symbolLoc)
		local engineLoc = rawget(symbolLoc, "_tmp_loc")
		if engineLoc == nil then
			return false
		end
		local casterid = rawget(symbolLoc, "_tmp_casterid")

		--Look at each aura first, so water from the caster's own aura can be left out.
		local ownWaterAura = false
		for _,instance in ipairs(AuraInstancesCoveringSquare(engineLoc)) do
			local ok, water = pcall(function() return instance:GetWater() end)
			if ok and water then
				if casterid ~= nil and instance:try_get("casterid") == casterid then
					ownWaterAura = true
				else
					return true
				end
			end
		end

		--GetTileRulesAtLoc returns nil off-map / where there is no terrain.
		local rules = dmhub.GetTileRulesAtLoc(engineLoc)
		return rules ~= nil and rules.water == true and not ownWaterAura
	end,
}

--The name of an aura placed on the map (an aura instance), or nil if it has none.
local function AuraInstanceName(instance)
	local auraDef = instance:try_get("aura")
	return auraDef ~= nil and auraDef:try_get("name") or nil
end

--------------------------------------------------------------------------------
-- Which auras cover a square, and who controls them. Same names as the
-- creature symbols, so formulas read the same for creatures and squares.
--------------------------------------------------------------------------------
GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "Auras Affecting",
	type = "set",
	desc = "The names of the auras covering this location.",
	seealso = {"AurasCaster", "Environment"},
	examples = {"target.AurasAffecting has \"Seafoam Pool\""},
	calculate = function(symbolLoc)
		local result = {}
		local engineLoc = rawget(symbolLoc, "_tmp_loc")
		if engineLoc ~= nil then
			for _,instance in ipairs(AuraInstancesCoveringSquare(engineLoc)) do
				local name = AuraInstanceName(instance)
				if name ~= nil then
					result[#result+1] = name
				end
			end
		end
		return StringSet.new{ strings = result }
	end,
}

GameSystem.RegisterGoblinScriptField{
	target = Loc,
	name = "AurasCaster",
	type = "function",
	desc = "Given the name of an aura covering this location, returns the creature controlling it. Nothing if no aura of that name covers the location, or if it has no controlling creature (map zones).",
	seealso = {"Auras Affecting"},
	examples = {"target.AurasCaster(\"Seafoam Pool\")"},
	calculate = function(symbolLoc)
		return function(auraname)
			local engineLoc = rawget(symbolLoc, "_tmp_loc")
			if engineLoc == nil or type(auraname) ~= "string" then
				return nil
			end
			auraname = string.lower(auraname)
			for _,instance in ipairs(AuraInstancesCoveringSquare(engineLoc)) do
				local name = AuraInstanceName(instance)
				local casterid = instance:try_get("casterid")
				if name ~= nil and casterid ~= nil and string.lower(name) == auraname then
					local casterToken = dmhub.GetTokenById(casterid)
					if casterToken ~= nil then
						return casterToken.properties
					end
				end
			end
			return nil
		end
	end,
}
