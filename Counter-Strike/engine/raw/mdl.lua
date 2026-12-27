-- (engine/raw) A GoldSrc studio model (.mdl, IDST version 10): the class Mdl of dev-tools/goldsrc_mdl.py. Lists count from 1; bone and texture NUMBERS stay as in the file (from 0).
local i32, i16, u16, f32, u8, str = RAW.i32, RAW.i16, RAW.u16, RAW.f32, RAW.u8, RAW.str
local floor, sin, cos, acos, sqrt, abs, min, max = math.floor, math.sin, math.cos, math.acos, math.sqrt, math.abs, math.min, math.max
local M = {}
M.__index = M
local open = {}
local function limit(n, most, what)                         -- (a broken file must not keep the game busy; the limits lie well above those of GoldSrc)
    if n < 0 or n > most then error(n .. ' ' .. what, 0) end
    return n
end

function M.open(file)                                       -- 'models/v_ak47.mdl' -> the model, or nil when there is none. Kept until M.drop()
    if open[file] then return open[file] end
    local path = RAW.find(file)
    if not path then return end
    local d = RAW.read(path, 0, 244)
    if not d or #d < 244 or string.sub(d, 1, 4) ~= 'IDST' or i32(d, 4) ~= 10 then error(path .. ' is not a studio model', 0) end
    local function head(i) return i32(d, 140 + i * 4) end
    for i, most in pairs({ [0] = 256, [4] = 1024, [6] = 4096, [10] = 512, [13] = 512, [14] = 512, [16] = 64, [18] = 1024 }) do limit(head(i), most, 'parts in list ' .. i) end
    local pixels, last = head(12), 0                        -- most of the file is the pixels of its textures, at the end: those are left out
    for _, i in ipairs({ 1, 3, 5, 7, 9, 11, 15, 17, 19 }) do last = max(last, head(i)) end
    d = RAW.read(path, 0, head(10) > 0 and pixels > last and pixels or nil)
    local m = setmetatable({ path = path, d = d, bones = {}, seqs = {}, textures = {}, families = {}, attachments = {}, hitboxes = {}, bodyparts = {}, bone = {} }, M)
    for i = 0, head(0) - 1 do
        local b, e = head(1) + i * 112, nil
        e = { name = str(d, b, 32), parent = i32(d, b + 32) }
        for c = 1, 6 do e[c], e[c + 6] = f32(d, b + 60 + c * 4), f32(d, b + 84 + c * 4) end        -- 1-6 the values, 7-12 the scales
        m.bones[i + 1], m.bone[e.name] = e, i
    end
    for i = 0, head(6) - 1 do
        local s = head(7) + i * 176
        local q = { name = str(d, s, 32), fps = f32(d, s + 32), flags = i32(d, s + 36), frames = i32(d, s + 56), motiontype = i32(d, s + 68), motionbone = i32(d, s + 72),
                    blends = i32(d, s + 120), anim = i32(d, s + 124), blendtype = { i32(d, s + 128), i32(d, s + 132) },
                    blendstart = { f32(d, s + 136), f32(d, s + 140) }, blendend = { f32(d, s + 144), f32(d, s + 148) }, events = {} }
        local at = i32(d, s + 52)
        for e = 0, limit(i32(d, s + 48), 1024, 'events') - 1 do q.events[e + 1] = { i32(d, at + e * 76), i32(d, at + e * 76 + 4), str(d, at + e * 76 + 12, 64) } end
        table.sort(q.events, function(a, b) return a[1] < b[1] or a[1] == b[1] and a[2] < b[2] end)
        m.seqs[i + 1] = q
        m.seqs[q.name] = m.seqs[q.name] or q
    end
    for i = 0, head(10) - 1 do                              -- the pixels stay in the file: at `at`, w x h bytes, then the palette (768 bytes)
        local t = head(11) + i * 80
        m.textures[i] = { name = str(d, t, 64), flags = i32(d, t + 64), w = i32(d, t + 68), h = i32(d, t + 72), at = i32(d, t + 76) }
    end
    local refs = head(13)
    for f = 0, head(14) - 1 do
        local t = {}
        for k = 0, refs - 1 do t[k] = i16(d, head(15) + (f * refs + k) * 2) end
        m.families[f] = t
    end
    for i = 0, head(18) - 1 do
        local a = head(19) + i * 88
        m.attachments[i + 1] = { i32(d, a + 36), f32(d, a + 40), f32(d, a + 44), f32(d, a + 48) }       -- bone, x, y, z
    end
    for i = 0, head(4) - 1 do
        local a, t = head(5) + i * 32, nil
        t = { i32(d, a), i32(d, a + 4) }                    -- bone, group, mins, maxs
        for k = 0, 5 do t[k + 3] = f32(d, a + 8 + k * 4) end
        m.hitboxes[i + 1] = t
    end
    for i = 0, head(16) - 1 do
        local p = head(17) + i * 76
        local part = { name = str(d, p, 64), base = i32(d, p + 68), count = i32(d, p + 64), at = i32(d, p + 72) }
        m.bodyparts[i + 1] = part
    end
    open[file] = m
    return m
