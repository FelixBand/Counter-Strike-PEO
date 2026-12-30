-- (engine/raw) A GoldSrc map (.bsp, version 30): its lumps as tables, with every index counting from 0 as in the file.
local i32, u16, i16, f32, u8, str = RAW.i32, RAW.u16, RAW.i16, RAW.f32, RAW.u8, RAW.str
local M, last = {}, nil

-- how many of them: rows of `size` bytes in lump i, each made by row(offset)
local function rows(b, i, size, row)
    local t, n = {}, math.floor(#b:lump(i) / size)
    for k = 0, n - 1 do t[k] = row(k * size) end
    return t, n
end
local parts = {}                                            -- each made when it is first asked for
function parts.entities(b)                                  -- a list from 1: { classname = , origin = , ... }; b.order[k] = its keys as they stand
    local out = {}
    b.order = {}
    local text, at, till = b:lump(0), 0, 0
    while true do                                           -- (not '{(.-)}': a file full of { without a } would take minutes)
        at = string.find(text, '{', till + 1, true)
        till = at and string.find(text, '}', at + 1, true)
        if not till then break end
        local block, e, order = string.sub(text, at + 1, till - 1), {}, {}
        for key, value in string.gmatch(block, '"([^"]*)"%s+"([^"]*)"') do
            if e[key] == nil then order[#order + 1] = key end
            e[key] = value
        end
        out[#out + 1], b.order[#out + 1] = e, order
    end
    return out
end
function parts.planes(b) local d = b:lump(1) return rows(b, 1, 20, function(o) return { f32(d, o), f32(d, o + 4), f32(d, o + 8), f32(d, o + 12) } end) end
function parts.verts(b) local d = b:lump(3) return rows(b, 3, 12, function(o) return { f32(d, o), f32(d, o + 4), f32(d, o + 8) } end) end
function parts.nodes(b) local d = b:lump(5) return rows(b, 5, 24, function(o) return { i32(d, o), i16(d, o + 4), i16(d, o + 6) } end) end            -- plane, front, back
function parts.texinfo(b)                                   -- { sx, sy, sz, s offset, tx, ty, tz, t offset, texture, flags }
    local d = b:lump(6)
    return rows(b, 6, 40, function(o)
        return { f32(d, o), f32(d, o + 4), f32(d, o + 8), f32(d, o + 12), f32(d, o + 16), f32(d, o + 20), f32(d, o + 24), f32(d, o + 28), i32(d, o + 32), i32(d, o + 36) }
    end)
end
function parts.faces(b)                                     -- { plane, side, first edge, edges, texinfo, style 1-4, light offset }
    local d = b:lump(7)
    return rows(b, 7, 20, function(o)
        return { u16(d, o), u16(d, o + 2), i32(d, o + 4), u16(d, o + 8), u16(d, o + 10), u8(d, o + 12), u8(d, o + 13), u8(d, o + 14), u8(d, o + 15), i32(d, o + 16) }
    end)
end
function parts.clip(b) local d = b:lump(9) return rows(b, 9, 8, function(o) return { i32(d, o), i16(d, o + 4), i16(d, o + 6) } end) end
function parts.leafs(b) local d = b:lump(10) return rows(b, 10, 28, function(o) return i32(d, o) end) end
function parts.edges(b) local d = b:lump(12) return rows(b, 12, 4, function(o) return { u16(d, o), u16(d, o + 2) } end) end
function parts.surfedges(b) local d = b:lump(13) return rows(b, 13, 4, function(o) return i32(d, o) end) end
function parts.models(b)                                    -- { mins 1-3, maxs 4-6, origin 7-9, head nodes 10-13, leafs, first face, faces }
    local d = b:lump(14)
    return rows(b, 14, 64, function(o)
        local m = {}
        for k = 0, 8 do m[k + 1] = f32(d, o + k * 4) end
        for k = 9, 15 do m[k + 1] = i32(d, o + k * 4) end
        return m
    end)
end
function parts.textures(b)                                  -- { name, w, h, at = its offset in the file or nil when its pixels are in a .wad }
    local at, length, t = i32(b.head, 20), i32(b.head, 24), {}
    local all = length < 100000 and b:lump(2)               -- (with the pixels in it: only the heads of the pictures are read)
    local n = i32(all or RAW.read(b.path, at, 4), 0)
    if n < 0 or n * 4 + 4 > length then error(b.path .. ' is cut off', 0) end
    local list = all or RAW.read(b.path, at, 4 + n * 4)
    for k = 0, n - 1 do
        local o = i32(list, 4 + k * 4)
        if o >= 0 then
            local d, p = all or RAW.read(b.path, at + o, 40), all and o or 0
            t[k] = { name = string.lower(str(d, p, 16)), w = i32(d, p + 16), h = i32(d, p + 20), at = i32(d, p + 24) ~= 0 and at + o or nil }
        else
            t[k] = { name = '', w = 16, h = 16 }
        end
    end
    return t, n
end
function parts.d(b) return RAW.read(b.path) end             -- the whole file
function M.lump(b, i)                                       -- the bytes of one part of the file
    if not b.lumps[i] then b.lumps[i] = RAW.read(b.path, i32(b.head, 4 + 8 * i), i32(b.head, 8 + 8 * i)) end
    return b.lumps[i]
end
function M.points(b, f)                                     -- the corners of a face, a list from 1 of { x, y, z }
    local out = {}
    for k = f[3], f[3] + f[4] - 1 do
        local e = b.surfedges[k]
        out[#out + 1] = b.verts[e >= 0 and b.edges[e][1] or b.edges[-e][2]]
    end
    return out
end

-- the map `name`, or nil. b.n.<part> = how many. The last one is kept (mesh, world and materials are all asked for one map); M.drop() lets it go.
function M.open(name)
    local path = RAW.find('maps/' .. name .. '.bsp')
    if not path then return end
    if last and last.path == path then return last end
    if string.sub(RAW.read(path, 0, 4), 1, 4) == 'VBSP' then       -- Counter-Strike: Source (engine/raw/vbsp.lua)
        M.parts = parts
        last = RAW.module('vbsp').open(path, name, M)
        return last
    end
    local head = RAW.read(path, 0, 124)
    if i32(head, 0) ~= 30 then error(path .. ' is not a GoldSrc (version 30) map', 0) end
    local b = { path = path, name = name, head = head, lumps = {}, n = {} }
    b.light, b.lights = i32(head, 68), i32(head, 72)        -- the lightmaps: where they start in the file, and their bytes
    last = setmetatable(b, { __index = function(t, k)
        if not parts[k] then return M[k] end
        local v, n = parts[k](t)
        t.n[k] = n
        rawset(t, k, v)
        return v
    end })
    return last
end
M.parts = parts
function M.drop() last = nil end
return M
