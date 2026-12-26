-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== grenades ==============================================================================================================
-- Every client simulates every thrown grenade (same physics, same BSP) and applies the effects to the players it is responsible
-- for: itself and, offline, the bots. A throw is one N message.

function throwNade(kind, owner, team, x, y, z, vx, vy, vz)
    nades[#nades + 1] = { kind = kind, owner = owner, team = team, x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, fuse = 1.5,
        rest = false, bounced = 0, dead = false }
    if me and me.team == team then SFX.announce('ct_fireinhole') end         -- "Fire in the hole!"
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

-- RadiusFlash: how a flash at (x, y, z) blinds soldier s: seconds without sight, then the white screen (seconds of fading, seconds it
-- stays before that, how white). Seconds is 0 when it does not reach him.
function blindFrom(x, y, z, s, eyeZ)
    local d = sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2 + (s.jumpZ + eyeZ - z) ^ 2)
    if d >= 1500 or not BSP.los(x, y, z, s.x, s.y, s.jumpZ + eyeZ) then return 0 end
    local strength = 4 - d * 4 / 1500
    local fade, hold, alpha = strength * 1.75, strength / 3.5, 200 / 255
    if cos(s.ang) * (x - s.x) + sin(s.ang) * (y - s.y) >= 0 then fade, hold, alpha = strength * 3, strength / 1.5, 1 end      -- in front of him
    return max(hold, fade * 0.33), fade, hold, alpha
end

