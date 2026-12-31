-- (engine/raw) The files of Source games: put the folder of Half-Life 2 as `hl2` in the folder of this mod, and the `cstrike` folder of Counter-Strike: Source in it:
--
--     Counter-Strike/hl2/                      materials/ models/ maps/ (loose files), hl2_textures_dir.vpk, hl2_misc_dir.vpk ...
--     Counter-Strike/hl2/cstrike/              maps/ (de_dust2.bsp ...), cstrike_pak_dir.vpk, materials/, models/ ...
--
-- (also read: hl2/hl2/ for the folder of HL2 itself, and the same under the folder of a map pack). The first of cstrike, hl2/hl2 and hl2 that has a file wins.
-- What is here:
--   * the folders, with the capitals the files have (S.find, S.read, S.list)
--   * VPK archives (version 1 and 2: name_dir.vpk with name_000.vpk ...), and the .zip that is inside every .bsp (its lump 40: the materials a map brings)
--   * KeyValues (.vmt materials, with `patch` materials, and the textures of a model), the picture of a material (.vtf: DXT1/3/5 and the plain formats)
--   * the maps there are (S.maps), under the names the game gives them: <map>_source, so that de_dust2 of Counter-Strike: Source and de_dust2 of 1.6 are both there
local byte, char, sub, lower, find, gsub, floor, max, min, concat = string.byte, string.char, string.sub, string.lower, string.find, string.gsub, math.floor, math.max, math.min, table.concat
local i32, u16, u8, str = RAW.i32, RAW.u16, RAW.u8, RAW.str
local S = {}
S.TEXMAX = 128

