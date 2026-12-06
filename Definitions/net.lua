---@meta

--- Provides HTTP networking utilities for making GET and POST requests from Lua.
--- @class net
net = {}

--- Performs an asynchronous HTTP GET request. The response body is parsed as JSON and passed to the success callback. On failure the error callback gets the error message, the HTTP status (0 when there was no response) and the parsed JSON body of the error response when it has one. quiet = true keeps the response out of the logs (use it for requests that carry credentials).
--- @param args {url: string, success: nil|fun(response: table), error: nil|fun(message: string, status: integer, body: nil|table), headers: nil|table<string, string>, quiet: nil|boolean}
function net.Get(args) end

--- Performs an asynchronous HTTP POST request with a JSON body. The data table is serialized to JSON. On success, the response is parsed as JSON and passed to the success callback. On failure the error callback gets the error message, the HTTP status (0 when there was no response) and the parsed JSON body of the error response when it has one. Requests to DMHub cloud services automatically include authentication credentials. quiet = true keeps the request and response out of the logs (use it for requests that carry credentials).
--- @param args {url: string, data: table, success: nil|fun(response: table), error: nil|fun(message: string, status: integer, body: nil|table), headers: nil|table<string, string>, timeout: nil|number, quiet: nil|boolean}
function net.Post(args) end

--- Sends a request to this white label's game server (the Worker games connect to), signed in as the current user: the engine adds the user's credentials, which Lua never sees. path is the server path, e.g. "/replay/ab3k9q"; only paths under /replay/ and /m/ are allowed. The body is data (a table, sent as JSON and compressed when large; or a LuaByteArray, e.g. from assets:ResizeCachedImage, sent as its raw bytes with contentType) or file (a local file path, sent as its raw bytes; contentType defaults from the extension). method defaults to POST. backend picks "release" or "staging"; nil uses the current game's (release for a Local game). success gets the parsed JSON response (or its text). error gets the message, the HTTP status (0 when there was no response) and the parsed JSON body of an error response. An expired login is refreshed and the request sent again once; server and connection failures are retried up to three times. progress(fraction) reports the upload.
--- @param args {path: string, method: nil|string, data: nil|table|LuaByteArray, file: nil|string, contentType: nil|string, backend: nil|"release"|"staging", timeout: nil|number, success: nil|fun(response: any), error: nil|fun(message: string, status: integer, body: nil|table), progress: nil|fun(fraction: number)}
function net.GameServerRequest(args) end

--- Downloads a URL to a file in the app's downloads folder ({persistentDataPath}/downloads/{name}; name must be a plain file name). The file appears only once it is complete, replacing any older file of that name. success gets the full path and HTTP status; error gets the message, the HTTP status (0 when there was no response) and the parsed JSON body of an error response when it has one.
--- @param args {url: string, name: string, success: nil|fun(path: string, status: integer), error: nil|fun(message: string, status: integer, body: nil|table), progress: nil|fun(fraction: number), headers: nil|table<string, string>}
function net.DownloadFile(args) end
