-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

function hurt(s, amount, armorMod, zone, killerSid, wIdx)
    if game.phase ~= PH_LIVE and not (bomb.exploded and wIdx == 0) then return end   -- (the C4 goes off as the round ends)
    -- warm-up is free-roam: hits cannot damage players before the round starts.
    if s == me and CHEATS.god then return end
    if TR then amount = TR.scale(s, amount, killerSid, wIdx) end                     -- a teammate's bullet
    local headshot = zone == 'head'
    local helmetSaved, armored = false, false
    local raw = amount
    -- CBasePlayer::TakeDamage / IsArmored: the vest covers chest, stomach and arms, the head only with a helmet, the legs never
    if s.armor > 0 and zone ~= 'legs' and (zone ~= 'head' or s.helmet) then
        helmetSaved, armored = headshot, true
        local through = amount * (0.5 * armorMod + (flagOn(s, FLAG.shield) and 0.2 or 0))      -- (flShieldRatio)
        if VIP and VIP.is(s) then through = through * 0.5 end
        local cost = (amount - through) * 0.5
        if cost > s.armor then through, s.armor = amount - s.armor * 2, 0
        else s.armor = s.armor - floor(cost) end
        amount = through
    end
    s.hp = s.hp - max(1, floor(amount))
    if s.isBot and s.hp > 0 and AI and AI.hurt then AI.hurt(s, ships[killerSid]) end            -- a bot that is hit turns round and dodges
    s.slow = 0.5                                         -- m_flVelocityModifier: a hit nearly stops you for a moment (W.move)
    if s == me and not armored and zone ~= 'legs' then   -- CBasePlayer::TraceAttack: a hit on bare skin throws the view up
        V.punchUp = headshot and min(12, raw * 0.5) or min(4, raw * 0.1)
    end
    if s == me then V.dmg = 1 ACH.hurt(s, killerSid, helmetSaved) end
    if s.hp <= 0 then die(s, killerSid, wIdx, headshot) elseif s == me then sendState() end
end

-- the first body part of a player a straight line meets: the zone, or nil. grow: how much thicker than a line it is
local function zoneAt(target, z, lateral2, grow)
    for _, zone in ipairs((target.duck or target.kneels) and ZONES_DUCK or ZONES_STAND) do
        local reach = zone[3] + grow
        if z >= zone[1] - grow and z < zone[2] + grow and lateral2 < reach * reach then return zone end
    end
end
local KNIFE_BODY = { 0, 0, 0, 1.0, 'chest' }

-- ===== what a bullet meets of a player: the hitboxes of his model ==============================================================
-- SV_HullForStudioModel: a trace against a player goes through the hitboxes of his .mdl, boxes on the bones, in the pose he is in right now (the
-- ones on screen: the same poses and angles the body is drawn with, engine/frame.lua posesFor). The hit group of the first box the line enters
-- decides the damage (CBasePlayer::TraceAttack): head x4, chest x1, stomach x1.25, arms x1, legs x0.75.
local GROUP_ZONE = {
    [1] = { 0, 0, 0, 4.0, 'head' }, [2] = { 0, 0, 0, 1.0, 'chest' }, [3] = { 0, 0, 0, 1.25, 'stomach' },
    [4] = { 0, 0, 0, 1.0, 'arms' }, [5] = { 0, 0, 0, 1.0, 'arms' }, [6] = { 0, 0, 0, 0.75, 'legs' }, [7] = { 0, 0, 0, 0.75, 'legs' },
}
local studioOff = false