-- ExplosionCreate (env_explosion) of an exploding crate or barrel: RadiusDamage over magnitude * 2.5 units that hurts everybody, the
-- thrower's team too, with the damage falling off to nothing at the edge.
function worldExplosion(x, y, z, magnitude)
    local radius = magnitude * 3.5                               -- RadiusDamage(pev, pev, magnitude): radius = damage * 3.5
    GM.call('explosion', x, y, z, 1)
    aiNoise(x, y, z, 1500, -1, 'nade')
    playAt('cstrike/weapons/hegrenade-1', x, y, 6000)
    nades[#nades + 1] = { kind = W_HE, dead = true, x = x, y = y, z = z, boomAt = clock, boomUntil = clock + 1.6 }      -- the fireball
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

local smokeSlot = 0                                       -- which of the 8 clouds of the 3D view the last smoke grenade got
function explodeNade(n)
    n.dead = true
    local x, y, z = n.x, n.y, n.z + 2
    if n.kind == W_HE then aiNoise(x, y, z, 1500, n.team, 'nade') end
    if n.kind ~= W_SMOKE then GM.call('explosion', x, y, z, n.kind == W_HE and 1 or 0) end
    if n.kind == W_HE then
        playAt('cstrike/weapons/hegrenade-1', x, y, 6000)
        n.boomAt, n.boomUntil = clock, clock + 1.6                 -- the fireball (zerogxplode, 15 frames at 15 fps) and the steam after it
        if game.phase == PH_LIVE then
            if BSP and BSP.explode then BSP.explode(x, y, z + 6, 350, 100) end      -- grates, glass and crates in reach break
            for _, t in ipairs(order) do
                if t.alive and canHurt(n.team, n.owner, t, true) and (t.isLocal or (t.isBot and isBotAuthority())) and t.x > -400 then
                    local d = sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2 + (t.jumpZ + 30 - z) ^ 2)
                    if d < 350 and (not BSP or BSP.los(x, y, z + 6, t.x, t.y, t.jumpZ + 36)) then
                        hurt(t, max(1, 100 * (1 - d / 350)), 1.0, 'chest', n.owner, W_HE)
                    end
                end
            end
            for _, h in ipairs(hosts) do
                local d = sqrt((h.x - x) ^ 2 + (h.y - y) ^ 2 + (h.jumpZ + 30 - z) ^ 2)
                if h.state < 2 and d < 350 and BSP.los(x, y, z + 6, h.x, h.y, h.jumpZ + 36) then HOST.hit(h, 100 * (1 - d / 350), n.owner, true) end
            end
            if me and me.alive and sqrt((me.x - x) ^ 2 + (me.y - y) ^ 2) < 500 then V.punchUp = V.punchUp + 4 V.dmg = max(V.dmg, 0.3) end
        end
    elseif n.kind == W_FLASH then
        playAt('cstrike/weapons/flashbang-1', x, y, 4000)
        n.boomAt, n.boomUntil = clock, clock + 0.25
        if game.phase == PH_LIVE then
            for _, t in ipairs(order) do
                if t.alive and (t.isLocal or t.isBot) and t.x > -400 then
                    local secs, fade, hold, alpha = blindFrom(x, y, z, t, t.isLocal and t.eye or 53)
                    if secs > 0 then
                        if not t.isLocal then t.blind = max(t.blind or 0, clock + secs)
                        else
                            V.blindUntil = max(V.blindUntil, clock + secs)
                            if clock + hold + fade > V.whiteUntil then
                                V.whiteUntil, V.whiteFade, V.whiteAlpha = clock + hold + fade, fade, alpha
                            end
                        end
                    end
                end
            end
        end
    else
        playAt('cstrike/weapons/sg_explode', x, y, 3500)
        -- opaque for 15 s, then it takes 14 to fade away; the grenade hops up and goes on smoking for 21 s
        smokeSlot = smokeSlot % 8 + 1
        smokes[#smokes + 1] = { x = x, y = y, z = z, untilT = clock + 15 + 255 / 18, born = clock, slot = smokeSlot, nade = n, trail = {}, trails = 0 }
        while #smokes > 8 do table.remove(smokes, 1) end
        n.dead, n.rest, n.ground, n.smokeUntil = false, false, false, clock + 21.1
        n.vx, n.vy, n.vz = math.random(-175, 175), math.random(-175, 175), math.random(250, 350)
    end
end

-- CGrenade, a MOVETYPE_BOUNCE entity (SV_Physics_Toss): part of the gravity, an impact takes the speed into the surface and gives back
-- (1 - friction) of it, on the floor every tick keeps 80 % of the speed (BounceTouch), and it lies still below 30 u/s or after ten touches.
local NADE_TICK = 1 / 100

local function nadeTick(n)
    local he, dt = n.kind == W_HE, NADE_TICK
    if n.vz > 0 then n.ground = false end
    n.vz = n.vz - (he and 0.55 or 0.5) * PHYS.gravity * dt
    local t = BSP.trace(0, n.x, n.y, n.z, n.x + n.vx * dt, n.y + n.vy * dt, n.z + n.vz * dt)
    if t.startsolid then n.vx, n.vy, n.vz, n.rest, n.ground = 0, 0, 0, true, true return end
    n.x, n.y, n.z = t.x, t.y, t.z
    if t.fraction >= 1 then return end
    local nx, ny, nz = t.nx, t.ny, t.nz
    if t.brk and BSP.nadeTouch then BSP.nadeTouch(t.brk, t.x, t.y, t.z) end          -- a grenade shatters glass it touches
    n.bounced = n.bounced + 1
    if n.bounced >= 10 then n.vx, n.vy, n.vz = 0, 0, 0
    elseif n.ground then n.vx, n.vy, n.vz = n.vx * 0.8, n.vy * 0.8, n.vz * 0.8
    else playAt('cstrike/weapons/he_bounce-1', n.x, n.y, 1200) end
    local into = (n.vx * nx + n.vy * ny + n.vz * nz) * (he and 1.3 or 1.2)
    n.vx, n.vy, n.vz = n.vx - nx * into, n.vy - ny * into, n.vz - nz * into
    if nz > 0.7 then
        if n.vz < PHYS.gravity * dt then n.ground, n.vz = true, 0 end
        if n.vx * n.vx + n.vy * n.vy + n.vz * n.vz < 900 then n.vx, n.vy, n.vz, n.rest, n.ground = 0, 0, 0, true, true end
    end
end

function nadeStep(n, dt)
    if n.dead then return end
    n.fuse = n.fuse - dt
    if n.smokeUntil then n.dead = clock > n.smokeUntil end
    -- (SG_TumbleThink: a smoke grenade only goes off once it is on the floor; the limit is for one that falls out of the map)
    if not n.smokeUntil and n.fuse <= 0 and (n.kind ~= W_SMOKE or n.ground or n.fuse < -8) then explodeNade(n) return end
    n.late = (n.late or 0) + dt
    while n.late >= NADE_TICK and not n.rest do              -- fixed ticks: the same flight on every client, whatever its frame rate
        n.late = n.late - NADE_TICK
        nadeTick(n)
    end
end

function updateNades(dt)
    for i = #nades, 1, -1 do
        local n = nades[i]
        nadeStep(n, dt)
        if n.dead and (not n.boomUntil or clock > n.boomUntil) then table.remove(nades, i) end
    end
    for i = #smokes, 1, -1 do
        local sm = smokes[i]
        if clock > sm.untilT then table.remove(smokes, i)
        elseif sm.trails < 22 and clock - sm.born > 0.1 + sm.trails then             -- SG_Smoke: a small dark puff every second
            sm.trails = sm.trails + 1
            sm.trail[sm.trails % 2 + 1] = { x = sm.nade.x, y = sm.nade.y, z = sm.nade.z, t = clock, a = sm.trails * PI / 6, pic = math.random(4) }
        end
    end
end
