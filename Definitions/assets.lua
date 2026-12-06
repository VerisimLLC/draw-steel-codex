---@meta

--- Provides access to the cloud asset library, including monsters, tilesheets, images, audio, objects, and other game assets.
--- @class assets
--- @field coreAssetsDownloaded boolean True if core assets have been downloaded.
--- @field artists table<string, ArtistLua> Gets a table of all artists, keyed by artist ID.
--- @field devOnlyBuiltinImagesList table Gets a list of built-in UI icon images. Dev-only diagnostic property.
--- @field monstersRoot MonsterNodeLua Gets the root node of the monster tree hierarchy.
--- @field monsters table<string, MonsterAssetLua> Gets a table of all monster assets, keyed by monster ID.
--- @field monsterFolders table<string, MonsterFolderLua> Gets a table of all monster folders, keyed by folder ID.
--- @field allObjects table<string, ObjectNodeLua> Gets a table of all object nodes, keyed by object ID.
--- @field themes table<string, LuaSheetTheme> Gets a table of all sheet themes, keyed by theme ID.
--- @field brushes table<string, BrushAssetLua> Gets a table of all brush assets, keyed by brush GUID.
--- @field shopItems table<string, ShopItemLua> Gets a table of all shop items, keyed by item ID.
--- @field biomes table<string, BiomeAssetLua> Gets a table of all biome assets, keyed by biome ID.
--- @field tilesheets table<string, TilesheetAssetLua> Gets a table of all non-hidden tilesheet assets, keyed by tilesheet ID.
--- @field floors table<string, TilesheetAssetLua> Gets a table of floor tilesheets (building layer), keyed by tilesheet ID.
--- @field walls table<string, WallAssetLua> Gets a table of all non-hidden wall assets, keyed by wall ID.
--- @field weatherEffects table<string, WeatherEffectLua> Gets a table of all non-hidden weather effect assets, keyed by effect ID.
--- @field imagesTable table<string, ImageAssetLua> Gets a table of all non-hidden image assets, keyed by image ID.
--- @field imagesByTypeTable table<string, table<string, ImageAssetLua>> Gets images grouped by type, as a table of tables keyed by image type string.
--- @field imageLibrariesTable table<string, ImageLibraryAssetLua> Gets a table of all image library assets, keyed by library GUID.
--- @field emojiTable table<string, EmojiAssetLua> Gets a table of all emoji assets, keyed by emoji ID. Hidden emojis are excluded unless showdeleted setting is on.
--- @field imageAtlasTable table<string, ImageAtlasAssetLua> Gets a table of all image atlas assets, keyed by atlas ID. Hidden atlases are excluded unless showdeleted setting is on.
--- @field audioTable table<string, AudioAssetLua> Gets a table of all audio assets, keyed by audio ID.
--- @field pdfDocumentsTable table<string, PDFDocumentAssetLua> Gets a table of all PDF document assets, keyed by document ID.
--- @field clipboardTable table<string, ClipboardItem> Gets a table of all clipboard items, keyed by clipboard item ID.
--- @field clipboardFoldersTable table<string, ClipboardFolderLua> Gets a table of all clipboard folders, keyed by folder ID.
--- @field audioFoldersTable table<string, AudioFolderLua> Gets a table of non-hidden audio folders, keyed by folder ID.
--- @field audioFoldersTableIncludingDeleted table<string, AudioFolderLua> Gets a table of all audio folders including deleted ones, keyed by folder ID.
--- @field documentFoldersTable table<string, DocumentFolderLua> Gets a table of non-hidden document folders, keyed by folder ID.
--- @field objectComponentOptions table Gets a list of available object component options for use in menus.
--- @field allAssets table<string, GameAssetLua> Gets a table of all assets across all types, keyed by asset GUID.
assets = {}

--- Gets a monster node by its ID, or nil if not found.
--- @param id string
--- @return MonsterNodeLua
function assets:GetMonsterNode(id) end

--- Creates and uploads a new artist entry with the given ID.
--- @param id? string The artist ID; a new id is generated when nil.
function assets:AddAndUploadArtist(id) end

