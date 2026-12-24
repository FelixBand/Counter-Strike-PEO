-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

function hurt(s, amount, armorMod, zone, killerSid, wIdx)
    -- warm-up is free-roam: hits cannot damage players before the round starts. The C4 goes off when the round is already over
    -- (PH_OVER, "The bomb detonated"), so its blast is let through.
    if game.phase ~= PH_LIVE and not (game.phase == PH_OVER and bomb.exploded and bomb.blasted and wIdx == 0) then return end
    if s == me and CHEATS.god then return end
    local headshot = zone == 'head'
    -- CBasePlayer::TakeDamage / IsArmored: the vest covers chest, stomach and arms, the head only with a helmet, the legs never
    if s.armor > 0 and zone ~= 'legs' and (zone ~= 'head' or s.helmet) then
        local through = amount * 0.5 * armorMod
        local cost = (amount - through) * 0.5
        if cost > s.armor then through, s.armor = amount - s.armor * 2, 0
        else s.armor = s.armor - floor(cost) end
        amount = through
    end
    s.hp = s.hp - max(1, floor(amount))
    s.vx, s.vy = s.vx * 0.5, s.vy * 0.5                  -- getting hit slows you down
    if s == me then V.dmg = 1 end
    if s.hp <= 0 then die(s, killerSid, wIdx, headshot) elseif s == me then sendState() end
end

-- one bullet from (x, y, eyeZ). Returns nothing; damages a target this client is responsible for.
function fireBullet(owner, team, wIdx, x, y, eyeZ, ang, pitch, canDamage, damageOverride)
    local w = weapons[wIdx]
    local damage = damageOverride or w.damage
    local dx, dy, slope = cos(ang), sin(ang), tan(pitch)
    local flat = w.range * max(cos(pitch), 0.01)
    local wallDistance = flat
    -- a breakable (grate, glass, crate) in the way takes the bullet's damage, and the bullet goes on once it breaks
    wallDistance = BSP.shoot and BSP.shoot(x, y, eyeZ, dx, dy, slope, flat, canDamage and damage or 0)
        or BSP.bulletDistance(x, y, eyeZ, dx, dy, slope, flat)

    local hit, hitDistance, hitZone = nil, wallDistance, nil
    for _, target in ipairs(order) do
        if target.alive and canHurt(team, owner, target) then
            local toX, toY = target.x - x, target.y - y
            local along = toX * dx + toY * dy
            local lateral2 = toX * toX + toY * toY - along * along
            if along > 0 and along < hitDistance then
                local z = eyeZ + along * slope - target.jumpZ
                for _, zone in ipairs(target.duck and ZONES_DUCK or ZONES_STAND) do
                    local reach = zone[3] + (w.fat or 0)
                    if z >= zone[1] - (w.fat or 0) and z < zone[2] + (w.fat or 0) and lateral2 < reach * reach then
                        hit, hitDistance, hitZone = target, along, zone
                        break
                    end
                end
            end
        end
    end

    if canDamage and w.kind ~= 'knife' and me and owner == me.sid then ST.bullet(hit and hitZone[5] or nil) end
    if w.kind == 'knife' then
        if hit then playAt('cstrike/weapons/knife_hit' .. getRandomInt(1, 4), x, y, 1500)
        elseif wallDistance < w.range then playAt('cstrike/weapons/knife_hitwall1', x, y, 1500) end
    else
        spawnTracer(x + dx * 24, y + dy * 24, eyeZ + 24 * slope - 5, x + dx * hitDistance, y + dy * hitDistance, eyeZ + hitDistance * slope)
        if hit then SFX.hit(hit, hitZone[5], x, y) end
    end
    -- Who decides a hit? In an online match the SHOOTER does, against the players as his own screen shows them (what you see is what
    -- you hit, whatever the ping). He tells the victim's client, which applies the damage. Everybody else only draws the shot.
    -- Bots shoot from the host's simulation, so there the victim's client decides as before.
    local shooter = ships[owner]
    local claim = online and canDamage and shooter and not shooter.isBot
    local mine = me and owner == me.sid
    if hit and canDamage and (claim and mine or not claim and (hit.isLocal or (hit.isBot and isBotAuthority()))) then
        local amount
        if w.sp == 'shotgun' then amount = damage * max(0, 1 - hitDistance / w.range)
        else amount = damage * w.rangeMod ^ (hitDistance / 500) end
        if w.kind == 'knife' then
            amount = w.damage                                           -- no falloff
            if abs(angDiff(ang, hit.ang)) < 1.1 then amount = amount * 3 end   -- from behind
            hitZone = { 0, 0, 0, 1.0, 'chest' }
        end
        amount = amount * hitZone[4]
        if claim and not (hit.isLocal or (hit.isBot and isBotAuthority())) then
            net(string.format('T|%s|%d|%.2f|%s', hit.sid, wIdx, amount, hitZone[5]))   -- T: "I hit you" (the target applies it)
        else
            hurt(hit, amount, w.armorMod, hitZone[5], owner, wIdx)
        end
    end
