-- (engine/raw) Everybody and everything seen from outside, out of the .mdl files: players, VIP, hostages, bomb, grenades, the weapons in the hand and where
-- that hand is.
-- The ~1000 poses of a body are not worked out while loading: the first line of its text ends with "lazy", only pose 0 has positions in it, and M.pose
-- gives those of another one when it is first shown (see addPose in engine/bsp_world.lua).
local Mdl = RAW.module('mdl')
local floor, sin, acos, sqrt, max, min = math.floor, math.sin, math.acos, math.sqrt, math.max, math.min
local format, concat = string.format, table.concat
local M = {}
LEG_DZ, HIP_DROP = {}, {}                                   -- (globals, per team: 0 and 1; see engine/frame.lua)

local function open(file) return Mdl.open('models/' .. file .. '.mdl') or error('no ' .. file .. '.mdl', 0) end
local function sequence(m, name)
    local q = m.seqs[name]
    if not q or q.frames < 1 then error(m.path .. ': no sequence ' .. name, 0) end
    return q
end
local function bone(m, name) return m.bone[name] or error(m.path .. ': no bone ' .. name, 0) end

-- ===== pictures: textures of models in one, a list of { path, t = texture } that get their place x, y ===============================
local function texture(list, m, t)                          -- the entry of texture t; one that looks the same is used for both
    if not t then error(m.path .. ': no texture', 0) end
    if list[t] then return list[t] end
    local size = t.w * t.h + 768
    for _, e in ipairs(list) do
        if e.t.name == t.name and e.t.w == t.w and e.t.h == t.h and RAW.host.read(e.path, e.t.at, size) == RAW.host.read(m.path, t.at, size) then list[t] = e return e end
    end
    local e = { path = m.path, t = t, no = #list + 1, x = 0, y = 0 }
    list[t], list[e.no] = e, e
    return e
end
-- width: side by side, the highest first (without it: below each other); pad: room between them, with the last column and row once more in it. Gives its
-- size and the function that makes it: last of all, so that a file that breaks leaves no picture behind
local function picture(key, list, width, pad)
    local commands, order, x, y, shelf, wide = {}, {}, 0, 0, 0, width or 0
    for i, e in ipairs(list) do order[i] = e end
    if width then table.sort(order, function(a, b) return a.t.h > b.t.h or a.t.h == b.t.h and a.no < b.no end) end
    for _, e in ipairs(order) do
        local w, h, palette = e.t.w, e.t.h, e.t.at + e.t.w * e.t.h
        if not width or x + w + (pad or 0) > width then x, y, shelf = 0, y + shelf + (width and pad or 0), 0 end
        e.x, e.y = x, y
        x, shelf, wide = x + w + (pad or 0), max(shelf, h), max(wide, w)
        if floor(e.t.flags / 64) % 2 == 1 then              -- the last colour is a hole
            local p, rgba = RAW.read(e.path, palette, 768), {}
            for c = 0, 255 do
                for k = 1, 3 do rgba[c * 4 + k] = RAW.u8(p, c * 3 + k - 1) end
                rgba[c * 4 + 4] = c < 255 and 255 or 0
            end
            palette = RAW.encode(rgba)
        end
        commands[#commands + 1] = { 'indexed', e.no, e.path, e.t.at, w, h, palette }
        commands[#commands + 1] = { 'copy', e.no, e.x, e.y }
        if pad then
            commands[#commands + 1] = { 'copy', e.no, e.x + w, e.y, w - 1, 0, 1, h }
            commands[#commands + 1] = { 'copy', e.no, e.x, e.y + h, 0, h - 1, w, 1 }
        end
    end
    return wide, y + shelf, function() RAW.picture('cstrike/generated/models/' .. key, wide, y + shelf, commands) end
end

-- ===== triangles ============================================================================================================
-- Adds a model to a group: v = { bone, x, y, z } per vertex, uv = { picture, s, t } per vertex, idx = the triangles. use(a, b, c): take this triangle
-- (numbers of its vertices)? as: the number for all its bones instead of their own
local function add(g, list, m, r, use, as)
    local seen = {}
    for _, mesh in ipairs(r.meshes) do
        local e
        for k = 1, #mesh, 12 do
            if not use or use(mesh[k], mesh[k + 4], mesh[k + 8]) then
                e = e or texture(list, m, m:texture(mesh.skinref, m.family))
                for c = k, k + 8, 4 do
                    local v, s, t = mesh[c], mesh[c + 2], mesh[c + 3]
                    local id = e.no .. ' ' .. v .. ' ' .. s .. ' ' .. t
                    if not seen[id] then
                        seen[id] = #g.uv
                        local b, n = r.vbone[v], #g.v
                        if not b or not m.bones[b + 1] then error(m.path .. ': a vertex without a bone', 0) end
                        g.v[n + 1], g.v[n + 2], g.v[n + 3], g.v[n + 4] = as or b, r.v[v * 3], r.v[v * 3 + 1], r.v[v * 3 + 2]
                        g.uv[#g.uv + 1] = { e, s, t }
                    end
                    g.idx[#g.idx + 1] = seen[id]
                end
            end
        end
    end
    return g
end
local function empty() return { v = {}, uv = {}, idx = {} } end
-- the bones to work out for these ones: they and what they hang on, parents first
local function chain(m, wanted)
    local list = {}
    for i = #m.bones - 1, 0, -1 do
        local p = m.bones[i + 1].parent
        if p >= i then error(m.path .. ': odd bones', 0) end
        if wanted[i] and p >= 0 then wanted[p] = true end
    end
    for i, b in ipairs(m.bones) do if wanted[i - 1] then list[#list + 1] = { i - 1, b.parent } end end
    return list
end
local function bonesOf(m, g, ...)
    local wanted = {}
    for i = 1, #g.v, 4 do wanted[g.v[i]] = true end
    for _, b in ipairs({ ... }) do wanted[b] = true end
    return chain(m, wanted)
end

-- ===== poses ================================================================================================================
-- the matrices of those bones, `t` of the way from pose a to pose b ({ positions, quaternions } of all bones)
local at = {}
local function place(bones, a, b, t)
    local p0, q0 = a[1], a[2]
    local p1, q1 = b[1], b[2]
    for n = 1, #bones do
        local i, parent = bones[n][1], bones[n][2]
        local p, q, m = i * 3, i * 4, at[i]
        if not m then m = {} at[i] = m end
        local a1, a2, a3, a4, b1, b2, b3, b4 = q0[q + 1], q0[q + 2], q0[q + 3], q0[q + 4], q1[q + 1], q1[q + 2], q1[q + 3], q1[q + 4]
        local dot, s, u = a1 * b1 + a2 * b2 + a3 * b3 + a4 * b4, 1 - t, t
        local sign = dot < 0 and -1 or 1
        dot = min(dot * sign, 1)
        if dot <= 0.9995 then
            local theta = acos(dot)
            local st = sin(theta)
            s, u = sin(s * theta) / st, sin(t * theta) / st
        end
        u = u * sign
        local x, y, z, w = a1 * s + b1 * u, a2 * s + b2 * u, a3 * s + b3 * u, a4 * s + b4 * u
        local l = 1 / max(sqrt(x * x + y * y + z * z + w * w), 1e-12)
        x, y, z, w = x * l, y * l, z * l, w * l
        local m1, m2, m3, m4 = 1 - 2 * y * y - 2 * z * z, 2 * x * y - 2 * w * z, 2 * x * z + 2 * w * y, p0[p + 1] * (1 - t) + p1[p + 1] * t
        local m5, m6, m7, m8 = 2 * x * y + 2 * w * z, 1 - 2 * x * x - 2 * z * z, 2 * y * z - 2 * w * x, p0[p + 2] * (1 - t) + p1[p + 2] * t
        local m9, m10, m11, m12 = 2 * x * z - 2 * w * y, 2 * y * z + 2 * w * x, 1 - 2 * x * x - 2 * y * y, p0[p + 3] * (1 - t) + p1[p + 3] * t
        if parent >= 0 then
            local r = at[parent]
            for o = 0, 8, 4 do
                local r1, r2, r3 = r[o + 1], r[o + 2], r[o + 3]
                m[o + 1], m[o + 2], m[o + 3] = r1 * m1 + r2 * m5 + r3 * m9, r1 * m2 + r2 * m6 + r3 * m10, r1 * m3 + r2 * m7 + r3 * m11
                m[o + 4] = r1 * m4 + r2 * m8 + r3 * m12 + r[o + 4]
            end
        else
            m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12] = m1, m2, m3, m4, m5, m6, m7, m8, m9, m10, m11, m12
        end
    end
end
-- a moment of a sequence: the poses it is blended from, straight up to straight down (the middle column of nine)
local function moment(m, q, frame, k)
    k.poses = {}
    for i, blend in ipairs(q.blends == 9 and { 1, 4, 7 } or q.blends == 2 and { 0, 1 } or { 0 }) do k.poses[i] = { m:pose(q, frame, blend) } end
    k.from, k.to = q.blendstart[1], q.blendend[1]
    if math.abs(k.to - k.from) < 0.1 then k.from, k.to = -45, 45 end
    q.cache = nil
    return k
end
-- puts the bones of moment k in `at`, looking `pitch` degrees up; returns how far to move it all: the pelvis in the middle, for an upper body at the
-- height it has in the pose k.on
local function stand(b, k, bones, pitch)
    local p = k.poses
    if #p == 3 then
        local blend = max(0, min(255, 255 * (45 + 3 * pitch) / 90))
        if blend <= 127 then place(bones, p[1], p[2], blend * 2 / 255) else place(bones, p[2], p[3], min(1, (blend - 127) * 2 / 255)) end
    elseif #p == 2 then
        place(bones, p[1], p[2], max(0, min(1, (-3 * pitch - k.from) / (k.to - k.from))))
    else
        place(bones, p[1], p[1], 0)
    end
    local o = at[b.pelvis]
    if not o or k.free then return 0, 0, k.up end
    return -o[4], -o[8], k.up + (k.on and b.pelvisZ[k.on] - o[12] or 0)
end
local function points(v, dx, dy, dz)                        -- x, z, y of every vertex: the view has y up
    local out, n = {}, 0
    for i = 1, #v, 4 do
        local m, x, y, z = at[v[i]], v[i + 1], v[i + 2], v[i + 3]
        out[n + 1] = m[1] * x + m[2] * y + m[3] * z + m[4] + dx
        out[n + 2] = m[9] * x + m[10] * y + m[11] * z + m[12] + dz
        out[n + 3] = m[5] * x + m[6] * y + m[7] * z + m[8] + dy
        n = n + 3
    end
    return out
end

local PITCHES = 25                                          -- samples from 15 degrees down to 15 up, for each pose of an upper body
local function keyframe(b, no, pitch)
    local k = b.keys[no]
    local g = b.groups[k.group]
    local dx, dy, dz = stand(b, k, g.bones, pitch)
    if b.shieldAt then at[b.shield] = Mdl.concat(at[b.left], b.shieldAt) end
    return points(g.v, dx, dy, dz)
end
function M.pose(key, no)                                    -- the positions (x y z x y z ...) of pose `no` of a body
    local b = M[key]
    local two = b.between[no]
    if two then
        local p, q, t = keyframe(b, two[1], 0), keyframe(b, two[2], 0), two[3]
        for i = 1, #p do p[i] = p[i] + (q[i] - p[i]) * t end
        return p
    elseif no >= b.n then
        no = no - b.n
        local s = floor(no / #b.upper)
        return keyframe(b, b.upper[no - s * #b.upper + 1], -15 + 30 * s / (PITCHES - 1))
    end
    return keyframe(b, no, b.keys[no].pitch or 0)
end


-- ===== hitboxes ===============================================================================================================
-- What the engine shoots at (SV_HullForStudioModel): the hitboxes of the .mdl, boxes on bones, moved by the bones of the pose the player is in. They are
-- given for the legs and for the upper body as the two parts are drawn (see w3Body in engine/bsp_world.lua). Each is { group, mins, maxs, inv }, inv being
-- the matrix (12 numbers, rows of 4) that takes a point from the local space of the player (x forward, y and z as in the model, z up from the feet) into the
-- space of the bone, where the box is a plain box.
local ALL = {}
local function every(m)                                     -- all bones, parents first
    local list = ALL[m]
    if not list then
        list = {}
        for i, e in ipairs(m.bones) do list[i] = { i - 1, e.parent } end
        ALL[m] = list
    end
    return list
end
local function invert(a)                                    -- of a bone matrix that may have been blended
    local a1, a2, a3, a5, a6, a7, a9, a10, a11 = a[1], a[2], a[3], a[5], a[6], a[7], a[9], a[10], a[11]
    local t1, t2, t3 = a[4], a[8], a[12]
    local c1, c2, c3 = a6 * a11 - a7 * a10, a3 * a10 - a2 * a11, a2 * a7 - a3 * a6
    local det = a1 * c1 + a5 * c2 + a9 * c3
    if math.abs(det) < 1e-9 then return nil end
    det = 1 / det
    local i1, i2, i3 = c1 * det, c2 * det, c3 * det
    local i5, i6, i7 = (a7 * a9 - a5 * a11) * det, (a1 * a11 - a3 * a9) * det, (a3 * a5 - a1 * a7) * det
    local i9, i10, i11 = (a5 * a10 - a6 * a9) * det, (a2 * a9 - a1 * a10) * det, (a1 * a6 - a2 * a5) * det
    return { i1, i2, i3, -(i1 * t1 + i2 * t2 + i3 * t3), i5, i6, i7, -(i5 * t1 + i6 * t2 + i7 * t3), i9, i10, i11, -(i9 * t1 + i10 * t2 + i11 * t3) }
end
local function collect(b, no, pitch, up, upper, sum, weight)
    local k = b.keys[no]
    if not k then return false end
    local dx, dy, dz = stand(b, k, every(b.model), k.pitch or pitch)         -- (the upper bodies of the shield have their pitch in the pose)
    for i, h in ipairs(b.model.hitboxes) do
        -- (group 8 is the shield's: it only counts where there is one, see SHIELD.blocks)
        if h[2] ~= 8 and (not not b.low[h[1]]) == (not upper) then
            local a, e = at[h[1]], sum[i]
            if not e then e = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } sum[i] = e end
            for n = 1, 12 do e[n] = e[n] + a[n] * weight end
            e[4], e[8], e[12] = e[4] + dx * weight, e[8] + dy * weight, e[12] + (dz + up) * weight
        end
    end
    return true
end
-- the hitboxes of a body in pose `no` (a key, or one of the in-between poses of the legs), the upper body looking `pitch` degrees up and moved `up` higher;
-- upper: those of the upper body, otherwise those of the legs
function M.hitboxes(key, no, pitch, up, upper)
    local b = M[key]
    if not b or not b.model or not b.low then return nil end
    local sum, two = {}, b.between[no]
    if two then
        if not (collect(b, two[1], pitch, up, upper, sum, 1 - two[3]) and collect(b, two[2], pitch, up, upper, sum, two[3])) then return nil end
    elseif not collect(b, no, pitch, up, upper, sum, 1) then
        return nil
    end
    local list = {}
    for i, a in pairs(sum) do
        local h, inv = b.model.hitboxes[i], invert(a)
        if inv then list[#list + 1] = { group = h[2], mins = { h[3], h[4], h[5] }, maxs = { h[6], h[7], h[8] }, inv = inv } end
    end
    return list
end

-- ===== bodies ===============================================================================================================
local function uvText(g, w, h)
    local out = {}
    for i, e in ipairs(g.uv) do out[i] = format('%.4f %.4f', (e[2] + e[1].x) / w, (e[3] + e[1].y) / h) end
    return concat(out, ' ')
end
-- the text of a body, see w3ModelsLoad in engine/bsp_world.lua. chains: { first, number, steps, round } of the poses that get others in between
local function finish(key, b, list, chains, width)
    local count, w, h, draw = #b.keys + 1, picture(key, list, width)
    b.between, b.n, b.upper = {}, count, b.upper or {}
    for _, c in ipairs(chains) do
        for i = 0, c[4] and c[2] - 1 or c[2] - 2 do
            for s = 1, c[3] - 1 do
                b.between[b.n] = { c[1] + i, c[1] + (i + 1) % c[2], s / c[3] }
                b.n = b.n + 1
            end
        end
    end
    M[key] = b
    local first, out = {}, { format('%d %d %d %d 24 %d 1 lazy %d %d %d %d', b.n, w, h, #b.upper > 0 and PITCHES or 0, #b.upper, b.flatStart or 0, #(b.flat or {}),
        CLIP.exts * 7, CLIP.base - 4) }          -- (the last two: how many aim poses start at 24, and where the knife and grenade ones are)
    for no = 0, b.n + #b.upper * PITCHES - 1 do
        local k = b.between[no] and b.between[no][1] or no
        local name = b.keys[no >= b.n and b.upper[(no - b.n) % #b.upper + 1] or k].group
        local g = b.groups[name]
        if first[name] then
            out[#out + 1] = first[name] .. '\n\n-'
        else
            first[name] = no
            local p = M.pose(key, no)
            for i = 1, #p do p[i] = format('%.2f', p[i]) end
            out[#out + 1] = no .. '|' .. uvText(g, w, h) .. '\n' .. concat(p, ' ') .. '\n' .. concat(g.idx, ' ')
        end
    end
    draw()
    return concat(out, '\n')
end

local TEAMS = {
    ct = { 'player', stand = 'idle1', run = 'run', crouchrun = 'crouchrun', deaths = { 'death1', 'head' },
        extra = { 'knife', 'grenade' }, reload = 'ref_reload_', dies = { 'death1', 'death2', 'head', 'gutshot' } },
    t = { 'guerilla', stand = 'idle', run = 'run2', crouchrun = 'crawl', deaths = { 'die_simple', 'headshot' },
        extra = { 'crowbar', 'trip' }, reload = 'reload_', dies = { 'die_simple', 'die_backwards1', 'headshot', 'gutshot' } },
}
TEAMS.vip = setmetatable({ 'player/vip/vip' }, { __index = TEAMS.ct })
-- the classes of the `model` command (engine/models.lua): the eight of the game and any other found, one body each, made when somebody first wears it.
-- Every one has the animations of player.mdl, so they all move as a CT does
for _, name in ipairs(modelNames()) do
    TEAMS['m_' .. name] = setmetatable({ 'player/' .. name .. '/' .. name }, { __index = TEAMS.ct })
end
-- Half-Life's own player models (valve/models/player: Gordon, Barney, the scientist...) have its animations: idle, run2, crawl, die_simple, headshot and the
-- ref_aim_<weapon> of its weapons, like guerilla.mdl, but no reload of their own (the aiming pose stands in for it)
local HL = setmetatable({ extra = { 'crowbar', 'trip' }, reload = 'reload_' }, { __index = TEAMS.t })
-- How a weapon is held: the ext of CBasePlayerWeapon (ref_aim_<ext> in the model), in the order of CLIP.exts (engine/constants.lua, ANIM_EXT: which weapon has which).
-- A model without the sequence of one (the old guerilla.mdl, the models of Half-Life) holds those weapons like the nearest it has
local EXT_NAMES = { 'onehanded', 'ak47', 'shotgun', 'rifle', 'carbine', 'mp5', 'm249', 'dualpistols', 'c4' }
local EXT_ELSE = { ak47 = { 'mp5', 'carbine' }, rifle = { 'sniper', 'silenced_rifle', 'carbine', 'gauss', 'mp5' }, carbine = { 'aug', 'p90', 'mp5' }, mp5 = { 'tmp' },
    m249 = { 'mp5' }, shotgun = { 'mp5' }, dualpistols = { 'onehanded' }, c4 = { 'trip', 'onehanded' } }
local function holds(m, name)                               -- the sequence name in `m` that stands for ext `name`
    local list = { name }
    for _, w in ipairs(EXT_ELSE[name] or {}) do list[#list + 1] = w end
    for _, w in ipairs(list) do
        if m.seqs['ref_aim_' .. w] and m.seqs['crouch_aim_' .. w] and m.seqs['ref_shoot_' .. w] and m.seqs['crouch_shoot_' .. w] then return w end
    end
    return 'onehanded'
end
local function player(key)
    local cfg = TEAMS[key]
    local m = open(cfg[1])
    if string.sub(key, 1, 2) == 'm_' and not m.seqs.idle1 and m.seqs.run2 then cfg = setmetatable({ cfg[1] }, { __index = HL }) end
    local b = { keys = {}, upper = {}, pelvisZ = {}, pelvis = bone(m, 'Bip01 Pelvis'), hand = bone(m, 'Bip01 R Hand'), model = m }
    local n = 0
    cfg = setmetatable({ anim = {} }, { __index = cfg })
    for i, name in ipairs(EXT_NAMES) do cfg.anim[i] = holds(m, name) end
    local function key_(name, part, group, up, on)          -- part: of the way through the sequence
        local q = sequence(m, name)
        b.keys[n] = moment(m, q, part * (q.frames - 1), { group = group, up = up, on = on })
        if on then b.upper[#b.upper + 1] = n end
        n = n + 1
    end
    key_(cfg.stand, 0, 'legs', 36)
    key_('crouch_idle', 0, 'legs', 18)
    for k = 1, 2 do                                         -- (a part of all frames here)
        local q = sequence(m, 'jump')
        b.keys[n] = moment(m, q, q.frames * k * 0.3, { group = 'legs', up = 36 })
        n = n + 1
    end
    for k = 0, 7 do key_(cfg.run, k / 8, 'legs', 36) end
    for k = 0, 5 do key_(cfg.crouchrun, k / 6, 'legs', 18) end
    for k = 0, 5 do key_('walk', k / 6, 'legs', 36) end
    for _, w in ipairs(cfg.anim) do
        key_('ref_aim_' .. w, 0, 'upper', 36, 0)
        key_('ref_shoot_' .. w, 0.12, 'upper', 36, 0)
        key_('ref_shoot_' .. w, 0.4, 'upper', 36, 0)
        local reload = m.seqs[cfg.reload .. w] and cfg.reload .. w or 'ref_aim_' .. w
        key_(reload, 0.3, 'upper', 36, 0)
        key_(reload, 0.65, 'upper', 36, 0)
    end
    for _, w in ipairs(cfg.anim) do
        key_('crouch_aim_' .. w, 0, 'upper', 18, 1)
        key_('crouch_shoot_' .. w, 0.15, 'upper', 18, 1)
    end
    for _, name in ipairs(cfg.deaths) do for k = 0, 4 do key_(name, k / 4, 'all', 36) b.keys[n - 1].free = true end end
    for _, w in ipairs(cfg.extra) do
        key_('ref_aim_' .. w, 0, 'upper', 36, 0)
        key_('ref_shoot_' .. w, 0.35, 'upper', 36, 0)
    end
    -- The animations (CLIP in engine/constants.lua): a fixed number of poses sampled over the whole real sequence, from its first frame to its last. Upper bodies that
    -- have no pitch (a reload does not follow the way you look, as in the game) go in b.flat: they get their hand for the weapon but no bank of 25 pitches.
    if n ~= CLIP.base then error(m.path .. ': ' .. n .. ' poses before the animations, the game expects ' .. CLIP.base, 0) end
    local function seqOr(...)
        for _, name in ipairs({ ... }) do if m.seqs[name] and m.seqs[name].frames >= 1 then return name end end
        error(m.path .. ': none of the sequences ' .. concat({ ... }, ', '), 0)
    end
    local function row(name, count, group, up, on, flat)
        local q = sequence(m, name)
        for i = 0, count - 1 do
            local k = moment(m, q, (count > 1 and i / (count - 1) or 0) * (q.frames - 1), { group = group, up = up, on = on })
            b.keys[n] = k
            if flat then b.flat[#b.flat + 1] = n end
            n = n + 1
        end
    end
    b.flat, b.flatStart = {}, n
    for _, w in ipairs(cfg.anim) do row(seqOr(cfg.reload .. w, 'ref_aim_' .. w), CLIP.reload, 'upper', 36, 0, true) end
    for _, w in ipairs(cfg.anim) do row(seqOr('crouch_reload_' .. w, 'crouch_aim_' .. w), CLIP.reload, 'upper', 18, 1, true) end
    for _, w in ipairs(cfg.extra) do row(seqOr('ref_shoot_' .. w, 'ref_aim_' .. w), CLIP.melee, 'upper', 36, 0, true) end
    if n ~= CLIP.dieAt then error(m.path .. ': the animations end at ' .. n .. ', the game expects ' .. CLIP.dieAt, 0) end
    for v = 1, 4 do                                         -- four ways to die: whole bodies, nothing of them stays on the spot
        row(seqOr(cfg.dies[v], cfg.deaths[1]), CLIP.die, 'all', 36)
        for i = n - CLIP.die, n - 1 do b.keys[i].free = true end
    end
    if n ~= CLIP.keys then error(m.path .. ': ' .. n .. ' poses, the game expects ' .. CLIP.keys, 0) end
    -- the bones that a walk moves (CGameStudioModelRenderer::StudioSetupBones) and with them the triangles of the legs
    local low, copy = {}, true
    for i, e in ipairs(m.bones) do
        if e.name == 'Bip01 Spine' then copy = false elseif e.parent == b.pelvis then copy = true end
        low[i - 1] = copy
    end
    local r, list = m:model(1, 0), {}
    local v = r.vbone
    b.low = low
    b.groups = {
        legs = add(empty(), list, m, r, function(x, y, z) return low[v[x]] or low[v[y]] or low[v[z]] end),
        upper = add(empty(), list, m, r, function(x, y, z) return not (low[v[x]] and low[v[y]] and low[v[z]]) end),
        all = add(empty(), list, m, r),
    }
    for _, g in pairs(b.groups) do g.bones = bonesOf(m, g, b.pelvis) end
    for no = 0, 1 do                                        -- the height of the pelvis standing and crouched
        stand(b, b.keys[no], b.groups.legs.bones, 0)
        b.pelvisZ[no] = at[b.pelvis][12]
    end
    local dz = {}                                           -- how far the hips of each pose of the legs are above those of standing or crouching
    for no = 0, 23 do
        stand(b, b.keys[no], b.groups.legs.bones, 0)
        dz[no + 1] = at[b.pelvis][12] - b.pelvisZ[b.keys[no].up == 18 and 1 or 0]
    end
    if key == 't' or key == 'ct' then LEG_DZ[key == 't' and 0 or 1], HIP_DROP[key == 't' and 0 or 1] = dz, b.pelvisZ[0] + 36 - b.pelvisZ[1] - 18 end
    b.handBones = chain(m, { [b.pelvis] = true, [b.hand] = true })
    local chains = { { 4, 8, 4, true }, { 12, 6, 6, true }, { 18, 6, 6, true }, { 52, 5, 4 }, { 57, 5, 4 } }
    for v = 0, 3 do chains[#chains + 1] = { CLIP.dieAt + v * CLIP.die, CLIP.die, 2 } end        -- (one pose between each two of a death)
    return finish(key, b, list, chains)
end

local function hostage(key)
    local m = open('hostage')
    m.family = tonumber(string.sub(key, 2))
    local b = { keys = {}, pelvisZ = {}, groups = { all = empty() } }
    for i, e in ipairs(m.bones) do if string.sub(e.name, -6) == 'Pelvis' then b.pelvis = b.pelvis or i - 1 end end
    if not b.pelvis then error(m.path .. ': no pelvis', 0) end
    local n, list = 0, {}
    for _, s in ipairs({ { 'crouch_idle', 6 }, { 'idle1', 4 }, { 'walk', 8 }, { 'dieforward1', 6 }, { 'flinch', 4 } }) do
        local q = sequence(m, s[1])
        for k = 0, s[2] - 1 do
            b.keys[n] = moment(m, q, s[1] == 'dieforward1' and k * (q.frames - 1) / (s[2] - 1) or k * q.frames / s[2], { group = 'all', up = 0 })
            n = n + 1
        end
    end
    for i, p in ipairs(m.bodyparts) do if p.count > 0 then add(b.groups.all, list, m, m:model(i, 0)) end end
    b.groups.all.bones, m.family = bonesOf(m, b.groups.all, b.pelvis), nil
    return finish(key, b, list, { { 0, 6, 4, true }, { 6, 4, 4, true }, { 10, 8, 4, true }, { 18, 6, 4 } })
end

local function body(key)                                    -- made by now, or made because another one needs it
    if not M[key] then RAW.get('text', 'models/players3d/' .. key .. '.txt') end
    return M[key] or error('no body ' .. key, 0)
end
-- the counter-terrorist with the shield: 16 upper bodies in 5 pitches each. The shield hangs on a bone that is a child of the left hand
local SHIELD = { 'ref_aim_shieldgun', 'ref_shoot_shieldgun', 'ref_reload_shieldgun', 'ref_aim_shieldknife', 'ref_shoot_shieldknife', 'ref_aim_shieldgren',
    'ref_shoot_shieldgren', 'ref_aim_shielded', 'crouch_aim_shieldgun', 'crouch_shoot_shieldgun', 'crouch_reload_shieldgun', 'crouch_aim_shieldknife',
    'crouch_shoot_shieldknife', 'crouch_aim_shieldgren', 'crouch_shoot_shieldgren', 'crouch_aim_shielded' }
local function first(m)                                     -- its first pose: bone number -> matrix
    return m:world(m:pose(m.seqs[1] or error(m.path .. ': no sequences', 0), 0))
end
local function inverse(a)                                   -- of a matrix that turns and moves
    local r = { a[1], a[5], a[9], 0, a[2], a[6], a[10], 0, a[3], a[7], a[11], 0 }
    for i = 0, 8, 4 do r[i + 4] = -(r[i + 1] * a[4] + r[i + 2] * a[8] + r[i + 3] * a[12]) end
    return r
end
local function shield(base)                                  -- base: the body it is the upper half of: 'ct', or the class of the `model` command (m_gign...)
    base = base or 'ct'
    local ct, m, g = body(base), open(TEAMS[base][1]), open('shield/p_shield_usp')
    local list, hangs, low = {}, bone(g, 'shield'), ct.low
    local b = { keys = {}, pelvis = ct.pelvis, pelvisZ = ct.pelvisZ, hand = ct.hand, left = bone(m, 'Bip01 L Hand'), shield = #m.bones, groups = { upper = empty() },
        model = m, low = low }
    for i, name in ipairs(SHIELD) do
        local q, crouched = sequence(m, name), i > 8
        local part = name:find('shoot_shieldgun') and 0.12 or name:find('_shoot_') and 0.35 or name:find('_reload_') and 0.4 or 0
        local k = moment(m, q, part * (q.frames - 1), {})
        for p = 0, 4 do
            b.keys[(i - 1) * 5 + p] = { group = 'upper', poses = k.poses, from = k.from, to = k.to, up = crouched and 18 or 36, on = crouched and 1 or 0, pitch = p * 7.5 - 15 }
        end
    end
    local r, v, w = m:model(1, 0), nil, first(g)
    v = r.vbone
    b.shieldAt = Mdl.concat(inverse(w[bone(g, 'Bip01 L Hand')]), w[hangs])
    add(b.groups.upper, list, m, r, function(x, y, z) return not (low[v[x]] and low[v[y]] and low[v[z]]) end)
    r = g:model(1, 0)
    local v2 = r.vbone
    add(b.groups.upper, list, g, r, function(x, y, z) return v2[x] == hangs and v2[y] == hangs and v2[z] == hangs end, b.shield)
    b.groups.upper.bones = bonesOf(m, b.groups.upper, b.pelvis, b.hand, b.left)
    b.handBones = chain(m, { [b.pelvis] = true, [b.hand] = true })
    return finish(base .. '_shield', b, list, {}, 512)
end

-- ===== the right hand in every upper body: a turn and a place, for the weapon in it =================================================
local function hands(b, list, pitch)                        -- of those poses: 12 numbers each, columns first, y and z swapped as in points()
    local out = {}
    for i, no in ipairs(list) do
        local dx, dy, dz = stand(b, b.keys[no], b.handBones, pitch or b.keys[no].pitch)
        local h = at[b.hand]
        out[i] = format('%.5f %.5f %.5f %.5f %.5f %.5f %.5f %.5f %.5f %.2f %.2f %.2f', h[1], h[9], h[5], h[3], h[11], h[7], h[2], h[10], h[6], h[4] + dx, h[12] + dz, h[8] + dy)
    end
    return concat(out, ' ')
end
local function handText(key)
    local b, out = body(key == 'shield' and 'ct_shield' or key), nil
    if key == 'shield' then
        local all = {}
        for i = 0, #b.keys do all[i + 1] = i end
        return #all .. ' 0\n' .. hands(b, all)
    end
    out = { #b.upper .. ' ' .. PITCHES, hands(b, b.upper, 0) .. ' ' .. hands(b, b.flat or {}, 0) }      -- (the ones without pitch come after the others, in the first row only)
    for s = 0, PITCHES - 1 do out[s + 3] = hands(b, b.upper, -15 + 30 * s / (PITCHES - 1)) end
    return concat(out, '\n')
end

-- ===== things that do not move ================================================================================================
local THINGS = { c4 = 'w_c4', pack = 'w_backpack', he = 'w_hegrenade', flash = 'w_flashbang', smoke = 'w_smokegrenade' }
local function thing(key)                                   -- on the ground or in the air: a body with one pose
    local m, list = open(THINGS[key]), {}
    local q, g = m.seqs[1] or error(m.path .. ': no sequences', 0), empty()
    for i, p in ipairs(m.bodyparts) do if p.count > 0 then add(g, list, m, m:model(i, 0)) end end
    g.bones = bonesOf(m, g)
    return finish(key, { keys = { [0] = moment(m, q, 0, { group = 'all', up = 0 }) }, groups = { all = g } }, list, {})
end

-- the weapons in the hand, that hand in the middle; in the order of the weapons of the script, then the USP and the M4A1 without their silencer (the
-- triangles that start before it) and the shield as it lies on the ground
local WEAPONS = { 'usp', 'ak47', 'm3', 'awp', 'glock18', 'deagle', 'mp5', 'm4a1', 'knife', 'hegrenade', 'flashbang', 'smokegrenade', 'p228', 'fiveseven', 'elite', 'xm1014',
    'tmp', 'mac10', 'ump45', 'p90', 'galil', 'famas', 'sg552', 'aug', 'scout', 'sg550', 'g3sg1', 'm249', 'c4', 'usp_off', 'm4a1_off', 'shield' }
local SILENCER = { usp_off = 9.5, m4a1_off = 24.4 }
local function vertexText(g, dec, w, h)                     -- x y z u v of all of them, out of the bones in `at`
    local p, out = points(g.v, 0, 0, 0), {}
    for i, e in ipairs(g.uv) do out[i] = format(dec, p[i * 3 - 2], p[i * 3 - 1], p[i * 3], (e[2] + e[1].x) / w, (e[3] + e[1].y) / h) end
    return concat(out, ' ')
end
local function weapons()
    local list, all = {}, {}
    for i, key in ipairs(WEAPONS) do
        local m = open(key == 'shield' and 'w_shield' or 'p_' .. key:gsub('_off', ''))
        local world, r = first(m), m:model(1, 0)
        local to = key == 'shield' and { 0, 0, 1, 0, 0, 1, 0, 0, -1, 0, 0, 0 } or inverse(world[bone(m, 'Bip01 R Hand')])      -- (the game lays a weapon down with its x axis up)
        for n = 0, #m.bones - 1 do world[n] = Mdl.concat(to, world[n]) end
        local use, less = nil, SILENCER[key]
        if less then
            local p = Mdl.skin(r, world)
            use = function(a, b, c) return min(p[a * 3], p[b * 3], p[c * 3]) < less end
        end
        all[i] = { g = add(empty(), list, m, r, use), world = world }
    end
    local w, h, draw = picture('p_weapons', list, 1024)
    local out = { tostring(#WEAPONS) }
    for i, one in ipairs(all) do
        for n, matrix in pairs(one.world) do at[n] = matrix end
        out[#out + 1] = WEAPONS[i] .. ' ' .. #one.g.uv .. ' ' .. #one.g.idx
        out[#out + 1] = vertexText(one.g, '%.3f %.3f %.3f %.5f %.5f', w, h)
        out[#out + 1] = concat(one.g.idx, ' ')
    end
    at = {}
    draw()
    return concat(out, '\n')
end
local function gibs(name)                                   -- what a breakable falls into: every model of every body part is a piece
    local m, list, all, wide = open(name .. 'gibs'), {}, {}, 252
    for n, matrix in pairs(first(m)) do at[n] = matrix end
    for i, part in ipairs(m.bodyparts) do
        for k = 0, part.count - 1 do
            local g = add(empty(), list, m, m:model(i, k))
            if #g.idx > 0 then all[#all + 1] = g end
        end
    end
    for _, e in ipairs(list) do wide = max(wide, e.t.w) end
    local w, h, draw = picture('gib_' .. name, list, wide + 4, 2)
    local out = { tostring(#all) }
    for _, g in ipairs(all) do
        out[#out + 1] = vertexText(g, '%.2f %.2f %.2f %.5f %.5f', w, h)
        out[#out + 1] = concat(g.idx, ' ')
    end
    at = {}
    draw()
    return concat(out, '\n')
end

-- ===== what the mod asks for ================================================================================================
-- The picture of a model is made together with its text and never apart from it: the spots of the one only fit the other.
local TEXT = 'models/players3d/%s.txt'
local function offer(files, path, image, make)              -- files: the .mdl files it needs
    local function has() for _, f in ipairs(files) do if not RAW.find('models/' .. f .. '.mdl') then return false end end return true end
    local plain = path:gsub('%p', '%%%0')
    table.insert(RAW.text, { '^' .. plain .. '$', has = has, make = make })
    if image then
        table.insert(RAW.image, { '^cstrike/generated/models/' .. image .. '$', has = has, make = function() return RAW.get('text', path) ~= nil end })
    end
end
for key, cfg in pairs(TEAMS) do offer({ cfg[1] }, TEXT:format(key), key, function() return player(key) end) end
for key, file in pairs(THINGS) do offer({ file }, TEXT:format(key), key, function() return thing(key) end) end
for _, key in ipairs({ 'h0', 'h1' }) do offer({ 'hostage' }, TEXT:format(key), key, function() return hostage(key) end) end
for key, cfg in pairs(TEAMS) do                             -- the one of a CT, and of every class a CT can wear (the skin of the legs and the upper body must be one)
    if key == 'ct' or string.sub(key, 1, 2) == 'm_' then
        offer({ cfg[1], 'shield/p_shield_usp' }, TEXT:format(key .. '_shield'), key .. '_shield', function() return shield(key) end)
    end
end
for key, file in pairs({ t = 'guerilla', ct = 'player', shield = 'shield/p_shield_usp' }) do
    offer({ file }, 'models/weapons3d/hands_' .. key .. '.txt', nil, function() return handText(key) end)
end
offer({ 'w_shield', 'p_usp', 'p_c4' }, 'models/weapons3d/p_weapons.txt', 'p_weapons', weapons)
for _, name in ipairs({ 'glass', 'wood', 'metalplate', 'flesh', 'cinder', 'ceiling', 'computer', 'rock' }) do
    offer({ name .. 'gibs' }, 'models/gibs/' .. name .. 'gibs.txt', 'gib_' .. name, function() return gibs(name) end)
end
return M
