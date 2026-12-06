---@meta

--- @class WebSceneRecordingLua
--- @field changeCount number The number of changes recorded so far.
WebSceneRecordingLua = {}

--- Records, as of this frame, every map object that appeared, changed or went away since the last call (with its particles). frame is the caller's frame number, stored with each change. Returns the number of changes, or -1 when the recorded map is no longer the current map or the recording is finished.
--- @param frame number
--- @return number
function WebSceneRecordingLua:Update(frame) end

--- Records the look (portrait, frame, popout, size) of each of these creatures that is on the current map and not recorded yet. Returns how many were added.
--- @param charids string[]
--- @return integer
function WebSceneRecordingLua:AddTokens(charids) end

--- Every image the scene uses so far, as {key, id, w, h, px} the way Finish lists them (px present when a smaller web copy would do), so their copies can be uploaded while recording. An image's px can still grow until Finish.
--- @return {key: string, id: string, w: integer, h: integer, px: nil|integer}[]
function WebSceneRecordingLua:Images() end

--- Ends the recording and writes the scene (format dmhub-scene with changes and looks, see web-map-renderer/src/scene.ts) to a temporary file. Returns {file, bytes, images}, where images lists every image the scene uses as {key, id, w, h, px} (px present when a smaller web copy would do), or nil when the recording was already finished.
--- @return nil|{file: string, bytes: integer, images: {key: string, id: string, w: integer, h: integer, px: nil|integer}[]}
function WebSceneRecordingLua:Finish() end
