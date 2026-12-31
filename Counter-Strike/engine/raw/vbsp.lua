-- (engine/raw) A Source map (.bsp, VBSP version 19 to 21: Counter-Strike: Source and the other HL2 games) shaped like a GoldSrc one, so that
-- world.lua and mesh.lua read it with the code they have. bsp.lua hands every map that starts with 'VBSP' to open() here.
--   * planes, vertices, edges, surface edges and the entities are the same as in version 30 (the entities get the keys the GoldSrc ones have)
--   * the drawing tree, the leaf contents, the models, the faces and the texture infos are turned into the rows of version 30
--   * the textures are one per (material, kind of surface): tools/* and the nodraw flags become the invisible textures of GoldSrc, sky and water
--     become 'sky' and '!water'; b.textures[k].src is the material the picture is looked for under (mesh.lua finds a similar one in the .wad files)
--   * the lightmaps (RGBExp32, finer than GoldSrc's) are sampled again on a grid in the texture space of each face and handed over in the form of
--     version 30: b.d, b.light = 0, f[10] = where the face's lightmap starts. f[11], f[12] = how big a luxel is in texels, f[13..16] = lx, ly, lw, lh
--   * the collision is by brushes, not by clip hulls: M.hulls(b) gives world.lua the brushes in the coordinates of the port
-- Not read yet: displacements (their faces are left out), static props, the .nav of Source, VTF / VMT / VPK, ladder brushes.
local i32, u16, i16, f32, u8, str = RAW.i32, RAW.u16, RAW.i16, RAW.f32, RAW.u8, RAW.str
local floor, ceil, max, min, abs, sqrt, byte, char, sub, lower, find, gsub = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt, string.byte,
    string.char, string.sub, string.lower, string.find, string.gsub
local M = {}

local function has(v, f) return floor(v / f) % 2 == 1 end
local CONTENTS = { SOLID = 1, WINDOW = 2, GRATE = 8, SLIME = 0x10, WATER = 0x20, MOVEABLE = 0x4000, PLAYERCLIP = 0x10000, LADDER = 0x20000000 }
M.CONTENTS = CONTENTS

local function lumpInfo(head, i) return i32(head, 8 + 16 * i), i32(head, 12 + 16 * i), i32(head, 16 + 16 * i), i32(head, 20 + 16 * i) end
local function lump(b, i)
    if not b.lumps[i] then
        local at, len, _, four = lumpInfo(b.head, i)
        if four ~= 0 then error(b.path .. ' is compressed (a console map)', 0) end
        if at < 0 or len < 0 then error(b.path .. ' is cut off', 0) end
        b.lumps[i] = len == 0 and '' or RAW.read(b.path, at, len)
    end
    return b.lumps[i]
end
local function rows(b, i, size, row)
    local d, t = lump(b, i), {}
    local n = floor(#d / size)
    for k = 0, n - 1 do t[k] = row(d, k * size) end
    return t, n
end

-- ===== the kind of surface and its texture ==================================================================================
local function classify(mat, flags)                         -- the name of a GoldSrc texture the surface is, or nil: it is a picture
    if has(flags, 4) or has(flags, 2) or find(mat, '^tools/toolsskybox') then return 'sky' end
    if sub(mat, 1, 6) == 'tools/' then
        local t = sub(mat, 7)
        if find(t, '^toolsclip') or find(t, '^toolsplayerclip') or find(t, '^toolsnpcclip') or find(t, '^toolsinvisible') or find(t, '^toolsblock') then return 'clip' end
        if find(t, '^toolstrigger') then return 'aaatrigger' end
        if find(t, '^toolsskip') then return 'skip' end
        if find(t, '^toolshint') then return 'hint' end
        if find(t, '^toolsorigin') then return 'origin' end
        return 'null'
    end
    if has(flags, 0x80) then return 'null' end              -- SURF_NODRAW
    if has(flags, 0x200) then return 'skip' end
    if has(flags, 0x100) then return 'hint' end
    if has(flags, 0x40) then return 'aaatrigger' end
    if has(flags, 8) or find(mat, 'water') and not find(mat, 'waterfall') and not find(mat, 'watertank') then return '!water' end
end

local vparts = {}
-- the textures and the texinfo are made together: one texture per (texdata, name it gets)
local function buildTextures(b)
    if b.vtex then return end
    local data = rows(b, 2, 32, function(d, o) return { nameId = i32(d, o + 12), w = i32(d, o + 16), h = i32(d, o + 20) } end)
    local table_, strings = lump(b, 44), lump(b, 43)
    local function nameOf(id)
        local off = i32(table_, id * 4)
        local e = find(strings, '\0', off + 1, true) or #strings + 1
        return lower(gsub(sub(strings, off + 1, e - 1), '\\', '/'))
    end
    local ti, n = {}, 0
    local list, index = {}, {}
    local d = lump(b, 6)
    local count = floor(#d / 72)
    for k = 0, count - 1 do
        local o = k * 72
        local tex = i32(d, o + 68)
        local td = data[tex]
        local mat = td and nameOf(td.nameId) or ''
        local flags = i32(d, o + 64)
        local kind = classify(mat, flags)
        local key = tex .. ':' .. (kind or '')
        local at = index[key]
        if not at then
            at = n
            n = n + 1
            index[key] = at
            local w, h = td and td.w or 64, td and td.h or 64
            local name = kind or gsub(mat, '.*/', '')
            if name == '' then name = 'unknown' end
            list[at] = { name = name, w = max(1, w), h = max(1, h), src = (not kind or kind == '!water') and mat or nil }
        end
        ti[k] = { f32(d, o), f32(d, o + 4), f32(d, o + 8), f32(d, o + 12), f32(d, o + 16), f32(d, o + 20), f32(d, o + 24), f32(d, o + 28), at, flags,
            lm = { f32(d, o + 32), f32(d, o + 36), f32(d, o + 40), f32(d, o + 44), f32(d, o + 48), f32(d, o + 52), f32(d, o + 56), f32(d, o + 60) } }
    end
    b.vtex, b.vti, b.n.textures, b.n.texinfo = list, ti, n, count
    rawset(b, 'textures', list)
