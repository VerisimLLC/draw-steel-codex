---@meta

--- @class SoundEventInstanceLua
--- @field eventVolume number (Read-only) The volume the sound event computed for this play: the event's volume x args.volume x any localVolume/controlledVolume multiplier x the mix-group sliders. Separate from volume, which is an extra multiplier Lua can set.
--- @field volume number
--- @field playing boolean
--- @field mixGroupId any
--- @field solo boolean
--- @field loop boolean Whether this instance starts its clip again each time it reaches the end, until stopped. asset:Play() starts with it off; scene sounds (SceneElements.lua) turn it on for a looping clip.
--- @field pitch number
--- @field delay number
--- @field time number
--- @field duration number (Read-only) The clip's length in seconds, or 0 while the clip is still loading.
--- @field args any
SoundEventInstanceLua = {}

--- SetStopAfter
--- @param duration? number
function SoundEventInstanceLua:SetStopAfter(duration) end

--- Stop
function SoundEventInstanceLua:Stop() end

--- Starts the sound silent and fades it up to full over the given seconds (an equal-power fade). The fade starts when the clip actually begins playing, so a clip that is still loading does not use it up.
--- @param seconds number
function SoundEventInstanceLua:FadeIn(seconds) end

--- Fades the sound to silence over the given seconds (an equal-power fade), then stops it. Stop() is the same with a 2 second fade.
--- @param seconds number
function SoundEventInstanceLua:FadeOut(seconds) end
