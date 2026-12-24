-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== grenades ==============================================================================================================
-- Every client simulates every thrown grenade (same physics, same BSP) and applies the effects to the players it is responsible
-- for: itself and, offline, the bots. A throw is one N message.

function throwNade(kind, owner, team, x, y, z, vx, vy, vz)
    nades[#nades + 1] = { kind = kind, owner = owner, team = team, x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, fuse = 1.5,
        rest = false, bounced = 0, dead = false }
end

-- CBaseCSGrenade::ThrowGrenade: the throw angle is tilted 10 degrees upward, the speed is (90 - angle) * 6 capped at 750, and the
-- thrower's own velocity (jumping included) is added. Returns the velocity and the (tilted) throw direction.
function nadeVelocity(yaw, pitch, ownerVx, ownerVy, ownerVz)
    local csPitch = -math.deg(pitch)                       -- Source pitch: negative is up
    local ang = csPitch < 0 and (-10 + csPitch * (80 / 90)) or (-10 + csPitch * (100 / 90))
    local speed = max(0, min(750, (90 - ang) * 6))
    local p = math.rad(-ang)
    local fx, fy, fz = cos(yaw) * cos(p), sin(yaw) * cos(p), sin(p)
    return fx * speed + ownerVx, fy * speed + ownerVy, fz * speed + (ownerVz or 0), fx, fy, fz
end

function blindFrom(x, y, z, s, eyeZ)                     -- seconds a flash at (x, y, z) blinds soldier s
    local d = sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2 + (s.jumpZ + eyeZ - z) ^ 2)
    if d > 1800 then return 0 end
    if BSP and not BSP.los(x, y, z, s.x, s.y, s.jumpZ + eyeZ) then return 0 end
    local facing = 0.5
    if d > 1 then facing = ((cos(s.ang) * (x - s.x) + sin(s.ang) * (y - s.y)) / max(d, 1) + 1) / 2 end
    return 5.5 * (1 - d / 1800) * (0.3 + 0.7 * facing)
end

-- ExplosionCreate (env_explosion) of an exploding crate or barrel: RadiusDamage over magnitude * 2.5 units that hurts everybody, the
-- thrower's team too, with the damage falling off to nothing at the edge.
function worldExplosion(x, y, z, magnitude)
    local radius = magnitude * 3.5                               -- RadiusDamage(pev, pev, magnitude): radius = damage * 3.5
    aiNoise(x, y, z, 1500, -1, 'nade')
    playAt('cstrike/weapons/hegrenade-1', x, y, 6000)
    if game.phase == PH_LIVE then
        for _, t in ipairs(order) do
            if t.alive and (t.isLocal or (t.isBot and isBotAuthority())) and t.x > -400 then
                local d = sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2 + (t.jumpZ + 30 - z) ^ 2)
                if d < radius and (not BSP or BSP.los(x, y, z, t.x, t.y, t.jumpZ + 36)) then
                    hurt(t, max(1, magnitude * (1 - d / radius)), 1.0, 'chest', t.sid, 0)
                end
            end
        end
        if me and me.alive and sqrt((me.x - x) ^ 2 + (me.y - y) ^ 2) < radius + 150 then V.punchUp = V.punchUp + 4 V.dmg = max(V.dmg, 0.3) end
    end
end