--- Searches the built-in phosphor icon set by filename substring (case-insensitive), returning up to maxResults icon ids of the form "phosphor/<name>.png" in sorted order. Only the name index is consulted -- no icon textures are loaded. Pass an empty filter to page from the start of the set.
--- @param filter string Substring to match against icon filenames; empty matches all.
--- @param maxResults number Maximum number of ids to return.
--- @return string[]
function assets:GetPhosphorIcons(filter, maxResults) end

--- Creates and uploads a new monster folder from the given table arguments.
--- @param tableArgs table The folder properties.
function assets:UploadNewMonsterFolder(tableArgs) end

--- Creates and uploads a new clipboard folder from the given table arguments.
--- @param tableArgs table The folder properties.
function assets:UploadNewClipboardFolder(tableArgs) end

--- Creates and uploads a new audio folder from the given table arguments.
--- @param tableArgs table The folder properties.
function assets:UploadNewAudioFolder(tableArgs) end

--- Gets an object node by its ID, or nil if not found.
--- @param id string The object ID.
--- @return nil|ObjectNodeLua
function assets:GetObjectNode(id) end

--- Gets a list of object nodes matching the given keyword.
--- @param keyword string The keyword to search for.
--- @return ObjectNodeLua[]
function assets:GetObjectsWithKeyword(keyword) end

--- Creates and uploads a new object folder from the given table arguments.
--- @param tableArgs table The folder properties.
function assets:UploadNewObjectFolder(tableArgs) end

--- Creates and uploads a new object from a Lua table and returns its GUID.
--- @param args table The object properties.
--- @return string
function assets:UploadNewObject(args) end

--- Creates a new brush asset with default settings and returns it.
--- @return BrushAssetLua
function assets:CreateBrush() end

--- Creates a local shop item. The item is not valid until uploaded.
--- @return ShopItemLua
function assets.CreateLocalShopItem() end

--- Creates and uploads a new image library, returning its GUID.
--- @param options nil|table Optional settings including name, docsourceid, and images.
--- @return string
function assets:CreateNewImageLibrary(options) end

--- Finds an emoji asset by its ID or name, optionally filtering by emoji type. Returns nil if not found.
--- @param name string The emoji ID or display name.
--- @param emojiType nil|string The emoji type filter, or nil for any type.
--- @return nil|EmojiAssetLua
function assets:FindEmojiByIdOrName(name, emojiType) end

--- Uploads a new emoji asset from a file path. Options include path, emojiType, error callback, and upload callback.
--- @param options table Upload options with path, emojiType, error, and upload fields.
--- @return nil|string The GUID of the uploaded emoji, or nil on failure.
function assets:UploadEmojiAsset(options) end

--- Uploads a new image atlas asset from a file path. Options include path, error callback, and upload callback.
--- @param options table Upload options with path, error, and upload fields.
--- @return nil|string The GUID of the uploaded atlas, or nil on failure.
function assets:UploadImageAtlasAsset(options) end

--- Uploads a PDF document from a file path. Options include path, guid, parentFolder, description, error, progress, and upload callbacks.
--- @param options table Upload options.
--- @return string|nil The GUID of the uploaded document, or nil when the file could not be read (error is called).
function assets.UploadPDFDocumentAsset(options) end