local function bodyKey(s)                                   -- the body that is drawn for him (W.soldier in engine/bsp_world.lua), the first one that exists
    local P = RAW.module('players')
    local model = playerModel(s)
    local keys = {}
    if flagOn(s, FLAG.vip) then keys[#keys + 1] = 'vip' end
    if model then keys[#keys + 1] = 'm_' .. model end
    keys[#keys + 1] = s.team == 0 and 't' or 'ct'
    return keys, P
end

-- the line from (ox, oy, oz) (the local space of the player, see below) through a box of a bone, `grow` thicker: how far along it enters, or nil
local function enters(h, ox, oy, oz, vx, vy, vz, grow)
    local inv, mins, maxs = h.inv, h.mins, h.maxs
    local p1 = inv[1] * ox + inv[2] * oy + inv[3] * oz + inv[4]
    local p2 = inv[5] * ox + inv[6] * oy + inv[7] * oz + inv[8]
    local p3 = inv[9] * ox + inv[10] * oy + inv[11] * oz + inv[12]
    local u1 = inv[1] * vx + inv[2] * vy + inv[3] * vz
    local u2 = inv[5] * vx + inv[6] * vy + inv[7] * vz
    local u3 = inv[9] * vx + inv[10] * vy + inv[11] * vz
    local t0, t1 = 0, 1e9
    for axis = 1, 3 do
        local p, u = axis == 1 and p1 or axis == 2 and p2 or p3, axis == 1 and u1 or axis == 2 and u2 or u3
        local lo, hi = mins[axis] - grow, maxs[axis] + grow
        if abs(u) < 1e-9 then
            if p < lo or p > hi then return nil end
        else
            local a, b = (lo - p) / u, (hi - p) / u
            if a > b then a, b = b, a end
            if a > t0 then t0 = a end
            if b < t1 then t1 = b end
            if t0 > t1 then return nil end
        end
    end
    return t0
end

-- one part of the body, turned `yaw`: the nearest box the line enters, as its hit group and distance
local function throughPart(boxes, yaw, target, ox, oy, oz, dx, dy, slope, reach, grow)
    local c, s = cos(yaw), sin(yaw)
    -- the model is drawn as x' = x cos + y sin, y' = x sin - y cos (a mirror: the left of the model is on the right of the world), so back again:
    local lx, ly = ox * c + oy * s, ox * s - oy * c
    local vx, vy = dx * c + dy * s, dx * s - dy * c
    local best, group = reach, nil
    for i = 1, #boxes do
        local h = boxes[i]
        local t = enters(h, lx, ly, oz, vx, vy, slope, grow)
        if t and t < best then best, group = t, h.group end
    end
    return group, best
end

-- false: no model to go by (use the zones below); otherwise the zone and distance of what the line meets of him, or nil for nothing
local function studioZone(target, sx, sy, sz, dx, dy, slope, reach, grow)
    if studioOff then return false end
    local toX, toY = target.x - sx, target.y - sy
    local along = toX * dx + toY * dy
    local lateral2 = toX * toX + toY * toY - along * along
    local far = 60 + grow                                   -- (nothing of a body reaches further out than an arm with a gun in it)
    if along < -far or along > reach + far or lateral2 > far * far then return nil end
    local legs, torso, legYaw, up = posesFor(target)
    if legs < 0 then return false end
    if target.legYawS then legYaw = target.legYawS end
    local keys, P = bodyKey(target)
    local shielded = torso >= 2000
    local pitch = max(-15, min(15, -(target.pitch or 0) * 57.29578))
    pitch = -15 + 30 * floor((pitch + 15) * 24 / 30 + 0.5) / 24         -- (as drawn: 25 pitches)
    local lower, upper
    for _, key in ipairs(keys) do
        lower = P.hitboxes(key, legs, 0, 0, false)
        if lower then
            upper = P.hitboxes(shielded and 'ct_shield' or key, shielded and torso - 2000 or torso, pitch, up, true)
            break
        end
    end
    if not lower or not upper then return false end
    local oz = sz - bodyZ(target)
    local g1, d1 = throughPart(lower, legYaw, target, -toX, -toY, oz, dx, dy, slope, reach, grow)
    local g2, d2 = throughPart(upper, target.ang, target, -toX, -toY, oz, dx, dy, slope, reach, grow)
    local group, d = g1, d1
    if g2 and d2 <= d1 then group, d = g2, d2 end
    if not group then return nil end
    return GROUP_ZONE[group], d
end

-- the zone of a player and how far along the line it is met (true: not by a body, but by the thickness `grow` of a knife)
local function bodyHit(target, sx, sy, sz, dx, dy, slope, reach, grow)
    local ok, zone, d = pcall(studioZone, target, sx, sy, sz, dx, dy, slope, reach, 0)
    if not ok then
        studioOff = true
        debugPrint('hitboxes: ' .. tostring(zone) .. ' (using the old zones)')
        zone = false
    end
    if zone == false then
        local toX, toY = target.x - sx, target.y - sy
        local along = toX * dx + toY * dy
        if along <= 0 or along >= reach then return nil end
        local z, lateral2 = sz + along * slope - target.jumpZ, toX * toX + toY * toY - along * along
        zone = zoneAt(target, z, lateral2, 0)
        if not zone and grow > 0 and zoneAt(target, z, lateral2, grow) then zone = KNIFE_BODY end
        return zone, along
    end
    if not zone and grow > 0 then
        local z2, d2 = studioZone(target, sx, sy, sz, dx, dy, slope, reach, grow)
        if z2 then return KNIFE_BODY, d2 end
    end
    return zone, d
end

-- one bullet from (x, y, eyeZ): damages the targets this client is responsible for. Returns whether it hit anything within its range.
-- CBaseEntity::FireBullets3: a bullet with penetrations left goes on behind a player or a thin wall, slower and with less range.
function fireBullet(owner, team, wIdx, x, y, eyeZ, ang, pitch, canDamage, damageOverride, rangeMod)
    local w = gunOf(ships[owner], wIdx)
    local knife = w.kind == 'knife'
    local damage = damageOverride or w.damage
    local dx, dy, slope = cos(ang), sin(ang), tan(pitch)
    local flat = max(cos(pitch), 0.01)                          -- all distances below are measured over the ground
    local grow = w.fat or 0
    local bullet = BULLETS[w.bullet or '']
    local left, from, pen = w.range * flat, 0, bullet and w.pen or 1
    -- Who decides a hit? In an online match the SHOOTER does, against the players as his own screen shows them (what you see is what
    -- you hit, whatever the ping). He tells the victim's client, which applies the damage. Everybody else only draws the shot.
    -- Bots shoot from the host's simulation, so there the victim's client decides as before.
    local shooter = ships[owner]
    local claim = online and canDamage and shooter and not shooter.isBot
    local mine = me and owner == me.sid
    local first, met, finish = nil, false, 0
    local power, after = bullet and bullet[1] or 0, 0.5         -- what is left of the penetration, and of the damage behind the next wall

    while true do
        local sx, sy, sz = x + dx * from, y + dy * from, eyeZ + slope * from
        -- a breakable (grate, glass, crate) in the way takes the bullet's damage, and the bullet goes on once it breaks
        local hitDistance, wall = BSP.shoot(sx, sy, sz, dx, dy, slope, left, canDamage and damage or 0)
        local mat = wall and not knife and MAT.hit(wall)          -- (now: the traces below use the same tables again)
        met = met or hitDistance < left
        local hit, hitZone, shield
        local reach = hitDistance + grow                        -- (a knife reaches the skin, we measure to the middle of the body)
        for _, target in ipairs(order) do
            if target.alive and canHurt(team, owner, target) then
                local zone, along = bodyHit(target, sx, sy, sz, dx, dy, slope, reach, grow)
                if zone and along < reach then hit, hitDistance, reach, hitZone, shield = target, along, along, zone, nil end
                local plate = SHIELD.blocks(target, sx, sy, sz, dx, dy, slope)
                if plate and plate < reach then hit, hitDistance, reach, hitZone, shield = nil, plate, plate, nil, target end
            end
        end
        for i = 1, #hosts do                                    -- the hostages: anybody can hit them, and it costs him
            local h = hosts[i]
            if h.state < 2 then
                local toX, toY = h.x - sx, h.y - sy
                local along = toX * dx + toY * dy
                if along > 0 and along < reach then
                    h.kneels = h.state == 0 and clock >= h.fleeUntil
                    local z, lateral2 = sz + along * slope - h.jumpZ, toX * toX + toY * toY - along * along
                    local zone = zoneAt(h, z, lateral2, 0)
                    if not zone and grow > 0 and zoneAt(h, z, lateral2, grow) then zone = KNIFE_BODY end
                    if zone then hit, hitDistance, reach, hitZone, shield = h, along, along, zone, nil end
                end
            end
        end
        if w.sp ~= 'shotgun' and not knife then damage = damage * (rangeMod or w.rangeMod) ^ (hitDistance / 500) end

        if shield then                                          -- stopped by a tactical shield: no harm done, and it goes no further
            met, finish = true, from + hitDistance
            SHIELD.hit(shield, damage, knife)
            break
        end
        if hit then
            power, after = 42, 0.75
        elseif mat then
            local p = MAT.PEN[mat]
            if p then power, after = floor(power * p[1]), p[2] or after end
            MAT.impact(wall, mat)
            GM.call('impact', wall, mat, wIdx, dx, dy, slope)
        end
        if hit then
            met = true
            first = first or hitZone
            if not knife then SFX.hit(hit, hitZone[5], sx, sy) end
            GM.call('bulletHit', hit, hitZone[5], damage * hitZone[4], sx + dx * hitDistance, sy + dy * hitDistance, sz + slope * hitDistance, dx, dy, slope)
            local captive = hit.fleeUntil ~= nil                -- a hostage; the shooter's side answers for him, not his own
            if canDamage and (claim and mine or not claim and (captive and isBotAuthority() or hit.isLocal or (hit.isBot and isBotAuthority()))) then
                local amount = damage
                if w.sp == 'shotgun' then amount = damage * max(0, 1 - hitDistance / w.range)
                elseif wIdx == W_STAB and cos(ang - hit.ang) > 0.8 then amount = damage * 3 end        -- a stab in the back
                amount = amount * hitZone[4]
                if captive then HOST.hit(hit, amount, owner)
                else
                if mine then ACH.hit(hit, amount) end
                if claim and not (hit.isLocal or (hit.isBot and isBotAuthority())) then
                    net(string.format('T|%s|%d|%.2f|%s', hit.sid, wIdx, amount, hitZone[5]))   -- T: "I hit you" (the target applies it)
                else
                    hurt(hit, amount, w.armorMod, hitZone[5], owner, wIdx)
                end
                end
            end
        end

        finish = from + hitDistance
        pen = pen - 1
        if pen <= 0 or hitDistance > bullet[2] or (not hit and hitDistance >= left) then break end
        left = (left - hitDistance) * 0.5
        damage = damage * after
        from = finish + power * flat
        if left <= 0 or power <= 0 or BSP.pointContents(x + dx * from, y + dy * from, eyeZ + slope * from) == -2 then break end   -- too thick
    end

    if knife then
        if first then playAt('cstrike/weapons/knife_hit' .. getRandomInt(1, 4), x, y, 1500)
        elseif met then
            playAt('cstrike/weapons/knife_hitwall1', x, y, 1500)
            GM.call('knifeWall', x, y, eyeZ, dx, dy, slope, finish)
        end
    else
        if canDamage and mine then ST.bullet(first and first[5] or nil) end
        spawnTracer(x + dx * 24, y + dy * 24, eyeZ + 24 * slope - 5, x + dx * finish, y + dy * finish, eyeZ + finish * slope)
    end
    return met
end

-- every pellet of one shot; the seed makes all clients agree where they went
function fireShot(sid, team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damageOverride, rangeMod)
    if sends() and isBotAuthority() and ships[sid] and ships[sid].isBot then
        net(string.format('Q|%s|%d|%d|%d|%d|%.4f|%d|%.4f|%.4f|%d|%d', sid, team, wIdx, floor(x), floor(y), ang, seed, pitch, spread, floor(eyeZ), damageOverride or 0))
    end
    aiNoise(x, y, eyeZ - EYE_STAND, gunOf(ships[sid], wIdx).noise or 2000, team, 'shot')
    GM.call('shot', sid, wIdx, x, y, eyeZ, ang, pitch)
    local met = false
    for i = 1, weapons[wIdx].pellets do
        local sx = (seededRand(seed, i * 4) + seededRand(seed, i * 4 + 1)) * 0.5 * spread
        local sy = (seededRand(seed, i * 4 + 2) + seededRand(seed, i * 4 + 3)) * 0.5 * spread
        met = fireBullet(sid, team, wIdx, x, y, eyeZ, ang + atan(sx), pitch + atan(sy), game.phase == PH_LIVE, damageOverride, rangeMod) or met
    end
    return met
end

-- CBasePlayerWeapon::KickBack (degrees; up is positive here)
function kickBack(a, upBase, latBase, upMod, latMod, upMax, latMax, change)
    local up, lat = upBase, latBase
    if a.shots > 1 then up, lat = a.shots * upMod + upBase, a.shots * latMod + latBase end
    V.punchUp = min(upMax, V.punchUp + up)
    V.punchSide = max(-latMax, min(latMax, V.punchSide + lat * V.punchDir))
    if getRandomInt(0, change) == 0 then V.punchDir = -V.punchDir end
end

-- the spread a shot is fired with, for the player and the bots; the fields are explained above the weapon table (weapons.lua)
function weaponSpread(w, accuracy, air, speed, duck, zoomed, burst)
    if w.sp == 'pistol' then
        local f = burst and w.bpf or w.pf
        return (air and f[1] or speed > 5 and f[2] or duck and f[3] or f[4]) * (1 - accuracy)
    elseif w.sp == 'rifle' then
        local r, i = w.rf, air and 1 or speed > (w.runSpeed or 140) and 3 or 5
        return r[i] + r[i + 1] * accuracy + (burst and 0 or w.autoSpread or 0)
    elseif w.sp == 'shotgun' then
        return w.cone or 0.0675
    elseif w.sp ~= 'sniper' then
        return 0
    end
    local s, semi = w.sn, w.semi
    local running = not air and speed > max(5, s[2])
    local spread = air and s[1] or running and s[3] or s[7] and speed > 10 and s[7] or duck and s[5] or s[4]
    local blind = zoomed and 0 or s[6]
    if not semi then return spread + blind end
    if semi[4] then return (spread + blind) * (1 - accuracy) end
    return (running and spread or spread * (1 - accuracy)) + blind
end

-- a pistol's or auto sniper's accuracy after a shot, from the time since the one before (nil when this is the first)
function shotAccuracy(w, accuracy, since)
    if w.semi then return since and min(0.98, w.semi[2] + since * w.semi[1]) or 0.98 end
    local r = w.rec or { 0.3, 0.275, 0.6 }
    return since and max(r[3], min(w.accuracy, accuracy - (r[1] - since) * r[2])) or accuracy
end

function firePrimaryRound(w, a, burstContinuation)
    if a.clip <= 0 then return false end
    V.shotCount = V.shotCount + 1
    local seed = (floor(clock * 1000) + me.n * 131 + V.shotCount * 37) % 100000
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    local burst = w.burst and a.burstMode
    local since = a.lastFire > 0 and clock - a.lastFire or nil
    if w.semi and w.semi[4] then a.accuracy = shotAccuracy(w, a.accuracy, since) end
    local spread = burstContinuation and (w.burstSpread or a.burstSpread) or
        weaponSpread(w, a.accuracy, not me.onGround, speed, me.duck, V.zoom > 0, burst)
    a.burstSpread = spread
    local yaw = me.ang + math.rad(V.punchSide)
    local pitch = max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp)))
    local eyeZ = me.jumpZ + me.eye

    a.clip = a.clip - 1
    a.shots = a.shots + 1
    if w.sp == 'pistol' or (w.semi and not w.semi[4]) then
        a.accuracy = shotAccuracy(w, a.accuracy, since)
    elseif w.sp == 'rifle' then
        a.accuracy = min(w.acc[4], a.shots ^ w.acc[1] / w.acc[2] + w.acc[3])
    end
    a.lastFire = clock
    if not burstContinuation then
        local action = (a.clip == 0 and clipOf(me, 'shootlast')) and 'shootlast' or 'shoot'
        if w.burst and a.burstMode and a.clip > 0 and w.burstAnims then
            a.burstIndex = 1
            action = w.burstAnims[1] or action
        elseif w.dual then
            a.dualSide = not a.dualSide
            if a.clip == 0 then action = a.dualSide and 'shootlast' or 'shootlast2'
            else action = a.dualSide and 'shoot' or 'shoot2' end
        end
        setAnimation(action)
        V.nextAttack = clock + ((w.scopedCycle and V.zoom > 0) and w.scopedCycle or
            (w.dual and (a.dualSide and w.cycleLeft or w.cycleRight) or w.cycle))
    elseif w.burst and w.burstAnims then
        local action = (a.clip == 0 and clipOf(me, 'shootlast')) and 'shootlast' or w.burstAnims[a.burstIndex or 1]
        if action then setAnimation(action) end
    end
    V.flashUntil = clock + 0.05
    me.shotAt = clock

    local shotDamage = burst and not burstContinuation and w.burstDamage or w.damage
    ACH.fired(me.weapon)
    fireShot(me.sid, me.team, me.weapon, me.x, me.y, eyeZ, yaw, pitch, spread, seed, shotDamage, burst and w.burstRangeMod or nil)
    playCsSound(gunSound(w))
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', me.weapon, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed,
        pitch, spread, floor(eyeZ), shotDamage))

    if burstContinuation then return true end               -- (FireRemaining: only the first round of a burst kicks)
    if w.sp == 'rifle' then
        local air, moving = not me.onGround, speed > 5
        local k = w.kicks[air and (w.airFirst or not moving) and 'air' or moving and 'move' or me.duck and 'duck' or 'stand']
        kickBack(a, k[1], k[2], k[3], k[4], k[5], k[6], k[7])
    elseif w.sp == 'shotgun' then
        local p, i = w.punch or { 4, 6, 8, 11 }, me.onGround and 1 or 3
        V.punchUp = V.punchUp + getRandomInt(p[i], p[i + 1])
    elseif w.semi then
        V.punchUp = V.punchUp * 0.75 + getRandomFloat(0.75, w.semi[3])
        V.punchSide = V.punchSide + getRandomFloat(-0.75, 0.75)
    else
        V.punchUp = V.punchUp + (w.kick or 2)
    end
    if w.boltAction and V.zoom > 0 then                     -- bolt-action rifles drop out of the scope to work the bolt
        V.resumeZoom, V.zoom = V.zoom, 0
    end
    return true
