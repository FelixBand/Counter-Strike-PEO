-- (engine/raw) The first-person weapons out of models/v_*.mdl and models/shield/v_shield_*.mdl: their clips, the sounds and the muzzle flash in them
-- (VIEW_DATA) and their shape. A frame is worked out when it is first shown. W.vmLoad (engine/bsp_world.lua) asks RAW.view.
local M = RAW.module('mdl')
local floor, max, min = math.floor, math.max, math.min
local V = {}

-- the model of each slot: the weapons in the order of their ids (viewId in gamemodes/counter-strike/weapons.lua), then those with the shield (shield.lua)
RAW.VIEWS = { 'usp', 'ak47', 'm3', 'awp', 'glock18', 'deagle', 'mp5', 'm4a1', 'knife', 'hegrenade', 'flashbang', 'smokegrenade', 'p228', 'fiveseven', 'elite', 'xm1014',
    'tmp', 'mac10', 'ump45', 'p90', 'galil', 'famas', 'sg552', 'aug', 'scout', 'sg550', 'g3sg1', 'm249', 'c4',
    'shield_usp', 'shield_glock18', 'shield_deagle', 'shield_p228', 'shield_fiveseven', 'shield_knife', 'shield_hegrenade', 'shield_flashbang', 'shield_smokegrenade' }

-- the sequence of a clip: the first of these names that the model has (they differ from weapon to weapon)
local SEQ = {
    idle = { 'idle', 'idle1' }, draw = { 'draw', 'deploy' }, reload = { 'reload' }, attach = { 'add_silencer' }, detach = { 'detach_silencer' },
    shoot = { 'shoot1', 'shoot', 'shoot_left1', 'midslash1', 'slash' }, shoot2 = { 'shoot2', 'shoot_right1', 'midslash2', 'hit' }, shoot3 = { 'shoot3' }, stab = { 'stab' },
    shootlast = { 'shootlast', 'shoot_empty', 'shoot_leftlast' }, shootlast2 = { 'shoot_rightlast' },
    reloadStart = { 'start_reload' }, reloadInsert = { 'insert' }, reloadEnd = { 'after_reload' }, pullpin = { 'pullpin' }, throw = { 'throw' },
    place = { 'drop', 'place', 'plant', 3 }, arm = { 'arm', 'pressbutton', 'press_button', 'arming', 'arm_c4', 4 },     -- (a number: its place in the C4 of some versions)
    up = { 'shield_up' }, upIdle = { 'shield_idle' }, down = { 'shield_down' },
}
local SILENCER = { usp = 'Bone56', m4a1 = 'Bone48' }        -- the bone it hangs on

