-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== bots =================================================================================================================
function enemyInSight(b, range)
    local target, best = nil, range
    for _, e in ipairs(order) do
        if e.alive and e.team ~= b.team and not (e == me and CHEATS.notarget) then
            local d = sqrt((e.x - b.x) ^ 2 + (e.y - b.y) ^ 2)
            if d < best and sees(b, e) then target, best = e, d end
        end
    end
    return target, best
end

-- ===== hostages (cs_ maps) ====================================================================================================
-- The authority simulates the hostages and broadcasts them (H); a Counter-Terrorist presses E next to one to make it follow (U).
hosts = {}
function resetHostages()
    hosts = {}
    if game.mode ~= 'hostage' or not BSP then return end
    for i, r in ipairs(BSP.hostageSpawns) do
        if i > 4 then break end
        local z = BSP.floorAt(r[1], r[2], r[3] + 40)
        hosts[i] = { id = i, x = r[1], y = r[2], jumpZ = z, sx = r[1], sy = r[2], sz = z, ang = r[4] or 0, tx = r[1], ty = r[2], tz = z,
            vx = 0, vy = 0, jumpVZ = 0, onGround = true, state = 0, leader = '', team = 1, alive = true, weapon = W_KNIFE, speed = 0,
            cycle = 0, moveYaw = 0, shotAt = -9, reloadUntil = 0, duck = false, sid = 'h' .. i, kills = 0, deaths = 0 }
    end
end

function useHostage(h, sid)                              -- authority: toggle following
    if h.state == 2 then return end
    if h.state == 0 then h.state, h.leader = 1, sid if CH then CH.hostageUsed(h, sid) end
    elseif h.leader == sid then h.state, h.leader = 0, '' end
end

function sendHostages()
    for _, h in ipairs(hosts) do
        net(string.format('H|%d|%d|%d|%d|%.3f|%d|%s', h.id, floor(h.x), floor(h.y), floor(h.jumpZ), h.ang, h.state, h.leader ~= '' and h.leader or '-'))
    end
end

function rescuedCount()
    local n = 0
    for _, h in ipairs(hosts) do if h.state == 2 then n = n + 1 end end
    return n
end

function updateHostages(dt)
    if #hosts == 0 then return end
    local authority = (not RP.replay) and ((not online) or authoritySid() == meSid)
    local k = min(1, dt * 10)
    for _, h in ipairs(hosts) do
        if h.sndState ~= h.state then                        -- somebody starts or stops leading it (also on the clients that only watch)
            if h.sndState ~= nil and h.state ~= 2 then SFX.hostage(h) end
            h.sndState = h.state
        end
        if authority then
            if h.state == 1 and game.phase == PH_LIVE then
                local l = ships[h.leader]
                if not (l and l.alive) then h.state, h.leader = 0, ''
                else
                    local d = sqrt((l.x - h.x) ^ 2 + (l.y - h.y) ^ 2)
                    local wx, wy, speed = 0, 0, 0
                    if d > 100 then
                        local dx, dy = BSP.steer(h, l.x, l.y, l.jumpZ, clock)
                        wx, wy, speed = dx, dy, 190
                        if dx ~= 0 or dy ~= 0 then
                            h.moveYaw = atan2(dy, dx)
                            h.ang = h.ang + max(-6 * dt, min(6 * dt, angDiff(h.ang, h.moveYaw)))
                        end
                    end
                    BSP.move(h, dt, wx, wy, speed, false, false)
                    h.speed = sqrt(h.vx * h.vx + h.vy * h.vy)
                    h.cycle = h.cycle + h.speed * dt
                    if BSP.inRescue(h.x, h.y, h.jumpZ, 110) then h.state, h.leader = 2, '' sendHostages() end
                end
            else
                h.vx, h.vy, h.speed = 0, 0, 0
                if game.phase == PH_LIVE then BSP.move(h, dt, 0, 0, 0, false, false) end
            end
        else
            h.x, h.y, h.jumpZ = h.x + (h.tx - h.x) * k, h.y + (h.ty - h.y) * k, h.jumpZ + (h.tz - h.jumpZ) * k
            local moved = sqrt((h.tx - h.x) ^ 2 + (h.ty - h.y) ^ 2)
            h.speed = moved > 6 and 180 or 0
            h.cycle = h.cycle + h.speed * dt
            h.onGround = true
        end
    end
    if authority then
        timers.host = (timers.host or 0) + dt
        if timers.host > 0.12 then timers.host = 0 sendHostages() end
    end
end

function nearestHostage(x, y, z, maxD)
    local best, bd = nil, maxD or 100
    for _, h in ipairs(hosts) do
        local d = sqrt((h.x - x) ^ 2 + (h.y - y) ^ 2)
        if h.state ~= 2 and d < bd and abs(h.jumpZ - z) < 70 then best, bd = h, d end
    end
    return best
end

function botFire(b, target, dist)
    if CHEATS.botNoShoot then return end                    -- bot_dont_shoot
    local w = weapons[b.weapon]
    if b.reloadUntil > clock then return end
    if b.clip <= 0 then
        b.reloadUntil, b.clip = clock + (w.shells and 3 or w.reload), w.mag
        return
    end
    b.clip = b.clip - 1
    b.shotAt = clock
    local eyeZ = b.jumpZ + EYE_STAND
    local aimZ = target.jumpZ + (target.duck and 30 or 42) + getRandomFloat(-8, 12)
    local pitch = atan((aimZ - eyeZ) / max(dist, 1))
    b.pitch = pitch
    local seed = getRandomInt(1, 99999)
    local spread = ({ pistol = 0.035, rifle = 0.06, shotgun = 0.0675, sniper = 0.02 })[w.sp] or 0.04
    fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, pitch, spread, seed)
    playAt(w.sound, b.x, b.y, 2400)
    -- short bursts, then a pause to settle
    b.burst = b.burst - 1
    if b.burst > 0 and w.auto and w.sp == 'rifle' then b.fireT = w.cycle
    else
        b.burst = getRandomInt(2, 4)
        b.fireT = w.cycle + getRandomFloat(0.25, 0.55)
    end
end