end

function primaryAttack()
    local w, a = gunOf(me, me.weapon), ammo[me.weapon]
    if w.kind then return end
    if clock < V.nextAttack then return end
    if isReloading() then
        if w.shells and a.clip > 0 then setAnimation('idle') else return end
    end
    if a.clip <= 0 then
        playCsSound('cstrike/weapons/' .. (w.dry or 'dryfire_rifle'))
        beginReload()                                      -- (refuses while nextAttack is running, so it goes first)
        V.nextAttack = max(V.nextAttack, clock + 0.2)
        return
    end
    local burst = w.burst and a.burstMode
    if not firePrimaryRound(w, a, false) then return end
    if burst then
        a.burstLeft = min(2, a.clip)
        a.burstIndex = 1
        a.burstNext = clock + (w.burstGap or 0.1)
        V.nextAttack = clock + (w.burstCooldown or 0.5)
    end
end

function updateBurstFire()
    local w, a = gunOf(me, me.weapon), ammo[me.weapon]
    if not (w and w.burst and a and (a.burstLeft or 0) > 0 and clock >= (a.burstNext or math.huge)) then return end
    if a.clip <= 0 then a.burstLeft = 0 return end
    a.burstIndex = (a.burstIndex or 1) + 1
    firePrimaryRound(w, a, true)
    a.burstLeft = a.burstLeft - 1
    if a.burstLeft > 0 then a.burstNext = clock + (w.burstGap or 0.1) end
