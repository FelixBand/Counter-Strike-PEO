-- (engine/raw) The light at a point of a map, as GoldSrc finds it for what is not part of the map (R_LightPoint): a line is followed down from the point
-- until it meets a face, and the colour is the lightmap of that face where the line meets it. Used for the view model.
local B = RAW.module('bsp')
local floor, ceil, sqrt = math.floor, math.ceil, math.sqrt
local byte = string.byte
local M, cur = {}, nil

local function f32(x)                                       -- x as a 32 bit float: the extents of a face are floats in the engine (see engine/raw/mesh.lua)
    if x == 0 or x ~= x then return x end
    local m, e = math.frexp(x)
    local r = m * 16777216
    local fl = floor(r)
    local d = r - fl
    if d > 0.5 or (d == 0.5 and fl % 2 == 1) then fl = fl + 1 end
    return math.ldexp(fl / 16777216, e)
end

local function open(map)
    if cur and cur.map == map then return cur end
    cur = nil
    local b = B.open(map)
    if not b or b.source or b.lights <= 0 then return nil end     -- (a Source map: the lightmaps are not those of GoldSrc, the view model is not lit by them yet)
    local world = b.models[0]
    local nd = b:lump(5)
    local nodes = {}
    for k = 0, #nd / 24 - 1 do
        local o = k * 24
        nodes[k] = { RAW.i32(nd, o), RAW.i16(nd, o + 4), RAW.i16(nd, o + 6), RAW.u16(nd, o + 20), RAW.u16(nd, o + 22) }     -- plane, front, back, first face, faces
    end
    cur = { map = map, planes = b.planes, nodes = nodes, faces = b.faces, texinfo = b.texinfo, root = world[10], d = b.d, light = b.light, lights = b.lights,
            ox = 64 - world[1], oy = world[5] + 64, b = b, extents = {} }
    return cur
end

local function extents(c, i)                                -- of face i: first texel (s, t), size in texels, or false
    local e = c.extents[i]
    if e ~= nil then return e end
    local f, b = c.faces[i], c.b
    local ti = c.texinfo[f[5]]
    e = false
    if ti and f[4] >= 3 then
        local a1, a2, a3, a4, b1, b2, b3, b4 = unpack(ti, 1, 8)
        local s0, t0, s1, t1 = 1e30, 1e30, -1e30, -1e30
        for _, v in ipairs(B.points(b, f)) do
            local s, t = f32(v[1] * a1 + v[2] * a2 + v[3] * a3 + a4), f32(v[1] * b1 + v[2] * b2 + v[3] * b3 + b4)
            if s < s0 then s0 = s end
            if s > s1 then s1 = s end
            if t < t0 then t0 = t end
            if t > t1 then t1 = t end
        end
        local lx, ly = floor(s0 / 16), floor(t0 / 16)
        e = { lx, ly, ceil(s1 / 16) - lx + 1, ceil(t1 / 16) - ly + 1 }
    end
    c.extents[i] = e
    return e
end

-- the colour (r, g, b: 0 to 255) of the face of the node that the point (x, y, z) is on, or false: none; nil: not on a face of it
local function onFaces(c, node, x, y, z)
    for i = node[4], node[4] + node[5] - 1 do
        local f = c.faces[i]
        local ti = c.texinfo[f[5]]
        if ti and ti[10] % 2 == 0 then                      -- (not a sky or other special face: their texinfo flag 1)
            local s = x * ti[1] + y * ti[2] + z * ti[3] + ti[4]
            local t = x * ti[5] + y * ti[6] + z * ti[7] + ti[8]
            local e = extents(c, i)
            if e then
                local ds, dt = floor(s / 16) - e[1], floor(t / 16) - e[2]
                -- (the engine: the point must lie within the extents, in units: s - texturemins <= extents)
                if s >= e[1] * 16 and t >= e[2] * 16 and s - e[1] * 16 <= (e[3] - 1) * 16 and t - e[2] * 16 <= (e[4] - 1) * 16 then
                    if f[10] < 0 or f[6] == 255 then return false end
                    local at = c.light + f[10] + (dt * e[3] + ds) * 3
                    if at + 3 > c.light + c.lights then return false end
                    return { byte(c.d, at + 1, at + 3) }
                end
            end
        end
    end
end

-- RecursiveLightPoint: from p1 to p2 through the tree, the nearest face that has a lightmap
local function walk(c, n, x1, y1, z1, x2, y2, z2, depth)
    if n < 0 or depth > 64 then return nil end
    local node = c.nodes[n]
    local pl = c.planes[node[1]]
    local front = x1 * pl[1] + y1 * pl[2] + z1 * pl[3] - pl[4]
    local back = x2 * pl[1] + y2 * pl[2] + z2 * pl[3] - pl[4]
    local side = front < 0 and 2 or 1
    local child = side == 1 and node[2] or node[3]
    if (back < 0) == (front < 0) then return walk(c, child, x1, y1, z1, x2, y2, z2, depth + 1) end
    local frac = front / (front - back)
    local mx, my, mz = x1 + (x2 - x1) * frac, y1 + (y2 - y1) * frac, z1 + (z2 - z1) * frac
    local r = walk(c, child, x1, y1, z1, mx, my, mz, depth + 1)
    if r ~= nil then return r end
    r = onFaces(c, node, mx, my, mz)
    if r ~= nil then return r end
    return walk(c, side == 1 and node[3] or node[2], mx, my, mz, x2, y2, z2, depth + 1)
end

-- r, g, b (0 to 255) of the light at a point of the game (its coordinates, not the file's), or nil: no light to be found
function M.at(map, gx, gy, gz)
    local c = open(map)
    if not c then return nil end
    local x, y = gx - c.ox, c.oy - gy                       -- (the file's coordinates: see hulls in engine/raw/world.lua)
    local r = walk(c, c.root, x, y, gz, x, y, gz - 2048, 0)
    if r then return r[1], r[2], r[3] end
    return nil
end
function M.drop() cur = nil end
return M
