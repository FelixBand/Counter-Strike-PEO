-- Physics props (Source hybrid): barrels and boxes that bullets, explosions and shoulders push around, and a barrel that blows up.
-- In the sandbox with /prop, elsewhere once the host sets sv_props 1. Only the host decides: guests run the same simple physics between
-- his PR messages (list|every prop, or |the moving ones). PX: a barrel blew up. PS (guest to host): "I am leaning against this one".
-- A prop is a point that slides along the map like a crouched player and tumbles for the eye only; for everybody it is a box that
-- stands still (BSP.propTrace). One that lies still is not simulated at all.
-- shortcut: the box never turns with the picture and nobody rides on a moving prop, use real rigid bodies if props ever carry gameplay
local atan2, sqrt, cos, sin, floor, max, min, abs, PI = atan2, sqrt, cos, sin, floor, max, min, abs, PI

PR = { list = {}, homes = {}, nextId = 1, TOTAL = 24, MOVING = 8, sent = 0, full = 0, watch = 0 }
local KINDS = {                                             -- r: half its width, h: height, hp: it blows up
    { name = 'box', r = 16, h = 32, snd = 'wood', heavy = 1.3 },
    { name = 'barrel', r = 14, h = 40, snd = 'metal', heavy = 1 },
    { name = 'explosive', r = 14, h = 40, snd = 'metal', heavy = 1, hp = 40, blast = 100 },
}
PR.KINDS = KINDS

cvar('sv_props', 0, { min = 0, max = 1, help = 'barrels and boxes that can be pushed, outside the sandbox too: /prop' })
COMMANDS = COMMANDS .. ' prop prop_remove'

local function boss() return isBotAuthority() end           -- (the host, and never a replay)
local function enabled() return GM.id == 'sandbox' or CV.sv_props == 1 end
local function byId(id) for i, p in ipairs(PR.list) do if p.id == id then return p, i end end end
local function changed() BSP.props = #PR.list > 0 and PR.list or nil end      -- (no props: a trace costs nothing extra)
local function hide(p) if type(_G.w3PropHide) == 'function' then w3PropHide(p.id) end end