end

-- knife: left click slashes, right click stabs
function meleeAttack(stab)
    if clock < V.nextAttack then return end
    local id = stab and W_STAB or W_KNIFE
    local w = weapons[id]
    V.shotCount = V.shotCount + 1
    local yaw = me.ang
    local pitch = V.pitch
    local eyeZ = me.jumpZ + me.eye
    local damage = w.damage
    if not stab and clock > V.nextAttack + 0.4 then damage = 20 end      -- CKnife::Swing: the first slash after a pause cuts deeper
    me.shotAt = clock
    V.slashAlt = not V.slashAlt
    setAnimation(stab and 'stab' or (V.slashAlt and 'shoot2' or 'shoot'))
    local seed = (floor(clock * 1000) + V.shotCount * 37) % 100000
    local met = fireShot(me.sid, me.team, id, me.x, me.y, eyeZ, yaw, pitch, 0, seed, damage)
    V.nextAttack = clock + (met and w.cycleHit or w.cycle)
    playCsSound(w.sound)
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', id, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed, pitch, 0, floor(eyeZ), damage))
end

-- grenade: press = pull the pin, release = throw
function nadeInput(click, held)
    local id = me.weapon
    local a = ammo[id]
    if V.nade == nil then
        if click and a.clip > 0 and clock >= V.nextAttack and V.anim.action ~= 'throw' then
            V.nade, V.nadeSpawned = 'pin', false
            setAnimation('pullpin')
            playCsSound('cstrike/weapons/pinpull')
        end
    elseif (V.nade == 'ready' or V.nade == 'pin') and not held then
        if V.nade == 'ready' then
            V.nade = 'throwing'
            setAnimation('throw')
        end
    end