-- ===== the folders ==========================================================================================================
local rootList, rootsFor
local function roots()
    if rootList and rootsFor == RAW.pack then return rootList end
    rootList, rootsFor = {}, RAW.pack
    for _, base in ipairs({ RAW.dir, RAW.pack }) do
        local top = base and RAW.names(base).hl2
        if top then
            local H = base .. top .. '/'
            local inside = RAW.names(H)
            for _, child in ipairs({ 'cstrike', 'hl2' }) do
                if inside[child] then rootList[#rootList + 1] = H .. inside[child] .. '/' end
            end
            rootList[#rootList + 1] = H
        end
    end
    return rootList
end
function S.present() return #roots() > 0 end
local function findIn(dir, file)                            -- the path of file (any capitals) under dir, or nil
    local at = dir
    for part in string.gmatch(file, '[^/]+') do
        local name = part ~= '..' and part ~= '.' and RAW.names(at)[lower(part)]
        if not name then return end
        at = at .. name .. '/'
    end
    return sub(at, 1, -2)
end
function S.find(file)                                       -- a loose file: "materials/de_dust/x.vtf" -> its path
    file = gsub(file, '\\', '/')
    for _, dir in ipairs(roots()) do
        local p = findIn(dir, file)
        if p then return p end
    end
end
function S.list(dir)                                        -- { lower case name = path } of a folder in every root (the first root wins)
    local out = {}
    for i = #roots(), 1, -1 do
        local at = findIn(roots()[i], dir)
        for low, name in pairs(at and RAW.names(at .. '/') or {}) do out[low] = at .. '/' .. name end
    end
    return out
end

-- ===== VPK ==================================================================================================================
local WANT = { vtf = true, vmt = true, mdl = true, vvd = true, vtx = true, phy = true, txt = true, nav = true, bsp = true, wav = true, mp3 = true }
local vpks                                                  -- { { dir = path of name_dir.vpk, base = path without _dir.vpk, head = size of the header + tree, files = {} } ... }
local index                                                 -- lower case path -> { vpk, archive, offset, length, preload }
local function loadVpks()
    if vpks and vpks.pack == RAW.pack then return end
    vpks, index = { pack = RAW.pack }, {}
    for _, dir in ipairs(roots()) do
        local list = {}
        for low, name in pairs(RAW.names(dir)) do if sub(low, -8) == '_dir.vpk' then list[#list + 1] = name end end
        table.sort(list)
        for _, name in ipairs(list) do
            local path = dir .. name
            local ok, err = pcall(function()
                local head = RAW.read(path, 0, 28)
                if #head < 12 or u16(head, 0) ~= 0x1234 or u16(head, 2) ~= 0x55AA then error('is no VPK', 0) end
                local version = i32(head, 4)
                local size = i32(head, 8)
                local start = version == 2 and 28 or 12
                if version ~= 1 and version ~= 2 then error('VPK version ' .. version .. ' is not read', 0) end
                local tree = RAW.read(path, start, size)
                local v = { dir = path, base = sub(path, 1, -9), head = start + size }
                vpks[#vpks + 1] = v
                local at = 1
                local function word()
                    local e = find(tree, '\0', at, true)
                    if not e then error('the tree is cut off', 0) end
                    local s = sub(tree, at, e - 1)
                    at = e + 1
                    return s
                end
                while true do
                    local ext = word()
                    if ext == '' then break end
                    while true do
                        local dirname = word()
                        if dirname == '' then break end
                        while true do
                            local file = word()
                            if file == '' then break end
                            local preload = u16(tree, at - 1 + 4)
                            local e = { vpk = v, archive = u16(tree, at - 1 + 6), offset = i32(tree, at - 1 + 8), length = i32(tree, at - 1 + 12) }
                            at = at + 18
                            if preload > 0 then e.preload = sub(tree, at, at + preload - 1) at = at + preload end
                            local lext = lower(ext)
                            if WANT[lext] then
                                local key = lower((dirname == ' ' and '' or dirname .. '/') .. file .. '.' .. ext)
                                if not index[key] then index[key] = e end
                            end
                        end
                    end
                end
            end)
            if not ok then debugPrint('original files: ' .. path .. ': ' .. tostring(err)) end
        end
    end
end
local function vpkRead(e)
    local parts = { e.preload }
    if e.length > 0 then
        local path, at = e.vpk.dir, e.vpk.head + e.offset
        if e.archive ~= 0x7FFF then path, at = string.format('%s_%03d.vpk', e.vpk.base, e.archive), e.offset end
        parts[#parts + 1] = RAW.read(path, at, e.length)
    end
    return concat(parts)
end

-- ===== the .zip inside a map (lump 40) ======================================================================================
-- Files in it that are stored or deflated; S.pak(b) makes the files of the map the current ones.
local inflate
do
    local LBASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
    local LEXT = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
    local DBASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
    local DEXT = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
    local ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
    local function huffman(lengths, n)                      -- canonical code: { count per length, symbols sorted }
        local count, symbols, offs = {}, {}, {}
        for l = 0, 15 do count[l] = 0 end
        for s = 0, n - 1 do count[lengths[s] or 0] = count[lengths[s] or 0] + 1 end
        count[0] = 0
        offs[1] = 0
        for l = 1, 14 do offs[l + 1] = offs[l] + count[l] end
        for s = 0, n - 1 do
            local l = lengths[s] or 0
            if l ~= 0 then symbols[offs[l]] = s offs[l] = offs[l] + 1 end
        end
        return { count = count, symbols = symbols }
    end
    function inflate(data, at, want)                        -- the deflated bytes of data from byte `at` (1-based) -> the string (want: its size, for a check)
        local pos, bitbuf, bitcnt = at, 0, 0
        local function bits(n)
            while bitcnt < n do
                local b = byte(data, pos)
                if not b then error('the zip is cut off', 0) end
                pos = pos + 1
                bitbuf = bitbuf + b * 2 ^ bitcnt
                bitcnt = bitcnt + 8
            end
            local v = bitbuf % 2 ^ n
            bitbuf = floor(bitbuf / 2 ^ n)
            bitcnt = bitcnt - n
            return v
        end
        local function decode(h)
            local code, first, index2 = 0, 0, 0
            for l = 1, 15 do
                code = code + bits(1)
                local c = h.count[l]
                if code - c < first then return h.symbols[index2 + (code - first)] end
                index2 = index2 + c
                first = (first + c) * 2
                code = code * 2
            end
            error('a broken zip', 0)
        end
        local out, n = {}, 0                                -- the output as bytes (numbers), flushed into strings
        local pieces = {}
        local function put(b)
            n = n + 1
            out[n] = b
            if n % 4096 == 0 then pieces[#pieces + 1] = char(unpack(out, n - 4095, n)) end
        end
        local fixedL, fixedD
        repeat
            local last, kind = bits(1), bits(2)
            if kind == 0 then
                bitbuf, bitcnt = 0, 0
                local len = byte(data, pos) + byte(data, pos + 1) * 256
                pos = pos + 4
                for i = 0, len - 1 do put(byte(data, pos + i)) end
                pos = pos + len
            elseif kind == 1 or kind == 2 then
                local lcode, dcode
                if kind == 1 then
                    if not fixedL then
                        local l = {}
                        for s = 0, 143 do l[s] = 8 end
                        for s = 144, 255 do l[s] = 9 end
                        for s = 256, 279 do l[s] = 7 end
                        for s = 280, 287 do l[s] = 8 end
                        fixedL = huffman(l, 288)
                        local d = {}
                        for s = 0, 29 do d[s] = 5 end
                        fixedD = huffman(d, 30)
                    end
                    lcode, dcode = fixedL, fixedD
                else
                    local nlen, ndist, ncode = bits(5) + 257, bits(5) + 1, bits(4) + 4
                    local l = {}
                    for i = 1, ncode do l[ORDER[i]] = bits(3) end
                    local lencode = huffman(l, 19)
                    local lens, i = {}, 0
                    while i < nlen + ndist do
                        local sym = decode(lencode)
                        if sym < 16 then lens[i] = sym i = i + 1
                        else
                            local prev, rep = 0, 0
                            if sym == 16 then prev, rep = lens[i - 1] or 0, 3 + bits(2)
                            elseif sym == 17 then rep = 3 + bits(3)
                            else rep = 11 + bits(7) end
                            for _ = 1, rep do lens[i] = prev i = i + 1 end
                        end
                    end
                    local ll, dd = {}, {}
                    for s = 0, nlen - 1 do ll[s] = lens[s] end
                    for s = 0, ndist - 1 do dd[s] = lens[nlen + s] end
                    lcode, dcode = huffman(ll, nlen), huffman(dd, ndist)
                end
                while true do
                    local sym = decode(lcode)
                    if sym < 256 then put(sym)
                    elseif sym == 256 then break
                    else
                        sym = sym - 257
                        local len = LBASE[sym + 1] + bits(LEXT[sym + 1])
                        local ds = decode(dcode)
                        local dist = DBASE[ds + 1] + bits(DEXT[ds + 1])
                        for _ = 1, len do put(out[n - dist + 1]) end
                    end
                end
            else error('a broken zip', 0) end
        until last == 1
        local rest = n % 4096
        if rest > 0 then pieces[#pieces + 1] = char(unpack(out, n - rest + 1, n)) end
        local s = concat(pieces)
        if want and #s ~= want then error('the zip gave ' .. #s .. ' bytes, not ' .. want, 0) end
        return s
    end
end
S.inflate = inflate
local pakFiles, pakOf
function S.pak(b)                                           -- the files inside the map b (as vbsp.lua opens it)
    if pakOf == b then return end
    pakOf, pakFiles = b, {}
    local ok, err = pcall(function()
        local z = RAW.module("vbsp").lump(b, 40)
        if #z < 22 then return end
        local e = #z - 21
        while e > 0 and not (byte(z, e) == 0x50 and byte(z, e + 1) == 0x4b and byte(z, e + 2) == 5 and byte(z, e + 3) == 6) do e = e - 1 end
        if e < 1 then return end
        local count, at = u16(z, e - 1 + 10), i32(z, e - 1 + 16) + 1
        for _ = 1, count do
            if i32(z, at - 1) ~= 0x02014b50 then break end
            local method, csize, usize = u16(z, at - 1 + 10), i32(z, at - 1 + 20), i32(z, at - 1 + 24)
            local nlen, xlen, clen, local_ = u16(z, at - 1 + 28), u16(z, at - 1 + 30), u16(z, at - 1 + 32), i32(z, at - 1 + 42)
            local name = lower(gsub(sub(z, at + 46, at + 45 + nlen), '\\', '/'))
            pakFiles[name] = { method = method, csize = csize, usize = usize, at = local_ + 1 }
            at = at + 46 + nlen + xlen + clen
        end
        pakFiles.zip = z
    end)
    if not ok then debugPrint('original files: the files inside ' .. tostring(b.name) .. ': ' .. tostring(err)) end
end
local function pakRead(name)
    local f = pakFiles and pakFiles[name]
    if not f then return end
    local z = pakFiles.zip
    local nlen, xlen = u16(z, f.at - 1 + 26), u16(z, f.at - 1 + 28)
    local start = f.at + 30 + nlen + xlen
    if f.method == 0 then return sub(z, start, start + f.usize - 1) end
    if f.method == 8 then return inflate(z, start, f.usize) end
end

-- ===== reading a file of any kind ===========================================================================================
local cache = {}
function S.read(file)                                       -- the bytes of "materials/x/y.vmt" from the map, the folders and the archives, or nil
    file = lower(gsub(file, '\\', '/'))
    local got = pakRead(file)
    if got then return got end
    local loose = S.find(file)
    if loose then return RAW.read(loose) end
    loadVpks()
    local e = index[file]
    if e then return vpkRead(e) end
end
function S.exists(file)
    file = lower(gsub(file, '\\', '/'))
    if pakFiles and pakFiles[file] then return true end
    if S.find(file) then return true end
    loadVpks()
    return index[file] ~= nil
end

-- ===== the maps there are ===================================================================================================
-- every maps/*.bsp of the roots -> { name (lower case), path }, the first root first. The game names them name_source (RAW.find answers for those names)
function S.maps()
    local out, seen = {}, {}
    for _, dir in ipairs(roots()) do
        local at = findIn(dir, 'maps')
        for low, name in pairs(at and RAW.names(at .. '/') or {}) do
            local map = string.match(low, '^([%w_%-]+)%.bsp$')
            if map and not seen[map] then
                seen[map] = true
                out[#out + 1] = { name = map, path = at .. '/' .. name }
            end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
function S.map(name, ext)                                   -- name without _source: the path of maps/<name>.<ext>, or nil
    if not S.present() then return end
    return S.find('maps/' .. name .. '.' .. ext)
end

-- ===== KeyValues ============================================================================================================
-- "name" { "key" "value" "key" { ... } }  ->  { key = value or table, ... } (keys in lower case, the first of a key wins). Comments // ; names without quotes.
function S.keyvalues(text)
    local at, n = 1, #text
    local function token()
        while true do
            local _, e = find(text, '^[%s,]+', at)
            if e then at = e + 1 end
            if sub(text, at, at + 1) == '//' then
                local nl = find(text, '\n', at, true)
                at = nl and nl + 1 or n + 1
            else break end
        end
        if at > n then return end
        local c = sub(text, at, at)
        if c == '{' or c == '}' then at = at + 1 return c, false end
        if c == '"' then
            local e = find(text, '"', at + 1, true) or n + 1
            local s = sub(text, at + 1, e - 1)
            at = e + 1
            return s, true
        end
        local _, e = find(text, '^[^%s{}"]+', at)
        local s = sub(text, at, e)
        at = e + 1
        return s, true
    end
    local function block()
        local t, order = {}, {}
        while true do
            local k, word = token()
            if not k or (k == '}' and not word) then return t, order end
            local v, vword = token()
            if v == '{' and not vword then
                local sub_, ord = block()
                t[lower(k)] = t[lower(k)] or sub_
                order[#order + 1] = { lower(k), sub_ }
                t['\0' .. lower(k)] = ord
            elseif v then
                if t[lower(k)] == nil then t[lower(k)] = v end
                order[#order + 1] = { lower(k), v }
            else return t, order end
        end
    end
    local name = token()
    if not name then return {} end
    local nxt, word = token()
    if nxt == '{' and not word then
        local body = block()
        body.shader = lower(name)
        return body
    end
    return {}
end

-- a .vmt: the keys of the shader, with `patch` applied; { shader = 'lightmappedgeneric', ['$basetexture'] = 'de_dust/x', ... }
local vmts = {}
local function loadVmt(name, depth)
    name = lower(gsub(gsub(name, '\\', '/'), '%.vmt$', ''))
    if sub(name, 1, 10) ~= 'materials/' then name = 'materials/' .. name end
    if vmts[name] ~= nil then return vmts[name] or nil end
    vmts[name] = false
    local text = S.read(name .. '.vmt')
    if not text then return end
    local kv = S.keyvalues(text)
    if kv.shader == 'patch' and (depth or 0) < 6 then
        local base = kv.include and loadVmt(kv.include, (depth or 0) + 1)
        local merged = {}
        for k, v in pairs(base or {}) do merged[k] = v end
        for _, section in ipairs({ 'insert', 'replace' }) do
            for k, v in pairs(type(kv[section]) == 'table' and kv[section] or {}) do
                if type(v) == 'string' and sub(k, 1, 1) ~= '\0' then merged[k] = v end
            end
        end
        kv = merged
    end
    vmts[name] = kv
    return kv
end
S.vmt = loadVmt
local function flag(v) return v == '1' or v == 'true' end

-- ===== VTF ==================================================================================================================
-- the picture of a material at the biggest mip that is not more than TEXMAX wide and high: { w, h, rgba = string, alpha = 'none'|'cut'|'blend' }
local FORMATS = { [0] = 'RGBA8888', 'ABGR8888', 'RGB888', 'BGR888', 'RGB565', 'I8', 'IA88', 'P8', 'A8', 'RGB888_BLUESCREEN', 'BGR888_BLUESCREEN', 'ARGB8888', 'BGRA8888',
    'DXT1', 'DXT3', 'DXT5', 'BGRX8888', 'BGR565', 'BGRX5551', 'BGRA4444', 'DXT1_ONEBITALPHA', 'BGRA5551', 'UV88', 'UVWQ8888', 'RGBA16161616F', 'RGBA16161616', 'UVLX8888' }
local function imageSize(fmt, w, h)
    local f = FORMATS[fmt]
    if f == 'DXT1' or f == 'DXT1_ONEBITALPHA' then return max(1, floor((w + 3) / 4)) * max(1, floor((h + 3) / 4)) * 8 end
    if f == 'DXT3' or f == 'DXT5' then return max(1, floor((w + 3) / 4)) * max(1, floor((h + 3) / 4)) * 16 end
    if f == 'RGBA8888' or f == 'ABGR8888' or f == 'ARGB8888' or f == 'BGRA8888' or f == 'BGRX8888' or f == 'UVWQ8888' or f == 'UVLX8888' then return w * h * 4 end
    if f == 'RGB888' or f == 'BGR888' or f == 'RGB888_BLUESCREEN' or f == 'BGR888_BLUESCREEN' then return w * h * 3 end
    if f == 'RGB565' or f == 'BGR565' or f == 'IA88' or f == 'BGRX5551' or f == 'BGRA4444' or f == 'BGRA5551' or f == 'UV88' then return w * h * 2 end
    if f == 'I8' or f == 'A8' or f == 'P8' then return w * h end
    if f == 'RGBA16161616F' or f == 'RGBA16161616' then return w * h * 8 end
    error('an image format of VTF that is not read (' .. tostring(fmt) .. ')', 0)
end
local function expand5(v) return floor(v * 255 / 31 + 0.5) end
local function expand6(v) return floor(v * 255 / 63 + 0.5) end
local function decode565(c) return expand5(floor(c / 2048)), expand6(floor(c / 32) % 64), expand5(c % 32) end
local function dxt(d, o, w, h, kind)                        -- d[o + 1 ..]: the blocks; -> table of w * h * 4 numbers
    local out = {}
    local bw, bh = max(1, floor((w + 3) / 4)), max(1, floor((h + 3) / 4))
    local stride = kind == 'DXT1' and 8 or 16
    for by = 0, bh - 1 do
        for bx = 0, bw - 1 do
            local p = o + (by * bw + bx) * stride
            local ao = p                                    -- where the colour block starts
            local alpha = {}
            if kind == 'DXT3' then
                for i = 0, 7 do
                    local v = byte(d, p + 1 + i)
                    alpha[i * 2], alpha[i * 2 + 1] = (v % 16) * 17, floor(v / 16) * 17
                end
                ao = p + 8
            elseif kind == 'DXT5' then
                local a0, a1 = byte(d, p + 1), byte(d, p + 2)
                local pal = { a0, a1 }
                if a0 > a1 then for i = 1, 6 do pal[i + 2] = floor(((7 - i) * a0 + i * a1) / 7 + 0.5) end
                else
                    for i = 1, 4 do pal[i + 2] = floor(((5 - i) * a0 + i * a1) / 5 + 0.5) end
                    pal[7], pal[8] = 0, 255
                end
                local bitsLo = byte(d, p + 3) + byte(d, p + 4) * 256 + byte(d, p + 5) * 65536
                local bitsHi = byte(d, p + 6) + byte(d, p + 7) * 256 + byte(d, p + 8) * 65536
                for i = 0, 7 do alpha[i] = pal[floor(bitsLo / 8 ^ i) % 8 + 1] end
                for i = 0, 7 do alpha[8 + i] = pal[floor(bitsHi / 8 ^ i) % 8 + 1] end
                ao = p + 8
            end
            local c0 = byte(d, ao + 1) + byte(d, ao + 2) * 256
            local c1 = byte(d, ao + 3) + byte(d, ao + 4) * 256
            local r0, g0, b0 = decode565(c0)
            local r1, g1, b1 = decode565(c1)
            local pal = { { r0, g0, b0, 255 }, { r1, g1, b1, 255 } }
            if c0 > c1 or kind ~= 'DXT1' then
                pal[3] = { floor((2 * r0 + r1) / 3), floor((2 * g0 + g1) / 3), floor((2 * b0 + b1) / 3), 255 }
                pal[4] = { floor((r0 + 2 * r1) / 3), floor((g0 + 2 * g1) / 3), floor((b0 + 2 * b1) / 3), 255 }
            else
                pal[3] = { floor((r0 + r1) / 2), floor((g0 + g1) / 2), floor((b0 + b1) / 2), 255 }
                pal[4] = { 0, 0, 0, 0 }
            end
            local idx = byte(d, ao + 5) + byte(d, ao + 6) * 256 + byte(d, ao + 7) * 65536 + byte(d, ao + 8) * 16777216
            for j = 0, 3 do
                local y = by * 4 + j
                if y < h then
                    for i = 0, 3 do
                        local x = bx * 4 + i
                        if x < w then
                            local c = pal[floor(idx / 4 ^ (j * 4 + i)) % 4 + 1]
                            local q = (y * w + x) * 4
                            out[q + 1], out[q + 2], out[q + 3] = c[1], c[2], c[3]
                            out[q + 4] = kind == 'DXT1' and c[4] or alpha[j * 4 + i]
                        end
                    end
                end
            end
        end
    end
    return out
end
local function plain(d, o, w, h, f)                         -- the uncompressed formats -> table of w * h * 4 numbers
    local out = {}
    for i = 0, w * h - 1 do
        local r, g, b, a = 0, 0, 0, 255
        if f == 'RGBA8888' then r, g, b, a = byte(d, o + i * 4 + 1, o + i * 4 + 4)
        elseif f == 'ABGR8888' then a, b, g, r = byte(d, o + i * 4 + 1, o + i * 4 + 4)
        elseif f == 'ARGB8888' then a, r, g, b = byte(d, o + i * 4 + 1, o + i * 4 + 4)
        elseif f == 'BGRA8888' then b, g, r, a = byte(d, o + i * 4 + 1, o + i * 4 + 4)
        elseif f == 'BGRX8888' then b, g, r = byte(d, o + i * 4 + 1, o + i * 4 + 3)
        elseif f == 'RGB888' or f == 'RGB888_BLUESCREEN' then r, g, b = byte(d, o + i * 3 + 1, o + i * 3 + 3)
        elseif f == 'BGR888' or f == 'BGR888_BLUESCREEN' then b, g, r = byte(d, o + i * 3 + 1, o + i * 3 + 3)
        elseif f == 'RGB565' or f == 'BGR565' then
            local v = u16(d, o + i * 2)
            r, g, b = decode565(v)
            if f == 'BGR565' then r, b = b, r end
        elseif f == 'BGRA5551' or f == 'BGRX5551' then
            local v = u16(d, o + i * 2)
            b, g, r = expand5(v % 32), expand5(floor(v / 32) % 32), expand5(floor(v / 1024) % 32)
            if f == 'BGRA5551' then a = v >= 32768 and 255 or 0 end
        elseif f == 'BGRA4444' then
            local v = u16(d, o + i * 2)
            b, g, r, a = (v % 16) * 17, floor(v / 16) % 16 * 17, floor(v / 256) % 16 * 17, floor(v / 4096) * 17
        elseif f == 'I8' then r = byte(d, o + i + 1) g, b = r, r
        elseif f == 'IA88' then r, a = byte(d, o + i * 2 + 1, o + i * 2 + 2) g, b = r, r
        elseif f == 'A8' then a = byte(d, o + i + 1) r, g, b = 255, 255, 255
        elseif f == 'UV88' then r, g, b = byte(d, o + i * 2 + 1, o + i * 2 + 2) b = 128
        elseif f == 'RGBA16161616F' or f == 'RGBA16161616' then
            r, g, b, a = byte(d, o + i * 8 + 2), byte(d, o + i * 8 + 4), byte(d, o + i * 8 + 6), 255
        else error('an image format of VTF that is not read (' .. f .. ')', 0) end
        local q = i * 4
        out[q + 1], out[q + 2], out[q + 3], out[q + 4] = r, g, b, a
    end
    return out
end
local function toString(t, n)
    local parts = {}
    for i = 1, n, 4096 do parts[#parts + 1] = char(unpack(t, i, min(n, i + 4095))) end
    return concat(parts)
end
local function parseVtf(d, maxSide)
    if sub(d, 1, 4) ~= 'VTF\0' then error('is no VTF', 0) end
    local minor, headerSize = i32(d, 8), i32(d, 12)
    local w, h, frames = u16(d, 16), u16(d, 18), u16(d, 24)
    local fmt, mips = i32(d, 52), u8(d, 56)
    local lowFmt, lowW, lowH = i32(d, 57), u8(d, 61), u8(d, 62)
    local flags = i32(d, 20)
    if w < 1 or h < 1 or w > 16384 or h > 16384 or mips < 1 then error('a broken VTF', 0) end
    frames = max(1, frames)
    local faces = floor(flags / 16384) % 2 == 1 and (minor < 5 and 7 or 6) or 1      -- TEXTUREFLAGS_ENVMAP: an environment map is not a wall
    if faces > 1 then error('an environment map', 0) end
    local start = headerSize
    if minor >= 3 then
        local n = i32(d, 68)
        for i = 0, n - 1 do
            local o = 80 + i * 8
            if byte(d, o + 1) == 0x30 and byte(d, o + 2) == 0 and byte(d, o + 3) == 0 then start = i32(d, o + 4) break end
        end
    else
        if lowW > 0 and lowH > 0 and lowFmt >= 0 then start = start + imageSize(lowFmt, lowW, lowH) end
    end
    local pick = 0
    while pick < mips - 1 and max(floor(w / 2 ^ pick), floor(h / 2 ^ pick)) > maxSide do pick = pick + 1 end
    local at = start
    for m = mips - 1, pick + 1, -1 do                       -- the smaller mips come first
        at = at + imageSize(fmt, max(1, floor(w / 2 ^ m)), max(1, floor(h / 2 ^ m))) * frames
    end
    local mw, mh = max(1, floor(w / 2 ^ pick)), max(1, floor(h / 2 ^ pick))
    local f = FORMATS[fmt]
    if not f then error('an image format of VTF that is not read (' .. tostring(fmt) .. ')', 0) end
    local px
    if f == 'DXT1' or f == 'DXT1_ONEBITALPHA' then px = dxt(d, at, mw, mh, 'DXT1')
    elseif f == 'DXT3' or f == 'DXT5' then px = dxt(d, at, mw, mh, f)
    else px = plain(d, at, mw, mh, f) end
    local n = mw * mh
    local zero, full = 0, 0
    for i = 1, n do
        local a = px[i * 4]
        if a == 0 then zero = zero + 1 elseif a == 255 then full = full + 1 end
    end
    local alpha = 'none'
    if full < n then alpha = (zero > 0 and zero + full == n) and 'cut' or (zero + full >= n * 0.9 and zero > 0) and 'cut' or 'blend' end
    local sumA = 0
    for i = 1, n do sumA = sumA + px[i * 4] end
    return { w = mw, h = mh, rgba = toString(px, n * 4), alpha = alpha, meanAlpha = sumA / n / 255, full = w, fullH = h, format = f }
end
S.parseVtf = parseVtf

-- the material of a face: { w, h, rgba, cut = it has holes (alpha test), glass = see-through, size = the width and height of the whole picture, surfaceprop }, or nil
local materials = {}
function S.material(name)
    name = lower(gsub(gsub(name, '\\', '/'), '^materials/', ''))
    if materials[name] ~= nil then return materials[name] or nil end
    materials[name] = false
    local vmt = loadVmt(name)
    local base
    if vmt then
        base = vmt['$basetexture'] or vmt['$hdrbasetexture'] or vmt['$basetexture2']
        if not base and vmt['$material'] then vmt = loadVmt(vmt['$material']) base = vmt and vmt['$basetexture'] end
    end
    base = base or (vmt == nil or vmt == false) and name or nil
    if not base then return end
    base = lower(gsub(gsub(base, '\\', '/'), '%.vtf$', ''))
    local data = S.read('materials/' .. base .. '.vtf')
    if not data then return end
    local ok, tex = pcall(parseVtf, data, S.TEXMAX)
    if not ok then debugPrint('original files: ' .. base .. '.vtf: ' .. tostring(tex)) return end
    local m = tex
    local translucent, alphatest = vmt and flag(vmt['$translucent']), vmt and flag(vmt['$alphatest'])
    m.cut = alphatest or (translucent and tex.alpha ~= 'none' and tex.meanAlpha > 0.35 and tex.alpha ~= 'blend')
    m.glass = translucent and not m.cut
    m.surfaceprop = vmt and vmt['$surfaceprop'] or nil
    m.shader = vmt and vmt.shader
    if not m.cut and not m.glass then
        -- an opaque material: no alpha at all (the alpha of a normal map or a shine is not a hole)
        m.rgba = gsub(m.rgba, '(...)(.)', '%1\255')
    end
    materials[name] = m
    return m
end
-- ===== the .nav of Counter-Strike: Source (versions 6 to 16) -> the areas of readNav in world.lua ===========================================
-- header: FEEDFACE, version, (10+: sub version), (4+: size of the .bsp), (14+: analyzed byte), (5+: places: u16 n, n x { u16 length, name }), (11+: unnamed areas byte), u32 areas
-- an area: id, flags (8: byte, 9-12: u16, 13+: u32), 3 floats north west, 3 floats south east, 2 floats (north east z, south west z), 4 x { u32 n, n ids },
--   hiding spots (byte n, n x 17), approach areas (before 15: byte n, n x 14), encounter paths (u32 n, each 11 + 5 x spots), place u16, ladders (6+: 2 x { u32 n, n ids }),
--   times (8+: 2 floats), light (11+: 4 floats), visible areas (16+: u32 n, n x 5, u32 inherits from)
-- A file whose layout is not exactly this is tried the other way round (with or without the visibility at the end): the one where all areas come out as areas wins.
local function f32(d, o) return RAW.f32(d, o) end
local function navParse(d, version, visible)
    local at = 8
    local function int4() local v = i32(d, at) at = at + 4 return v end
    if version >= 10 then at = at + 4 end
    if version >= 4 then at = at + 4 end
    if version >= 14 then at = at + 1 end
    local places = {}
    if version >= 5 then
        local n = u16(d, at)
        at = at + 2
        for i = 1, n do
            local len = u16(d, at)
            places[i] = str(d, at + 2, max(0, len - 1))
            at = at + 2 + len
        end
    end
    if version >= 11 then at = at + 1 end
    local count = int4()
    if count < 1 or count > 200000 then error('a nav mesh with ' .. count .. ' areas', 0) end
    local areas, ids = {}, {}
    for i = 1, count do
        local a = { id = int4(), links = {} }
        if version <= 8 then a.flags = u8(d, at) at = at + 1 elseif version <= 12 then a.flags = u16(d, at) at = at + 2 else a.flags = int4() end
        a.attr = a.flags % 256
        a.x0, a.y0, a.z0, a.x1, a.y1, a.z1, a.nez, a.swz = f32(d, at), f32(d, at + 4), f32(d, at + 8), f32(d, at + 12), f32(d, at + 16), f32(d, at + 20), f32(d, at + 24), f32(d, at + 28)
        at = at + 32
        for _, v in ipairs({ a.x0, a.y0, a.z0, a.x1, a.y1, a.z1, a.nez, a.swz }) do
            if v ~= v or v > 32768 or v < -32768 then error('a broken area', 0) end
        end
        if a.x1 < a.x0 or a.y1 < a.y0 then error('a broken area', 0) end
        for _ = 1, 4 do
            local n = int4()
            if n < 0 or n > 4096 then error('a broken area', 0) end
            for _ = 1, n do a.links[#a.links + 1] = int4() end
        end
        at = at + 1 + u8(d, at) * 17
        if version < 15 then at = at + 1 + u8(d, at) * 14 end
        for _ = 1, int4() do at = at + 11 + u8(d, at + 10) * 5 end
        a.place = places[u16(d, at)] or ''
        at = at + 2
        if version >= 6 then for _ = 1, 2 do local n = int4() if n < 0 or n > 4096 then error('a broken area', 0) end at = at + 4 * n end end
        if version >= 8 then at = at + 8 end
        if version >= 11 then at = at + 16 end
        if version >= 16 and visible then
            local n = int4()
            if n < 0 or n > 200000 then error('a broken area', 0) end
            at = at + 5 * n + 4
        end
        if at > #d then error('cut off', 0) end
        areas[i], ids[a.id] = a, i
    end
    for _, a in ipairs(areas) do                            -- (links are ids, as in the 1.6 file; one that points nowhere is dropped)
        local out = {}
        for _, id in ipairs(a.links) do if ids[id] then out[#out + 1] = id end end
        a.links = out
    end
    return areas
end
function S.nav(d)
    local version = i32(d, 4)
    if i32(d, 0) ~= -17958194 or version < 6 or version > 16 then error('is not a nav mesh of Source (version ' .. tostring(version) .. ')', 0) end
    local ok, a = pcall(navParse, d, version, true)
    if ok then return a end
    if version >= 16 then
        local ok2, b = pcall(navParse, d, version, false)
        if ok2 then return b end
    end
    error('a nav mesh of version ' .. version .. ' that does not read: ' .. tostring(a), 0)
end

-- one side of a sky box, as the 1.6 engine names it: 'dust' .. 'rt' -> materials/skybox/sky_dustrt.vtf (or dustrt.vtf): { w, h, rgba } or nil
local skies = {}
function S.sky(name)
    name = lower(name)
    if skies[name] ~= nil then return skies[name] or nil end
    skies[name] = false
    for _, file in ipairs({ 'sky_' .. name, name }) do
        local data = S.read('materials/skybox/' .. file .. '.vtf')
        if data then
            local ok, tex = pcall(parseVtf, data, 512)
            if ok then skies[name] = tex break end
            debugPrint('original files: ' .. file .. '.vtf: ' .. tostring(tex))
        end
    end
    return skies[name] or nil
end
function S.drop() vmts, materials, pakFiles, pakOf, skies = {}, {}, nil, nil, {} end
return S