local function add(id, kind, x, y, z, yaw)
    local p = { id = id, kind = kind, k = KINDS[kind], x = x, y = y, z = z, yaw = yaw or 0, tilt = 0, vx = 0, vy = 0, vz = 0, r = KINDS[kind].r, h = KINDS[kind].h,
        hp = KINDS[kind].hp, moving = false, ox = 0, oy = 0, oz = 0, dirty = true }
    PR.list[#PR.list + 1] = p
    changed()
    return p
end

local function removeAt(i)
    hide(PR.list[i])
    table.remove(PR.list, i)
    changed()
end

function PR.clear()
    for i = #PR.list, 1, -1 do removeAt(i) end
    PR.homes, PR.full = {}, 0
end

local function lying(p) return abs(cos(p.tilt)) < 0.5 end

-- it starts to move (or moves faster); the host's word. False when enough of them are moving already
local function wake(p, vx, vy, vz)
    if not p.moving then
        local n = 0
        for _, o in ipairs(PR.list) do if o.moving then n = n + 1 end end
        if n >= PR.MOVING then return false end
        p.moving, p.air, p.still, p.since = true, 0, 0, clock
    end
    p.vx, p.vy, p.vz = p.vx + vx, p.vy + vy, p.vz + vz
    local v = sqrt(p.vx * p.vx + p.vy * p.vy + p.vz * p.vz)
    if v > 700 then p.vx, p.vy, p.vz = p.vx * 700 / v, p.vy * 700 / v, p.vz * 700 / v end
    if p.vx * p.vx + p.vy * p.vy > 400 and not lying(p) then             -- it tumbles the way it goes; a standing one may be turned by quarters unseen
        local turn = atan2(p.vy, p.vx) - p.yaw
        if p.kind == 1 then turn = turn - floor(turn / (PI / 2) + 0.5) * PI / 2 end
        p.yaw = p.yaw + turn
        if p.kind == 1 and cos(p.yaw) * p.vx + sin(p.yaw) * p.vy < 0 then p.yaw = p.yaw + PI end
        if p.kind == 1 and abs(cos(p.yaw) * p.vy - sin(p.yaw) * p.vx) > abs(cos(p.yaw) * p.vx + sin(p.yaw) * p.vy) then p.yaw = p.yaw + PI / 2 end
    end
    PR.sent = 0
    return true
end

local function rest(p)
    p.moving, p.vx, p.vy, p.vz, p.dirty = false, 0, 0, 0, true
    p.tilt = floor(p.tilt / (PI / 2) + 0.5) * PI / 2 % (2 * PI)
    p.h = lying(p) and p.r * 2 or p.k.h
    PR.sent = 0
end

local function step(p, dt)
    p.vz = p.vz - PHYS.gravity * dt
    local left, ground = dt, false
    PR.skip = p
    for _ = 1, 3 do
        local t = BSP.trace(3, p.x, p.y, p.z + 18, p.x + p.vx * left, p.y + p.vy * left, p.z + p.vz * left + 18)
        if t.allsolid or t.startsolid then ground, p.vx, p.vy, p.vz = true, 0, 0, 0 break end      -- (a door closed on it: it waits)
        p.x, p.y, p.z = t.x, t.y, t.z - 18
        if t.fraction >= 1 then break end
        left = left * (1 - t.fraction)
        local nx, ny, nz, other = t.nx, t.ny, t.nz, BSP.props and t.prop
        local into = p.vx * nx + p.vy * ny + p.vz * nz
        if other and boss() and into < -60 then wake(other, p.vx * 0.5, p.vy * 0.5, 0) end
        local k = into < -150 and 1.3 or 1                  -- a hard knock bounces a little
        p.vx, p.vy, p.vz = p.vx - nx * into * k, p.vy - ny * into * k, p.vz - nz * into * k
        if nz > 0.7 then ground = true end
        if into < -150 and clock > (p.sndAt or 0) then
            p.sndAt = clock + 0.15
            playAt('cstrike/debris/' .. p.k.snd .. getRandomInt(1, 3), p.x, p.y, 1250, min(1, -into / 500), nil, p.z)
        end
    end
    PR.skip = nil
    local v = sqrt(p.vx * p.vx + p.vy * p.vy)
    if ground then
        local k = v > 0 and max(0, v - (v * 3 + 80) * dt) / v or 0
        p.vx, p.vy, v = p.vx * k, p.vy * k, v * k
    end
    if not ground or v > 160 then
        p.tilt = p.tilt + v * dt / 40
    else                                                     -- slow: it settles on the nearest side
        local flat = floor(p.tilt / (PI / 2) + 0.5) * PI / 2
        p.tilt = p.tilt + max(-6 * dt, min(6 * dt, flat - p.tilt))
        p.still = (v < 12 and abs(flat - p.tilt) < 0.01) and (p.still or 0) + dt or 0
    end
    if (p.still or 0) > 0.15 or clock - (p.since or clock) > 15 then rest(p) end
end

-- the map's trace also meets the props: a box swept against a box. hull 0 = a point, 1 = standing, 3 = crouched. Called by BSP.trace.
function PR.trace(best, hull, x1, y1, z1, x2, y2, z2)
    best.prop = nil
    local ex, ez = hull == 0 and 0 or 16, hull == 0 and 0 or hull == 1 and 36 or 18
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    for i = 1, #PR.list do
        local p = PR.list[i]
        local r, z0, z1b = p.r + ex, p.z - ez, p.z + p.h + ez
        if p ~= PR.skip and max(x1, x2) > p.x - r and min(x1, x2) < p.x + r and max(y1, y2) > p.y - r and min(y1, y2) < p.y + r and max(z1, z2) > z0 and min(z1, z2) < z1b
                and not (abs(x1 - p.x) < r and abs(y1 - p.y) < r and z1 > z0 and z1 < z1b) then      -- (whoever is inside one can walk out)
            local enter, leave, axis = -1, 1, 0
            for a = 1, 3 do
                local s, d, lo, hi
                if a == 1 then s, d, lo, hi = x1, dx, p.x - r, p.x + r elseif a == 2 then s, d, lo, hi = y1, dy, p.y - r, p.y + r else s, d, lo, hi = z1, dz, z0, z1b end
                if abs(d) < 1e-9 then
                    if s <= lo or s >= hi then enter = 2 end
                else
                    local a1, a2 = (lo - s) / d, (hi - s) / d
                    if a1 > a2 then a1, a2 = a2, a1 end
                    if a1 > enter then enter, axis = a1, a end
                    if a2 < leave then leave = a2 end
                end
            end
            if axis > 0 and enter >= -1e-6 and enter < leave and enter < best.fraction then
                local len = axis == 1 and abs(dx) or axis == 2 and abs(dy) or abs(dz)
                local f = max(0, enter - 0.03125 / len)      -- (a hair in front of it, like the map's own planes)
                best.fraction, best.x, best.y, best.z, best.brk, best.prop = f, x1 + dx * f, y1 + dy * f, z1 + dz * f, nil, p
                best.nx, best.ny, best.nz = axis == 1 and (dx > 0 and -1 or 1) or 0, axis == 2 and (dy > 0 and -1 or 1) or 0, axis == 3 and (dz > 0 and -1 or 1) or 0
                if hull > 0 and axis < 3 and not PR.skip then p.lean, p.leanX, p.leanY = clock, -best.nx, -best.ny end
            end
        end
    end
end

-- a barrel blows up, on every client: what it does to people and to the map each one works out like any explosion of the map
local function explode(id, x, y, z)
    local p, i = byId(id)
    if i then removeAt(i) end
    worldExplosion(x, y, z + 20, KINDS[3].blast)
    if game.phase == PH_LIVE then BSP.explode(x, y, z + 20, KINDS[3].blast * 3.5, KINDS[3].blast) end
end

local function damage(p, amount)
    if p.hp and not p.fuse then
        p.hp = p.hp - amount
        if p.hp <= 0 then p.fuse = clock + 0.12 end          -- (a row of barrels goes one after the other)
    end
end

local function shot(p, amount, dx, dy, slope)                -- BSP.shoot met one
    if not boss() then return end
    local v = min(320, amount * 5) / p.k.heavy
    wake(p, dx * v, dy * v, max(0, min(1, slope)) * v + 40)
    damage(p, amount)
end

local function blast(x, y, z, radius, amount)
    if not boss() then return end
    for _, p in ipairs(PR.list) do
        local dx, dy, dz = p.x - x, p.y - y, p.z + p.h / 2 - z
        local d = sqrt(dx * dx + dy * dy + dz * dz)
        if d < radius then
            local t = BSP.trace(0, x, y, z, p.x, p.y, p.z + p.h / 2)
            if t.fraction >= 1 or t.prop then                -- (another prop is no cover)
                local v = (1 - d / radius) * amount * 7 / p.k.heavy / max(d, 1)
                wake(p, dx * v, dy * v, max(0, dz * v) + (1 - d / radius) * 260)
                damage(p, amount * (1 - d / radius))
            end
        end
    end
end

-- a new round: everything stands where it was put down; in the sandbox /cleanup takes them away
local function reset()
    local homes = PR.homes
    PR.clear()
    if GM.id == 'sandbox' or not boss() then return end
    PR.homes = homes
    for id, h in pairs(homes) do add(id, h[1], h[2], h[3], h[4], h[5]) end
end

GM.on('mapLoaded', function()
    if not BSP or BSP.onProp then return end
    BSP.propTrace, BSP.onProp = PR.trace, shot
    local boom, doors = BSP.explode, BSP.doorReset
    BSP.explode = function(x, y, z, radius, amount) boom(x, y, z, radius, amount) if BSP.props then blast(x, y, z, radius, amount) end end
    BSP.doorReset = function(...) doors(...) reset() end
end, true)
GM.on('shutdown', function() PR.clear() end, true)

-- ===== the messages =====
local function int(v) return floor(v + 0.5) end
local function send(all)
    local rows = {}
    for _, p in ipairs(PR.list) do
        if all or p.moving or p.tell then
            rows[#rows + 1] = string.format('%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d', p.id, p.kind, int(p.x), int(p.y), int(p.z * 4), int(p.vx), int(p.vy), int(p.vz),
                int(p.yaw * 100), int(p.tilt * 100), p.moving and 1 or 0)
            p.tell = p.moving
        end
    end
    if all or #rows > 0 then net('PR|' .. (all and 'list' or '') .. '|' .. table.concat(rows, ';')) end
end

onNet('PR', function(sid, v)
    if sid ~= authoritySid() or sid == meSid and not RP.replay or not BSP then return end
    local seen, n = {}, 0
    for row in string.gmatch(v[2] or '', '[^;]+') do
        local f = {}
        for s in string.gmatch(row, '[^,]+') do f[#f + 1] = tonumber(s) end
        n = n + 1
        if n > PR.TOTAL then break end
        local fine = #f == 11 and KINDS[f[2]] ~= nil
        for i = 1, #f do if not (abs(f[i]) < 1e6) then fine = false end end
        if fine then
            local p = byId(f[1])
            if p and p.kind ~= f[2] then removeAt(select(2, byId(f[1]))) p = nil end
            local fresh = p == nil
            if fresh and #PR.list < PR.TOTAL then p = add(f[1], f[2], f[3], f[4], f[5] / 4, 0) end
            if p then
                seen[p.id] = true
                local z = f[5] / 4
                if not fresh and abs(p.x - f[3]) + abs(p.y - f[4]) + abs(p.z - z) < 120 then      -- the picture glides to the new place
                    p.ox, p.oy, p.oz = p.x + p.ox - f[3], p.y + p.oy - f[4], p.z + p.oz - z
                else p.ox, p.oy, p.oz = 0, 0, 0 end
                p.x, p.y, p.z, p.vx, p.vy, p.vz, p.yaw, p.tilt, p.dirty = f[3], f[4], z, f[6], f[7], f[8], f[9] / 100, f[10] / 100, true
                if f[11] == 1 then p.moving, p.since, p.still = true, clock, 0 else rest(p) end
                PR.nextId = max(PR.nextId, p.id + 1)         -- (should this player become the host)
            end
        end
    end
    if v[1] == 'list' then for i = #PR.list, 1, -1 do if not seen[PR.list[i].id] then removeAt(i) end end end
end)

onNet('PX', function(sid, v)
    local id, x, y, z = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4])
    if sid ~= authoritySid() or sid == meSid and not RP.replay or not (id and x and y and z and BSP and me) then return end
    if abs(x) < 1e5 and abs(y) < 1e5 and abs(z) < 1e5 then explode(id, x, y, z) end
end)

local function lean(p, nx, ny)                               -- somebody walks against it: it slides along in front of him
    local along = p.vx * nx + p.vy * ny
    if along < 90 then wake(p, nx * (90 - along), ny * (90 - along), 0) end
end

onNet('PS', function(sid, v)
    local s, p = ships[sid], byId(tonumber(v[1]))
    local nx, ny = tonumber(v[2]), tonumber(v[3])
    if not boss() or not (s and s.alive and p and nx and ny) or abs(nx) + abs(ny) ~= 1 then return end
    if abs(s.x - p.x) < 70 and abs(s.y - p.y) < 70 and abs(s.jumpZ - p.z) < 80 then lean(p, nx, ny) end
end)

-- ===== every frame =====
GM.on('afterWorld', function(dt)
    if #PR.list == 0 then
        if PR.full > 0 and boss() then PR.full = 0 send(true) end      -- (the last one is gone)
        return
    end
    for i = #PR.list, 1, -1 do
        local p = PR.list[i]
        if p.moving then
            step(p, min(dt, 0.05))
            if p.z < -8000 then removeAt(i) end
        end
        if p.ox ~= 0 or p.oy ~= 0 or p.oz ~= 0 then
            local k = max(0, 1 - dt * 10)
            p.ox, p.oy, p.oz, p.dirty = p.ox * k, p.oy * k, p.oz * k, true
            if abs(p.ox) + abs(p.oy) + abs(p.oz) < 0.2 then p.ox, p.oy, p.oz = 0, 0, 0 end
        end
        if p.lean and clock - p.lean < 0.05 then             -- (map checks of the bots use the same trace: somebody must really stand there)
            for _, s in ipairs(order) do
                if s.alive and (s.isLocal or s.isBot and boss()) and abs(s.x - p.x) < p.r + 18 and abs(s.y - p.y) < p.r + 18 and abs(s.jumpZ - p.z) < 60 then
                    if boss() then lean(p, p.leanX, p.leanY)
                    elseif clock > (PR.leanAt or 0) then PR.leanAt = clock + 0.2 net('PS|' .. p.id .. '|' .. p.leanX .. '|' .. p.leanY) end
                    break
                end
            end
            p.lean = nil
        end
    end
    if not boss() then return end
    for i = #PR.list, 1, -1 do
        local p = PR.list[i]
        if p and p.fuse and clock >= p.fuse then
            net(string.format('PX|%d|%d|%d|%d', p.id, int(p.x), int(p.y), int(p.z)))
            explode(p.id, p.x, p.y, p.z)
        end
    end
    PR.watch = PR.watch + dt                                  -- one of the resting ones a quarter second: is there still a floor under it?
    if PR.watch > 0.25 and #PR.list > 0 then
        PR.watch, PR.at = 0, (PR.at or 0) % #PR.list + 1
        local p = PR.list[PR.at]
        if not p.moving then
            PR.skip = p
            local t = BSP.trace(3, p.x, p.y, p.z + 19, p.x, p.y, p.z + 14)
            PR.skip = nil
            if t.fraction >= 1 and not t.startsolid then wake(p, 0, 0, 0) end
        end
    end
    PR.sent, PR.full = PR.sent - dt, PR.full - dt
    if PR.full <= 0 then PR.full, PR.sent = 5, 0.2 send(true) elseif PR.sent <= 0 then PR.sent = 0.2 send(false) end
end, true)

GM.on('drawObjects', function()
    if #PR.list == 0 or type(_G.w3Prop) ~= 'function' then return end
    if not PR.meshes then PR.meshes = true PR.loadMeshes() end
    for i = 1, #PR.list do
        local p = PR.list[i]
        if p.dirty or p.moving then
            p.dirty = false
            local c, s = abs(cos(p.tilt)), abs(sin(p.tilt))
            w3Prop(p.id, p.kind, p.x + p.ox, p.y + p.oy, p.z + p.oz + c * p.k.h / 2 + s * p.r, p.yaw, p.tilt)      -- (its lowest corner touches the floor)
        end
    end
end, true)

-- the two shapes: 13 numbers a corner (place, two unused directions, place in images/props.png, unused), see dev-tools/bake_props.py
function PR.loadMeshes()
    local v, idx = {}, {}
    local function corner(x, y, z, tu, tv) for _, n in ipairs({ x, y, z, 0, 1, 0, 1, 0, 0, tu, tv, 0, 0 }) do v[#v + 1] = n end return #v / 13 - 1 end
    local function face(a, b, c, d) for _, i in ipairs({ a, b, c, b, d, c }) do idx[#idx + 1] = i end end
    local r = KINDS[1].r
    for _, f in ipairs({ { 1, 0, 0, 0, 0, 1 }, { -1, 0, 0, 0, 0, 1 }, { 0, 0, 1, 1, 0, 0 }, { 0, 0, -1, 1, 0, 0 }, { 0, 1, 0, 1, 0, 0 }, { 0, -1, 0, 1, 0, 0 } }) do
        local nx, ny, nz, ax, ay, az = f[1], f[2], f[3], f[4], f[5], f[6]
        local bx, by, bz = 0, 1, 0
        if ny ~= 0 then by, bz = 0, 1 end
        local function at(a, b) return corner((nx + ax * a + bx * b) * r, (ny + ay * a + by * b) * r, (nz + az * a + bz * b) * r, (a + 1) / 2 * 0.496 + 0.002, (1 - b) / 2 * 0.992 + 0.004) end
        face(at(-1, 1), at(1, 1), at(-1, -1), at(1, -1))
    end
    w3PropMesh(1, v, idx)
    for kind = 2, 3 do
        v, idx = {}, {}
        local top = kind == 2 and 0 or 0.5
        local kr, kh = KINDS[kind].r, KINDS[kind].h / 2
        local lastA, lastB, rimA, rimB
        for i = 0, 12 do
            local c, s = cos(i * PI / 6) * kr, sin(i * PI / 6) * kr
            local a, b = corner(c, kh, s, 0.504 + i / 12 * 0.492, top + 0.008), corner(c, -kh, s, 0.504 + i / 12 * 0.492, top + 0.492)
            local ra, rb = corner(c, kh, s, 0.51, top + 0.03), corner(c, -kh, s, 0.51, top + 0.03)      -- the lids: one plain colour
            if i > 0 then
                face(lastA, a, lastB, b)
                if i > 1 and i < 12 then for _, n in ipairs({ 2, rimA, ra, 3, rimB, rb }) do idx[#idx + 1] = n end end
            end
            lastA, lastB, rimA, rimB = a, b, ra, rb
        end
        w3PropMesh(kind, v, idx)
    end
end

-- ===== the commands =====
GM.on('help', function(say)
    if enabled() then say('PROPS (host): /prop box|barrel|explosive   /prop_remove [all]   shoot them, blow them up or walk against them', 190) end
end, true)

GM.on('command', function(cmd, arg, words, ctx)
    if cmd ~= 'prop' and cmd ~= 'prop_remove' then return end
    local say = ctx.say
    if online and authoritySid() ~= meSid or RP.replay then say('Only the host can place props') return true end
    if not enabled() then say('Props are for the sandbox. /sv_props 1 allows them here') return true end
    if ctx.needCheats() or not BSP then return true end
    local ex, ey, ez = me.x, me.y, me.jumpZ + (me.duck and EYE_DUCK or EYE_STAND)
    local dx, dy, slope = cos(me.ang), sin(me.ang), max(-4, min(4, math.tan(V.pitch)))
    if cmd == 'prop_remove' then
        local n = #PR.list
        if arg == 'all' then PR.clear()
        else
            local t = BSP.trace(0, ex, ey, ez, ex + dx * 1000, ey + dy * 1000, ez + slope * 1000)
            if BSP.props and t.prop then PR.homes[t.prop.id] = nil removeAt(select(2, byId(t.prop.id))) end
        end
        PR.full = 0
        if #PR.list == 0 and n > 0 then send(true) end
        say(n == #PR.list and 'Look at a prop, or /prop_remove all' or (n - #PR.list) .. ' removed')
        return true
    end
    local kind
    for i, k in ipairs(KINDS) do if arg and string.sub(k.name, 1, #arg) == string.lower(arg) then kind = kind or i end end
    if not kind then say('Usage: /prop box|barrel|explosive') return true end
    if #PR.list >= PR.TOTAL then say('That is enough: ' .. PR.TOTAL .. ' props. /prop_remove all') return true end
    local t = BSP.trace(3, me.x, me.y, me.jumpZ + 19, me.x + dx * 80, me.y + dy * 80, me.jumpZ + 40)
    if t.startsolid or t.fraction < 0.6 then say('No room here') return true end
    local p = add(PR.nextId, kind, t.x, t.y, t.z - 18, me.ang)
    PR.nextId = PR.nextId + 1
    PR.homes[p.id] = { kind, p.x, p.y, p.z, p.yaw }
    if not wake(p, 0, 0, 0) then say('(it falls once the others lie still)') end
    PR.full = 0
    say(KINDS[kind].name .. ' placed (' .. #PR.list .. ' of ' .. PR.TOTAL .. ')')
    return true
end, true)
