addHaxeLibrary("IntMap", "haxe.ds") addHaxeLibrary("StringMap", "haxe.ds")
-- bullet holes, blood, shells, sparks, lights, flashlight, night vision
-- Everything here is drawn from one picture (engine/raw/sprites.lua) with a few meshes that are made once: the decals share one, the lights
-- share one, puffs, blood and sparks share one. Each has a fixed number of quads; a new effect takes the oldest quad.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local random = math.random
local function rnd(a, b) return a + (b - a) * random() end

FX = {}
local DECALS, LIGHTS, SOFT, SHELLS = 400, 40, 48, 32         -- quads (shells: meshes)
local ready = false
local TILE = {}                                             -- name -> its corners in the picture, and its size
local frame, frameDt = 0, 0.016

local clearDecals
cvar('r_decals', 200, { own = true, min = 0, max = DECALS, help = 'bullet holes and blood kept on the walls (0 = off)', changed = function() clearDecals() end })
cvar('cl_dlights', 1, { own = true, help = 'shots and explosions light up the walls' })
cvar('cl_shells', 1, { own = true, help = 'guns throw out empty shells' })
cvar('cl_weapon_sparks', 1, { own = true, help = 'sparks where a bullet hits metal' })
cvar('cl_weapon_wallpuff', 1, { own = true, help = 'dust where a bullet hits a wall' })
cvar('violence_hblood', 1, { own = true, help = 'blood' })

-- ===== quads =========================================================================================================================
-- Writes one quad into P (12 numbers from po) and U (8 from uo): the middle, two directions along it, how far it goes to each side (to the
-- right, left, up, down) of a tile that is 2 hw x 2 hh. A side that goes less far than the tile is cut off, not squeezed.
local function quad(P, po, U, uo, x, y, z, ux, uy, uz, vx, vy, vz, right, left, up, down, hw, hh, tile)
    local a, b
    for i = 0, 3 do
        if i == 0 or i == 3 then a = -left else a = right end
        if i < 2 then b = -down else b = up end
        P[po + i * 3 + 1] = x + ux * a + vx * b             -- port x, y, z is the renderer's x, -z, y
        P[po + i * 3 + 2] = z + uz * a + vz * b
        P[po + i * 3 + 3] = -(y + uy * a + vy * b)
        U[uo + i * 2 + 1] = tile[1] + (tile[3] - tile[1]) * (a + hw) / (2 * hw)
        U[uo + i * 2 + 2] = tile[2] + (tile[4] - tile[2]) * (hh - b) / (2 * hh)
    end
end

local function basis(nx, ny, nz)                            -- "right" and "up" on a surface
    local ux, uy, uz = -ny, nx, 0
    if abs(nz) > 0.7 then ux, uy, uz = 1, 0, -nx / nz end
    local l = sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / l, uy / l, uz / l
    return ux, uy, uz, ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
end

local function isSky(t)                                     -- nothing sticks to the sky and no light falls on it
    return not t.brk and BSP.pointContents(t.x - t.nx * 2, t.y - t.ny * 2, t.z - t.nz * 2) == -6
end

