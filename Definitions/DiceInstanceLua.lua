---@meta

--- A live handle to a single die instance, passed to a dice set's custom script as `die`. Use it to inspect the die's state (phase, motion, current face) and to apply sticky appearance overrides (hue, color, alpha, or any shader property). Physics is read-only. The handle is valid only while die.alive is true; once the die is destroyed or its script is replaced, alive becomes false and the script's loop should exit.
--- @class DiceInstanceLua
--- @field guid string The per-die unique id, or an empty string before the roll is finalized.
--- @field numFaces number The number of faces on this die (e.g. 6, 20).
--- @field maxFace number The highest face value on this die.
--- @field category string The roll category this die belongs to (e.g. 'default', 'slashing').
--- @field alive boolean True while this handle is bound to a live die running the current script. The main loop should run `while die.alive do ... end`.
--- @field state string The die's lifecycle phase: 'waiting' (preview, not yet rolled), 'rolling' (tumbling), 'result' (landed, showing its face), or 'exiting' (fading out post-roll).
--- @field rolling boolean True iff state == 'rolling'.
--- @field settled boolean True iff state == 'result' (the die has landed on its face).
--- @field preview boolean True iff state == 'waiting' (a preview die that has not been rolled).
--- @field time number Seconds since this die appeared.
--- @field timeRemaining number Seconds remaining in the roll's replay, or -1 if not replaying.
--- @field face number The current up-most face value of the die. Meaningful once it has nearly landed; it jitters while tumbling.
--- @field faceError number How far the die is from cleanly resting on a face: 0 (exactly on a face) to 1. High while tumbling.
--- @field isMax boolean True iff the current top face equals the die's maximum face (a natural max / crit).
--- @field speed number The die's linear speed (magnitude of its velocity), low-pass smoothed so it does not spike down on every impact -- use this to drive effects. Works while rolling on the rolling client and during replay on other clients. See rawSpeed for the unsmoothed value.
--- @field rawSpeed number The die's instantaneous (unsmoothed) linear speed. Spikes sharply on impacts; use 'speed' for a stable value to drive effects, or this if you specifically want to detect impacts.
--- @field spin number The die's angular speed in radians/second.
--- @field velocity Vector3 The die's velocity vector.
--- @field position Vector3 The die's position in the dice playfield.
--- @field height number The die's height above the playfield floor (its y coordinate).
--- @field hue number Hue shift applied to the die's surface tint, 0..1 (wraps). Sticky: it stays until changed. On dice with a surface-override material that exposes a hue knob (e.g. MatCap's _MatcapHueShift) the shift is applied there too, since the override -- not the base tint -- is what is visible.
--- @field saturation number Saturation multiplier on the die's surface tint (1 = unchanged). Sticky.
--- @field brightness number Brightness (value) multiplier on the die's surface tint (1 = unchanged). Sticky.
--- @field alpha number Die-wide opacity multiplier, 0..1 (1 = fully opaque). Sticky.
--- @field color Color Sets the die's main surface color directly (the _SurfaceTint shader property). Sticky.
--- @field halo boolean Turns this die's glowing outline/halo on or off. Sticky. Overrides the dice set's authored Halo 'enabled' setting.
--- @field haloColor Color Sets the color of this die's outline/halo (HDR). Sticky. Setting it also turns the halo on unless die.halo was explicitly set false.
--- @field haloRadius number Thickness of this die's outline/halo in die-local units (0 = none). Sticky. Setting it > 0 also turns the halo on unless die.halo was explicitly set false.
--- @field haloSoftness number Softness of this die's outline/halo outer edge, 0 (crisp) to 1 (soft glow). Sticky.
--- @field haloIntensity number HDR brightness multiplier of this die's outline/halo (higher = glows brighter). Sticky.
--- @field rayBurstColor Color Sets the colour of this die's landing ray burst (HDR), overriding the dice set's Ray Burst colour. Set it before or as the die lands (e.g. once the result is known). Needs the set's Ray Burst turned on. Sticky.
--- @field coreHeat number Sets how hot this die's Inner Core burns (0 to 2: brightness and colour, deep red when cool, gold when hot), overriding the dice set's Inner Core heat. Set it every frame to animate it, e.g. hotter while the die tumbles. Needs the set's Inner Core turned on and a glass surface material. Sticky.
--- @field billboard boolean Turns this die's inner billboard glow on or off. Sticky. Overrides the dice set's authored Billboard 'enabled' setting.
--- @field billboardColor Color Sets the center color of this die's billboard glow gradient (HDR); in image mode it tints the image. Sticky. Setting it also turns the billboard on unless die.billboard was explicitly set false.
--- @field billboardColorOuter Color Sets the outer/edge color of this die's billboard glow gradient (HDR). Gradient mode only. Sticky.
--- @field billboardSize number Size of this die's billboard glow as a fraction of the die's bounding-box size (1 = die-sized, 0 = none). Sticky. Setting it > 0 also turns the billboard on unless die.billboard was explicitly set false.
--- @field billboardFalloff number Falloff exponent of this die's billboard glow gradient (higher = tighter core). Gradient mode only. Sticky.
--- @field billboardIntensity number HDR brightness multiplier of this die's billboard glow (higher = glows brighter). Sticky.
--- @field billboardRotation number Rotation of this die's billboard glow in degrees about the view axis (useful to spin an image as the die rolls). Sticky.
--- @field trailRate number Multiplier on how many trail sprites this die emits (1 = the set's authored rate, 0 = none; sprites already out live on). Covers both sprite layers and the haze. Needs the set's Trail Sprites turned on. Sticky.
--- @field trailSize number Multiplier on the size of the trail sprites this die emits from now on (1 = the set's authored size). Needs the set's Trail Sprites turned on. Sticky.
--- @field trailFrom {x: number, y: number, z: number}|nil Where this die's trail sprites are born: a direction in the die's own space (a table {x=, y=, z=}; it turns with the die). When set, sprites are born on the die's surface within trailFromAngle of that direction, on the side facing the viewer, and drawn in front of the die, instead of round its centre and behind it. The set's Spread is not used then. nil (or a zero vector) goes back to the set's behaviour. Needs the set's Trail Sprites turned on. Sticky.
--- @field trailFromAngle number How far round the die from trailFrom its trail sprites can be born, in degrees: 0 = one spot, 90 = that whole half of the die, 180 = anywhere. Default 90. Sticky.
--- @field material DiceMaterialHandleLua Handle for reading/setting any shader property on the die's base material. Sticky writes.
--- @field surface DiceMaterialHandleLua Handle for reading/setting any shader property on the die's surface-override material (the MatCap/PBR overlay). Has no visible effect when the set has no surface override.
DiceInstanceLua = {}

--- Splits this die's outline/halo into two colours along a line across the die, or pass nil to go back to one colour. Sticky; call it again to move the line. args fields: axis (table {x=, y=, z=}, required -- a direction in the die's own space; it turns with the die), color (Color, required -- the colour on the far side of the line from axis; die.haloColor stays the colour on the axis side), offset (number, default 0 -- where the line sits: the dot product of a direction from the die's centre with axis, -1..1, so 0 halves the die), wobble (number, default 0 -- how far the line waves), wobbleScale (number, default 1.7 -- how tight the waves are), drift (number, default 0 -- how fast the waves move), softness (number, default 0.05 -- how wide the blend between the colours is). The line is computed exactly like the Dice of Duality surface's split, so passing that material's _SplitWobble / _SplitWobbleScale / _SplitDrift and the same axis and offset makes the two line up.
--- @param args table|nil
--- @return nil
function DiceInstanceLua:SetHaloSplit(args) end

--- Flings a one-shot ring of trail sprites outward from the die along the ground, slowing to a stop -- e.g. cinders or frost on landing. Uses the dice set's Trail Sprites look (glow, twinkle, fade). Call it once (e.g. on landing), not every frame. args fields: count (number, default 16), speed (number, default 1.5 -- die diameters per second), shape (string, default 'spark' -- a Trail Sprites shape: 'petal', 'star4', 'star5', 'spark', 'glint', 'ember', 'cinder', 'bubble'), color / color2 (Color, default white -- each sprite is a random mix of the two; color2 defaults to color), size (number, default 0.06 -- in die diameters), lifetime (number, default 0.8 -- seconds).
--- @param args table
--- @return nil
function DiceInstanceLua:TrailBurst(args) end

--- Leaves a mark on the table where the die is: 'scorch' (a blast of light, then charred ground whose cracks glow and cool) or 'frost' (a flash, then frost creeping out with ice cracks and crystal spikes, then melting). It spreads out from the die, holds, then fades; it stays put if the die moves and goes when the die does. Calling it again restarts it. args fields: style (string, default 'scorch' -- 'scorch' or 'frost'), color (Color -- the glow colour; default orange for scorch, pale blue for frost), size (number, default 4 -- the mark's width in die diameters), duration (number, default 3.5 -- seconds from start to gone).
--- @param args table
--- @return nil
function DiceInstanceLua:GroundMark(args) end

--- Removes all sticky overrides set by the script, reverting the die to its authored appearance.
function DiceInstanceLua:ClearOverrides() end

--- Spawns a named library effect on this die and returns a handle for tweaking it (DiceEffectHandleLua), or nil if the effect name does not resolve. The effect names are the same ones shown in the Dice Studio particle picker. args fields: id (string, required -- the effect name; 'name' is also accepted), scale (number, default 1), speed (number, default 1, particle simulation-speed multiplier), hue (number 0..1, default 0), brightness (number, default 1), tint (Color, default white), rotate (number degrees about X, default 0), attach (boolean, default true -- the effect follows the die; false leaves it at the die's current spot), layer (string, default 'above' -- 'below' renders the effect beneath the dice instead), trail (boolean, default false -- leave the emitted particles behind in the playfield as the die moves, instead of having them travel with it). Call it once (e.g. guarded on a state change), NOT every frame, or you will spawn an effect per frame.
--- @param args table
--- @return DiceEffectHandleLua|nil
function DiceInstanceLua:PlayEffect(args) end