end
function M.drop() open = {} end

function M:model(part, k)                                   -- the k-th (from 0) model of body part `part` (from 1): vertices and triangles, made once
    local p, d = self.bodyparts[part], self.d
    p.models = p.models or {}
    if p.models[k] then return p.models[k] end
    local a = p.at + k * 112
    local r = { name = str(d, a, 64), meshes = {}, n = i32(d, a + 80), v = {}, vbone = {}, norms = {}, nbone = {} }
    local nmesh, mesh, vinfo, vi, nn, ninfo, ni = i32(d, a + 72), i32(d, a + 76), i32(d, a + 84), i32(d, a + 88), i32(d, a + 92), i32(d, a + 96), i32(d, a + 100)
    limit(r.n, 16384, 'vertices') limit(nn, 16384, 'normals') limit(nmesh, 512, 'meshes')
    local left = 262144
    for i = 0, r.n * 3 - 1 do r.v[i] = f32(d, vi + i * 4) end               -- x y z of vertex i: v[i * 3] ..
    for i = 0, r.n - 1 do r.vbone[i] = u8(d, vinfo + i) end
    for i = 0, nn * 3 - 1 do r.norms[i] = f32(d, ni + i * 4) end
    for i = 0, nn - 1 do r.nbone[i] = u8(d, ninfo + i) end
    for i = 0, nmesh - 1 do                                 -- { skinref = , flat list of corners: vertex, normal, s, t; three corners a triangle }
        local t, q, n = { skinref = i32(d, mesh + i * 20 + 8) }, i32(d, mesh + i * 20 + 4), 0
        while true do
            local count = i16(d, q)
            q = q + 2
            if count == 0 then break end
            local fan = count < 0
            count = abs(count)
            left = limit(left - count, 262144, 'corners left')
            for j = 2, count - 1 do
                local x, y, z = j - 2, j - 1, j
                if fan then x, y = 0, j - 1 elseif j % 2 == 1 then x, y = j - 1, j - 2 end
                for _, c in ipairs({ x, y, z }) do
                    local o = q + c * 8
                    t[n + 1], t[n + 2], t[n + 3], t[n + 4] = i16(d, o), i16(d, o + 2), i16(d, o + 4), i16(d, o + 6)
                    n = n + 4
                end
            end
            q = q + count * 8
        end
        r.meshes[i + 1] = t
    end
    p.models[k] = r
    return r
end
function M:texture(skinref, family) local f = self.families[family or 0] return self.textures[f and f[skinref] or skinref] end

-- ===== animation: positions and rotations as flat lists, bone b (from 0) at pos[b * 3 + 1 ..] and quat[b * 4 + 1 ..] ===========================
local function channel(d, p, k)
    local valid, total = u8(d, p), u8(d, p + 1)
    while total <= k do
        if total == 0 then error('an empty animation channel', 0) end
        k = k - total
        p = p + (valid + 1) * 2
        valid, total = u8(d, p), u8(d, p + 1)
    end
    return i16(d, p + (valid > k and k + 1 or valid) * 2)
end
function M.angleQuat(r, p, y)
    local sy, cy, sp, cp, sr, cr = sin(y * 0.5), cos(y * 0.5), sin(p * 0.5), cos(p * 0.5), sin(r * 0.5), cos(r * 0.5)
    return sr * cp * cy - cr * sp * sy, cr * sp * cy + sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy
end
function M:channels(seq, frame, blend)                      -- one whole frame; the lists are kept and shared: don't write in them
    seq.cache = seq.cache or {}
    local key = (blend or 0) * 4096 + frame
    local c = seq.cache[key]
    if c then return c[1], c[2] end
    local pos, quat, d, n, v = {}, {}, self.d, #self.bones, {}
    for i = 0, n - 1 do
        local b, a = self.bones[i + 1], seq.anim + ((blend or 0) * n + i) * 12
        for k = 0, 5 do
            local off = u16(d, a + k * 2)
            v[k + 1] = b[k + 1] + (off ~= 0 and channel(d, a + off, frame) * b[k + 7] or 0)
        end
        pos[i * 3 + 1], pos[i * 3 + 2], pos[i * 3 + 3] = v[1], v[2], v[3]
        quat[i * 4 + 1], quat[i * 4 + 2], quat[i * 4 + 3], quat[i * 4 + 4] = M.angleQuat(v[4], v[5], v[6])
    end
    seq.cache[key] = { pos, quat }
    return pos, quat
