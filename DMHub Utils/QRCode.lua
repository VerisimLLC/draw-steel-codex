local mod = dmhub.GetModLoading()

--QR codes, made in Lua so the app can show one without an engine change (used by
--the Invite Players dialog for the phone join link). Byte mode, error correction
--level M, versions 1-6: up to 106 bytes, plenty for a URL.
--
--  local qr = QRCode.Encode("https://draw-steel-codex.com/join/abc")
--  qr.size           modules per side (21..41), without the quiet zone
--  qr.modules[y][x]  true for a dark module; y and x count from 1 at the top left
--
--Follows ISO/IEC 18004 the way Project Nayuki's reference QR generator does
--(drawing order, mask formulas, format bits), which is where to look when
--changing it.

QRCode = {}

--Per version at level M: data codewords per block, number of blocks, EC codewords per block.
local VERSIONS = {
    { data = 16, blocks = 1, ec = 10 },
    { data = 28, blocks = 1, ec = 16 },
    { data = 44, blocks = 1, ec = 26 },
    { data = 32, blocks = 2, ec = 18 },
    { data = 43, blocks = 2, ec = 24 },
    { data = 27, blocks = 4, ec = 16 },
}

--GF(256) log tables for Reed-Solomon, primitive polynomial 0x11d.
local g_exp = {}
local g_log = {}
do
    local x = 1
    for i = 0, 254 do
        g_exp[i] = x
        g_log[x] = i
        x = x << 1
        if x >= 256 then
            x = x ~ 0x11d
        end
    end
    for i = 255, 511 do
        g_exp[i] = g_exp[i - 255]
    end
end

---@param a integer
---@param b integer
---@return integer
local function GfMul(a, b)
    if a == 0 or b == 0 then
        return 0
    end
    return g_exp[g_log[a] + g_log[b]]
end

--- The Reed-Solomon generator polynomial of this degree, highest power first, leading 1 dropped.
---@param degree integer
---@return integer[]
local function Generator(degree)
    local poly = {}
    for i = 1, degree do
        poly[i] = 0
    end
    poly[degree] = 1
    local root = 1
    for _ = 1, degree do
        for j = 1, degree do
            poly[j] = GfMul(poly[j], root)
            if j < degree then
                poly[j] = poly[j] ~ poly[j + 1]
            end
        end
        root = GfMul(root, 2)
    end
    return poly
end

--- The error correction codewords of a block of data codewords.
---@param data integer[]
---@param degree integer
---@return integer[]
local function ErrorCorrection(data, degree)
    local gen = Generator(degree)
    local result = {}
    for i = 1, degree do
        result[i] = 0
    end
    for _, b in ipairs(data) do
        local factor = b ~ result[1]
        table.remove(result, 1)
        result[degree] = 0
        for i = 1, degree do
            result[i] = result[i] ~ GfMul(gen[i], factor)
        end
    end
    return result
end