--- Creates and uploads a new document folder from the given table arguments (description, parentFolder, ord, hidden, ownerid, and optionally id to choose the folder's id up front). Returns the new folder's id.
--- @param tableArgs table The folder properties.
--- @return string The id of the new folder.
function assets:UploadNewDocumentFolder(tableArgs) end

--- Uploads an audio file. Automatically converts FLAC and M4A (AAC/MPEG-4) files to MP3, and any other file Unity cannot decode (e.g. Opus) to Ogg Vorbis. Options include path, guid, parentFolder, description, category (music / ambience / effects), source / sourceId / sourceCredit / sourceUrl (a partner track's origin), error, progress, and upload callbacks.
--- @param options table Upload options.
--- @return nil|string The GUID of the uploaded audio asset, or nil on failure.
function assets:UploadAudioAsset(options) end

--- Adds an audio asset to the current game that plays a blob already in cloud storage, without uploading the audio again (the same file in several games is stored once). Options: audioId (the blob id, e.g. another asset's audioId), extension, duration (seconds), description, optional loudnessLufs, category, parentFolder, source / sourceId / sourceCredit / sourceUrl, and upload(guid) called once the asset record is saved.
--- @param options {audioId: string, extension: string, duration: number, description: string, loudnessLufs: nil|number, category: nil|string, parentFolder: nil|string, source: nil|string, sourceId: nil|string, sourceCredit: nil|string, sourceUrl: nil|string, upload: nil|fun(guid: string)}
--- @return nil|string The GUID of the new audio asset, or nil when audioId or extension is missing.
function assets:CreateAudioAssetFromBlob(options) end

--- Plays an audio file from local disk (mp3, ogg or wav), for example one fetched with net.DownloadFile, and returns its playback instance. It belongs to no game. The instance ends itself when the clip finishes.
--- @param path string Full path to the file.
--- @return nil|SoundEventInstanceLua
function assets:PlayAudioFile(path) end

--- Uploads a clipboard image asset. Options include item (ClipboardItem), path, error, and upload callbacks.
--- @param options table Upload options.
--- @return nil|string The GUID of the uploaded clipboard asset, or nil on failure.
function assets:UploadClipboardAsset(options) end

--- Uploads a generic image asset. Options include path, description, parentFolder, imageType, ord, error, and upload callbacks. Pass core=true to force the upload into the global Core asset store regardless of the current game; ignored for non-admin users. An imageType of 'AvatarPopout' on an image with no real transparency is stored as 'Avatar' instead; read assets.imagesTable[guid].imageType in the upload callback for the type actually used.
--- @param options table Upload options.
--- @return nil|string The GUID of the uploaded image, or nil on failure.
function assets:UploadImageAsset(options) end

--- Uploads a supported image, video, or audio file as a uniquely-addressed disposable chat attachment.
--- @param options? any
--- @return any
function assets:UploadChatAttachment(options) end

--- Plays a disposable chat audio attachment locally and returns its playback instance.
--- @param blobid? string
--- @param extension? string
--- @return any
function assets:PlayChatAudio(blobid, extension) end

--- Uploads a PNG, JPEG, or WebP as a uniquely-addressed disposable chat attachment. Options include path (or 'CLIPBOARD'), error, progress, and upload callbacks. The upload callback receives blob id, width, and height.
--- @param options table {path: string, error: nil|fun(message: string), progress: nil|fun(progress: number), upload: fun(blobid: string, width: number, height: number)}
--- @return nil|string The disposable blob id, or nil if the upload could not start.
function assets:UploadChatImage(options) end

--- Returns the file size in bytes for the given file path.
--- @param path? string
--- @return number
function assets.PathSizeInBytes(path) end

--- Creates a wall asset from an image file. Wall textures must be multiples of 64px high and 128px wide.
--- @param options table Upload options with path, error, and upload fields.
--- @return nil|string The GUID of the created wall, or nil on failure.
function assets:CreateWallAssetFromFile(options) end

--- Creates a tilesheet asset from an already-uploaded image asset and returns its GUID synchronously. Options: imageid (image asset guid, required), floor (bool), description (string), error (function called with a message on failure). Dimension rules match CreateTilesheetFromFile (floor textures: multiples of 128px; terrain: square multiples of 128px), enforced when the image's dimensions are known.
--- @param options table {imageid: string, floor: nil|boolean, description: nil|string, error: nil|fun(message: string)}
--- @return nil|string The GUID of the created tilesheet, or nil on failure.
function assets:CreateTilesheetFromImage(options) end

--- Creates a wall asset from an already-uploaded image asset and returns its GUID synchronously. Options: imageid (image asset guid, required), description (string), error (function called with a message on failure). Any image is accepted (no wall-strip dimension rules) and the wall renders at the default 1-unit thickness: this exists for decorative edge brushes, not authored wall strips.
--- @param options table {imageid: string, description: nil|string, error: nil|fun(message: string)}
--- @return nil|string The GUID of the created wall asset, or nil on failure.
function assets:CreateWallFromImage(options) end

--- Creates a tilesheet asset from an image file. Options include floor, effects, path, args, error, and upload callback.
--- @param options table Upload options.
--- @return nil|string The GUID of the created tilesheet, or nil on failure.
function assets:CreateTilesheetFromFile(options) end

--- Creates a weather effect asset from an image or video file.
--- @param options table Upload options with path, error, and upload fields.
--- @return nil|string The GUID of the created weather effect, or nil on failure.
function assets:CreateWeatherEffectFromFile(options) end

--- Duplicates a tilesheet asset and returns the new GUID. Returns nil if the source is not found.
--- @param tileid string|number The tilesheet ID to duplicate.
--- @return nil|string
function assets:DuplicateTilesheet(tileid) end

--- Duplicates a wall asset and returns the new GUID. Returns nil if the source is not found.
--- @param wallid string|number The wall ID to duplicate.
--- @return nil|string
function assets:DuplicateWall(wallid) end

--- Imports one or more Universal VTT map files (.uvtt / .dd2vtt, or Foundry-style JSON with width/height/grid), uploading their pictures and creating map objects, one per file. Reading the files and preparing their pictures runs on worker threads, so the app keeps running even for a huge file; callback, error and progress are all called later, on the main thread.
--- @param pathsList string[] List of file paths to UVTT files.
--- @param callback function Called on success with info table containing objids, width and height (the first file's map size in tiles), and uvttData (each file's fields, without its embedded picture).
--- @param error function Called on error with an error message string.
--- @param progress nil|fun(stage: string, fraction: number) Called as the import goes: stage 'reading' while the files are read and their pictures prepared, then 'uploading' with fraction going from 0 to 1.
function assets:ImportUniversalVTT(pathsList, callback, error, progress) end

--- Reads a Universal VTT file's map size from the start of the file, without reading the picture inside it, so it is instant even for a huge file (for previews while the file is dragged). Returns {width, height, pixelsPerGrid}: the map's size in tiles and its picture's pixels per tile, or nil if the file is missing or its size is not near the start (Dungeondraft and most exporters write it first).
--- @param path string A local file path.
--- @return nil|{width: number, height: number, pixelsPerGrid: number}
function assets:ReadUniversalVTTHeader(path) end

--- Creates a new bestiary entry locally and returns its GUID.
--- @return string
function assets:CreateBestiaryEntry() end

--- Creates a new bestiary folder locally and returns its GUID.
--- @param name string|number The folder name.
--- @return string
function assets:CreateBestiaryFolder(name) end

--- Creates a new audio folder locally and returns its GUID.
--- @param name string|number The folder name.
--- @return string
function assets:CreateAudioFolder(name) end

--- Forces a refresh of asset data. Optionally pass a category string to refresh only that category.
--- @param cat nil|string Optional asset category to refresh.
function assets:RefreshAssets(cat) end

--- Loads an image or video file into a local cache without uploading. Pass 'CLIPBOARD' to load from system clipboard.
--- @param path string The file path or 'CLIPBOARD'.
--- @return nil|LocalImageOrVideoFileLua
function assets:LoadImageOrVideoFileLocally(path) end

--- Reads an image file's size from its header (PNG, JPEG or WebP) without decoding it, so it is instant even for a huge map. Returns {width, height, bytes}: the size in pixels and the file's length, or nil if the file is missing or not one of those formats.
--- @param path string A local file path.
--- @return nil|{width: number, height: number, bytes: number}
function assets:ReadImageFileInfo(path) end

--- Looks for a grid drawn on a local image file (PNG, JPEG, WebP, BMP, TGA or GIF) with the FFT grid detector (GRID_DETECTION_REFERENCE.md): square, rectangular or hex, its cell size, where it sits, its rotation and how sure it is. Reading, decoding and detecting all run on a worker thread, so the app never stalls; a typical map takes well under a second, a huge one a few seconds (maps over 4096 px are detected on a downscaled copy, results still in full-size pixels). Each file is detected once: asking again for the same unchanged file (from another dialog, say) shares the first run's result. done(result) is called on the main thread with result = {found, type, tileType, cellWidth, cellHeight, periodX, periodY, originX, originY, angle, confidence, imageWidth, imageHeight, decodeMs, detectMs, message}: type is 'square', 'rectangular', 'hexpointy', 'hexflat' or 'none'; tileType the matching map import tile type ('squares', 'pointtop' or 'flattop'); cellWidth x cellHeight the cell (a hex's bounding box) and periodX/periodY the grid's repeat along x and y, all in pixels; originX/originY a line crossing (square) or a hexagon centre (hex), in pixels from the image's top-left with y down; angle the grid's rotation in degrees, clockwise (0 if aligned); confidence 0..1; message why nothing was found. error(message) is called instead if the file cannot be read as an image.
--- @param options {path: string, done: fun(result: {found: boolean, type: string, tileType: string, cellWidth: number, cellHeight: number, periodX: number, periodY: number, originX: number, originY: number, angle: number, confidence: number, imageWidth: number, imageHeight: number, decodeMs: number, detectMs: number, message: string}), error: nil|fun(message: string)}
function assets:DetectImageGrid(options) end

--- Loads an image file (png, jpeg or webp) into the local cache without uploading, downscaling it if needed so its longer edge is at most maxDimension pixels. Pass 'CLIPBOARD' to load from the system clipboard. Returns nil if the file could not be read as an image. Used for small branding images such as creator organization logos (call Upload on the result to commit it) and for previews of dropped files. Decodes on the main thread, so a large file takes a moment.
--- @param path string The file path or 'CLIPBOARD'.
--- @param maxDimension number The maximum size in pixels of the image's longer edge.
--- @return nil|LocalImageOrVideoFileLua
function assets:LoadImageFileLocallyResized(path, maxDimension) end

--- Downscales an image that is already cached on this machine to width x height and returns it re-encoded, ready for assets:UploadImageAsset{data = result.data}. imageid is an image asset guid or an 'md5:' image id. The image must have been shown (so downloaded) first. Never upscales: a size at or above the original returns nil. The result is JPEG, or PNG when the image has transparency. Returns nil if the image is not cached here or could not be decoded. Runs on the main thread and takes a moment for a large image.
--- @param imageid string An image asset guid or an 'md5:' image id.
--- @param width number The width to scale to, in pixels.
--- @param height number The height to scale to, in pixels.
--- @return nil|{data: LuaByteArray, width: number, height: number, bytes: number, format: 'jpeg'|'png'}
function assets:ResizeCachedImage(imageid, width, height) end

--- ResizeCachedImage without stalling the app: the image is read here, then decoded, scaled (an area average) and re-encoded on a worker thread. done(result) is called on the main thread with the same {data, width, height, bytes, format} ResizeCachedImage returns; error(message) instead when the image is not cached on this machine, cannot be decoded, or the size is not smaller than the original. Use it for large images, such as map art, while a game is being played.
--- @param options {imageid: string, width: number, height: number, done: fun(result: {data: LuaByteArray, width: number, height: number, bytes: number, format: 'jpeg'|'png'}), error: nil|fun(message: string)}
function assets:ResizeCachedImageAsync(options) end

--- Plays a local MP4 or WebM file silently and captures its first frame as an opaque PNG, ready for assets:UploadImageAsset{data = result.data} -- a poster image for the video. Nothing is uploaded. Pass maxWidth/maxHeight to scale the frame down to fit inside them (never up; scaled sizes are rounded to multiples of 4). done(result) is called with result = {data, imageid, width, height, videoWidth, videoHeight, duration}, imageid being the PNG stored in the local cache (showable at once, not uploaded), width/height being the PNG's size and duration the video's length in seconds (0 if unknown); error(message) is called instead if the file cannot be played. The file is converted first if needed, as an upload would be, so this can take a few seconds.
--- @param options {path: string, maxWidth: nil|number, maxHeight: nil|number, done: fun(result: {data: LuaByteArray, imageid: string, width: number, height: number, videoWidth: number, videoHeight: number, duration: number}), error: nil|fun(message: string)}
function assets:ExtractVideoFrame(options) end