end
function M.slerp(a, b, t)                                   -- lists of quaternions, the shortest way (as goldsrc_mdl.slerp)
    local out = {}
    for i = 1, #a, 4 do
        local a1, a2, a3, a4, b1, b2, b3, b4 = a[i], a[i + 1], a[i + 2], a[i + 3], b[i], b[i + 1], b[i + 2], b[i + 3]
        local dot = a1 * b1 + a2 * b2 + a3 * b3 + a4 * b4
        if dot < 0 then b1, b2, b3, b4, dot = -b1, -b2, -b3, -b4, -dot end
        dot = min(dot, 1)
        local s, u = 1 - t, t
        if dot <= 0.9995 then
            local theta = acos(dot)
            local st = sin(theta)
            s, u = sin(s * theta) / st, sin(t * theta) / st
        end
        local x, y, z, w = a1 * s + b1 * u, a2 * s + b2 * u, a3 * s + b3 * u, a4 * s + b4 * u
        local l = max(sqrt(x * x + y * y + z * z + w * w), 1e-12)
        out[i], out[i + 1], out[i + 2], out[i + 3] = x / l, y / l, z / l, w / l
    end
    return out
end
function M:pose(seq, frame, blend)                          -- between two frames
    local f0 = floor(frame) % max(seq.frames, 1)
    local f1, t = min(f0 + 1, seq.frames - 1), frame - floor(frame)
    local p0, q0 = self:channels(seq, f0, blend)
    if t < 1e-6 or f1 == f0 then return p0, q0 end
    local p1, q1 = self:channels(seq, f1, blend)
    local pos = {}
    for i = 1, #p0 do pos[i] = p0[i] * (1 - t) + p1[i] * t end
    return pos, M.slerp(q0, q1, t)
end
function M.concat(a, b)                                     -- 3x4 matrices as 12 numbers, row after row
    local r = {}
    for i = 0, 8, 4 do
        local x, y, z = a[i + 1], a[i + 2], a[i + 3]
        r[i + 1] = x * b[1] + y * b[5] + z * b[9]
        r[i + 2] = x * b[2] + y * b[6] + z * b[10]
        r[i + 3] = x * b[3] + y * b[7] + z * b[11]
        r[i + 4] = x * b[4] + y * b[8] + z * b[12] + a[i + 4]
    end
    return r
end
function M.matrix(x, y, z, w, p1, p2, p3)
    return { 1 - 2 * y * y - 2 * z * z, 2 * x * y - 2 * w * z, 2 * x * z + 2 * w * y, p1,
             2 * x * y + 2 * w * z, 1 - 2 * x * x - 2 * z * z, 2 * y * z - 2 * w * x, p2,
             2 * x * z - 2 * w * y, 2 * y * z + 2 * w * x, 1 - 2 * x * x - 2 * y * y, p3 }
end
function M:world(pos, quat, merge)                          -- bone number -> its matrix. merge: { bone name = matrix } go before its own (StudioMergeBones)
    local out = {}
    for i, b in ipairs(self.bones) do
        local own = merge and merge[b.name]
        if not own then
            local p, q = i * 3 - 3, i * 4 - 4
            own = M.matrix(quat[q + 1], quat[q + 2], quat[q + 3], quat[q + 4], pos[p + 1], pos[p + 2], pos[p + 3])
            if b.parent >= 0 then own = M.concat(out[b.parent], own) end
        end
        out[i - 1] = own
    end
    return out
end
function M.skin(r, world)                                   -- the vertices of a model (self:model) in a pose: a flat list from 0, x y z
    local out, v, vbone = {}, r.v, r.vbone
    for i = 0, r.n - 1 do
        local m, o = world[vbone[i]], i * 3
        local x, y, z = v[o], v[o + 1], v[o + 2]
        out[o] = m[1] * x + m[2] * y + m[3] * z + m[4]
        out[o + 1] = m[5] * x + m[6] * y + m[7] * z + m[8]
        out[o + 2] = m[9] * x + m[10] * y + m[11] * z + m[12]
    end
    return out
end
return M