-- ... and the frames a second that are kept of it
local RATE = { reload = 22, attach = 15, detach = 15, shoot = 30, shoot2 = 30, shoot3 = 30, up = 30, down = 30 }
local ACTIONS = {}
for action in pairs(SEQ) do ACTIONS[#ACTIONS + 1] = action end
table.sort(ACTIONS)

local function sequence(m, key, action, tail)
    for _, name in ipairs(SEQ[action]) do
        if type(name) == 'string' or key == 'c4' then
            local s = m.seqs[tail and name .. tail or name]
            if s then return s end
        end
    end
end
local function open(key) return M.open('models/' .. (string.sub(key, 1, 7) == 'shield_' and 'shield/v_' or 'v_') .. key .. '.mdl') end

-- the textures of a list { { model, texture }, ... } in one picture; gives { [texture] = { x, y } }, width, height
local function pack(image, list)
    local width, x, y, shelf, at, cmds = 1024, 0, 0, 0, {}, {}
    for i, e in ipairs(list) do
        e.i = i
        if e[2].w < 1 or e[2].h < 1 or e[2].w > 4096 or e[2].h > 4096 then error('a texture of ' .. e[2].w .. ' x ' .. e[2].h, 0) end
        width = max(width, e[2].w + 2)
    end
    table.sort(list, function(a, b) return a[2].h > b[2].h or a[2].h == b[2].h and a.i < b.i end)
    for i, e in ipairs(list) do
        local t, w, h = e[2], e[2].w, e[2].h
        if x + w + 2 > width then x, y, shelf = 0, y + shelf + 2, 0 end
        at[t] = { x, y }
        local palette = t.at + w * h
        if floor(t.flags / 64) % 2 == 1 then                -- masked: the last colour is a hole
            local p, rgba = RAW.read(e[1].path, palette, 768), {}
            for c = 0, 255 do
                rgba[c * 4 + 1], rgba[c * 4 + 2], rgba[c * 4 + 3] = string.byte(p, c * 3 + 1, c * 3 + 3)
                rgba[c * 4 + 4] = c < 255 and 255 or 0
            end
            palette = RAW.encode(rgba)
        end
        cmds[#cmds + 1] = { 'indexed', i, e[1].path, t.at, w, h, palette }
        cmds[#cmds + 1] = { 'copy', i, x, y }
        cmds[#cmds + 1] = { 'copy', i, x + w, y, w - 1, 0, 1, h }                   -- one more pixel at the edges, for the filter
        cmds[#cmds + 1] = { 'copy', i, x, y + h, 0, h - 1, w, 1 }
        x, shelf = x + w + 2, max(shelf, h)
    end
    if y + shelf > 8192 then error('too many textures', 0) end
    RAW.picture(image, width, y + shelf, cmds)
    return at, width, y + shelf
end

-- the shield, the gloves and all the weapons held with it share one picture. Most textures are in several of the models
local shield
local function shieldPicture()
    if shield then return shield end
    local list, first, same = {}, {}, {}
    for _, key in ipairs({ 'usp', 'glock18', 'deagle', 'p228', 'fiveseven', 'knife', 'hegrenade', 'flashbang', 'smokegrenade' }) do
        local ok, m = pcall(open, 'shield_' .. key)
        for i = 0, ok and m and #m.textures or -1 do
            local t = m.textures[i]
            local pixels = t and t.w .. 'x' .. t.flags .. RAW.host.read(m.path, t.at, t.w * t.h + 768)
            if t and not first[pixels] then first[pixels] = t list[#list + 1] = { m, t } end
            if t then same[t] = first[pixels] end
        end
    end
    local at, w, h = pack('raw/v3d_shield', list)
    for t, f in pairs(same) do at[t] = at[f] end
    shield = { at, w, h }
    return shield
end

-- ===== the clips ============================================================================================================
-- of a slot: { clips = { action = { first =, count = (its frames), dur = (seconds), events = { { second, sound } }, muzzle = { x, y, size, picture }, seq = } },
-- off = the same without the silencer }, or nil. x, y: pixels of a screen of 1280 x 720
local FLASH = 72                                            -- the largest flash; the others stand in the middle of a cell of this size
local function readClips(slot)
    local key = RAW.VIEWS[slot]
    local m = key and open(key)
    if not m then return end
    local side = string.sub(key, 1, 7) == 'shield_' and -1 or 1
    local data, nf = { clips = {} }, 0
    local function clip(into, action, seq)
        local dur, events, muzzle = (seq.frames - 1) / seq.fps, {}, nil
        local count = (action == 'idle' or action == 'upIdle') and 1 or max(2, floor(dur * (RATE[action] or 24) + 0.5) + 1)
        for _, e in ipairs(seq.events) do
            local at = m.attachments[(e[2] - 5001) / 10 + 1]
            if e[2] == 5004 then
                events[#events + 1] = { e[1] / seq.fps, string.gsub(string.match(e[3], '[^/\\]*$'), '%.%w+$', '') .. '' }
            elseif e[2] >= 5001 and at and not muzzle and string.sub(action, 1, 5) == 'shoot' then
                -- the event says at which attachment (with or without silencer, left or right pistol), its option "SI" the size S / 10 and the picture I
                local b, option = m:world(m:pose(seq, 0))[at[1]], tonumber(e[3]) or 0
                local x = b[1] * at[2] + b[2] * at[3] + b[3] * at[4] + b[4]
                local y = (b[5] * at[2] + b[6] * at[3] + b[7] * at[4] + b[8]) * side
                local z = b[9] * at[2] + b[10] * at[3] + b[11] * at[4] + b[12] - 1              -- (the gun is drawn one unit low)
                local size = floor(option / 10)
                muzzle = { 640 + 640 * y / x, 360 - 640 * z / x, FLASH * (size > 0 and size or 5) / 10 * 640 / x, max(1, min(2, option % 10)) }
            end
        end
        into[action] = { first = nf, count = count, dur = dur, events = events, muzzle = muzzle, seq = seq }
        nf = nf + count
    end
    for _, action in ipairs(ACTIONS) do
        local seq = sequence(m, key, action)
        if seq then clip(data.clips, action, seq) end
    end
    if not data.clips.idle then error('no sequence for idle', 0) end
    if SILENCER[key] then
        data.off = {}
        for _, action in ipairs(ACTIONS) do
            local seq = sequence(m, key, action, '_unsil')
            if seq then clip(data.off, action, seq) end
        end
    end
    data.frames = nf
    return data
end
local still = { first = 0, count = 1, dur = 1, events = {} }
VIEW_DATA = setmetatable({}, { __index = function(t, slot)  -- (a global) read when it is first asked for
    if type(slot) ~= 'number' then return end
    local ok, data = pcall(readClips, slot)
    if not ok then debugPrint('original files: v_' .. tostring(RAW.VIEWS[slot]) .. '.mdl: ' .. tostring(data)) end
    data = ok and data or { clips = { idle = still, draw = still, shoot = still, reload = still, pullpin = still, throw = still, place = still, arm = still } }
    rawset(t, slot, data)
    return data
end })

-- ===== the shape ============================================================================================================
local function view(slot)
    local key, data = RAW.VIEWS[slot], VIEW_DATA[slot]
    local m = data.frames and open(key)
    if not m then return end
    local held = string.sub(key, 1, 7) == 'shield_'
    local side = held and -1 or 1                           -- (built right-handed: not mirrored, and the triangles face the other way)
    -- ---- the frames: number -> { sequence, frame of it }
    local frames, nf = {}, data.frames
    for _, list in ipairs({ data.clips, data.off }) do
        for _, c in pairs(list) do
            for k = 0, c.count - 1 do frames[c.first + k] = { c.seq, k * (c.seq.frames - 1) / max(c.count - 1, 1) } end
        end
    end
    -- ---- the corners: every vertex that a triangle uses, and each pair of it with a spot on a texture
    local n, bone, X, Y, Z, corners, textures, seen = 0, {}, {}, {}, {}, {}, {}, {}
    for p = 1, #m.bodyparts do
        local r, of = m:model(p, 0), {}
        for _, mesh in ipairs(r.n > 0 and r.meshes or {}) do
            local t = m:texture(mesh.skinref)
            if not seen[t] and mesh[1] then seen[t] = true textures[#textures + 1] = { m, t } end
            for i = 1, #mesh, 12 do
                for c = i + 4 - 4 * side, i + 4 + 4 * side, 4 * side do
                    local v = mesh[c]
                    local s = of[v]
                    if not s then
                        n, s = n + 1, n
                        of[v], bone[n], X[n], Y[n], Z[n] = s, r.vbone[v], r.v[v * 3], r.v[v * 3 + 1], r.v[v * 3 + 2]
                    end
                    corners[#corners + 1] = { s, t, min(max(mesh[c + 2], 0), t.w - 1), min(max(mesh[c + 3], 0), t.h - 1) }
                end
            end
        end
    end
    if n == 0 then error('no triangles', 0) end
    -- ---- one frame: the vertices in front of the camera (right, up, forward) in hundredths of a unit
    local function row(f)
        local world, out = m:world(m:pose(frames[f][1], frames[f][2])), {}
        for i = 1, n do
            local b, x, y, z, o = world[bone[i]], X[i], Y[i], Z[i], i * 3
            out[o - 2] = floor((b[5] * x + b[6] * y + b[7] * z + b[8]) * 100 * side + 0.5)
            out[o - 1] = floor((b[9] * x + b[10] * y + b[11] * z + b[12] - 1) * 100 + 0.5)
            out[o] = floor((b[1] * x + b[2] * y + b[3] * z + b[4]) * 100 + 0.5)
        end
        return out
    end
    local rows = { [0] = row(0) }
    local image, at, w, h = 'raw/v3d_' .. (held and 'shield' or key)
    if held then local s = shieldPicture() at, w, h = s[1], s[2], s[3] else at, w, h = pack(image, textures) end
    -- ---- the mesh
    local map, uv, index, number = {}, {}, {}, {}
    for i, c in ipairs(corners) do
        local spot = at[c[2]]
        local u, v = c[3] + spot[1], c[4] + spot[2]
        local sig = (v * w + u) * n + c[1]
        if not number[sig] then
            number[sig] = #map
            map[#map + 1] = c[1] * 3
            uv[#uv + 1], uv[#uv + 2] = (u + 0.5) / w, (v + 0.5) / h
        end
        index[i] = number[sig]
    end
    local off, spot                                         -- without its silencer: the vertices of it all in one spot
    local hidden = m.bone[SILENCER[key] or '']
    if hidden then
        off = {}
        for _, o in ipairs(map) do if bone[o / 3 + 1] == hidden then spot = min(spot or o, o) end end
        for k, o in ipairs(map) do off[k] = bone[o / 3 + 1] == hidden and spot or o end
    end
    return { nf = nf, rows = rows, map = map, off = off, sent = {}, row = function(f)
        local ok, r = pcall(row, f)                         -- (a file that breaks off in one of its clips)
        return ok and r or rows[0]
    end }, uv, table.concat(index, ' '), image
end

-- the view model of a slot, or nil. Its table e, texture spots, indices, picture
function RAW.view(slot)
    local ok, e, uv, index, image = pcall(view, slot)
    if ok then return e, uv, index, image end
    debugPrint('original files: v_' .. tostring(RAW.VIEWS[slot]) .. '.mdl: ' .. tostring(e))
end
function V.drop() shield = nil end
return V