--- All codewords in transmission order: the data cut into blocks, then the blocks'
--- data and error correction codewords interleaved.
---@param text string
---@param spec table
---@return integer[]
local function Codewords(text, spec)
    local capacity = spec.data * spec.blocks
    local bits = {}
    local function Put(value, count)
        for i = count - 1, 0, -1 do
            bits[#bits + 1] = (value >> i) & 1
        end
    end
    Put(4, 4) --byte mode
    Put(#text, 8)
    for i = 1, #text do
        Put(string.byte(text, i), 8)
    end
    Put(0, math.min(4, capacity * 8 - #bits)) --terminator
    while #bits % 8 ~= 0 do
        bits[#bits + 1] = 0
    end

    local data = {}
    for i = 1, #bits, 8 do
        local b = 0
        for j = 0, 7 do
            b = (b << 1) | bits[i + j]
        end
        data[#data + 1] = b
    end
    local pad = { 0xec, 0x11 }
    local n = 0
    while #data < capacity do
        data[#data + 1] = pad[n % 2 + 1]
        n = n + 1
    end

    local blocks = {}
    for b = 1, spec.blocks do
        local block = {}
        for i = 1, spec.data do
            block[i] = data[(b - 1) * spec.data + i]
        end
        blocks[b] = { data = block, ec = ErrorCorrection(block, spec.ec) }
    end
    local result = {}
    for i = 1, spec.data do
        for b = 1, spec.blocks do
            result[#result + 1] = blocks[b].data[i]
        end
    end
    for i = 1, spec.ec do
        for b = 1, spec.blocks do
            result[#result + 1] = blocks[b].ec[i]
        end
    end
    return result
end

--- Does mask pattern n invert the module at (x, y) (0-based)?
---@param n integer
---@param x integer
---@param y integer
---@return boolean
local function MaskHits(n, x, y)
    if n == 0 then return (x + y) % 2 == 0 end
    if n == 1 then return y % 2 == 0 end
    if n == 2 then return x % 3 == 0 end
    if n == 3 then return (x + y) % 3 == 0 end
    if n == 4 then return (x // 3 + y // 2) % 2 == 0 end
    if n == 5 then return x * y % 2 + x * y % 3 == 0 end
    if n == 6 then return (x * y % 2 + x * y % 3) % 2 == 0 end
    return ((x + y) % 2 + x * y % 3) % 2 == 0
end

--- A matrix with function patterns and data drawn, unmasked. Coordinates are
--- 0-based inside: grid[y][x], isFunction[y][x].
---@param version integer
---@param codewords integer[]
---@return table grid, table isFunction, integer size
local function Draw(version, codewords)
    local size = version * 4 + 17
    local grid, isFunction = {}, {}
    for y = 0, size - 1 do
        grid[y], isFunction[y] = {}, {}
        for x = 0, size - 1 do
            grid[y][x] = false
            isFunction[y][x] = false
        end
    end
    local function Set(x, y, dark)
        grid[y][x] = dark
        isFunction[y][x] = true
    end

    for i = 0, size - 1 do
        Set(6, i, i % 2 == 0)
        Set(i, 6, i % 2 == 0)
    end
    local function Finder(cx, cy)
        for dy = -4, 4 do
            for dx = -4, 4 do
                local dist = math.max(math.abs(dx), math.abs(dy))
                local x, y = cx + dx, cy + dy
                if x >= 0 and x < size and y >= 0 and y < size then
                    Set(x, y, dist ~= 2 and dist ~= 4)
                end
            end
        end
    end
    Finder(3, 3)
    Finder(size - 4, 3)
    Finder(3, size - 4)
    if version >= 2 then
        --versions 2-6 have one alignment pattern; the others would overlap the finders.
        local c = size - 7
        for dy = -2, 2 do
            for dx = -2, 2 do
                Set(c + dx, c + dy, math.max(math.abs(dx), math.abs(dy)) ~= 1)
            end
        end
    end
    --reserve the format bits (written after masking); the timing modules they
    --cross at row and column 6 keep their values.
    for i = 0, 8 do
        isFunction[i][8] = true
        isFunction[8][i] = true
    end
    for i = 0, 7 do
        isFunction[8][size - 1 - i] = true
        isFunction[size - 1 - i][8] = true
    end
    Set(8, size - 8, true)

    --data in two-module columns, zigzagging up and down from the bottom right.
    local total = #codewords * 8
    local i = 0
    local right = size - 1
    while right >= 1 do
        if right == 6 then
            right = 5
        end
        for vert = 0, size - 1 do
            for j = 0, 1 do
                local x = right - j
                local upward = ((right + 1) & 2) == 0
                local y = upward and (size - 1 - vert) or vert
                if not isFunction[y][x] and i < total then
                    local byte = codewords[(i >> 3) + 1]
                    grid[y][x] = ((byte >> (7 - (i & 7))) & 1) == 1
                    i = i + 1
                end
            end
        end
        right = right - 2
    end
    return grid, isFunction, size
end

--- Writes both copies of the format bits for level M and this mask.
---@param grid table
---@param size integer
---@param mask integer
local function DrawFormat(grid, size, mask)
    local data = (0 << 3) | mask --level M is 00
    local rem = data
    for _ = 1, 10 do
        rem = (rem << 1) ~ (((rem >> 9) & 1) * 0x537)
    end
    local bits = ((data << 10) | (rem & 0x3ff)) ~ 0x5412
    local function Bit(i)
        return ((bits >> i) & 1) == 1
    end
    for i = 0, 5 do
        grid[i][8] = Bit(i)
    end
    grid[7][8] = Bit(6)
    grid[8][8] = Bit(7)
    grid[8][7] = Bit(8)
    for i = 9, 14 do
        grid[8][14 - i] = Bit(i)
    end
    for i = 0, 7 do
        grid[8][size - 1 - i] = Bit(i)
    end
    for i = 8, 14 do
        grid[size - 15 + i][8] = Bit(i)
    end
    grid[size - 8][8] = true
end

--- The ISO penalty score of a finished matrix: lower scans more reliably.
---@param grid table
---@param size integer
---@return integer
local function Penalty(grid, size)
    local score = 0
    local function Line(get)
        local run, last = 0, nil
        for i = 0, size - 1 do
            local v = get(i)
            if v == last then
                run = run + 1
            else
                if run >= 5 then
                    score = score + run - 2
                end
                run, last = 1, v
            end
        end
        if run >= 5 then
            score = score + run - 2
        end
        --finder-like 1:1:3:1:1 with four light modules on one side.
        for i = 0, size - 11 do
            local a = get(i) and not get(i + 1) and get(i + 2) and get(i + 3) and get(i + 4) and not get(i + 5) and get(i + 6)
            local lightAfter = not get(i + 7) and not get(i + 8) and not get(i + 9) and not get(i + 10)
            local b = not get(i) and not get(i + 1) and not get(i + 2) and not get(i + 3)
                and get(i + 4) and not get(i + 5) and get(i + 6) and get(i + 7) and get(i + 8) and not get(i + 9) and get(i + 10)
            if (a and lightAfter) or b then
                score = score + 40
            end
        end
    end
    local dark = 0
    for y = 0, size - 1 do
        Line(function(x) return grid[y][x] end)
        Line(function(x) return grid[x][y] end)
        for x = 0, size - 1 do
            if grid[y][x] then
                dark = dark + 1
            end
            if x < size - 1 and y < size - 1 then
                local v = grid[y][x]
                if grid[y][x + 1] == v and grid[y + 1][x] == v and grid[y + 1][x + 1] == v then
                    score = score + 3
                end
            end
        end
    end
    local percent = dark * 100 / (size * size)
    score = score + 10 * math.floor(math.abs(percent - 50) / 5)
    return score
end

--- Encodes text (bytes, e.g. a URL) as a QR code. Returns nil when the text is
--- over 106 bytes. options.mask (0-7) forces a mask pattern; by default the
--- one with the lowest penalty is used.
---@param text string
---@param options? {mask?: integer}
---@return nil|{size: integer, version: integer, mask: integer, modules: boolean[][]}
function QRCode.Encode(text, options)
    local version = nil
    for v, spec in ipairs(VERSIONS) do
        if #text <= spec.data * spec.blocks - 2 then
            version = v
            break
        end
    end
    if version == nil then
        return nil
    end
    local codewords = Codewords(text, VERSIONS[version])
    local base, isFunction, size = Draw(version, codewords)

    local function Masked(mask)
        local grid = {}
        for y = 0, size - 1 do
            grid[y] = {}
            for x = 0, size - 1 do
                local v = base[y][x]
                if not isFunction[y][x] and MaskHits(mask, x, y) then
                    v = not v
                end
                grid[y][x] = v
            end
        end
        DrawFormat(grid, size, mask)
        return grid
    end

    local best, bestMask = nil, 0
    local forced = options ~= nil and options.mask or nil
    if forced ~= nil then
        best, bestMask = Masked(forced), forced
    else
        local bestScore = math.huge
        for mask = 0, 7 do
            local grid = Masked(mask)
            local score = Penalty(grid, size)
            if score < bestScore then
                best, bestMask, bestScore = grid, mask, score
            end
        end
    end

    if best == nil then
        return nil
    end
    local modules = {}
    for y = 0, size - 1 do
        local row = {}
        for x = 0, size - 1 do
            row[x + 1] = best[y][x]
        end
        modules[y + 1] = row
    end
    return { size = size, version = version, mask = bestMask, modules = modules }
end

--- A panel drawing text as a QR code: black on white with the four-module quiet
--- zone scanners need, about sizePx square (rounded down to whole pixels per
--- module). Each run of dark modules in a row is one panel. nil when the text is
--- too long to encode.
---@param text string
---@param sizePx number
---@param args? table extra fields for the outer panel (halign, margins, ...)
---@return Panel|nil
function QRCode.CreatePanel(text, sizePx, args)
    local qr = QRCode.Encode(text)
    if qr == nil then
        return nil
    end
    local quiet = 4
    local m = math.max(1, math.floor(sizePx / (qr.size + quiet * 2)))
    local rows = {}
    for y = 1, qr.size do
        local runs = {}
        local x = 1
        while x <= qr.size do
            local dark = qr.modules[y][x]
            local start = x
            while x <= qr.size and qr.modules[y][x] == dark do
                x = x + 1
            end
            local width = (x - start) * m
            if dark then
                runs[#runs + 1] = gui.Panel{ width = width, height = m, bgimage = "panels/square.png", bgcolor = "black" }
            else
                runs[#runs + 1] = gui.Panel{ width = width, height = m }
            end
        end
        rows[#rows + 1] = gui.Panel{ flow = "horizontal", width = qr.size * m, height = m, children = runs }
    end
    local outer = {
        width = (qr.size + quiet * 2) * m,
        height = (qr.size + quiet * 2) * m,
        pad = quiet * m,
        borderBox = true,
        flow = "vertical",
        bgimage = "panels/square.png",
        bgcolor = "white",
        children = rows,
    }
    for k, v in pairs(args or {}) do
        outer[k] = v
    end
    return gui.Panel(outer)
end