function explodeNade(n)
    n.dead = true
    local x, y, z = n.x, n.y, n.z
    if n.kind == W_HE then aiNoise(x, y, z, 1500, n.team, 'nade') end
    if n.kind == W_HE then
        playAt('cstrike/weapons/hegrenade-1', x, y, 6000)
        n.boomAt, n.boomUntil = clock, clock + 1.6                 -- the fireball (zerogxplode, 15 frames at 15 fps) and the steam after it
        if game.phase == PH_LIVE then
            if BSP and BSP.explode then BSP.explode(x, y, z + 6, 350, 110) end      -- grates, glass and crates in reach break
            for _, t in ipairs(order) do
                if t.alive and canHurt(n.team, n.owner, t, true) and (t.isLocal or (t.isBot and isBotAuthority())) and t.x > -400 then
                    local d = sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2 + (t.jumpZ + 30 - z) ^ 2)
                    if d < 350 and (not BSP or BSP.los(x, y, z + 6, t.x, t.y, t.jumpZ + 36)) then
                        hurt(t, max(1, 110 * (1 - d / 350)), 1.0, 'chest', n.owner, W_HE)
                    end
                end
            end
            if me and me.alive and sqrt((me.x - x) ^ 2 + (me.y - y) ^ 2) < 500 then V.punchUp = V.punchUp + 4 V.dmg = max(V.dmg, 0.3) end
        end
    elseif n.kind == W_FLASH then
        playAt('cstrike/weapons/flashbang-1', x, y, 4000)
        n.boomAt, n.boomUntil = clock, clock + 0.25
        if game.phase == PH_LIVE then
            for _, t in ipairs(order) do
                if t.alive and (t.isLocal or t.isBot) and t.x > -400 then
                    local secs = blindFrom(x, y, z, t, t.isLocal and t.eye or 53)
                    if secs > 0.2 then
                        if t.isLocal then V.blindUntil, V.blindTotal = max(V.blindUntil or 0, clock + secs), secs
                        else t.blind = clock + secs end
                    end
                end
            end
        end
    else
        playAt('cstrike/weapons/sg_explode', x, y, 3500)
        smokes[#smokes + 1] = { x = x, y = y, z = z, untilT = clock + 18, born = clock }
        while #smokes > 4 do table.remove(smokes, 1) end
    end
end

-- CBaseCSGrenadeProjectile: MOVETYPE_FLYGRAVITY with gravity 0.4 (so 0.4 * sv_gravity), a 4x4x4 box, and ResolveFlyCollisionCustom:
-- every impact reflects the velocity about the surface (backoff 2.0) and scales the WHOLE vector by the elasticity (0.45); a floor
-- hit that leaves it slower than 30 u/s makes it rest.
NADE_GRAVITY, NADE_ELASTICITY, NADE_STOP = 0.4, 0.45, 30

function nadeMove(n, dt)
    local g = NADE_GRAVITY * PHYS.gravity
    local vz0 = n.vz
    n.vz = n.vz - g * dt
    local nx, ny, nz = n.x + n.vx * dt, n.y + n.vy * dt, n.z + (vz0 + n.vz) * 0.5 * dt      -- the average of the speeds over the tick
    local hit, hx, hy, hz, nxn, nyn, nzn = false, nx, ny, nz, 0, 0, 1
    local t = BSP.trace(0, n.x, n.y, n.z, nx, ny, nz)
    if t.fraction < 1 or t.startsolid then
        hit, hx, hy, hz, nxn, nyn, nzn = true, t.x, t.y, t.z, t.nx, t.ny, t.nz
        if t.startsolid then hx, hy, hz, nxn, nyn, nzn = n.x, n.y, n.z, 0, 0, 1 end
        if t.brk and BSP.nadeTouch then BSP.nadeTouch(t.brk, t.x, t.y, t.z) end      -- a grenade shatters glass it touches
    end
    if not hit then n.x, n.y, n.z = nx, ny, nz return end
    n.x, n.y, n.z = hx + nxn * 2, hy + nyn * 2, hz + nzn * 2      -- half the 4 unit box off the surface
    local dot = n.vx * nxn + n.vy * nyn + n.vz * nzn
    local vx, vy, vz = n.vx - 2 * dot * nxn, n.vy - 2 * dot * nyn, n.vz - 2 * dot * nzn
    vx, vy, vz = vx * NADE_ELASTICITY, vy * NADE_ELASTICITY, vz * NADE_ELASTICITY
    n.bounced = n.bounced + 1
    if sqrt(vx * vx + vy * vy + vz * vz) < NADE_STOP then
        vx, vy, vz = 0, 0, 0
        if nzn > 0.7 then n.rest = true end
    elseif sqrt(n.vx ^ 2 + n.vy ^ 2 + n.vz ^ 2) > 60 then
        playAt('cstrike/weapons/he_bounce-1', n.x, n.y, 1200)
    end
    n.vx, n.vy, n.vz = vx, vy, vz
end

function nadeStep(n, dt)
    if n.dead then return end
    n.fuse = n.fuse - dt
    if n.fuse <= 0 then explodeNade(n) return end
    if n.rest then return end
    local steps = max(1, math.ceil(dt / (1 / 66)))           -- the server ticks at 66 Hz; small steps keep fast grenades from tunnelling
    for _ = 1, steps do
        nadeMove(n, dt / steps)
        if n.rest or n.dead then break end
    end
end

function updateNades(dt)
    for i = #nades, 1, -1 do
        local n = nades[i]
        nadeStep(n, dt)
        if n.dead and (not n.boomUntil or clock > n.boomUntil) then table.remove(nades, i) end
    end
    for i = #smokes, 1, -1 do if clock > smokes[i].untilT then table.remove(smokes, i) end end
end