end
function vparts.textures(b) buildTextures(b) return b.vtex, b.n.textures end
function vparts.texinfo(b) buildTextures(b) return b.vti, b.n.texinfo end

-- ===== the trees and the models =============================================================================================
function vparts.nodes(b) return rows(b, 5, 32, function(d, o) return { i32(d, o), i32(d, o + 4), i32(d, o + 8) } end) end
local function leafRows(b)
    if b.vleaf then return end
    local _, _, ver = lumpInfo(b.head, 10)
    local size = ver == 0 and 56 or 32
    local contents, first, count = {}, {}, {}
    local d, n = lump(b, 10), 0
    n = floor(#d / size)
    for k = 0, n - 1 do
        local o = k * size
        contents[k], first[k], count[k] = i32(d, o), u16(d, o + 24), u16(d, o + 26)
    end
    b.vleaf = { contents = contents, first = first, count = count, n = n }
end
function vparts.leafs(b)                                    -- what the leaf holds, as GoldSrc has it: -1 empty, -2 solid, -3 water, -4 slime
    leafRows(b)
    local t = {}
    for k = 0, b.vleaf.n - 1 do
        local c = b.vleaf.contents[k]
        t[k] = has(c, 1) and -2 or has(c, 0x20) and -3 or has(c, 0x10) and -4 or -1
    end
    return t, b.vleaf.n
end
function vparts.models(b)                                   -- the world is 0; every one has one tree (its head node) for all four hulls
    local d = lump(b, 14)
    local t, n = {}, floor(#d / 48)
    for k = 0, n - 1 do
        local o, m = k * 48, {}
        for q = 0, 8 do m[q + 1] = f32(d, o + q * 4) end
        local head = i32(d, o + 36)
        m[10], m[11], m[12], m[13], m[14] = head, head, head, head, 0
        t[k] = m
        m[15], m[16] = i32(d, o + 40), i32(d, o + 44)
    end
    local _ = b.faces                                       -- (the faces left out change the numbers)
    local before = b.facePrefix
    for k = 0, n - 1 do
        local m = t[k]
        local first, last = m[15], m[15] + m[16]
        local top = b.facesTotal
        m[15], m[16] = before[max(0, min(first, top))], before[max(0, min(last, top))] - before[max(0, min(first, top))]
    end
    return t, n
end

-- ===== the faces and their lightmaps ========================================================================================
local LIGHT_MAX = 32                                        -- luxels along one side of a face: a lightmap of 256 x 256 would crowd the page out
local function solve3(a, b2, c, p, q, r)                    -- the inverse of the matrix with the rows a, b2, c (each x y z), nil when it has none
    local det = a[1] * (b2[2] * c[3] - b2[3] * c[2]) - a[2] * (b2[1] * c[3] - b2[3] * c[1]) + a[3] * (b2[1] * c[2] - b2[2] * c[1])
    if abs(det) < 1e-9 then return end
    local k = 1 / det
    return {
        { (b2[2] * c[3] - b2[3] * c[2]) * k, (a[3] * c[2] - a[2] * c[3]) * k, (a[2] * b2[3] - a[3] * b2[2]) * k },
        { (b2[3] * c[1] - b2[1] * c[3]) * k, (a[1] * c[3] - a[3] * c[1]) * k, (a[3] * b2[1] - a[1] * b2[3]) * k },
        { (b2[1] * c[2] - b2[2] * c[1]) * k, (a[2] * c[1] - a[1] * c[2]) * k, (a[1] * b2[2] - a[2] * b2[1]) * k },
    }
end
local DISPLAY = {}                                          -- a Source light value (0 - 255, exponent) as a byte of a GoldSrc lightmap
local function toByte(r, g, bl, e)
    local f = e >= 0 and 2 ^ e or 1 / 2 ^ (-e)
    local out = {}
    for i, c in ipairs({ r, g, bl }) do
        local lin = c * f / 255
        local shown = lin > 0 and lin ^ (1 / 2.2) or 0
        out[i] = min(255, floor(255 * min(1, shown / 1.75) ^ 1.25 + 0.5))
    end
    return out[1], out[2], out[3]
end
-- A displacement (lump 26) is a face of four corners with a grid of (2^power + 1)^2 points: a point is where the flat face has it, moved by dist along a direction (lump 33).
-- Here every four neighbours of the grid are a face of their own (a grid of power 4 is taken every second point: 8 x 8 faces), with new vertices and edges after the
-- ones of the file. The light is one colour for every one of them (the luxels at the corners, averaged); the collision stays the flat brush of the displacement.
local function dispFaces(b, d, o, info, index, light, flag)
    local dd, dv = lump(b, 26), lump(b, 33)
    local at = index * 176
    if at + 176 > #dd or i16(d, o + 8) ~= 4 then return end
    local sp = { f32(dd, at), f32(dd, at + 4), f32(dd, at + 8) }
    local vstart, power = i32(dd, at + 12), i32(dd, at + 20)
    if power < 2 or power > 4 then return end
    local size = 2 ^ power + 1
    if vstart < 0 or (vstart + size * size) * 20 > #dv then return end
    local surf, edges, verts = b.surfedges, b.edges, b.verts
    local c = {}
    for q = 0, 3 do
        local e = surf[i32(d, o + 4) + q]
        c[q + 1] = verts[e >= 0 and edges[e][1] or edges[-e][2]]
    end
    local best, bestD = 1, 1e30
    for q = 1, 4 do
        local dist = (c[q][1] - sp[1]) ^ 2 + (c[q][2] - sp[2]) ^ 2 + (c[q][3] - sp[3]) ^ 2
        if dist < bestD then best, bestD = q, dist end
    end
    c = { c[best], c[best % 4 + 1], c[(best + 1) % 4 + 1], c[(best + 2) % 4 + 1] }
    local step = power == 4 and 2 or 1
    local g = (size - 1) / step + 1
    local first = { verts = b.n.verts, edges = b.n.edges, surf = b.n.surfedges }
    local id = {}
    local nv, ne, ns = b.n.verts, b.n.edges, b.n.surfedges
    local function grid(x, y)                               -- the point of the grid x, y (0 to size - 1): its row in the verts
        local key = y * size + x
        if id[key] then return id[key] end
        local l, r, fy = c[1], c[4], y / (size - 1)
        local ax, ay, az = c[1][1] + (c[2][1] - c[1][1]) * fy, c[1][2] + (c[2][2] - c[1][2]) * fy, c[1][3] + (c[2][3] - c[1][3]) * fy
        local bx, by, bz = c[4][1] + (c[3][1] - c[4][1]) * fy, c[4][2] + (c[3][2] - c[4][2]) * fy, c[4][3] + (c[3][3] - c[4][3]) * fy
        local fx = x / (size - 1)
        local p = (vstart + key) * 20
        local dx, dy, dz, dist = f32(dv, p), f32(dv, p + 4), f32(dv, p + 8), f32(dv, p + 12)
        verts[nv] = { ax + (bx - ax) * fx + dx * dist, ay + (by - ay) * fx + dy * dist, az + (bz - az) * fx + dz * dist }
        id[key] = nv
        nv = nv + 1
        return id[key]
    end
    local W, H = i32(d, o + 36), i32(d, o + 40)
    local base = flag and i32(d, o + 20) or -1
    local function luxel(x, y)                              -- the light at a point of the grid: r g b as a GoldSrc lightmap byte
        if base < 0 or W + 1 ~= size or H + 1 ~= size then return end
        local p = base + (y * size + x) * 4
        if p + 4 > #light then return end
        local cr, cg, cb, ce = byte(light, p + 1, p + 4)
        if ce > 127 then ce = ce - 256 end
        return toByte(cr, cg, cb, ce)
    end
    local out = {}
    local style = u8(d, o + 16)
    for gy = 0, g - 2 do
        for gx = 0, g - 2 do
            local x0, y0, x1, y1 = gx * step, gy * step, (gx + 1) * step, (gy + 1) * step
            local ring = { grid(x0, y0), grid(x0, y1), grid(x1, y1), grid(x1, y0) }
            local firstSurf = ns
            for q = 1, 4 do
                edges[ne] = { ring[q], ring[q % 4 + 1] }
                surf[ns] = ne
                ne, ns = ne + 1, ns + 1
            end
            local f = { u16(d, o), u8(d, o + 2), firstSurf, 4, i16(d, o + 10), 255, 255, 255, 255, -1 }
            local rr, gg, bb, n = 0, 0, 0, 0
            for _, pt in ipairs({ { x0, y0 }, { x0, y1 }, { x1, y1 }, { x1, y0 } }) do
                local r, g2, b2 = luxel(pt[1], pt[2])
                if r then rr, gg, bb, n = rr + r, gg + g2, bb + b2, n + 1 end
            end
            local q = { f = f }
            if n > 0 then
                f[6] = style
                local sMin, tMin = 1e30, 1e30
                for _, v in ipairs(ring) do
                    local pos = verts[v]
                    sMin = min(sMin, pos[1] * info[1] + pos[2] * info[2] + pos[3] * info[3] + info[4])
                    tMin = min(tMin, pos[1] * info[5] + pos[2] * info[6] + pos[3] * info[7] + info[8])
                end
                local cr, cg, cb = char(floor(rr / n + 0.5), floor(gg / n + 0.5), floor(bb / n + 0.5))
                q.chunk = string.rep(cr .. cg .. cb, 4)
                q.lx, q.ly = floor(sMin / 16), floor(tMin / 16)
            end
            out[#out + 1] = q
        end
    end
    b.n.verts, b.n.edges, b.n.surfedges = nv, ne, ns
    return out
end
local function lit0(d, o) return i32(d, o + 20) >= 0 and u8(d, o + 16) ~= 255 end
function vparts.faces(b)
    local ti = b.texinfo
    local light = lump(b, 8)
    local d = lump(b, 7)
    local n = floor(#d / 56)
    local keep, out, chunks, size, at, cnt = {}, {}, {}, 0, 0, 0         -- keep[old] = new number
    local prefix = {}                                       -- prefix[old] = how many faces before it are kept (0-based table of n + 1)
    local surf, edges, verts, planes = b.surfedges, b.edges, b.verts, b.planes
    for k = 0, n - 1 do
        prefix[k] = cnt
        local o = k * 56
        local info = ti[i16(d, o + 10)]
        local nedges, disp = i16(d, o + 8), i16(d, o + 12)
        if info and disp >= 0 then
            local texture = b.vtex[info[9]]
            local ok, quads = false, nil
            if texture and texture.src then ok, quads = pcall(dispFaces, b, d, o, info, disp, light, lit0(d, o) and #light > 0) end
            if ok and quads then
                keep[k] = cnt
                for _, q in ipairs(quads) do
                    local f = q.f
                    if q.chunk then
                        f[10], f[11], f[12], f[13], f[14], f[15], f[16] = at, 16, 16, q.lx, q.ly, 2, 2
                        chunks[#chunks + 1] = q.chunk
                        at = at + #q.chunk
                    end
                    out[cnt] = f
                    cnt = cnt + 1
                end
            elseif not ok then debugPrint('original files: displacement ' .. disp .. ': ' .. tostring(quads)) end
        elseif info and disp < 0 and nedges >= 3 and nedges <= 256 then
            local f = { u16(d, o), u8(d, o + 2), i32(d, o + 4), nedges, i16(d, o + 10), u8(d, o + 16), u8(d, o + 17), u8(d, o + 18), u8(d, o + 19), -1 }
            keep[k] = cnt
            out[cnt] = f
            cnt = cnt + 1
            local texture = b.vtex[info[9]]
            local lit = i32(d, o + 20)
            local invisible = texture.src == nil and texture.name ~= '!water' and texture.name ~= 'sky' or texture.name == 'sky'
            local ok = lit >= 0 and f[6] ~= 255 and #light > 0 and not has(info[10], 0x400) and not invisible
            if ok then
                local P = {}
                local x0, y0, x1, y1 = 1e30, 1e30, -1e30, -1e30
                for q = 0, nedges - 1 do
                    local e = surf[f[3] + q]
                    local v = verts[e >= 0 and edges[e][1] or edges[-e][2]]
                    P[q + 1] = v
                    local s = v[1] * info[1] + v[2] * info[2] + v[3] * info[3] + info[4]
                    local t = v[1] * info[5] + v[2] * info[6] + v[3] * info[7] + info[8]
                    x0, y0, x1, y1 = min(x0, s), min(y0, t), max(x1, s), max(y1, t)
                end
                local lm = info.lm
                local lenS, lenT = sqrt(lm[1] ^ 2 + lm[2] ^ 2 + lm[3] ^ 2), sqrt(lm[5] ^ 2 + lm[6] ^ 2 + lm[7] ^ 2)
                local tS, tT = sqrt(info[1] ^ 2 + info[2] ^ 2 + info[3] ^ 2), sqrt(info[5] ^ 2 + info[6] ^ 2 + info[7] ^ 2)
                local Ls = max(1e-3, (lenS > 1e-6 and 1 / lenS or 16) * tS)      -- a luxel in texels
                local Lt = max(1e-3, (lenT > 1e-6 and 1 / lenT or 16) * tT)
                Ls, Lt = max(Ls, (x1 - x0) / (LIGHT_MAX - 1)), max(Lt, (y1 - y0) / (LIGHT_MAX - 1))
                local lx, ly = floor(x0 / Ls), floor(y0 / Lt)
                local lw, lh = ceil(x1 / Ls) - lx + 1, ceil(y1 / Lt) - ly + 1
                local W, H, mins0, mins1 = i32(d, o + 36), i32(d, o + 40), i32(d, o + 28), i32(d, o + 32)
                local base = lit
                local plane = planes[f[1]]
                local inv = solve3({ plane[1], plane[2], plane[3] }, { info[1], info[2], info[3] }, { info[5], info[6], info[7] })
                if inv and W >= 0 and H >= 0 and W < 512 and H < 512 and base + (W + 1) * (H + 1) * 4 <= #light and lw >= 1 and lh >= 1 then
                    local row = {}
                    local function sample(u, v)             -- bilinear, in luxels from the first of the face
                        u, v = max(0, min(W, u)), max(0, min(H, v))
                        local u0, v0 = min(floor(u), W), min(floor(v), H)
                        local u1, v1 = min(u0 + 1, W), min(v0 + 1, H)
                        local fu, fv = u - u0, v - v0
                        local r, g, bl = 0, 0, 0
                        for _, c in ipairs({ { u0, v0, (1 - fu) * (1 - fv) }, { u1, v0, fu * (1 - fv) }, { u0, v1, (1 - fu) * fv }, { u1, v1, fu * fv } }) do
                            local p = base + (c[2] * (W + 1) + c[1]) * 4
                            local cr, cg, cb, ce = byte(light, p + 1, p + 4)
                            if ce > 127 then ce = ce - 256 end
                            local f2 = (ce >= 0 and 2 ^ ce or 1 / 2 ^ (-ce)) / 255
                            r, g, bl = r + cr * f2 * c[3], g + cg * f2 * c[3], bl + cb * f2 * c[3]
                        end
                        local function conv(lin) return min(255, floor(255 * min(1, (lin > 0 and lin ^ (1 / 2.2) or 0) / 1.75) ^ 1.25 + 0.5)) end
                        return conv(r), conv(g), conv(bl)
                    end
                    for j = 0, lh - 1 do
                        for i = 0, lw - 1 do
                            local s, t = (lx + i) * Ls, (ly + j) * Lt
                            local rs, rt = s - info[4], t - info[8]
                            local rd = plane[4]
                            local px = inv[1][1] * rd + inv[1][2] * rs + inv[1][3] * rt
                            local py = inv[2][1] * rd + inv[2][2] * rs + inv[2][3] * rt
                            local pz = inv[3][1] * rd + inv[3][2] * rs + inv[3][3] * rt
                            local u = px * lm[1] + py * lm[2] + pz * lm[3] + lm[4] - mins0
                            local v = px * lm[5] + py * lm[6] + pz * lm[7] + lm[8] - mins1
                            local r, g, bl = sample(u, v)
                            row[#row + 1] = char(r, g, bl)
                        end
                    end
                    chunks[#chunks + 1] = table.concat(row)
                    f[10], f[11], f[12], f[13], f[14], f[15], f[16] = at, Ls, Lt, lx, ly, lw, lh
                    at = at + lw * lh * 3
                else
                    f[6] = 255
                end
            else
                f[6] = 255
            end
        end
    end
    prefix[n] = cnt
    b.sourceD = table.concat(chunks)
    b.faceMap, b.facePrefix, b.facesTotal = keep, prefix, n
    return out, cnt
end
function vparts.d(b) local _ = b.faces return b.sourceD end

-- ===== the entities =========================================================================================================
local MAPPED = { func_brush = 'func_wall', func_simpleladder = 'func_ladder', func_breakable_surf = 'func_breakable' }
local function normalise(b, list)
    for _, e in ipairs(list) do
        local c = e.classname
        if c == 'func_brush' and e.solidity == '1' then e.classname = 'func_illusionary' c = e.classname       -- (never solid: only to be seen)
        elseif MAPPED[c] then e.classname = MAPPED[c] c = e.classname end
        if e.movedir and not e.angle then                   -- the way a door goes: pitch yaw (-90: up)
            local p, y = string.match(e.movedir, '(%S+)%s+(%S+)')
            p, y = tonumber(p) or 0, tonumber(y) or 0
            e.angle = p <= -45 and '-1' or p >= 45 and '-2' or tostring(y)
        end
        if e.spawnpos == '1' then e.spawnflags = tostring((tonumber(e.spawnflags) or 0) % 2 == 1 and (tonumber(e.spawnflags) or 0) or (tonumber(e.spawnflags) or 0) + 1) end
        if c == 'func_buyzone' and e.TeamNum then e.team = ({ ['2'] = '1', ['3'] = '2' })[e.TeamNum] or '0' end
        if e.classname == 'worldspawn' and e.skyname then e.skyname = gsub(lower(e.skyname), '^sky_', '') end
    end
    return list
end
function vparts.entities(b)
    local list = M.shared.parts.entities(b)
    return normalise(b, list), #list
end

-- ===== the brushes, for the traces ==========================================================================================
-- M.hulls(b, ox, oy): the planes in the coordinates of the port (arrays from 0 like GoldSrc's) and
--   tree = { p = {node -> plane}, a = {node -> child}, b = ..., leaf = { first = {leaf -> index of its first brush}, count = {} }, brushOf = { index -> brush } }
--   (a child < 0 is the leaf -1 - child); brush: contents, first side, number of sides; sides: plane of a side
function M.hulls(b, ox, oy)
    local d, n = lump(b, 1), 0
    local nx, ny, nz, pd = {}, {}, {}, {}
    for o = 0, #d - 20, 20 do
        local x, y = f32(d, o), f32(d, o + 4)
        nx[n], ny[n], nz[n], pd[n] = x, -y, f32(d, o + 8), f32(d, o + 12) + x * ox - y * oy
        n = n + 1
    end
    leafRows(b)
    local tree = { p = {}, a = {}, b = {} }
    local nodes = b.nodes
    local count = 0
    for k = 0, b.n.nodes - 1 do
        local r = nodes[k]
        if not r then break end
        if not nx[r[1]] then error('a broken tree', 0) end
        tree.p[k], tree.a[k], tree.b[k] = r[1], r[2], r[3]
        count = count + 1
    end
    -- (a tree that goes round in circles would hang a trace)
    local state = {}
    local function walk(k, depth)
        if k < 0 then return end
        if depth > 512 or state[k] == 1 then error('a broken tree', 0) end
        if state[k] == 2 then return end
        if not tree.p[k] then error('a broken tree', 0) end
        state[k] = 1
        walk(tree.a[k], depth + 1)
        walk(tree.b[k], depth + 1)
        state[k] = 2
    end
    for _, m in pairs(b.models) do walk(m[10], 0) end
    local lb = rows(b, 17, 2, function(dd, o) return u16(dd, o) end)
    local bd = rows(b, 18, 12, function(dd, o) return { i32(dd, o), i32(dd, o + 4), i32(dd, o + 8) } end)
    local sides = rows(b, 19, 8, function(dd, o) return u16(dd, o) end)
    -- what a brush is to a trace: 1 solid, 2 window, 4 grate, 8 player clip, 16 moveable (added up; bsp_world.lua has a table of what each kind stops)
    local first, num, kind = {}, {}, {}
    for k, r in pairs(bd) do
        first[k], num[k] = r[1], r[2]
        local c = r[3]
        kind[k] = (has(c, CONTENTS.SOLID) and 1 or 0) + (has(c, CONTENTS.WINDOW) and 2 or 0) + (has(c, CONTENTS.GRATE) and 4 or 0)
            + (has(c, CONTENTS.PLAYERCLIP) and 8 or 0) + (has(c, CONTENTS.MOVEABLE) and 16 or 0)
    end
    local leafs = b.leafs                                   -- the same tree with what the leaves hold (-1, -2, -3, -4) in place of their numbers: for the points
    local draw = { p = tree.p, a = {}, b = {} }
    for k, c in pairs(tree.a) do draw.a[k] = c < 0 and leafs[-1 - c] or c end
    for k, c in pairs(tree.b) do draw.b[k] = c < 0 and leafs[-1 - c] or c end
    return {
        nx, ny, nz, pd, false, draw, planes = n, nodes = count,
        brush = { tree = tree, leafFirst = b.vleaf.first, leafCount = b.vleaf.count, leafBrush = lb, brushFirst = first, brushNum = num, brushKind = kind,
            sidePlane = sides },
    }
end

function M.open(path, name, shared)
    M.shared = shared
    local head = RAW.read(path, 0, 1036)
    local ver = i32(head, 4)
    if ver < 19 or ver > 21 then error(path .. ' is a Source map of version ' .. ver .. ' (19 to 21 are read)', 0) end
    local b = { path = path, name = name, head = head, lumps = {}, n = {}, source = true, light = 0, lights = 0 }
    b.lights = 0
    return setmetatable(b, { __index = function(t, k)
        if vparts[k] then
            local v, n = vparts[k](t)
            t.n[k] = n or t.n[k]
            rawset(t, k, v)
            if k == 'd' then rawset(t, 'lights', #v) end
            return v
        end
        if k == 'lump' then return lump end
        if shared.parts[k] and (k == 'planes' or k == 'verts' or k == 'edges' or k == 'surfedges') then
            local v, n = shared.parts[k](t)
            t.n[k] = n
            rawset(t, k, v)
            return v
        end
        if k == 'points' then return shared.points end
        if k == 'lights' then local _ = t.d return rawget(t, 'lights') end
        return nil
    end })
end
M.lump = lump
return M