end

function plantBomb(x, y, z)
    if bomb.planted then return end
    bomb.z = z or 0
    bomb.planter = bomb.carrier
    setBombCarrier(nil)                                       -- the planter's C4 is used up (and he switches to his best weapon)
    bomb.dropped = nil
    bomb.planted, bomb.defused, bomb.x, bomb.y, bomb.plantMs, bomb.freqInt = true, false, x, y, nowMs(), nil
    centerMsg(OG.title('Bomb_Planted', 'The bomb has been planted!'))
    aiNoise(x, y, z or 0, 1800, 0, 'plant')
    playCsSound('cstrike/weapons/c4_plant')
    SFX.bombPlanted()
end

function defuseBomb(sid)
    if not bomb.planted or bomb.defused then return end
    bomb.defused, bomb.defuser = true, sid
    if CH then CH.bombDefused(AI.bombLeft()) end
    centerMsg(OG.title('Bomb_Defused', 'The bomb has been defused!'))
    playCsSound('cstrike/weapons/c4_disarmed')
    SFX.bombDefused()
end

function botPlant(b)
    if bomb.planted then return end
    plantBomb(b.x, b.y, b.jumpZ)
    net(string.format('P|%d|%d|%d|%d', floor(bomb.x), floor(bomb.y), floor(bomb.plantMs), floor(bomb.z)))
end

function botDefuse(b)
    if not bomb.planted or bomb.defused then return end
    defuseBomb(b.sid)
    b.kills = b.kills + 3
    net('D|' .. b.sid)
end