end

-- every pellet of one shot; the seed makes all clients agree where they went
function fireShot(sid, team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damageOverride)
    if sends() and isBotAuthority() and ships[sid] and ships[sid].isBot then
        net(string.format('Q|%s|%d|%d|%d|%d|%.4f|%d|%.4f|%.4f|%d|%d', sid, team, wIdx, floor(x), floor(y), ang, seed, pitch, spread, floor(eyeZ), damageOverride or 0))
    end
    aiNoise(x, y, eyeZ - EYE_STAND, weapons[wIdx].noise or 2000, team, 'shot')
    for i = 1, weapons[wIdx].pellets do
        local sx = (seededRand(seed, i * 4) + seededRand(seed, i * 4 + 1)) * 0.5 * spread
        local sy = (seededRand(seed, i * 4 + 2) + seededRand(seed, i * 4 + 3)) * 0.5 * spread
        fireBullet(sid, team, wIdx, x, y, eyeZ, ang + atan(sx), pitch + atan(sy), game.phase == PH_LIVE, damageOverride)
    end
end

-- CBasePlayerWeapon::KickBack (degrees; up is positive here)
function kickBack(a, upBase, latBase, upMod, latMod, upMax, latMax, change)
    local up, lat = upBase, latBase
    if a.shots > 1 then up, lat = a.shots * upMod + upBase, a.shots * latMod + latBase end
    V.punchUp = min(upMax, V.punchUp + up)
    V.punchSide = max(-latMax, min(latMax, V.punchSide + lat * V.punchDir))
    if getRandomInt(0, change) == 0 then V.punchDir = -V.punchDir end
end

function currentSpread()
    local w, a, air = weapons[me.weapon], ammo[me.weapon], not me.onGround
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if w.sp == 'pistol' then
        local f = w.pf or { 1.2, 0.225, 0.08, 0.1 }
        local base = air and f[1] or speed > 5 and f[2] or me.duck and f[3] or f[4]
        return base * (1 - a.accuracy)
    elseif w.sp == 'rifle' then
        local r = w.rf
        if air then return r[1] + r[2] * a.accuracy end
        if speed > 140 then return r[3] + r[4] * a.accuracy end
        return r[5] + r[6] * a.accuracy
    elseif w.sp == 'shotgun' then
        return 0.0675
    elseif w.sp == 'none' then
        return 0
    end
    local spread = air and 0.85 or speed > 140 and 0.25 or speed > 10 and 0.1 or me.duck and 0 or 0.001
    if V.zoom == 0 then spread = spread + 0.08 end       -- no-scope penalty
    return spread
end