local function onSurface(x, y, z, nx, ny, nz)               -- is the same surface still under this point? (inside a wall: you can't see it there)
    local t = BSP.trace(0, x + nx * 2, y + ny * 2, z + nz * 2, x - nx * 2, y - ny * 2, z - nz * 2)
    return t.startsolid or t.fraction < 1 and t.nx * nx + t.ny * ny + t.nz * nz > 0.98
end

-- how far a surface goes on in one direction, at most `far`: an effect stops at the edge of its wall
-- shortcut: only the four sides are measured, a corner of the quad can still pass a slanted edge
local function reach(x, y, z, nx, ny, nz, dx, dy, dz, far, steps)
    if far <= 0 then return far end
    local lo, hi, parts = 0, nil, ceil(far / 45)              -- (a doorway in between counts too)
    for i = 1, parts do
        local d = far * i / parts
        if not onSurface(x + dx * d, y + dy * d, z + dz * d, nx, ny, nz) then hi = d break end
        lo = d
    end
    if not hi then return far end
    for _ = 1, steps do
        local mid = (lo + hi) / 2
        if onSurface(x + dx * mid, y + dy * mid, z + dz * mid, nx, ny, nz) then lo = mid else hi = mid end
    end
    return lo
end

-- ===== decals ========================================================================================================================
local decalAt, decalBrk, pending, pendingN = 0, {}, {}, 0   -- the last quad used, the breakable each one is on, what the renderer has to be told
local OUTP, OUTU = {}, {}

local function sendDecal(slot)
    local n = pendingN
    pending[n + 1] = slot - 1
    for i = 1, 12 do pending[n + 1 + i] = OUTP[i] end
    for i = 1, 8 do pending[n + 13 + i] = OUTU[i] end
    pendingN = n + 21
end

local function hideDecal(slot)
    for i = 1, 12 do OUTP[i] = 0 end
    for i = 1, 8 do OUTU[i] = 0 end
    decalBrk[slot] = nil
    sendDecal(slot)
end

-- all of them at once is thousands of numbers in the frame of the round start, so 15 a frame go (sweepDecals)
local stale, staleAt = {}, DECALS + 1
function clearDecals()
    for slot = 1, DECALS do stale[slot] = decalBrk[slot] ~= nil end
    staleAt, decalAt = 1, 0
end
local function sweepDecals()
    local n = 0
    while staleAt <= DECALS and n < 15 do
        if stale[staleAt] then hideDecal(staleAt) stale[staleAt] = false n = n + 1 end
        staleAt = staleAt + 1
    end
end

function FX.decal(name, x, y, z, nx, ny, nz, brk)
    local tile = TILE[name]
    if not ready or CV.r_decals < 1 or not tile then return end
    local hw, hh = tile[5] / 2, tile[6] / 2                 -- one pixel is one unit, as in the original
    local ux, uy, uz, vx, vy, vz = basis(nx, ny, nz)
    local right, left = reach(x, y, z, nx, ny, nz, ux, uy, uz, hw, 4), reach(x, y, z, nx, ny, nz, -ux, -uy, -uz, hw, 4)
    local up, down = reach(x, y, z, nx, ny, nz, vx, vy, vz, hh, 4), reach(x, y, z, nx, ny, nz, -vx, -vy, -vz, hh, 4)
    if right + left < 1 or up + down < 1 then return end
    decalAt = decalAt % CV.r_decals + 1
    local lift = 0.4 + decalAt % 8 * 0.05                   -- off the wall, and off each other
    quad(OUTP, 0, OUTU, 0, x + nx * lift, y + ny * lift, z + nz * lift, ux, uy, uz, vx, vy, vz, right, left, up, down, hw, hh, tile)
    decalBrk[decalAt], stale[decalAt] = brk or false, false
    sendDecal(decalAt)
end

local function decalOn(name, t)                             -- (doors move: nothing on those)
    if not t.door and not t.prop and not isSky(t) then FX.decal(name, t.x, t.y, t.z, t.nx, t.ny, t.nz, t.brk) end
end

-- ===== puffs, blood, sparks: quads that face the camera ==============================================================================
local S, softAt, SP, SU, softOn = {}, 0, {}, {}, false
for i = 1, SOFT do S[i] = { life = 0, age = 0 } end
for i = 1, SOFT * 12 do SP[i] = 0 end
for i = 1, SOFT * 8 do SU[i] = 0 end

-- tiles: name and number of pictures it runs through in `life` seconds. grav: units/s2 down. streak: seconds of its path it covers (a spark)
local function soft(tiles, count, life, size, x, y, z, vx, vy, vz, grav, streak)
    softAt = softAt % SOFT + 1
    local p = S[softAt]
    p.tiles, p.count, p.life, p.age, p.size, p.x, p.y, p.z, p.vx, p.vy, p.vz, p.grav, p.streak = tiles, count, life, 0, size, x, y, z, vx, vy, vz, grav, streak
end

local function drawSoft(dt, ex, ey, ez, yaw, pitch)
    local rx, ry = sin(yaw), -cos(yaw)                       -- the camera's right and up
    local px, py, pz = -sin(pitch) * cos(yaw), -sin(pitch) * sin(yaw), cos(pitch)
    local any = false
    for i = 1, SOFT do
        local p, po, uo = S[i], (i - 1) * 12, (i - 1) * 8
        if p.life > 0 then
            p.age = p.age + dt
            if p.age >= p.life then
                p.life = 0
                for k = 1, 12 do SP[po + k] = 0 end
            else
                any = true
                p.vz = p.vz - p.grav * dt
                p.x, p.y, p.z = p.x + p.vx * dt, p.y + p.vy * dt, p.z + p.vz * dt
                local tile = TILE[p.tiles .. (floor(p.age / p.life * p.count) + 1)]
                local h, s = p.size / 2, p.streak
                if s then
                    local speed = sqrt(p.vx * p.vx + p.vy * p.vy + p.vz * p.vz) + 0.01
                    local ax, ay, az = p.vx / speed, p.vy / speed, p.vz / speed
                    local cx, cy, cz = p.x - ex, p.y - ey, p.z - ez
                    local bx, by, bz = ay * cz - az * cy, az * cx - ax * cz, ax * cy - ay * cx
                    local l, w = sqrt(bx * bx + by * by + bz * bz) + 0.01, speed * s / 2
                    quad(SP, po, SU, uo, p.x, p.y, p.z, ax, ay, az, bx / l, by / l, bz / l, w, w, h, h, w, h, tile)
                else
                    quad(SP, po, SU, uo, p.x, p.y, p.z, rx, ry, 0, px, py, pz, h, h, h, h, h, h, tile)
                end
            end
        end
    end
    if any then fxQuads(2, SP, SU) elseif softOn then fxQuads(2, nil, nil) end
    softOn = any
end

local function sparks(x, y, z, nx, ny, nz, count)
    if CV.cl_weapon_sparks == 0 then return end
    for _ = 1, count do
        soft('spark', 4, rnd(0.15, 0.45), 0.9, x + nx, y + ny, z + nz, nx * 90 + rnd(-75, 75), ny * 90 + rnd(-75, 75), nz * 90 + rnd(-75, 75), 400, 0.05)
    end
end

FX.sparks = sparks                                          -- (the map's env_spark: bsp_world.lua)

local camX, camY, camZ = 0, 0, 0                            -- where the last picture was taken from
local function far(x, y, z, d) return (x - camX) ^ 2 + (y - camY) ^ 2 + (z - camZ) ^ 2 > d * d end

-- a bullet met the map (materials.lua): the hole, the dust in the colour of the material, sparks off metal
local SPARKS = { M = true, V = true, G = true, P = true }
GM.on('impact', function(t, mat, wIdx)
    if not ready then return end
    local b = t.brk and BSP.breakables.byId[t.brk]
    local glass = b and (b.material == 0 or b.material == 7)
    local x, y, z, nx, ny, nz = t.x, t.y, t.z, t.nx, t.ny, t.nz       -- the decal traces, which reuses t
    decalOn(glass and 'break' .. random(1, 3) or mat == 'Y' and 'bproof1' or 'shot' .. random(1, 5), t)
    if far(x, y, z, 2500) then return end
    if SPARKS[mat] then sparks(x, y, z, nx, ny, nz, random(5, 7)) end
    if CV.cl_weapon_wallpuff > 0 then
        soft(mat == 'W' and 'wood' or mat == 'C' and 'stone' or 'dust', 10, 0.85, 36, x + nx * 3, y + ny * 3, z + nz * 3, nx * 25, ny * 25, nz * 25 + 6, -12)
    end
end, true)

-- the knife met the map: CKnife's Smack leaves the mark of a bullet
GM.on('knifeWall', function(x, y, z, dx, dy, slope, dist)
    local far1 = dist + 4
    local t = BSP.trace(0, x, y, z, x + dx * far1, y + dy * far1, z + slope * far1)
    if t.fraction < 1 and not t.startsolid then decalOn('shot' .. random(1, 5), t) end
end, true)

-- ===== blood (CBasePlayer::TraceAttack, UTIL_BloodDrips, CBaseEntity::TraceBleed) =====================================================
GM.on('bulletHit', function(target, zone, damage, x, y, z, dx, dy, slope)
    if not ready or CV.violence_hblood == 0 then return end
    if zone == 'head' then
        if target.helmet then sparks(x, y, z, -dx, -dy, 0, 5) return end
    elseif zone ~= 'legs' and (target.armor or 0) > 0 then
        return                                              -- the vest took it
    end
    local l = sqrt(1 + slope * slope)
    local fx, fy, fz = dx / l, dy / l, slope / l
    if not far(x, y, z, 2500) then
        local size = min(max(3, damage / 5), 16)
        soft('spray', 5, 0.25, size / rnd(25, 35) * 64, x - fx * 6, y - fy * 6, z - fz * 6, 0, 0, 0, 0)
        for _ = 1, min(6, 2 + floor(size / 3)) do
            soft('blot', 3, rnd(0.5, 0.9), size / rnd(25, 35) * 14, x, y, z, rnd(-96, 95), rnd(-96, 95), rnd(-32, 95), 400)
        end
    end
    local noise, count = 0.1, 1
    if damage >= 25 then noise, count = 0.3, 4 elseif damage >= 10 then noise, count = 0.2, 2 end
    for _ = 1, count do
        local t = BSP.trace(0, x, y, z, x + (fx + rnd(-noise, noise)) * 172, y + (fy + rnd(-noise, noise)) * 172, z + (fz + rnd(-noise, noise)) * 172)
        if t.fraction < 1 and not t.startsolid then decalOn('blood' .. random(1, 6), t) end
    end
end, true)

-- ===== shells ========================================================================================================================
local shells, shellOut, shellOn = {}, {}, false
local SHELL = { ['556'] = 'rifle', ['762'] = 'rifle', ['338'] = 'big' }
local SHELL_ID = {}

local function shellMove(p, dt)
    local x, y, z = p.x, p.y, p.z
    p.vz = p.vz - 800 * dt
    p.x, p.y, p.z = x + p.vx * dt, y + p.vy * dt, z + p.vz * dt
    p.rx, p.ry, p.rz = p.rx + p.ax * dt, p.ry + p.ay * dt, p.rz + p.ax * dt
    local t = BSP.trace(0, x, y, z, p.x, p.y, p.z)
    if t.fraction >= 1 then return end
    p.x, p.y, p.z = t.x + t.nx * 0.3, t.y + t.ny * 0.3, t.z + t.nz * 0.3
    if t.startsolid then p.moves = false return end
    if not p.rang then
        p.rang = true
        playAt('cstrike/' .. (p.kind == SHELL_ID.shotgun and 'weapons/sshell' or 'player/pl_shell') .. random(1, 3), p.x, p.y, 500, 0.5, nil, p.z)
    end
    if t.nz > 0.7 and abs(p.vz) < 60 then p.moves, p.rx, p.rz = false, 0, 90 return end        -- lies down
    local d = (p.vx * t.nx + p.vy * t.ny + p.vz * t.nz) * 1.5
    p.vx, p.vy, p.vz = (p.vx - t.nx * d) * 0.6, (p.vy - t.ny * d) * 0.6, (p.vz - t.nz * d) * 0.8
    p.ax, p.ay = -p.ax * 0.7, p.ay * 0.7
end

local function drawShells(dt)
    local n = 0
    for i = #shells, 1, -1 do
        local p = shells[i]
        p.wait = p.wait - dt
        if p.wait <= 0 then
            if p.wait < -2.5 then table.remove(shells, i)
            else
                if p.moves then shellMove(p, dt) end
                shellOut[n + 1], shellOut[n + 2], shellOut[n + 3], shellOut[n + 4] = p.kind, p.x, p.z, -p.y
                shellOut[n + 5], shellOut[n + 6], shellOut[n + 7] = p.rx, p.ry, p.rz
                n = n + 7
            end
        end
    end
    for i = n + 1, #shellOut do shellOut[i] = nil end
    if n > 0 or shellOn then fxShells(shellOut) end
    shellOn = n > 0
end

local function eject(s, w, x, y, z, ang, pitch)
    local kind = SHELL_ID[w.sp == 'shotgun' and 'shotgun' or w.sp == 'sniper' and not w.semi and 'big' or SHELL[w.bullet] or 'pistol']
    if CV.cl_shells == 0 or not kind or far(x, y, z, 900) then return end
    if #shells >= SHELLS then table.remove(shells, 1) end
    local fx, fy, rx, ry = cos(ang), sin(ang), sin(ang), -cos(ang)
    local right, up = rnd(50, 70), rnd(100, 150)
    shells[#shells + 1] = { kind = kind, moves = true, wait = w.cycle > 0.8 and 0.5 or 0,       -- a pump or a bolt throws it out later
        x = x + fx * 20 * cos(pitch) + rx * 4, y = y + fy * 20 * cos(pitch) + ry * 4, z = z - 8 + 20 * sin(pitch),
        vx = (s.vx or 0) + rx * right + fx * 25, vy = (s.vy or 0) + ry * right + fy * 25, vz = up,
        rx = 0, ry = -ang * 57.3, rz = 0, ax = rnd(-700, 700), ay = rnd(-500, 500) }
end

-- ===== lights ========================================================================================================================
-- A dynamic light brightens the surfaces around it: a glowing disc on each of them, as wide as the light's ball where that surface cuts it.
-- The map's own light is multiplied in already, so the discs multiply what is on the screen, and add a little for the dark corners.
local lights, LP, LU, lightQuads, lightWas = {}, {}, {}, 0, 0
for i = 1, LIGHTS * 12 do LP[i] = 0 end
for i = 1, LIGHTS * 8 do LU[i] = 0 end
local AXES = { { 0, 0, -1 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 } }

local function findSurfaces(list, x, y, z, r, steps)        -- the surfaces within r of a point; list and its tables are used again
    local n = 0
    for a = 1, 6 do
        local ax = AXES[a]
        local t = BSP.trace(0, x, y, z, x + ax[1] * r, y + ax[2] * r, z + ax[3] * r)
        if t.fraction < 1 and not t.startsolid and not isSky(t) then
            local nx, ny, nz, hx, hy, hz = t.nx, t.ny, t.nz, t.x, t.y, t.z
            local d = (x - hx) * nx + (y - hy) * ny + (z - hz) * nz
            local known = d <= 0
            for i = 1, n do local s = list[i] known = known or abs(s.d - d) < 1 and s.nx * nx + s.ny * ny + s.nz * nz > 0.99 end
            if not known then
                n = n + 1
                local s = list[n] or {}
                list[n] = s
                s.nx, s.ny, s.nz, s.d, s.x, s.y, s.z = nx, ny, nz, d, x - nx * d, y - ny * d, z - nz * d
                local ux, uy, uz, vx, vy, vz = basis(nx, ny, nz)
                s.ux, s.uy, s.uz, s.vx, s.vy, s.vz = ux, uy, uz, vx, vy, vz
                local ou = (hx - s.x) * ux + (hy - s.y) * uy + (hz - s.z) * uz
                local ov = (hx - s.x) * vx + (hy - s.y) * vy + (hz - s.z) * vz
                local w = sqrt(max(0, r * r - d * d))
                s.right, s.left = ou + reach(hx, hy, hz, nx, ny, nz, ux, uy, uz, w - ou, steps), -ou + reach(hx, hy, hz, nx, ny, nz, -ux, -uy, -uz, w + ou, steps)
                s.up, s.down = ov + reach(hx, hy, hz, nx, ny, nz, vx, vy, vz, w - ov, steps), -ov + reach(hx, hy, hz, nx, ny, nz, -vx, -vy, -vz, w + ov, steps)
            end
        end
    end
    list.n = n
end

local function drawLight(list, r, power, colour)
    for i = 1, list.n do
        local s = list[i]
        local level = ceil((r - s.d) / r * power * 8)
        if level > 0 and s.d < r and lightQuads < LIGHTS then
            local w = sqrt(r * r - s.d * s.d)
            local right, left, up, down = min(w, s.right), min(w, s.left), min(w, s.up), min(w, s.down)
            if right > -left and up > -down then
                quad(LP, lightQuads * 12, LU, lightQuads * 8, s.x + s.nx, s.y + s.ny, s.z + s.nz, s.ux, s.uy, s.uz, s.vx, s.vy, s.vz,
                    right, left, up, down, w, w, TILE[colour .. min(8, level)])
                lightQuads = lightQuads + 1
            end
        end
    end
end

-- a light that lasts `life` seconds and shrinks by `decay` units a second. key: a shooter, whose surfaces are only looked up again after he moved
local function addLight(x, y, z, r, colour, power, life, decay, key)
    local free
    for i = 1, #lights do
        local l = lights[i]
        if key and l.key == key then free = l break end
        if l.t >= l.life and (not free or l.t > free.t) then free = l end
    end
    if not free then
        if #lights >= 12 then return end
        free = { list = {} }
        lights[#lights + 1] = free
    end
    if free.key ~= key or not key or abs(free.x - x) + abs(free.y - y) + abs(free.z - z) > 24 or free.r ~= r then
        findSurfaces(free.list, x, y, z, r, 4)
        free.x, free.y, free.z = x, y, z
    end
    free.key, free.r, free.colour, free.power, free.life, free.decay, free.t = key, r, colour, power, life, decay, 0
end

-- ===== flashlight (CBasePlayer::FlashlightTurnOn, CL_AddEntity's EF_DIMLIGHT) =========================================================
local battery, batteryShown, spots = 100, -1, {}
local function drawSpot(s, x, y, z, ang, pitch)             -- the bright spot on what somebody's flashlight points at
    local c = cos(pitch)
    local dx, dy, dz = cos(ang) * c, sin(ang) * c, sin(pitch)
    local t = BSP.trace(0, x, y, z, x + dx * 2048, y + dy * 2048, z + dz * 2048)
    if t.fraction >= 1 or t.startsolid then return end
    local spot = spots[s.sid]
    if not spot then spot = { list = {}, x = 1e9, y = 0, z = 0 } spots[s.sid] = spot end
    local d = t.fraction * 2048
    local hx, hy, hz = t.x + t.nx * 4, t.y + t.ny * 4, t.z + t.nz * 4
    if abs(spot.x - hx) + abs(spot.y - hy) + abs(spot.z - hz) > 0.5 then
        spot.x, spot.y, spot.z = hx, hy, hz
        findSurfaces(spot.list, hx, hy, hz, 80, 3)
    end
    drawLight(spot.list, 80, d > 500 and 0.6 * (500 / d) ^ 2 or 0.6, 'white')
end

function FX.toggleFlashlight()
    if not me or not me.alive or RP.replay then return end
    local on = not flagOn(me, FLAG.light)
    if on and battery < 1 then return end
    setFlag(me, FLAG.light, on)
    playCsSound('cstrike/items/flashlight1', 0.8)
    sendState()
end

-- ===== night vision (CBasePlayer::GiveNamedItem "item_nvgs", ClientCommand "nightvision") ============================================
local nvgAt, nvgShown = -1, false
local texGain, lightGain, setGain = 1, 1.75, nil            -- what /exposure was set to

function FX.hasNightVision() return me and me.nvg and me.alive or false end
function FX.toggleNightVision()
    if not FX.hasNightVision() or clock - nvgAt < 0.3 or RP.replay then return end
    nvgAt = clock
    local on = not flagOn(me, FLAG.nvg)
    setFlag(me, FLAG.nvg, on)
    playCsSound(on and 'cstrike/items/nvg_on' or 'cstrike/items/nvg_off', 0.8)
    sendState()
end

local function showNightVision(on)
    if on then
        setProperty('csWater.color', getColorFromHex('28D428'))              -- the overlay of the water: under the HUD, over the 3D view
        setProperty('csWater.alpha', 0.33)
    end
    if on == nvgShown then return end
    nvgShown = on
    if not on then setProperty('csWater.alpha', 0) V.waterHex = '' end        -- (the water sets its own colour again)
    if setGain then setGain(on and min(4, texGain * 1.35) or texGain, on and min(4, lightGain * 1.7) or lightGain) end
end

-- ===== what the game tells us =========================================================================================================
GM.on('shot', function(sid, wIdx, x, y, z, ang, pitch)
    local w, s = weapons[wIdx], ships[sid]
    if not ready or not s or not w.bullet then return end
    eject(s, w, x, y, z, ang, pitch)
    if CV.cl_dlights == 0 or flagOn(s, FLAG.silencer) or far(x, y, z, 1500) then return end
    local c = cos(pitch) * 24
    addLight(x + cos(ang) * c, y + sin(ang) * c, z - 6 + sin(pitch) * 24, 210, 'muzzle', 0.6, 0.07, 0, sid)
end, true)

-- size: 0 a flashbang, 1 a grenade, 2 the bomb
GM.on('explosion', function(x, y, z, size)
    if not ready then return end
    local t = BSP.trace(0, x, y, z + 8, x, y, z - 60)
    if t.fraction < 1 and not t.startsolid then decalOn((size == 0 and 'smscorch' or 'scorch') .. random(1, 2), t) end
    if CV.cl_dlights == 0 then return end
    if size == 0 then addLight(x, y, z + 20, 400, 'white', 0.8, 0.15, 0) return end
    addLight(x, y, z + 20, 200 * size, 'muzzle', 0.6, 0.2, 800 * size)
    addLight(x, y, z + 20, 180 * size, 'fire', 0.5, 0.9, 200 * size)
end, true)

GM.on('mapLoaded', function()
    if BSP.fxReset then return end
    local reset, show, exposure = BSP.doorReset, BSP.breakables and BSP.breakables.show, BSP.exposure
    BSP.fxReset = true
    function BSP.doorReset() reset() FX.clear() end          -- a new round
    if show then
        BSP.breakables.show = function(b, on)                -- what was on the glass goes with it
            show(b, on)
            local id = b.id
            if not on then for slot = 1, DECALS do if id and decalBrk[slot] == id then hideDecal(slot) end end end
        end
    end
    setGain = exposure
    function BSP.exposure(tex, light)
        texGain, lightGain, nvgShown = tex, light, false      -- (night vision puts its own on top again)
        return exposure(tex, light)
    end
end, true)

function FX.clear()
    clearDecals()
    for i = #shells, 1, -1 do shells[i] = nil end
    for i = 1, #lights do lights[i].t = lights[i].life end
end

GM.on('drawObjects', function(ct)
    if not ready then return end
    frame = frame + 1
    if frame < 5 then return end                             -- the meshes are shown empty at first, so their shaders are made while the map loads
    local dt = min(0.1, frameDt)
    local mine = ct == me
    local ez = ct.jumpZ + (ct.eye or (ct.duck and EYE_DUCK or EYE_STAND))
    local yaw, pitch = ct.ang + (mine and math.rad(V.punchSide) or 0), mine and V.pitch + math.rad(V.punchUp) or ct.pitch or 0
    camX, camY, camZ = ct.x, ct.y, ez
    drawSoft(dt, ct.x, ct.y, ez, yaw, pitch)
    drawShells(dt)

    lightQuads = 0
    for i = 1, #lights do
        local l = lights[i]
        if l.t < l.life then
            drawLight(l.list, max(1, l.r - l.decay * l.t), l.power, l.colour)
            l.t = l.t + dt
        end
    end
    local others = 0
    for _, s in ipairs(order) do
        if s.alive and flagOn(s, FLAG.light) then
            if s == ct then drawSpot(s, s.x, s.y, ez, yaw, pitch)
            elseif others < 4 and not far(s.x, s.y, s.jumpZ, 2500) then
                others = others + 1
                drawSpot(s, s.x, s.y, s.jumpZ + (s.duck and EYE_DUCK or EYE_STAND), s.ang, s.pitch or 0)
            end
        end
    end
    for i = lightQuads * 12 + 1, lightWas * 12 do LP[i] = 0 end
    if lightQuads > 0 then fxQuads(1, LP, LU) elseif lightWas > 0 then fxQuads(1, nil, nil) end
    lightWas = lightQuads

    sweepDecals()
    if pendingN > 0 then
        for i = pendingN + 1, #pending do pending[i] = nil end
        fxDecals(pending)
        pendingN = 0
    end
end, true)

GM.on('lateFrame', function(dt)
    frameDt = dt
    if not me then return end
    if tapped('F') then FX.toggleFlashlight() end
    if tapped('N') then FX.toggleNightVision() end
    if not me.alive or not me.nvg then setFlag(me, FLAG.nvg, RP.replay and flagOn(me, FLAG.nvg)) end
    if not me.alive and not RP.replay then setFlag(me, FLAG.light, false) end
    for _, s in ipairs(order) do                             -- the click of somebody else's flashlight
        local on = flagOn(s, FLAG.light)
        if s.lightWas ~= on then
            if s.lightWas ~= nil and s ~= me and s.alive then playAt('cstrike/items/flashlight1', s.x, s.y, 800, 0.8, nil, s.jumpZ) end
            s.lightWas = on
        end
    end
    local ct = camTarget()
    showNightVision(ct.alive and flagOn(ct, FLAG.nvg))

    local on = flagOn(me, FLAG.light)                        -- a full battery lasts 2 minutes and takes 20 seconds to charge
    battery = max(0, min(100, battery + (on and -dt / 1.2 or dt / 0.2)))
    if battery == 0 and on then FX.toggleFlashlight() end
    if not ready then return end
    local shown = me.alive and (on or battery < 100)
    setProperty('csLightE.visible', shown)
    setProperty('csLightF.visible', shown)
    setProperty('csLightB.visible', shown and on)
    if not shown then return end
    local x, y = (CS_SCREEN_ORIGIN_X or 0) + (CS_SCREEN_W or VIEW_W) - 76, (CS_SCREEN_ORIGIN_Y or 0) + 130
    setProperty('csLightE.x', x) setProperty('csLightF.x', x - 32) setProperty('csLightB.x', x - 32)      -- (three parts of one picture)
    setProperty('csLightE.y', y) setProperty('csLightF.y', y) setProperty('csLightB.y', y)
    local left = 32 - ceil(battery * 0.32)
    if left ~= batteryShown then
        batteryShown = left
        fxClip('csLightF', 32 + left, 32 - left)
        for _, tag in ipairs({ 'csLightE', 'csLightF', 'csLightB' }) do tint(tag, battery < 20 and 'FF0000' or HUD_COLOR) end
    end
end, true)

GM.on('command', function(cmd, arg)
    if cmd == 'impulse' and arg == '100' then FX.toggleFlashlight() return true end
    if cmd == 'nightvision' then FX.toggleNightVision() return true end
end, true)
COMMANDS = COMMANDS .. ' nightvision'
GM.on('help', function(say)
    say('LIGHT: F flashlight (/impulse 100), N night vision (buy it, /nightvision)', 145)
    say('EFFECTS: /r_decals 0-400  /cl_dlights /cl_shells /cl_weapon_sparks /cl_weapon_wallpuff /violence_hblood 0|1', 145)
end, true)

-- ===== the renderer's side ===========================================================================================================
GM.on('createHud', function()
    if ready or not V.shader or not checkFileExists('models/fx/effects.txt') then return end
    for _, name in ipairs({ 'FlxRect:flixel.math', 'Mesh:away3d.entities', 'Geometry:away3d.core.base', 'SubGeometry:away3d.core.base',
        'TextureMaterial:away3d.materials', 'RectangleBitmapTexture:away3d.textfield', 'FloatVector:openfl._Vector', 'IntVector:openfl._Vector',
        'BitmapData:openfl.display', 'NullBounds:away3d.bounds' }) do
        addHaxeLibrary(string.match(name, '^[^:]+'), string.match(name, '[^:]+$'))
    end
    runHaxeCode([==[
        var W3 = game.variables.get('w3');
        var FXE = { sets: new IntMap(), setN: 0, shapes: new IntMap(), shapeN: 0, pool: new IntMap(), poolN: 0, mat: null, glow: null, bodyT: 0.0, bodyN: 0, ctorT: 0.0, updT: 0.0 };
        createCallback('fxInit', function(caps:Array<Int>, shellText:String) {
            try {
                var bmp = game.variables.get('csRaw').bitmap('cstrike/generated/fx/effects');
                if (bmp == null) return 'no picture';
                var tex = new RectangleBitmapTexture(bmp);
                function geometry(pos, uv, idx) {
                    var sub = new SubGeometry();
                    sub.updateVertexData(new FloatVector(0, false, pos, true));
                    sub.updateUVData(new FloatVector(0, false, uv, true));
                    sub.updateIndexData(new IntVector(0, false, idx, true));
                    var g = new Geometry();
                    g.addSubGeometry(sub);
                    return { sub: sub, geom: g };
                }
                function show(geom, blend, z) {
                    var mat = new TextureMaterial(tex, true, false, false);
                    mat.bothSides = true;
                    mat.alphaBlending = true;
                    if (blend != null) mat.blendMode = blend;
                    var m = new Mesh(geom, mat);
                    m.bounds = new NullBounds(true);
                    m.zOffset = z;                                  // after the light map (-1000000), before smoke and glass
                    W3.view.scene.addChild(m);
                    return m;
                }
                for (k in 0...3) {
                    var pos = []; var uv = []; var idx = [];
                    for (i in 0...caps[k] * 12) pos.push(0.0);
                    for (i in 0...caps[k] * 8) uv.push(0.0);
                    for (i in 0...caps[k]) for (c in [0, 1, 2, 0, 2, 3]) idx.push(i * 4 + c);
                    var g = geometry(pos, uv, idx);
                    var meshes = [];
                    if (k == 1) {
                        FXE.glow = show(g.geom, 0, -999980);        // multiplies what is there by 1 + the light, twice; then adds a little
                        meshes.push(FXE.glow);
                        var again = new Mesh(g.geom, FXE.glow.material);
                        again.bounds = new NullBounds(true);
                        again.zOffset = -999979;
                        W3.view.scene.addChild(again);
                        meshes.push(again);
                        var add = show(g.geom, 0, -999978);
                        add.material.alpha = 0.18;
                        meshes.push(add);
                    } else meshes.push(show(g.geom, null, k == 0 ? -999990 : -999970));
                    FXE.sets.set(FXE.setN, { sub: g.sub, meshes: meshes, on: true, pos: new FloatVector(0, false, pos, true), uv: new FloatVector(0, false, uv, true) });
                    FXE.setN++;
                }
                FXE.mat = new TextureMaterial(tex, true, false, false);
                FXE.mat.bothSides = true;
                for (line in shellText.split('\n')) {
                    if (line == '') continue;
                    var f = line.split(' ').map(Std.parseFloat);
                    var pos = []; var uv = []; var idx = [];
                    for (i in 0...Std.int(f.length / 5)) {
                        for (c in 0...3) pos.push(f[i * 5 + c]);
                        uv.push(f[i * 5 + 3]); uv.push(f[i * 5 + 4]);
                        idx.push(i);
                    }
                    FXE.shapes.set(FXE.shapeN, geometry(pos, uv, idx).geom);
                    FXE.shapeN++;
                }
                var p = FXE.glow.material._screenPass;
                return 'ok ' + Std.string(p._blendFactorSource) + ' ' + Std.string(p._blendFactorDest);
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        createCallback('fxDecals', function(d) {
            var s = FXE.sets.get(0);
            var dit = d.length > 0 ? d.iterator() : null;      // (an iterator: d[i] of a long array is slow on the older script engines)
            for (q in 0...Std.int(d.length / 21)) {
                var slot = Std.int(dit.next());
                for (i in 0...12) s.pos.set(slot * 12 + i, dit.next());
                for (i in 0...8) s.uv.set(slot * 8 + i, dit.next());
            }
            s.sub.updateVertexData(s.pos);
            s.sub.updateUVData(s.uv);
        });
        var fxTimer = null;                          // (only for r_profile: if it cannot be found the timer just stays off)
        try { fxTimer = Type.resolveClass('haxe.Timer'); } catch (e:Dynamic) { fxTimer = null; }
        createCallback('fxStats', function() {       // r_profile: time spent inside fxQuads itself since the last call
            var n = FXE.bodyN > 0 ? FXE.bodyN : 1;
            var r = FXE.bodyN + ' calls, ' + Std.string(Math.round(FXE.bodyT / n * 10000) / 10) + ' ms each inside Haxe (building the FloatVectors '
                + Std.string(Math.round(FXE.ctorT / n * 10000) / 10) + ', updateVertexData/updateUVData ' + Std.string(Math.round(FXE.updT / n * 10000) / 10) + ')';
            FXE.bodyT = 0.0; FXE.bodyN = 0; FXE.ctorT = 0.0; FXE.updT = 0.0;
            return r;
        });
        createCallback('fxQuads', function(k:Int, pos:Array<Float>, uv:Array<Float>) {
            var tStart = fxTimer != null && game.variables.get('csProf') == true ? fxTimer.stamp() : -1.0;
            var s = FXE.sets.get(k);
            if (pos != null) {
                var tA = tStart >= 0 ? fxTimer.stamp() : 0.0;
                var posVec = new FloatVector(0, false, pos, true);
                var uvVec = new FloatVector(0, false, uv, true);
                var tB = tStart >= 0 ? fxTimer.stamp() : 0.0;
                s.sub.updateVertexData(posVec);
                s.sub.updateUVData(uvVec);
                if (tStart >= 0) { FXE.ctorT += tB - tA; FXE.updT += fxTimer.stamp() - tB; }
            }
            if (s.on != (pos != null)) {
                s.on = pos != null;
                for (m in s.meshes) m.visible = s.on;
            }
            if (k == 1 && s.on) {                                   // away3d has no such blend mode: destination colour, one
                var p = FXE.glow.material._screenPass;
                p._blendFactorSource = 1;
                p._blendFactorDest = 2;
            }
            if (tStart >= 0) { FXE.bodyT += fxTimer.stamp() - tStart; FXE.bodyN++; }
        });
        createCallback('fxShells', function(d) {
            var n = Std.int(d.length / 7);
            var dit = n > 0 ? d.iterator() : null;     // (an empty Lua table can arrive as a plain object on the older engines: no iterator() then)
            for (i in 0...n) {
                var geom = FXE.shapes.get(Std.int(dit.next()));
                var m = FXE.pool.get(i);
                if (geom == null) {                          // a shell of a kind that has no shape: skip it (its other six numbers are read past)
                    for (skip in 0...6) dit.next();
                    if (m != null) m.visible = false;
                    continue;
                }
                if (m == null) {
                    m = new Mesh(geom, FXE.mat);
                    W3.view.scene.addChild(m);
                    FXE.pool.set(i, m);
                    if (i >= FXE.poolN) FXE.poolN = i + 1;
                }
                if (m.geometry != geom) m.geometry = geom;
                m.x = dit.next(); m.y = dit.next(); m.z = dit.next();
                m.rotationX = dit.next(); m.rotationY = dit.next(); m.rotationZ = dit.next();
                m.visible = true;
            }
            for (i in n...FXE.poolN) FXE.pool.get(i).visible = false;
        });
        createCallback('fxClip', function(tag:String, x:Float, w:Float) {
            var s = game.modchartSprites.get(tag);
            if (s != null) s.clipRect = new FlxRect(x, 0, w, 32);
        });
    ]==])
    if type(fxInit) ~= 'function' then return end

    local size, shapes, count = nil, {}, 0
    for line in string.gmatch(getTextFromFile('models/fx/effects.txt'), '[^\r\n]+') do
        local name, x, y, w, h = string.match(line, '^(%a[%w_]*) (%d+) (%d+) (%d+) (%d+)$')
        local shell = string.match(line, '^shell (%a+)$')
        if not size then
            size = { string.match(line, '(%d+) (%d+)') }
        elseif name then
            TILE[name] = { (x + 0.5) / size[1], (y + 0.5) / size[2], (x + w - 0.5) / size[1], (y + h - 0.5) / size[2], tonumber(w), tonumber(h) }
        elseif shell then
            SHELL_ID[shell], count = count, count + 1
        else
            shapes[#shapes + 1] = line
        end
    end
    RAW.get('image', 'cstrike/generated/fx/effects')
    FX.log = tostring((fxInit({ DECALS, LIGHTS, SOFT }, table.concat(shapes, '\n'))))
    ready = string.sub(FX.log, 1, 2) == 'ok'
    if not ready then debugPrint('effects off: ' .. FX.log) return end
    RAW.share('cstrike/generated/fx/flashlight')
    for i, tag in ipairs({ 'csLightE', 'csLightF', 'csLightB' }) do
        makeLuaSprite(tag, 'cstrike/generated/fx/flashlight', 0, 0)
        setObjectCamera(tag, 'other')
        addLuaSprite(tag, true)
        fxClip(tag, (i - 1) * 32, i == 3 and 16 or 32)
        setProperty(tag .. '.visible', false)
        tint(tag, HUD_COLOR)
    end
    setProperty('csLightE.alpha', 0.5)
end, true)