function firePrimaryRound(w, a, burstContinuation)
    if a.clip <= 0 then return false end
    V.shotCount = V.shotCount + 1
    local seed = (floor(clock * 1000) + me.n * 131 + V.shotCount * 37) % 100000
    local spread = currentSpread()
    local yaw = me.ang + math.rad(V.punchSide)
    local pitch = max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp)))
    local eyeZ = me.jumpZ + me.eye

    a.clip = a.clip - 1
    a.shots = a.shots + 1
    if w.sp == 'pistol' then
        if a.lastFire > 0 then a.accuracy = max(0.6, min(w.accuracy, a.accuracy - (0.3 - (clock - a.lastFire)) * 0.275)) end
    elseif w.sp == 'rifle' then
        a.accuracy = min(w.acc[4], a.shots ^ w.acc[1] / w.acc[2] + w.acc[3])
    end
    a.lastFire = clock
    if not burstContinuation then
        local action = (a.clip == 0 and VIEW_DATA[viewOf(me.weapon)].clips.shootlast) and 'shootlast' or 'shoot'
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
        local action = (a.clip == 0 and VIEW_DATA[viewOf(me.weapon)].clips.shootlast) and 'shootlast' or w.burstAnims[a.burstIndex or 1]
        if action then setAnimation(action) end
    end
    V.flashUntil = clock + 0.05
    me.shotAt = clock

    local shotDamage = (w.burst and a.burstMode and w.burstDamage) or w.damage
    fireShot(me.sid, me.team, me.weapon, me.x, me.y, eyeZ, yaw, pitch, spread, seed, shotDamage)
    playCsSound(w.sound)
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', me.weapon, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed,
        pitch, spread, floor(eyeZ), shotDamage))

    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if w.sp == 'rifle' then
        local k = w.kicks[speed > 5 and 'move' or not me.onGround and 'air' or me.duck and 'duck' or 'stand']
        if not me.onGround then k = w.kicks.air elseif speed > 5 then k = w.kicks.move end
        kickBack(a, k[1], k[2], k[3], k[4], k[5], k[6], k[7])
    elseif w.sp == 'shotgun' then
        V.punchUp = V.punchUp + (me.onGround and getRandomInt(4, 6) or getRandomInt(8, 11))
    else
        V.punchUp = V.punchUp + (w.kick or 2)
    end
    if w.boltAction and V.zoom > 0 then                     -- bolt-action rifles drop out of the scope to work the bolt
        V.resumeZoom, V.zoom = V.zoom, 0
    end
    return true
end

function primaryAttack()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if w.kind then return end
    if clock < V.nextAttack then return end
    if isReloading() then
        if w.shells and a.clip > 0 then setAnimation('idle') else return end
    end
    if a.clip <= 0 then
        playCsSound('cstrike/weapons/' .. (w.dry or 'dryfire_rifle'))
        V.nextAttack = clock + 0.2
        beginReload()
        return
    end
    local burst = w.burst and a.burstMode
    if not firePrimaryRound(w, a, false) then return end
    if burst then
        a.burstLeft = min(2, a.clip)
        a.burstIndex = 1
        a.burstNext = clock + (w.burstGap or 0.08)
        V.nextAttack = clock + (w.burstCooldown or 0.55)
    end
end

function updateBurstFire()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if not (w and w.burst and a and (a.burstLeft or 0) > 0 and clock >= (a.burstNext or math.huge)) then return end
    if a.clip <= 0 then a.burstLeft = 0 return end
    a.burstIndex = (a.burstIndex or 1) + 1
    firePrimaryRound(w, a, true)
    a.burstLeft = a.burstLeft - 1
    if a.burstLeft > 0 then a.burstNext = clock + (w.burstGap or 0.08) end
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
    V.nextAttack = clock + w.cycle
    me.shotAt = clock
    V.slashAlt = not V.slashAlt
    setAnimation(stab and 'stab' or (V.slashAlt and 'shoot2' or 'shoot'))
    local seed = (floor(clock * 1000) + V.shotCount * 37) % 100000
    fireShot(me.sid, me.team, id, me.x, me.y, eyeZ, yaw, pitch, 0, seed)
    playCsSound(w.sound)
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', id, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed, pitch, 0, floor(eyeZ), w.damage))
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
    setBombCarrier(nil)                                       -- the planter's C4 is used up (and he switches to his best weapon)
    bomb.dropped = nil
    bomb.planted, bomb.defused, bomb.x, bomb.y, bomb.plantMs, bomb.freqInt = true, false, x, y, nowMs(), nil
    pushFeed('THE BOMB HAS BEEN PLANTED')
    aiNoise(x, y, z or 0, 1800, 0, 'plant')
    playCsSound('cstrike/weapons/c4_plant')
    SFX.bombPlanted()
end

function defuseBomb()
    if not bomb.planted or bomb.defused then return end
    bomb.defused = true
    if CH then CH.bombDefused(AI.bombLeft()) end
    pushFeed('THE BOMB HAS BEEN DEFUSED')
    playCsSound('cstrike/weapons/c4_disarmed')
    SFX.bombDefused()
end

function botPlant(b)
    if bomb.planted then return end
    plantBomb(b.x, b.y, b.jumpZ)
    net(string.format('P|%d|%d|%d|%d', floor(bomb.x), floor(bomb.y), floor(bomb.plantMs), floor(bomb.z)))
end

function botDefuse()
    if not bomb.planted or bomb.defused then return end
    defuseBomb()
    net('D|1')
end
