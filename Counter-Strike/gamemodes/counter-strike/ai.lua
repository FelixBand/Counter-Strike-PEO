-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== bot AI ================================================================================================================
-- Modelled on the way the CS: Source bots play: every round each team rolls a plan (rush, execute, split, default, ...), hands out
-- roles (bomb carrier, escorts, lurker, rotators, hostage rescuer ...) and routes, and the bots then act on their own senses:
-- they see in a field of view, hear footsteps and gunfire, share what they see over "radio", investigate noises, camp angles,
-- rotate between sites, retake a planted bomb together, use grenades and fight with a skill that decides reaction time, aim and
-- burst control.
AI = { team = {}, difficulty = 2, hist = {}, version = 2 }
SKILL = { [0] = 0.22, 0.48, 0.72, 0.92 }

function AI.d2(ax, ay, bx, by) return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end
function AI.turn(cur, want, step) return cur + max(-step, min(step, angDiff(cur, want))) end
function AI.rnd(a, b) return a + (b - a) * getRandomFloat(0, 1) end
function AI.chance(p) return getRandomFloat(0, 1) < p end
function AI.timeLeft() return (game.phaseMs + CFG.round * 1000 - nowMs()) / 1000 end
function AI.bombLeft() return bomb.planted and (bomb.plantMs + CFG.c4timer * 1000 - nowMs()) / 1000 or 99 end
function AI.alive(team) local n = 0 for _, s in ipairs(order) do if s.alive and s.team == team then n = n + 1 end end return n end
function AI.botsAlive(team) local l = {} for _, s in ipairs(order) do if s.isBot and s.alive and s.team == team then l[#l + 1] = s end end return l end

function AI.shuffle(list)
    for i = #list, 2, -1 do
        local j = getRandomInt(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

function AI.init(b)
    if b.skill then return end
    local prof = CV.bot_profiles ~= 0 and OG.profile(b.name)       -- BotProfile.db: this name's skill, aggression, teamwork, reaction time, guns
    if prof then
        b.prof = prof
        b.skill, b.aggr, b.teamwork = max(0.1, prof.skill), prof.aggression, prof.teamwork
    else
        b.skill = max(0.05, min(1, (SKILL[AI.difficulty] or 0.72) + getRandomFloat(-0.12, 0.08)))
        b.aggr = getRandomFloat(0, 1)
        b.teamwork = getRandomFloat(0.35, 1)
    end
    b.ai = b.ai or {}
    if CH then CH.profile(b) end
end

-- ---------- senses ---------------------------------------------------------------------------------------------------------
-- something made noise at (x, y, z): the enemies within `radius` may hear it
function AI.noise(x, y, z, radius, team, kind)
    if not (isBotAuthority() and BSP) then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and (noTeams() or b.team ~= team) and b.skill then
            local d = AI.d2(b.x, b.y, x, y)
            if d < radius and abs(b.jumpZ - z) < 450 and not (noTeams() and d < 90) then      -- (without teams a bot also hears the others, not himself)
                if kind ~= 'step' or AI.chance(0.3 + 0.6 * b.skill) then
                    local h = b.hear
                    if not h or clock - h.t > 1.5 or d < h.d then b.hear = { x = x, y = y, z = z, t = clock, d = d, kind = kind } end
                end
            end
        end
    end
    local tm = AI.team[1 - team]
    if tm and kind ~= 'step' then tm.contact = { x = x, y = y, z = z, t = clock } end
end
aiNoise = AI.noise

function AI.scan(b)                                         -- the closest enemy in the field of view that we can see
    local best, bd = nil, 2900
    local fx, fy = cos(b.ang), sin(b.ang)
    local alert = (b.ai.alertUntil or 0) > clock
    for _, e in ipairs(order) do
        if e.alive and hostile(e, b) and e.x > -400 and not (e == me and CHEATS.notarget) then
            local d = AI.d2(e.x, e.y, b.x, b.y)
            if d < bd then
                local dot = (fx * (e.x - b.x) + fy * (e.y - b.y)) / max(d, 1)
                if (dot > (alert and -0.35 or -0.05) or d < 300) and sees(b, e) then best, bd = e, d end
            end
        end
    end
    return best, bd
end

function AI.radio(b, e)                                     -- "enemy spotted": teammates learn where
    if noTeams() then return end
    local tm = AI.team[b.team]
    if tm then tm.contact = { x = e.x, y = e.y, z = e.jumpZ, t = clock } end
    for _, t in ipairs(order) do
        if t ~= b and t.isBot and t.alive and t.team == b.team and t.skill and AI.chance(0.4 + 0.6 * t.teamwork) then
            local d = AI.d2(t.x, t.y, e.x, e.y)
            if d < 2600 then t.hear = { x = e.x, y = e.y, z = e.jumpZ, t = clock, d = d, kind = 'radio' } end
        end
    end
end

-- ---------- movement -------------------------------------------------------------------------------------------------------
function AI.moveTo(b, x, y, z, frac, dt, arrive)
    local a = b.ai
    if AI.d2(b.x, b.y, x, y) < (arrive or 40) and abs(b.jumpZ - z) < 64 then return true end
    a.moveReq = true
    local dx, dy, jump, duck = BSP.steer(b, x, y, z, clock)
    if dx ~= 0 or dy ~= 0 then
        b.wx, b.wy, b.wspeed, b.wjump, b.wduck = dx, dy, weapons[b.weapon].speed * frac, jump, duck
        a.moveYaw = atan2(dy, dx)
        a.walkT = clock
    end
    return false
end

function AI.scanLook(b, t)                                  -- campers sweep their angles instead of staring at one spot
    local a = b.ai
    if not t.lookT or clock > t.lookT then
        t.lookT = clock + AI.rnd(1.1, 3.4)
        local base = t.face or a.moveYaw or b.ang
        t.lookYaw = base + AI.rnd(-0.75, 0.75)
        if t.alt and AI.chance(0.2) then t.lookYaw = t.alt end
    end
    a.look = t.lookYaw
end

function AI.applyLook(b, dt)
    local a = b.ai
    local want = a.look or a.moveYaw or b.ang
    local rate = a.lookRate or (3.5 + 4 * b.skill)
    local hit = a.faceHit
    if hit and not a.look then                                   -- hit by somebody he has not seen: round on him, fast
        if clock < hit.t then want, rate = hit.yaw, 9 + 6 * b.skill else a.faceHit = nil end
    end
    b.ang = AI.turn(b.ang, want, rate * dt)
    a.lookRate = nil
    if not b.pitch then b.pitch = 0 end
    if not a.aimPitch then b.pitch = b.pitch * (1 - min(1, dt * 6)) end
    a.aimPitch = nil
end

-- ---------- grenades -------------------------------------------------------------------------------------------------------
-- Looks for a throw (pitch) that lands near the target and whose flight is not blocked. Same physics as the real thing.
-- a.pend = { id, x, y, z, at }: the grenade a bot is about to throw. Every arc is a row of traces, so AI.aimNade tries four a frame.
local FRACS = { 1, 0.75, 0.55, 0.4 }                         -- the target itself, or short of it when walls are in the way
function AI.throw(b, id, tx, ty, tz, at)
    if not b.inv[id] then return false end
    b.ai.pend = { id = id, x = tx, y = ty, z = tz, at = at or clock, k = 0, try = 1 }
    b.ai.nadeCool = clock + AI.rnd(2.5, 5)                    -- (also when no arc fits: not every frame again)
    return true
end

function AI.arcError(b, p, tx, ty, yaw, pitch)                -- how far from the target this throw ends up (nil: it hits something on the way)
    local id, tz, ez = p.id, p.z, b.jumpZ + EYE_STAND
    local g = (id == W_HE and 0.55 or 0.5) * PHYS.gravity
    local fuse = id == W_SMOKE and 3 or 1.5                    -- (a smoke grenade waits for the floor)
    local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, pitch, 0, 0, 0)
    local t, lx, ly, lz = 0, b.x + fx * 16, b.y + fy * 16, ez + fz * 16
    while t < fuse do                                         -- until the grenade goes off or comes back down to the target height
        t = t + 0.07
        local nx, ny = b.x + vx * t + fx * 16, b.y + vy * t + fy * 16
        local nz = ez + fz * 16 + vz * t - 0.5 * g * t * t
        if not BSP.los(lx, ly, lz, nx, ny, nz) then return nil end
        lx, ly, lz = nx, ny, nz
        if nz < tz + 10 and t > 0.2 and vz - g * t < 0 then       -- landed: every hop keeps 0.3 (0.2) of the fall speed
            local more = min(fuse - t, (g * t - vz) / g * (id == W_HE and 0.86 or 0.5))
            lx, ly = lx + vx * more, ly + vy * more
            break
        end
    end
    return AI.d2(lx, ly, tx, ty) + max(0, lz - tz - 60)
end

function AI.aimNade(b)
    local a = b.ai
    local p = a.pend
    if clock < p.at then return end
    if not b.inv[p.id] then a.pend = nil return end
    local f = FRACS[p.try]
    local tx, ty = b.x + (p.x - b.x) * f, b.y + (p.y - b.y) * f
    local yaw = atan2(ty - b.y, tx - b.x)
    for _ = 1, 4 do
        local pitch = math.rad(-12 + p.k * 3.5)
        local err = AI.arcError(b, p, tx, ty, yaw, pitch)
        if err and (not p.err or err < p.err) then p.best, p.err = pitch, err end
        p.k = p.k + 1
    end
    a.look, a.lookRate = yaw, 12
    if p.k < 24 then return end
    if not p.best or p.err > max(90, AI.d2(b.x, b.y, tx, ty) * 0.18) then
        p.try, p.k, p.best, p.err = p.try + 1, 0, nil, nil
        if not FRACS[p.try] then a.pend = nil end
        return
    end
    local ez = b.jumpZ + EYE_STAND
    local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, p.best, 0, 0, 0)
    throwNade(p.id, b.sid, b.team, b.x + fx * 16, b.y + fy * 16, ez + fz * 16, vx, vy, vz)
    if sends() then
        net(string.format('Y|%s|%d|%d|%d|%d|%d|%d|%d', b.sid, p.id, floor(b.x + fx * 16), floor(b.y + fy * 16), floor(ez + fz * 16), floor(vx), floor(vy), floor(vz)))
    end
    b.inv[p.id] = nil
    b.pitch, a.aimPitch, b.ang, a.pend = p.best, true, yaw, nil
end

function AI.hasNade(b, id) return b.inv and b.inv[id] and not b.ai.pend and clock > (b.ai.nadeCool or 0) end

-- ---------- hold spots -----------------------------------------------------------------------------------------------------
-- distinct places with a view of (x, y, z); `used` is the list of places already taken
function AI.pickSpot(x, y, z, rmin, rmax, used, spacing)
    spacing = spacing or 130
    return BSP.holdSpot(x, y, z, rmin, rmax, used, spacing) or rmax < 1400 and BSP.holdSpot(x, y, z, rmin, rmax + 500, used, spacing)
        or { x = x, y = y, z = z, face = 0, dist = 0 }
end

-- ---------- big jobs, one a frame ------------------------------------------------------------------------------------------
-- Planning a route takes milliseconds: a team of bots that all plan in the same frame is a stutter. So those wait in a queue here.
AI.jobs = {}
function AI.later(b, fn)                                     -- b: the bot it is for (skipped when he died meanwhile), or nil
    AI.jobs[#AI.jobs + 1] = { b = b, fn = fn }
end
-- fn(b, routes) with up to n different routes from where `from` stands (a bot, or any { x, y, jumpZ }), once they are worked out: one search a frame
function AI.routeFor(from, x, y, z, n, fn, b)
    AI.jobs[#AI.jobs + 1] = { b = b, fn = fn, from = from, x = x, y = y, z = z, n = n }
end
function AI.runJob()
    local j = AI.jobs[1]
    while j and j.b and not j.b.alive do table.remove(AI.jobs, 1) j = AI.jobs[1] end
    if not j then return end
    local routes
    if j.from then
        j.co = j.co or coroutine.create(BSP.routes)           -- (only this pure Lua part: what the game itself offers can not be called in a coroutine)
        BSP.pause = coroutine.yield
        local ok, r = coroutine.resume(j.co, j.from.x, j.from.y, j.from.jumpZ, j.x, j.y, j.z, j.n)
        BSP.pause = nil
        if ok and coroutine.status(j.co) ~= 'dead' then return end
        if not ok then debugPrint('bot route: ' .. tostring(r)) end
        routes = ok and r or {}
    end
    table.remove(AI.jobs, 1)
    j.fn(j.b, routes)
end

function AI.holdTask(spot, dur, home, extra)
    local t = { kind = 'hold', x = spot.x, y = spot.y, z = spot.z, face = spot.face, dur = dur or AI.rnd(14, 40),
        crouch = AI.chance(0.4), home = home, alt = spot.alt }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end

function AI.setTask(b, t) b.ai.task = t if t then t.born = clock end end

function AI.finish(b)                                       -- the current task is done: the next one, or settle somewhere new
    local a = b.ai
    local t = a.task
    if t and t.nxt then AI.setTask(b, t.nxt) return end
    if t and t.home then
        local h = t.home
        local s = AI.pickSpot(h.x, h.y, h.z, h.rmin, h.rmax, h.used, 120)
        AI.setTask(b, AI.holdTask(s, h.dur, h))
        return
    end
    a.task = nil
    if t then AI.loose(b, t.x, t.y, t.z) end
end

function AI.loose(b, x, y, z)                                -- no plan for him: look around there, or go and look for the enemy
    local r = x and 900 or 2200
    if not x then x, y, z = BSP.spawn(1 - b.team, 1) end
    AI.setTask(b, { kind = 'roam', cx = x, cy = y, cz = z, rmin = 0, rmax = r, home = { x = x, y = y, z = z, rmin = 0, rmax = r, dur = 12 } })
end

-- a route as tasks: follow the waypoints (optionally walking quietly once close to the end), then continue with `nxt`
function AI.routeTask(route, nxt, opts)
    local t = { kind = 'route', pts = route.pts, i = 1, nxt = nxt }
    for k, v in pairs(opts or {}) do t[k] = v end
    return t
end

-- the waypoint where `remaining` units are left to walk (the staging point of a route)
function AI.stagePoint(route, remaining)
    local pts = route.pts
    for i, p in ipairs(pts) do if p[4] <= remaining then return i, p end end
    return #pts, pts[#pts]
end

-- ---------- tasks ----------------------------------------------------------------------------------------------------------
function AI.safeToDefuse(b)
    local a = b.ai
    if AI.bombLeft() < defuseTime(b) + 2.5 then return true end
    if a.vis then return false end
    if b.hear and clock - b.hear.t < 2.2 and b.hear.d < 700 and b.hear.kind ~= 'radio' then return false end
    return clock - (a.lostAt or -99) > 2.5
end

-- A bot that holds a spot does not stand like a statue: now and then he steps out sideways and back (a shoulder peek), and a crouching one stands up
function AI.peek(b, t, dt, k)
    if k ~= 'hold' or b.skill < 0.3 or t.noPeek then return end
    if t.back then
        if clock < t.back then AI.moveTo(b, t.x, t.y, t.z, 0.5, dt, 4) else t.back = nil end
        return
    end
    local p = t.peek
    if p then
        if clock < p.t then
            b.wx, b.wy, b.wspeed, b.wduck = p.dx, p.dy, weapons[b.weapon].speed * 0.45, false
        else
            t.peek, t.back, t.peekAt = nil, clock + 0.5, clock + AI.rnd(7, 20)
        end
        return
    end
    t.peekAt = t.peekAt or clock + AI.rnd(3, 12)
    if clock > t.peekAt then
        t.peekAt = clock + AI.rnd(4, 10)
        if AI.chance(0.2 + 0.4 * b.aggr) then
            local side = AI.chance(0.5) and 1 or -1
            local yaw = (t.lookYaw or t.face or b.ang) + 1.5708 * side
            t.peek = { t = clock + AI.rnd(0.22, 0.4), dx = cos(yaw), dy = sin(yaw) }
        end
    end
end

function AI.runTask(b, dt)
    local a = b.ai
    local t = a.task
    if not t then return AI.idle(b, dt) end
    local k = t.kind
    if (k == 'plant' or k == 'defuse' or k == 'hostage') and ORD and ORD.defer(b) then      -- a human does it: guard the place, look again later
        local g = k == 'defuse' and bomb or k == 'hostage' and hosts[t.i] or t
        AI.setTask(b, AI.holdTask(AI.pickSpot(g.x, g.y, g.jumpZ or g.z, 100, 600), AI.rnd(8, 14), nil, { nxt = t }))
    elseif k == 'follow' then ORD.follow(b, t, dt)
    elseif k == 'route' then
        local p = t.pts[t.i]
        if not p then AI.finish(b) return end
        local sneak = t.sneakRem and p[4] < t.sneakRem
        if sneak and not t.sneaking then t.sneaking = true end
        if AI.moveTo(b, p[1], p[2], p[3], sneak and 0.5 or 1, dt, t.i == #t.pts and 50 or 110) then t.i = t.i + 1 end
    elseif k == 'goto' then
        if AI.moveTo(b, t.x, t.y, t.z, t.frac or 1, dt, t.arrive or 50) then AI.finish(b) end
    elseif k == 'hold' or k == 'wait' then
        local d = AI.d2(b.x, b.y, t.x, t.y)
        if d > 45 or abs(b.jumpZ - t.z) > 64 then
            AI.moveTo(b, t.x, t.y, t.z, d < 420 and 0.55 or 1, dt, 40)
        else
            t.arrived = t.arrived or clock
            b.wduck = t.crouch and true or false
            AI.scanLook(b, t)
            AI.peek(b, t, dt, k)
            if k == 'hold' and t.dur and clock - t.arrived > t.dur then AI.finish(b)
            elseif k == 'wait' and (t.cond() or clock - t.arrived > t.max) then AI.finish(b) end
        end
    elseif k == 'plant' then
        if bomb.planted or bomb.carrier ~= b.sid then AI.finish(b) return end
        if AI.moveTo(b, t.x, t.y, t.z, 0.8, dt, 36) then
            if b.botPlant == 0 and CH then CH.plantingBomb(b) end
            b.botPlant = b.botPlant + dt
            a.look = t.face or a.moveYaw
            if b.botPlant >= PLANT_TIME then botPlant(b) b.botPlant = 0 end
        else b.botPlant = 0 end
    elseif k == 'defuse' then
        if bomb.defused or not bomb.planted then AI.finish(b) return end
        local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
        if d > 44 or abs(b.jumpZ - bomb.z) > 64 then
            b.botDefuse = 0
            AI.moveTo(b, bomb.x, bomb.y, bomb.z, 1, dt, 30)
        elseif AI.safeToDefuse(b) then
            if b.botDefuse == 0 and CH then CH.defusing(b) end
            b.botDefuse = b.botDefuse + dt
            if b.botDefuse >= defuseTime(b) then botDefuse(b) end
            AI.noise(bomb.x, bomb.y, bomb.z, 700, 1, 'defuse')
        else
            b.botDefuse = 0
            a.look = a.moveYaw
        end
    elseif k == 'hostage' then
        local h = hosts[t.i]
        if not h or h.state >= 2 then AI.finish(b) return end
        if h.state == 1 then
            if h.leader ~= b.sid then AI.finish(b) return end
            local lead = { kind = 'lead', i = t.i, nxt = t.nxt }
            for j, o in ipairs(hosts) do                         -- another one right here: take him along
                if o.state == 0 and AI.d2(h.x, h.y, o.x, o.y) < 500 and abs(h.jumpZ - o.jumpZ) < 100 and not AI.taken(b, j) then
                    AI.setTask(b, { kind = 'hostage', i = j, nxt = lead })
                    return
                end
            end
            AI.setTask(b, lead)
            if CH then CH.escortingHostages(b) end
            return
        end
        local d = AI.d2(b.x, b.y, h.x, h.y)
        if d < 80 and abs(b.jumpZ - h.jumpZ) < 70 then
            if not t.ready then t.ready = clock + AI.rnd(0.3, 0.9) end                  -- a moment to look around first
            if clock >= t.ready then useHostage(h, b.sid) end
        else
            AI.moveTo(b, h.x, h.y, h.jumpZ, d < 400 and 0.7 or 1, dt, 60)
        end
    elseif k == 'lead' then
        local h = hosts[t.i]
        if not h or h.state ~= 1 or h.leader ~= b.sid then AI.finish(b) return end
        local gx, gy, gz = BSP.rescueGoal()
        local dh = AI.d2(b.x, b.y, h.x, h.y)
        if dh > 230 then
            a.look = atan2(h.y - b.y, h.x - b.x)                                      -- wait for the hostage to catch up
            t.far = (t.far or 0) + dt
            if t.far > 3 then AI.moveTo(b, h.x, h.y, h.jumpZ, 1, dt, 60) end          -- he is stuck: go back for him
        else
            t.far = 0
            AI.moveTo(b, gx, gy, gz, 0.78, dt, 40)
        end
    elseif k == 'vip' then                                   -- the VIP himself: to the zone, behind his bodyguards
        local gx, gy, gz = VIP.goal()
        if not gx then AI.idle(b, dt) return end
        if clock > (t.nextT or 0) then                       -- is the way in front of him covered, and quiet?
            t.nextT = clock + 0.3
            local px, py = BSP.ahead(b.x, b.y, b.jumpZ, gx, gy, gz, 350)
            local front, all, fight = 0, 0, false
            for _, s in ipairs(order) do
                if s ~= b and s.alive and allied(s, b) then
                    all = all + 1
                    if AI.d2(s.x, s.y, px or b.x, py or b.y) < 400 then front = front + 1 end
                    if s.ai and s.ai.vis and AI.d2(s.x, s.y, b.x, b.y) < 1300 then fight = true end
                end
            end
            t.fight = all > 0 and fight
            local way = BSP.pathDist(b.x, b.y, b.jumpZ, gx, gy, gz) or 0
            local spare = AI.timeLeft() - way / 200                -- seconds he can afford to wait
            t.sweep = not t.go and all > 2 and t.far < way and spare > 40
            t.go = not t.sweep
            t.hold = all > 0 and (fight or t.far < 1 and front < min(2, all)) and AI.d2(b.x, b.y, gx, gy) > 400 and spare > 25
        end
        -- first his bodyguards walk the whole way to the zone; `far`: how far they are in front (it shrinks again while he follows)
        t.far = t.sweep and t.far + (t.fight and 0 or 190) * dt or max(0, t.far - 200 * dt)
        if t.sweep then
            b.wduck = true
            AI.scanLook(b, t)
        elseif t.hold and (t.fight or (t.alone or 0) < 15) then
            if not t.fight then t.alone = (t.alone or 0) + dt end
            b.wduck = true
            AI.scanLook(b, t)
        else
            if not t.hold then t.alone = max(0, (t.alone or 0) - dt) end
            AI.moveTo(b, gx, gy, gz, 1, dt, 12)
        end
    elseif k == 'escort' then
        local f = t.follow()
        if not f then AI.finish(b) return end
        if t.ahead and clock > (t.nextT or 0) then           -- this one clears the way in front
            t.nextT = clock + 0.4
            local gx, gy, gz = VIP.goal()
            local far = f.ai and f.ai.task and f.ai.task.far or 0
            if gx then t.x, t.y, t.z = BSP.ahead(f.x, f.y, f.jumpZ, gx, gy, gz, t.ahead + far) end
        end
        local d = AI.d2(b.x, b.y, f.x, f.y)
        if t.x then
            if AI.moveTo(b, t.x, t.y, t.z, 1, dt, 90) then t.face = a.moveYaw AI.scanLook(b, t) end
        elseif d > 280 then AI.moveTo(b, f.x, f.y, f.jumpZ, 1, dt, 120)
        else
            t.face = (f.moveYaw or f.ang) + (t.side or 0)
            AI.scanLook(b, t)
        end
    elseif k == 'roam' then
        if not t.x then
            local x, y, z = BSP.randomSpot(t.cx, t.cy, t.cz, t.rmin, t.rmax)
            if not x then x, y, z = t.cx, t.cy, t.cz end
            t.x, t.y, t.z = x, y, z
        end
        if t.at then
            AI.scanLook(b, t)
            if clock - t.at > t.dwell then AI.finish(b) end
        elseif AI.moveTo(b, t.x, t.y, t.z, t.frac or 0.85, dt, 70) then
            t.at, t.dwell, t.face = clock, AI.rnd(4, 12), a.moveYaw
        end
    else
        AI.finish(b)
    end
end

function AI.idle(b, dt)                                     -- nothing assigned: stand and watch
    local a = b.ai
    if not a.idleT or clock > a.idleT then
        a.idleT = clock + AI.rnd(1.5, 3.5)
        a.idleYaw = (a.moveYaw or b.ang) + AI.rnd(-1, 1)
    end
    a.look = a.idleYaw
end

-- ---------- reacting to what was heard -------------------------------------------------------------------------------------
-- ---------- being hit -------------------------------------------------------------------------------------------------------
-- (damage.lua hurt): somebody he has not seen shot him. He turns to where it came from, and most do not stand still for the next one
function AI.hurt(b, from)
    local a = b.ai
    if not (a and from and from ~= b and from.alive and hostile(from, b) and isBotAuthority()) then return end
    local yaw = atan2(from.y - b.y, from.x - b.x)
    b.hear = { x = from.x, y = from.y, z = from.jumpZ, t = clock, d = AI.d2(b.x, b.y, from.x, from.y), kind = 'hit' }
    a.alertUntil = clock + 5
    if a.vis then return end
    a.faceHit = { yaw = yaw, t = clock + 0.9 }
    if AI.chance(0.35 + 0.55 * b.skill) then
        a.dodgeUntil, a.dodgeDir, a.dodgeFrom = clock + AI.rnd(0.35, 0.8), AI.chance(0.5) and 1 or -1, { x = from.x, y = from.y }
    end
end

function AI.consider(b)
    local a, h = b.ai, b.hear
    if not h or h.t <= (a.hearSeen or 0) then return end
    a.hearSeen = h.t
    local t = a.task
    local critical = t and (t.kind == 'plant' or t.kind == 'defuse' or t.kind == 'lead' or t.kind == 'hostage' or t.kind == 'vip' or t.esc)
    local holding = t and (t.kind == 'hold' or t.kind == 'wait' or t.kind == 'follow' or t.kind == 'escort'
        or t.kind == 'route' and t.nxt and t.nxt.kind == 'hold')           -- (on the way to his post)
    if h.kind ~= 'radio' then a.alertUntil = clock + 3 end
    if h.kind == 'hit' and not critical then                     -- shot by somebody out of sight: the brave go for him, the others hold the angle
        if b.hp > 35 and AI.chance(0.25 + 0.6 * b.aggr) and not holding then a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 7, chase = true }
        elseif b.hp > 35 and holding and b.aggr > 0.5 and AI.chance(0.4) then a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 5 } end
        return
    end
    if h.kind ~= 'radio' and h.kind ~= 'defuse' and CH then CH.heardNoise(b) end
    if h.kind == 'defuse' and b.team == 0 and not critical then                          -- someone is defusing: stop them
        if b.hp > 40 and AI.chance(0.5 + 0.4 * b.aggr) then a.inv = { x = bomb.x, y = bomb.y, z = bomb.z, t = clock, dur = 12 } end
        return
    end
    if critical and (h.d > 450 or t.kind == 'vip' or t.esc) then return end
    if holding then
        if h.kind ~= 'radio' and h.d < 520 and b.aggr > 0.55 and AI.chance(0.4) then a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 6 } end
        if h.kind ~= 'radio' then a.look = atan2(h.y - b.y, h.x - b.x) end
        return
    end
    if h.d < 900 + b.aggr * 700 and AI.chance(0.3 + b.aggr * 0.5) then
        a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 7 }
    end
end

-- ---------- combat ---------------------------------------------------------------------------------------------------------
-- a bot's own ammo: b.mags[gun] is what is loaded, b.spare[calibre] what he carries; b.clip / b.reserve are those of the gun in his hands
local function calibre(w) return w.ammo or w.bullet or w.key end
function AI.spare(b, id)                                    -- (where nobody pays for ammo there is always enough)
    if CFG.buyAmmo and b.spare then return b.spare[calibre(weapons[id])] or 0 end
    return weapons[id].reserve or 0
end
function AI.addSpare(b, id, n)
    b.spare = b.spare or {}
    local w = weapons[id]
    local c = calibre(w)
    b.spare[c] = max(b.spare[c] or 0, min(w.reserve or 0, (b.spare[c] or 0) + n))
end
function AI.load(b)                                         -- the numbers of the gun he holds now
    b.clip, b.reserve = b.mags and b.mags[b.weapon] or weapons[b.weapon].mag or 0, AI.spare(b, b.weapon)
end
function AI.setClip(b, n)
    b.mags = b.mags or {}
    b.clip, b.mags[b.weapon] = n, n
end
function AI.hasRounds(b, id) return id and ((b.mags and b.mags[id] or weapons[id].mag or 0) > 0 or AI.spare(b, id) > 0) end
function AI.hold(b, id)
    if b.weapon == id then return end
    b.ai.botBurstLeft, b.ai.botBurstNext = 0, nil
    b.zoom, b.ai.scoped = 0, false
    b.weapon, b.reloadUntil = id, clock + 0.35
    AI.load(b)
end
function AI.bestGun(b)                                      -- the primary, else the pistol: whatever still has a round for it; else the knife
    for slot = 1, 2 do
        local id = botHasSlot(b, slot)
        if AI.hasRounds(b, id) then return id end
    end
    return W_KNIFE
end
function AI.reload(b, factor)                               -- false: nothing left to load
    local w = weapons[b.weapon]
    local n = min((w.mag or 0) - b.clip, AI.spare(b, b.weapon))
    if n <= 0 or w.kind then return false end
    b.reloadUntil, b.reloadStarted = clock + botReloadDuration(w, w.mag - n) * (factor or 1), clock
    if CFG.buyAmmo and b.spare then b.spare[calibre(w)] = b.spare[calibre(w)] - n end
    AI.setClip(b, b.clip + n)
    b.reserve = AI.spare(b, b.weapon)
    return true
end

function AI.mateInWay(b, dist)                              -- a teammate between the muzzle and the target
    local fx, fy = cos(b.ang), sin(b.ang)
    for _, m in ipairs(order) do
        if m ~= b and m.alive and allied(m, b) and abs(m.jumpZ - b.jumpZ) < 50 then
            local dx, dy = m.x - b.x, m.y - b.y
            local along = dx * fx + dy * fy
            if along > 0 and along < dist and abs(dx * fy - dy * fx) < 18 then return true end
        end
    end
    return false
end

-- a gun on the floor that is worth the walk: any that has rounds when ours is out of them, else a much better one close by
function AI.wantGun(b)
    local a, t = b.ai, b.ai.task
    if clock < (a.gunT or 0) or t and (t.kind == 'plant' or t.kind == 'defuse' or t.kind == 'lead') or flagOn(b, FLAG.vip) then return end
    a.gunT = clock + 1
    local have = botHasSlot(b, 1)
    local worth = AI.hasRounds(b, have) and weapons[have].price or 0
    local reach, best = worth > 0 and 500 or AI.hasRounds(b, botHasSlot(b, 2)) and 900 or 1600, nil
    for _, d in ipairs(droppedWeapons) do
        local w = weapons[d.weapon]
        local dist = AI.d2(d.x, d.y, b.x, b.y)
        if d.ground and w.slot == 1 and d.clip + d.spare >= w.mag * 0.5 and w.price > worth + 900 and abs(d.z - b.jumpZ) < 160 and dist < reach
            and (w.sp ~= 'sniper' or worth == 0 or b.botBuyStyle == 'marksman') and (d.skip or {})[b.sid] ~= true then
            best, reach = d, dist
        end
    end
    if best then a.gun = { d = best, t = clock } end
end
function AI.fetchGun(b, dt)                                 -- true while he is on his way to it
    local a = b.ai
    local g = a.gun
    local d = g.d
    local there = false
    for _, o in ipairs(droppedWeapons) do there = there or o == d end
    if not there or clock - g.t > 8 then
        d.skip = d.skip or {}
        d.skip[b.sid], a.gun = true, nil
        return false
    end
    local have = botHasSlot(b, 1)
    if have and AI.d2(d.x, d.y, b.x, b.y) < 60 then
        AI.hold(b, have)
        dropCurrentWeapon(b, false)
    end
    AI.moveTo(b, d.x, d.y, d.z, 1, dt, 8)
    return true
end

function AI.fight(b, e, dist, dt)
    local a = b.ai
    local w = gunOf(b, b.weapon)
    local sk = b.skill
    if a.accuracyWeapon ~= b.weapon then
        a.accuracyWeapon, a.weaponShots, a.lastFire, a.decayAt = b.weapon, 0, 0, 0
        a.accuracy = w.accuracy or 0.2
    end
    if w.sp == 'rifle' and (a.weaponShots or 0) > 0 and clock > (a.decayAt or 0) then
        a.weaponShots = max(0, a.weaponShots - 1)
        a.decayAt = clock + 0.0225
        if a.weaponShots == 0 then a.accuracy = w.accuracy or 0.2 end
    end
    if not a.engaged then
        a.engaged = clock
        a.react = clock + (b.prof and b.prof.react + AI.rnd(0, 0.12) or 0.5 - 0.36 * sk + AI.rnd(0, 0.14)) * ((a.alertUntil or 0) > clock and 0.55 or 1)
        a.fmT, a.fmMode = 0, 'shoot'
        AI.radio(b, e)
    end
    a.lastSeen = { x = e.x, y = e.y, z = e.jumpZ, t = clock }
    a.lostAt = nil
    a.alertUntil = clock + 4
    local want = atan2(e.y - b.y, e.x - b.x)
    a.aimT = (a.aimT or 0) - dt
    if a.aimT <= 0 then
        a.aimT = AI.rnd(0.22, 0.55)
        local cone = 0.085 * (1 - sk) + 0.012
        a.aimErr = getRandomFloat(-1, 1) * cone * (1 + dist / 1400)
        a.headAim = AI.chance(0.12 + 0.38 * sk)
    end
    local eyeZ = b.jumpZ + (b.duck and EYE_DUCK or EYE_STAND)
    local aimZ = e.jumpZ + (e.duck and 30 or 42) + (a.headAim and 8 or -3)
    local shielded = flagOn(e, FLAG.shield) and cos(want - e.ang) < -0.5        -- a shield faces us: shoot at the feet, walk around it
    if shielded then aimZ = e.jumpZ + 6 end
    b.pitch = atan((aimZ - eyeZ) / max(dist, 1))
    a.aimPitch = true
    a.look = want + (a.aimErr or 0)
    a.lookRate = 3.5 + 8.5 * sk + (clock < (a.react or 0) and 0 or 1)

    -- A burst is three separate rounds with the weapon's actual inter-shot delay.
    if (a.botBurstLeft or 0) > 0 then
        if clock >= (a.botBurstNext or math.huge) and b.clip > 0 and b.reloadUntil <= clock then
            AI.setClip(b, b.clip - 1)
            b.shotAt, a.lastFire = clock, clock
            if w.sp == 'rifle' and w.acc then
                a.weaponShots = (a.weaponShots or 0) + 1
                a.accuracy = min(w.acc[4], a.weaponShots ^ w.acc[1] / w.acc[2] + w.acc[3])
                a.decayAt = clock + 0.4
            end
            fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, b.pitch or 0,
                a.botBurstSpread or 0.04, getRandomInt(1, 99999), a.botBurstDamage)
            playShot(b, b.weapon)
            a.botBurstLeft = a.botBurstLeft - 1
            if a.botBurstLeft > 0 then
                a.botBurstNext = clock + (w.burstGap or 0.1)
                b.fireT = w.burstGap or 0.1
            else
                a.botBurstNext, a.botBurstDamage, a.botBurstSpread = nil, nil, nil
                b.fireT = max(0.08, (w.burstCooldown or 0.5) - 2 * (w.burstGap or 0.1))
            end
        end
        return
    end

    -- hurt and outgunned: fall back to cover
    local vip = a.task and a.task.kind == 'vip'              -- (he leaves the fighting to his bodyguards)
    if (vip or b.hp < 32 and AI.chance(0.5 + 0.4 * (1 - b.aggr))) and not a.noRetreat and dist > 160 and (a.retreatT or -99) < clock - (vip and 3 or 6) then
        local cx, cy, cz = BSP.coverSpot(b.x, b.y, b.jumpZ, e.x, e.y, e.jumpZ, 650)
        if cx then a.retreat = { x = cx, y = cy, z = cz, t = clock, dur = AI.rnd(4, 8) } end
        a.retreatT = clock
    end

    local t = a.task
    local holder = t and (t.kind == 'hold' or t.kind == 'wait' or t.kind == 'plant') and b.aggr < 0.85
    local still = false
    a.scoped, b.zoom = false, 0
    a.fmT = (a.fmT or 0) - dt
    local moving = false
    if w.kind == 'knife' or w.sp == 'shotgun' then
        if dist > (w.kind == 'knife' and 42 or 260) then
            local dx, dy, jump, duck = BSP.steer(b, e.x, e.y, e.jumpZ, clock)
            if dx ~= 0 or dy ~= 0 then b.wx, b.wy, b.wspeed, b.wjump, b.wduck = dx, dy, w.speed, jump, false moving = true end
        end
    elseif a.retreat and clock - a.retreat.t < a.retreat.dur then
        AI.moveTo(b, a.retreat.x, a.retreat.y, a.retreat.z, 1, dt, 40)
        moving = true
    elseif w.sp == 'sniper' then
        still = true
        a.scoped = w.scope and dist > 300 and sk > 0.40 or false
        b.zoom = a.scoped and (dist > 1500 and #(w.zooms or ZOOM) or 1) or 0
        b.wduck = dist > 900 and AI.chance(0.002) or false
    elseif w.scope and dist > 850 and sk > 0.55 then
        -- Scoped AUG/SG552 users settle at range instead of strafing through their shots.
        still, a.scoped = true, true
        b.zoom = dist > 1500 and #(w.zooms or ZOOM) or 1
        b.wduck = dist > 1100 and AI.chance(0.004) or false
    else
        if a.fmT <= 0 then
            if a.fmMode == 'shoot' then
                a.fmMode, a.fmT, a.strafe = 'strafe', AI.rnd(0.25, 0.7) * (1.15 - 0.5 * sk), (getRandomInt(0, 1) * 2 - 1)
            else
                a.fmMode, a.fmT = 'shoot', AI.rnd(0.35, 0.9) * (0.7 + 0.8 * sk)
                if holder and dist > 600 and AI.chance(0.4) then b.wduck = true end
                a.crouchShot = not holder and dist > 450 and w.sp ~= 'shotgun' and AI.chance(0.15 + 0.3 * sk)       -- (a crouching shot is the steadier one)
            end
        end
        if a.fmMode == 'strafe' then
            local px, py = cos(want + 1.5708) * a.strafe, sin(want + 1.5708) * a.strafe
            local fwd = 0
            if not holder and dist > 500 and (b.aggr > 0.55 or b.hp > 70) or shielded and dist > 200 then fwd = 0.5 elseif dist < 160 then fwd = -0.5 end
            local mx, my = px + cos(want) * fwd, py + sin(want) * fwd
            local len = sqrt(mx * mx + my * my)
            b.wx, b.wy, b.wspeed, b.wjump, b.wduck = mx / len, my / len, w.speed * 0.9, dist < 450 and sk < 0.6 and AI.chance(0.012), false
            moving = true
        else
            still = true
            if dist > 750 and holder or a.crouchShot then b.wduck = true end
        end
    end
    -- the pistol when the magazine runs dry up close
    if b.clip <= 0 and w.slot == 1 and b.reloadUntil <= clock and (sk > 0.5 or AI.spare(b, b.weapon) <= 0) then
        local id = botHasSlot(b, 2)
        if AI.hasRounds(b, id) then AI.hold(b, id) return end
    end

    -- fire
    if clock < (a.react or 0) or b.fireT > 0 or b.reloadUntil > clock then return end
    if moving and sk > 0.5 and w.sp ~= 'pistol' and a.fmMode == 'strafe' and w.kind ~= 'knife' then return end      -- counter-strafe first
    local tol = atan((w.sp == 'sniper' and 13 or 26) / max(dist, 1)) + 0.03 + (1 - sk) * 0.03
    if abs(angDiff(b.ang, want)) > tol then return end
    if w.kind == 'knife' then
        if dist <= w.range + (w.fat or 0) then
            local backstab = cos(e.ang - want) > 0.8
            local stab = dist <= weapons[W_STAB].range + (w.fat or 0) and (backstab or getRandomFloat(0, 1) < 0.333)
            local knifeId = stab and W_STAB or W_KNIFE
            local knife = weapons[knifeId]
            b.shotAt = clock
            a.slashAlt = not a.slashAlt
            local sound = knife.sound
            if knifeId == W_KNIFE then sound = a.slashAlt and 'cstrike/weapons/knife_slash1' or 'cstrike/weapons/knife_slash2' end
            b.fireT = fireShot(b.sid, b.team, knifeId, b.x, b.y, eyeZ, b.ang, b.pitch or 0, 0, getRandomInt(1, 99999)) and knife.cycleHit or knife.cycle
            playAt(sound, b.x, b.y, 1500)
        end
        return
    end
    if b.clip <= 0 then
        if not AI.reload(b, 1.15 - 0.3 * sk) then AI.hold(b, AI.bestGun(b)) end
        return
    end

    if AI.mateInWay(b, dist) then                               -- not through a friend: step aside first
        if a.fmMode == 'shoot' then a.fmT = 0 end
        b.fireT = 0.1
        return
    end

    -- the same accuracy rules as the player's own shots
    local speed = sqrt((b.vx or 0) * (b.vx or 0) + (b.vy or 0) * (b.vy or 0))
    local useBurst = w.burst and sk >= 0.58 and dist > (w.sp == 'pistol' and 420 or 650) and b.clip >= 2
    local since = a.lastFire > 0 and clock - a.lastFire or nil
    a.accuracy = a.accuracy or w.accuracy or 0.2
    if w.sp == 'rifle' and w.acc then
        a.weaponShots = (a.weaponShots or 0) + 1
        a.accuracy = min(w.acc[4], a.weaponShots ^ w.acc[1] / w.acc[2] + w.acc[3])
        a.decayAt = clock + 0.4
    end
    local spread = weaponSpread(w, a.accuracy, not b.onGround, speed, b.duck, a.scoped, useBurst)
    if w.sp == 'pistol' or w.semi then a.accuracy = shotAccuracy(w, a.accuracy, since) end
    a.lastFire = clock
    spread = spread * (1.75 - 0.95 * sk)
    if moving then spread = spread * (1.6 + 0.9 * (1 - sk)) end
    if a.shotsInBurst == 0 or a.shotsInBurst == nil then spread = spread * 0.7 end

    local shotDamage = useBurst and w.burstDamage or nil
    AI.setClip(b, b.clip - 1)
    b.shotAt = clock
    fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, b.pitch, spread, getRandomInt(1, 99999), shotDamage)
    playShot(b, b.weapon)
    a.shotsInBurst = (a.shotsInBurst or 0) + 1

    if useBurst then
        a.botBurstLeft = min(2, b.clip)
        a.botBurstNext = clock + (w.burstGap or 0.1)
        a.botBurstSpread, a.botBurstDamage = max(spread, w.burstSpread or 0), nil
        b.fireT = w.burstGap or 0.1
    elseif w.dual then
        a.dualSide = not a.dualSide
        b.fireT = a.dualSide and (w.cycleLeft or w.cycle) or (w.cycleRight or w.cycle)
    elseif w.sp == 'sniper' then
        b.fireT = (a.scoped and (w.scopedCycle or w.cycle) or w.cycle) + 0.25
        a.shotsInBurst = 0
    elseif w.sp == 'pistol' then
        b.fireT = (a.scoped and (w.scopedCycle or w.cycle) or w.cycle) +
            (sk > 0.75 and 0 or AI.rnd(0.15, 0.4))
    elseif w.sp == 'shotgun' or not w.auto then
        b.fireT = w.cycle + AI.rnd(0.06, 0.28) * (1.25 - sk)
    else
        if not a.burstLeft or a.burstLeft <= 0 then
            a.burstLeft = dist < 260 and getRandomInt(9, 18) or (dist < 650 and getRandomInt(3, 7) or getRandomInt(1, 3))
            a.shotsInBurst = 0
        end
        a.burstLeft = a.burstLeft - 1
        local cycle = a.scoped and (w.scopedCycle or w.cycle) or w.cycle
        if a.burstLeft > 0 then
            b.fireT = cycle
        elseif sk < 0.5 or dist < 400 or w.key == 'm249' then
            b.fireT = cycle
        elseif dist > 800 then
            b.fireT = cycle + AI.rnd(0.3, 0.7)
        else
            b.fireT = cycle + AI.rnd(0.15, 0.5)
        end
    end
end

-- ---------- no enemy in sight ----------------------------------------------------------------------------------------------
-- ---------- doors and keypads ------------------------------------------------------------------------------------------------
-- A door that something else works (a button, a keypad: a trigger volume on the wall beside it) is no use to a bot that only walks at it. So when a closed
-- one is ahead he goes to what opens it: touches the volume, or presses E on the button (or on the door, if it is use-only), and then goes on.
local function opensNames(D, goal)                               -- the names that, fired, end in the door's name (through relays)
    local set = { [goal] = true }
    for _ = 1, 3 do
        for name, rows in pairs(D.acts or {}) do
            if not set[name] then
                for _, r in ipairs(rows) do if r[1] == 'relay' and set[r[4]] then set[name] = true break end end
            end
        end
    end
    return set
end

function AI.findOpener(b)
    local D = BSP and BSP.doors
    local a = b.ai
    if not (D and D.list and D.box and #D.list > 0) then return end
    local fx, fy = cos(a.moveYaw or b.ang), sin(a.moveYaw or b.ang)
    a.doorBad = a.doorBad or {}
    for _, d in ipairs(D.list) do
        if d.kind ~= 2 and d.state == 0 and d.p < 0.05 and not d.passable and not d.vertical and (d.name ~= '-' or d.useOnly)
            and (a.doorBad[d.id] or 0) < clock then
            local x0, y0, z0, x1, y1, z1 = D.box(d)
            if d.kind == 1 then x0, y0, x1, y1 = d.px - d.radius, d.py - d.radius, d.px + d.radius, d.py + d.radius end
            if b.jumpZ + 72 > z0 and b.jumpZ < z1 then
                local dx, dy = max(x0 - b.x, 0, b.x - x1), max(y0 - b.y, 0, b.y - y1)
                local dist = sqrt(dx * dx + dy * dy)
                local cx, cy = (x0 + x1) / 2 - b.x, (y0 + y1) / 2 - b.y
                local len = max(sqrt(cx * cx + cy * cy), 1)
                if dist < 90 and (cx * fx + cy * fy) / len > 0.15 then
                    local best, bd
                    local names = d.name ~= '-' and opensNames(D, d.name) or {}
                    for _, bt in ipairs(D.buttons) do
                        if names[bt.target] and not bt.fired and bt.cd <= 0 then
                            local e = AI.d2(b.x, b.y, (bt.x0 + bt.x1) / 2, (bt.y0 + bt.y1) / 2)
                            if not bd or e < bd then best, bd = bt, e end
                        end
                    end
                    if best then return { door = d, btn = best, t0 = clock } end
                    if d.useOnly then return { door = d, t0 = clock, cx = (x0 + x1) / 2, cy = (y0 + y1) / 2 } end
                    a.doorBad[d.id] = clock + 12                 -- nothing a bot can work: leave it to the stuck code
                end
            end
        end
    end
end

-- Where to stand for something that sits in a wall (a keypad is a thin volume on it): the floor next to it, and from there as far as the wall lets him go. The
-- centre of the volume itself is inside the wall, where the map has no floor to walk to.
function AI.reachSpot(b, cx, cy)
    local f = b.jumpZ
    local best, bd
    for _, r in ipairs({ 24, 40, 56, 80 }) do
        for k = 0, 11 do
            local px, py = cx + cos(k * 0.5236) * r, cy + sin(k * 0.5236) * r
            local tr = BSP.trace(1, px, py, f + 36, px, py, f + 36)
            local area = not (tr.startsolid or tr.allsolid) and BSP.areaAt(px, py, f)
            if area and abs(area.cz - f) < 60 then
                local ok = BSP.trace(1, px, py, f + 36, cx, cy, f + 36)                  -- (and nothing else in between)
                local d = AI.d2(px, py, cx, cy) + (ok.fraction < 1 and 0 or 100)
                if not bd or d < bd then best, bd = { px, py }, d end
            end
        end
        if best then break end
    end
    if not best then return cx, cy end
    local tr = BSP.trace(1, best[1], best[2], f + 36, cx, cy, f + 36)
    return tr.x, tr.y
end

-- true while he is busy with a door (he walks there himself)
function AI.opening(b, dt)
    local a = b.ai
    if not a.opener then
        if clock - (a.walkT or -9) < 0.3 and clock >= (a.doorScan or 0) then
            a.doorScan = clock + 0.25
            a.opener = AI.findOpener(b)
        end
        if not a.opener then return false end
    end
    local o = a.opener
    local d, bt = o.door, o.btn
    if d.state ~= 0 or d.p > 0.05 or clock - o.t0 > 14 or (bt and (bt.fired or bt.cd > 0)) then
        if d.state == 0 and d.p <= 0.05 then a.doorBad = a.doorBad or {} a.doorBad[d.id] = clock + 20 end      -- (did not work)
        a.opener = nil
        return false
    end
    local cx, cy, z0, z1
    if bt then cx, cy, z0, z1 = (bt.x0 + bt.x1) / 2, (bt.y0 + bt.y1) / 2, bt.z0, bt.z1 else cx, cy, z0, z1 = o.cx, o.cy, d.rz0, d.rz1 end
    local tz = b.jumpZ                                           -- (the floor he stands on: a trigger volume starts higher up, which is no place on the map)
    a.sT, a.stuck = 0, 0
    if b.nav then b.nav.check = clock end
    local touch = bt and bt.touch
    if not o.spot then o.spot = { AI.reachSpot(b, cx, cy) } end
    local dist = AI.d2(b.x, b.y, cx, cy)
    if touch or dist > 52 then
        local sx, sy = o.spot[1], o.spot[2]
        if AI.moveTo(b, sx, sy, tz, 1, dt, 5) and touch then       -- (there, and it did not go off: push at the wall a little more, then give up on it)
            o.stuckAt = o.stuckAt or clock
            local yaw = atan2(cy - b.y, cx - b.x)
            b.wx, b.wy, b.wspeed = cos(yaw), sin(yaw), 60
            if clock - o.stuckAt > 2 then a.opener, a.doorBad[d.id] = nil, clock + 20 end
        end
        return true
    end
    -- close enough to press E: look at it first
    local want = atan2(cy - b.y, cx - b.x)
    a.look, a.lookRate = want, 10
    b.wspeed = 0
    if abs(angDiff(b.ang, want)) < 0.35 and BSP.use then
        local kind, id = BSP.use(b.x, b.y, b.jumpZ + EYE_STAND, b.ang, b)
        if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. b.sid) else a.opener = nil a.doorBad[d.id] = clock + 20 end
    end
    return true
end

function AI.noEnemy(b, dt)
    local a = b.ai
    a.botBurstLeft, a.botBurstNext, a.botBurstDamage, a.botBurstSpread = 0, nil, nil, nil
    a.scoped, b.zoom = false, 0
    local w = weapons[b.weapon]
    if w.sp == 'rifle' and (a.weaponShots or 0) > 0 and clock > (a.decayAt or 0) then
        a.weaponShots = max(0, a.weaponShots - 1)
        a.decayAt = clock + 0.0225
        if a.weaponShots == 0 then a.accuracy = w.accuracy or 0.2 end
    end
    if a.engaged then                                            -- just lost sight of an enemy
        a.engaged, a.shotsInBurst, a.burstLeft = nil, 0, 0
        a.lostAt = clock
        local t = a.task                                         -- (the one holding a spot has been seen there: most move to another)
        if t and t.kind == 'hold' and not t.noMove and AI.chance(0.25 + 0.5 * b.skill) and b.hp > 20 then
            local s = AI.pickSpot(t.home and t.home.x or b.x, t.home and t.home.y or b.y, t.home and t.home.z or b.jumpZ,
                t.home and t.home.rmin or 90, t.home and t.home.rmax or 420, {}, 100)
            if s and s.dist ~= 0 then t.x, t.y, t.z, t.face, t.alt, t.arrived, t.lookT, t.peek, t.back = s.x, s.y, s.z, s.face, s.alt, nil, nil, nil, nil end
        end
    end
    if b.reloadUntil <= clock and clock - (a.lostAt or -99) > 2 and clock >= (a.bestT or 0) then      -- back to the best gun that has rounds
        a.bestT = clock + 0.5
        AI.hold(b, AI.bestGun(b))
        w = weapons[b.weapon]
    end
    if b.clip < w.mag * 0.6 and b.reloadUntil <= clock and clock - (a.lostAt or -99) > 3.0 and not a.vis
        and not (w.key == 'awp' and b.clip > 0) then
        AI.reload(b)                                                                   -- tactical reload behind cover
    end
    -- retreat to cover
    local r = a.retreat
    if r then
        if clock - r.t < r.dur then
            if AI.moveTo(b, r.x, r.y, r.z, 1, dt, 40) then
                b.wduck = true
                a.look = (a.lastSeen and atan2(a.lastSeen.y - b.y, a.lastSeen.x - b.x)) or b.ang
            end
            return
        end
        a.retreat = nil
    end
    AI.wantGun(b)
    if a.gun and AI.fetchGun(b, dt) then return end
    -- the enemy just ducked out of sight: campers hold the angle, the aggressive ones follow
    local lost = a.lastSeen
    if lost and clock - lost.t < 3.2 and not a.inv then
        local t = a.task
        if t and (t.kind == 'hold' or t.kind == 'wait') and b.aggr < 0.7 then
            a.look = atan2(lost.y - b.y, lost.x - b.x)
            return
        end
        if b.aggr > 0.45 and b.hp > 45 and not (t and (t.kind == 'plant' or t.kind == 'lead' or t.kind == 'defuse' or t.kind == 'follow' or t.kind == 'escort' or t.kind == 'vip' or t.esc)) then
            a.inv = { x = lost.x, y = lost.y, z = lost.z, t = clock, dur = 6, chase = true }
        end
        a.lastSeen = nil
    end
    -- investigating a noise or a last known position
    local inv = a.inv
    if inv then
        if clock - inv.t > inv.dur then a.inv = nil
        elseif AI.moveTo(b, inv.x, inv.y, inv.z, (b.hear and clock - b.hear.t < 4) and 0.55 or 0.8, dt, 90) then
            inv.arrived = inv.arrived or clock
            if inv.chase and not inv.said then inv.said = true if CH then CH.lostEnemy(b) end end
            a.look = (a.moveYaw or b.ang) + math.sin(clock * 1.7) * 1.1
            if clock - inv.arrived > 1.8 then a.inv = nil end
        end
        if a.inv then return end
    end
    if clock < (a.dodgeUntil or 0) and a.dodgeFrom then          -- just hit: not an easy target for the next one
        local yaw = atan2(a.dodgeFrom.y - b.y, a.dodgeFrom.x - b.x) + 1.5708 * (a.dodgeDir or 1)
        b.wx, b.wy, b.wspeed, b.wjump, b.wduck = cos(yaw), sin(yaw), weapons[b.weapon].speed, false, false
        return
    end
    if AI.opening(b, dt) then return end
    AI.runTask(b, dt)
end

-- ---------- the per-bot update -----------------------------------------------------------------------------------------------
-- shoot or knife a breakable (glass, vent grate, crate) that blocks the way. The shot is an ordinary replicated one, so it
-- breaks for everybody.
function AI.breakAhead(b)
    local a = b.ai
    if not (BSP and BSP.blocker) or a.walkT ~= clock then a.brk = nil return end
    if a.brk and not BSP.breakableUp(a.brk.id) then a.brk = nil end
    a.brkScan = a.brkScan or clock + AI.rnd(0, 0.15)            -- (a dozen traces: not all bots in the same frame)
    if not a.brk and clock >= a.brkScan then
        a.brkScan = clock + 0.15
        local n = b.nav
        local nxt = n and n.path and n.path[n.at + 1]
        local id, x, y, z = BSP.blocker(b.x, b.y, b.jumpZ, cos(a.moveYaw), sin(a.moveYaw), nxt and nxt.cz < b.jumpZ - 40)
        if id and not (a.badBrk and a.badBrk.id == id and clock < a.badBrk.untilT) then a.brk = { id = id, x = x, y = y, z = z, t0 = clock } end
    end
    local k = a.brk
    if not k then return end
    if clock - k.t0 > 4 then                                    -- not breaking: give up on it for a while instead of shooting forever
        a.badBrk, a.brk = { id = k.id, untilT = clock + 30 }, nil
        return
    end
    local dist = AI.d2(b.x, b.y, k.x, k.y)
    if dist > 110 then a.brk = nil return end
    local w = weapons[b.weapon]
    local want = atan2(k.y - b.y, k.x - b.x)
    local eyeZ = b.jumpZ + (b.wduck and EYE_DUCK or EYE_STAND)
    local knife = w.kind == 'knife'
    if not knife and not w.mag then return end
    a.look, b.pitch = want, atan((k.z - eyeZ) / max(dist, 1))
    a.sT, a.stuck = 0, 0                                        -- waiting for it to break is not being stuck
    if b.nav then b.nav.check = clock end
    if dist < (knife and 36 or 56) then b.wspeed, b.wjump = 0, false end
    if b.fireT > 0 or b.reloadUntil > clock or abs(angDiff(b.ang, want)) > 0.35 then return end
    if knife then
        if dist > w.range * 0.9 then return end
    elseif b.clip <= 0 then
        if not AI.reload(b) then AI.hold(b, W_KNIFE) end
        return
    else
        AI.setClip(b, b.clip - 1)
    end
    b.shotAt, b.fireT = clock, w.cycle + 0.05
    fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, want, b.pitch, 0, getRandomInt(1, 99999))
    if not knife then playShot(b, b.weapon) end
end

local scansAt, scans
function AI.update(b, dt)
    if not b.alive or game.phase ~= PH_LIVE then return end
    AI.init(b)
    b.ai = b.ai or {}
    local a = b.ai
    if b.lateJoin then                                          -- added with /bot_add while the round runs: no plan, so go and look for the enemy
        b.lateJoin = nil
        AI.loose(b)
        local tm = AI.team[b.team]
        if tm then
            local known = false
            for _, o in ipairs(tm.bots) do known = known or o == b end
            if not known then tm.bots[#tm.bots + 1] = b end
        end
    end
    a.look = nil
    a.scanT = (a.scanT or 0) - dt
    if scansAt ~= clock then scansAt, scans = clock, 1 + floor(#order * dt / 0.09) end      -- (a row of traces each: enough for everybody, not all in one frame)
    if a.scanT <= 0 and scans > 0 then scans, a.scanT = scans - 1, AI.rnd(0.09, 0.16) a.vis, a.visD = AI.scan(b) end
    if a.vis and not a.vis.alive then a.vis = nil end
    b.fireT = b.fireT - dt
    if b.hear then AI.consider(b) end
    if a.pend then AI.aimNade(b) end
    if b.blind and b.blind > clock then                         -- flashed: some shoot blindly, those who were seen back off to cover
        local w, l = weapons[b.weapon], a.lastSeen
        if a.blindFor ~= b.blind then
            a.blindFor = b.blind
            local seen = l and clock - l.t < 2.5
            a.blindFire = seen or AI.chance(0.1 + 0.15 * b.aggr)
            local cx, cy, cz
            if seen and AI.chance(0.75) then cx, cy, cz = BSP.coverSpot(b.x, b.y, b.jumpZ, l.x, l.y, l.z, 400) end
            a.blindTo = cx and { cx, cy, cz }
        end
        local to = a.blindTo
        if not to or AI.moveTo(b, to[1], to[2], to[3], 0.8, dt, 40) then b.wduck, a.blindTo = true, nil end
        a.look = l and atan2(l.y - b.y, l.x - b.x) or b.ang
        if a.blindFire and b.fireT <= 0 and b.clip > 0 and b.reloadUntil <= clock and not w.kind and not AI.mateInWay(b, 1500) then
            AI.setClip(b, b.clip - 1)
            b.shotAt, b.fireT = clock, w.cycle + 0.1
            fireShot(b.sid, b.team, b.weapon, b.x, b.y, b.jumpZ + (b.duck and EYE_DUCK or EYE_STAND), b.ang, 0, 0.15, getRandomInt(1, 99999))
            playAt(w.sound, b.x, b.y, 2400)
        end
        AI.applyLook(b, dt)
        return
    end
    a.uT = (a.uT or 0) + dt                                     -- walking but going nowhere: press E on a button / use-only door
    if BSP and BSP.use and a.uT >= 0.6 then
        a.uT = 0
        if (b.wx ~= 0 or b.wy ~= 0) and a.ux and AI.d2(b.x, b.y, a.ux, a.uy) < 36 then
            local kind, id = BSP.use(b.x, b.y, b.jumpZ + EYE_STAND, atan2(b.wy, b.wx), b)
            if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. b.sid) end
        end
        a.ux, a.uy = b.x, b.y
    end
    a.sT = (a.sT or 0) + dt                                     -- stuck? first avoid the area, then give the step up
    if a.sT >= 2.5 then
        a.sT = 0
        if a.moveReq and a.sx and AI.d2(b.x, b.y, a.sx, a.sy) < 30 and not a.vis then a.stuck = (a.stuck or 0) + 1 else a.stuck = 0 end
        a.sx, a.sy, a.moveReq = b.x, b.y, false
        if a.stuck == 2 then BSP.markBad(b)
        elseif a.stuck >= 4 then
            a.stuck = 0
            BSP.markBad(b)
            local t = a.task
            if t and t.kind == 'route' then t.i = t.i + 1
            elseif t and t.kind ~= 'defuse' and t.kind ~= 'lead' and t.kind ~= 'hostage' and t.kind ~= 'vip' and t.kind ~= 'escort' then AI.finish(b) end   -- (those are not to be given up)
            a.inv = nil
        end
    end
    local e = a.vis
    local keepDefusing = a.task and a.task.kind == 'defuse' and AI.bombLeft() < defuseTime(b) + 1.5 and AI.d2(b.x, b.y, bomb.x, bomb.y) < 60
    if e and not keepDefusing then
        b.botPlant, b.botDefuse = 0, 0
        AI.fight(b, e, a.visD, dt)
        AI.nadeAtEnemy(b, e, a.visD)
    else
        AI.noEnemy(b, dt)
        AI.nadeAtMemory(b)
        AI.breakAhead(b)
    end
    AI.applyLook(b, dt)
end

-- HE grenades on known positions: an enemy that ducked out of sight, a defuser we can not see
function AI.nadeAtMemory(b)
    local a = b.ai
    if not AI.hasNade(b, W_HE) or a.vis then return end
    local l = a.lastSeen or a.lost
    local target
    if l and clock - l.t < 4 and clock - l.t > 0.5 then target = l end
    if bomb.planted and not bomb.defused and b.team == 0 and b.hear and b.hear.kind == 'defuse' and clock - b.hear.t < 3 then target = bomb end
    if not target then return end
    local d = AI.d2(b.x, b.y, target.x, target.y)
    if d < 280 or d > 950 or not AI.chance(0.02 + 0.03 * b.skill) then return end
    AI.throw(b, W_HE, target.x, target.y, target.z or 0)
end

function AI.nadeAtEnemy(b, e, dist)                          -- a far, standing enemy: sometimes a grenade first
    if dist < 450 or dist > 900 or not AI.hasNade(b, W_HE) or not AI.chance(0.004 + 0.004 * b.skill) then return end
    AI.throw(b, W_HE, e.x, e.y, e.jumpZ)
end

-- ---------- team plans -------------------------------------------------------------------------------------------------------
function AI.avgMoney(team)
    local n, m = 0, 0
    for _, s in ipairs(order) do if s.team == team then n, m = n + 1, m + (s.money or 0) end end
    return n > 0 and m / n or 0
end

function AI.newRound()
    AI.team, AI.planned, AI.jobs = {}, false, {}                -- (also when somebody else runs the bots: the old plan is over)
    if not (isBotAuthority() and BSP) then return end
    BSP.clearBad()
    if game.fresh then AI.hist = {} end
    for team = 0, 1 do
        local list = {}
        for _, s in ipairs(order) do
            if s.isBot and s.team == team then
                AI.init(s)
                s.ai, s.hear, s.lateJoin = {}, nil, nil
                list[#list + 1] = s
            end
        end
        AI.shuffle(list)
        AI.team[team] = { bots = list, born = clock, flags = {}, plan = 'none', region = {} }      -- (a team without bots gets no plan, but one may join later)
    end
    if game.mode == 'bomb' then AI.planBombT(AI.team[0]) AI.planBombCT(AI.team[1])
    elseif game.mode == 'hostage' then AI.planHostageT(AI.team[0]) AI.planHostageCT(AI.team[1])
    elseif game.mode == 'vip' and VIP and VIP.sid and VIP.goal() then
        local v = ships[VIP.sid]
        AI.planGuards(AI.team[1], v)
        AI.planBlock(AI.team[0], v.x, v.y, v.jumpZ, VIP.goal())
    elseif game.mode == 'escape' and ESC and ESC.goal() then
        AI.planEscape(AI.team[0])
        local x, y, z = BSP.spawn(0, 1)
        AI.planBlock(AI.team[1], x, y, z, ESC.goal())
    else AI.planElim(AI.team[0], 0) AI.planElim(AI.team[1], 1) end
    AI.later(nil, function() AI.planned = true if CH then CH.plans() end end)
end

function AI.assign(bots, x, y, z, rmin, rmax, spacing, fn)   -- fn(bot, spot, i): a place of his own around a point for each of them
    local used = {}
    for i, bot in ipairs(bots) do AI.later(bot, function(b)
        local s = AI.pickSpot(x, y, z, rmin, rmax, used, spacing)
        used[#used + 1] = s
        fn(b, s, i)
    end) end
end

function AI.head(bots, x, y, z)                              -- straight to the goal until the real plan is worked out (matters without freeze time)
    for _, b in ipairs(bots) do AI.setTask(b, { kind = 'goto', x = x, y = y, z = z }) end
end

-- ----- Terrorists, bomb maps
function AI.planBombT(tm)
    local bots = tm.bots
    if #bots == 0 then return end
    local h = AI.hist
    local site = getRandomInt(0, 1) == 0 and 'A' or 'B'
    if h.tSite and h.tLost and AI.chance(0.6) then site = h.tSite == 'A' and 'B' or 'A' end
    local other = site == 'A' and 'B' or 'A'
    local poor = AI.avgMoney(0) < 2000
    local kinds = poor and { 'rush', 'rush', 'default', 'split' } or { 'rush', 'execute', 'execute', 'execute', 'split', 'default', 'default' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan, tm.site, tm.other = kind, site, other
    h.tSite, h.tLost = site, false
    tm.carrier = ships[bomb.carrier or '']
    if tm.carrier and not tm.carrier.isBot then tm.carrier = nil end
    local spots = BSP.siteSpots(site)
    tm.plant = spots[getRandomInt(1, #spots)]
    local otherGoal = { BSP.siteGoal(other) }
    AI.head(bots, tm.plant.x, tm.plant.y, tm.plant.z)
    local from = { x = bots[1].x, y = bots[1].y, jumpZ = bots[1].jumpZ }
    AI.routeFor(from, tm.plant.x, tm.plant.y, tm.plant.z, 3, function(_, r) tm.routes = r end)
    AI.routeFor(from, otherGoal[1], otherGoal[2], otherGoal[3], 2, function(_, r) tm.routesOther = r AI.rolesBombT(tm, otherGoal) end)
end

function AI.rolesBombT(tm, otherGoal)
    local bots, kind = tm.bots, tm.plan
    tm.execAt = AI.rnd(28, 52)                                  -- 'default': seconds of map control before going (also when there is no route)
    if #tm.routes == 0 then return end
    local free = {}                                             -- everybody except the bomb carrier can lurk or split off
    for _, b in ipairs(bots) do if b ~= tm.carrier then free[#free + 1] = b end end
    local lurker
    if #bots >= 4 and (kind == 'execute' or kind == 'default') and AI.chance(0.45) then lurker = free[#free] tm.lurker = lurker end
    local splitters = {}
    if kind == 'split' and #bots >= 3 then
        for i = #free, max(1, #free - 1), -1 do splitters[free[i]] = true end
    end
    local escorts = {}
    for i, b in ipairs(bots) do
        local route = tm.routes[((i - 1) % #tm.routes) + 1]
        if b == lurker or splitters[b] then
            local r = (tm.routesOther[((i - 1) % max(1, #tm.routesOther)) + 1]) or route
            local gx, gy, gz = otherGoal[1], otherGoal[2], otherGoal[3]
            if b == lurker then
                local si, sp = AI.stagePoint(r, AI.rnd(700, 1100))
                local wait = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(20, 40), cond = function() return tm.planted end, crouch = true }
                wait.nxt = { kind = 'goto', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, frac = 0.6 }
                AI.setTask(b, AI.routeTask(r, wait, { sneakRem = 900 }))
            else                                                -- the other site: rush it, plant there if the carrier did not
                AI.later(b, function()
                    local sp = AI.pickSpot(gx, gy, gz, 100, 650, {}, 100)
                    AI.setTask(b, AI.routeTask(r, AI.holdTask(sp, 9999, nil, {}), {}))
                end)
            end
        elseif b == tm.carrier then
            local plant = { kind = 'plant', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, face = AI.rnd(-3, 3) }
            if kind == 'rush' then AI.setTask(b, AI.routeTask(route, plant, {}))
            else
                local si, sp = AI.stagePoint(route, AI.rnd(650, 950))
                local wait = { kind = 'wait', tag = 'stage', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(12, 24), nxt = plant,
                    cond = function() return tm.released end }
                AI.setTask(b, AI.routeTask(route, wait, { sneakRem = 1200 }))
            end
        else
            escorts[#escorts + 1] = { b = b, route = route }
        end
    end
    -- escorts: take positions around the plant spot (they will cover the planter), after the execute or immediately
    local list = {}
    for _, e in ipairs(escorts) do list[#list + 1] = e.b end
    AI.assign(list, tm.plant.x, tm.plant.y, tm.plant.z, 140, 800, 150, function(_, spot, i)
        local e = escorts[i]
        local home = { x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, rmin = 140, rmax = 800, dur = AI.rnd(20, 50) }
        local hold = AI.holdTask(spot, 9999, nil, { crouch = AI.chance(0.35) })
        if kind == 'rush' then
            AI.setTask(e.b, AI.routeTask(e.route, hold, {}))
        elseif kind == 'default' then
            -- map control first: hold on the way for a while, then everybody goes
            local si, sp = AI.stagePoint(e.route, AI.rnd(1300, 2200))
            local ctl = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = 80, crouch = AI.chance(0.4),
                cond = function() return AI.timeLeft() < CFG.round - tm.execAt or tm.released end, tag = 'control', nxt = hold }
            AI.setTask(e.b, AI.routeTask(e.route, ctl, { sneakRem = 1700 }))
        else
            local si, sp = AI.stagePoint(e.route, AI.rnd(650, 950))
            local wait = { kind = 'wait', tag = 'stage', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(12, 24), nxt = hold,
                cond = function() return tm.released end }
            AI.setTask(e.b, AI.routeTask(e.route, wait, { sneakRem = 1200 }))
        end
    end)
end

-- ----- Counter-Terrorists, bomb maps
function AI.planBombCT(tm)
    local bots = tm.bots
    if #bots == 0 then return end
    local patterns = { { 2, 2, 1 }, { 3, 1, 1 }, { 1, 3, 1 }, { 2, 2, 1 }, { 2, 1, 2 }, { 1, 2, 2 }, { 3, 2, 0 }, { 2, 3, 0 } }
    local pat = patterns[getRandomInt(1, #patterns)]
    tm.plan = string.format('%dA %dB %dmid', pat[1], pat[2], pat[3])
    local regions = {}
    for r, n in ipairs(pat) do for _ = 1, n do regions[#regions + 1] = r end end
    AI.shuffle(regions)
    while #regions < #bots do regions[#regions + 1] = getRandomInt(1, 2) end
    for i, b in ipairs(bots) do AI.head({ b }, BSP.siteGoal(regions[i] == 2 and 'B' or 'A')) end
    local tx, ty, tz = BSP.spawn(0, 1)
    AI.routeFor(bots[1], tx, ty, tz, 1, function(_, r) AI.postsBombCT(tm, regions, r[1]) end)
end

function AI.postsBombCT(tm, regions, mid)
    local bots = tm.bots
    local used = { A = {}, B = {}, M = {} }
    tm.region = {}
    for i, bot in ipairs(bots) do
        local b = bot
        local r = regions[i]
        local home
        if r == 3 and mid then
            local _, wp = AI.stagePoint(mid, mid.len * AI.rnd(0.42, 0.6))
            home = { x = wp[1], y = wp[2], z = wp[3], rmin = 200, rmax = 750, used = used.M, dur = AI.rnd(12, 30) }
            tm.region[b] = 'M'
        else
            local letter = r == 1 and 'A' or 'B'
            local gx, gy, gz = BSP.siteGoal(letter)
            local far = b.aggr > 0.7
            home = { x = gx, y = gy, z = gz, rmin = far and 600 or 180, rmax = far and 1250 or 800, used = used[letter], dur = AI.rnd(15, 45) }
            tm.region[b] = letter
        end
        AI.later(b, function()
            local s = AI.pickSpot(home.x, home.y, home.z, home.rmin, home.rmax, home.used, 150)
            home.used[#home.used + 1] = s
            AI.setTask(b, AI.holdTask(s, home.dur, home))
        end)
    end
end

-- ----- hostage maps
function AI.planHostageT(tm)
    local bots = tm.bots
    if #bots == 0 or #hosts == 0 then return end
    local kinds = { 'guard', 'guard', 'ambush', 'ambush', 'zone', 'hunt' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan = kind
    local gx, gy, gz = BSP.rescueGoal()
    if not gx then kind, tm.plan = 'guard', 'guard' end        -- a map without a rescue zone (cs_assault): there is nowhere to hold
    local used = {}
    for i, bot in ipairs(bots) do
        local h = hosts[((i - 1) % #hosts) + 1]
        AI.head({ bot }, h.sx, h.sy, h.sz)
        AI.later(bot, function(b)
        local role = 'guard'
        if kind == 'ambush' and i > ceil(#bots / 2) then role = 'zone'
        elseif kind == 'zone' and i > 1 then role = 'zone'
        elseif kind == 'hunt' and i == #bots then role = 'hunt' end
        b.chRole = role
        if role == 'guard' then
            local s = AI.pickSpot(h.sx, h.sy, h.sz, 80, 650, used, 120)
            used[#used + 1] = s
            AI.setTask(b, AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.5) }))
        elseif role == 'zone' then
            local s = AI.pickSpot(gx, gy, gz, 300, 1000, used, 150)
            used[#used + 1] = s
            local t = AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.4) })
            AI.routeFor(b, s.x, s.y, s.z, 2, function(_, route)
                AI.setTask(b, route[1] and AI.routeTask(route[getRandomInt(1, #route)], t, {}) or t)
            end, b)
        else
            AI.setTask(b, { kind = 'roam', cx = gx, cy = gy, cz = gz, rmin = 0, rmax = 2500, frac = 0.8 })
        end
        end)
    end
end

function AI.planHostageCT(tm)
    local bots = tm.bots
    if #bots == 0 or #hosts == 0 then return end
    local kinds = { 'rush', 'slow', 'slow', 'split' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan = kind
    tm.rescuer = {}
    local used = {}
    local to = {}                                               -- per hostage: the ways there (they all start at the same place)
    for hi = 1, min(#hosts, #bots) do
        local h = hosts[hi]
        AI.routeFor(bots[hi], h.x, h.y, h.jumpZ, 3, function(_, r) to[hi] = r end)
    end
    for i, bot in ipairs(bots) do
        local h = hosts[((i - 1) % #hosts) + 1]
        AI.head({ bot }, h.x, h.y, h.jumpZ)
    end
    for i, bot in ipairs(bots) do AI.later(bot, function(b)
        local hi = ((i - 1) % #hosts) + 1
        local h = hosts[hi]
        local routes = to[hi]
        local route = routes[getRandomInt(1, max(1, #routes))]
        local isRescuer = i <= #hosts
        local task
        if isRescuer then
            tm.rescuer[hi] = b
            task = { kind = 'hostage', i = hi }
        else
            local s = AI.pickSpot(h.x, h.y, h.jumpZ, 120, 600, used, 130)
            used[#used + 1] = s
            task = AI.holdTask(s, 25, nil, { crouch = AI.chance(0.4), nxt = { kind = 'escort', follow = function() return tm.rescuer[hi] and tm.rescuer[hi].alive and tm.rescuer[hi] or (hosts[hi] and hosts[hi].state == 1 and hosts[hi]) end, side = AI.rnd(-1, 1) } })
        end
        if route then
            local opts = { sneakRem = (kind == 'rush') and 0 or 900 }
            if kind ~= 'rush' and isRescuer then                -- the rescuer waits for the others to clear the room
                local si, sp = AI.stagePoint(route, AI.rnd(500, 800))
                local wait = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(6, 14), crouch = true, nxt = task, cond = function() return tm.released end, tag = 'stage' }
                AI.setTask(b, AI.routeTask(route, wait, opts))
            else
                AI.setTask(b, AI.routeTask(route, task, opts))
            end
        else
            AI.setTask(b, task)
        end
    end) end
end

-- ----- assassination and escape maps
function AI.planBlock(tm, sx, sy, sz, gx, gy, gz)             -- keep them away from the zone: some guard it, some wait along the way there, a bold one goes to meet them
    tm.plan = 'block'
    local routes = {}
    AI.head(tm.bots, gx, gy, gz)
    AI.routeFor({ x = sx, y = sy, jumpZ = sz }, gx, gy, gz, 3, function(_, r) routes = r end)
    local used = {}
    for i, bot in ipairs(tm.bots) do AI.later(bot, function(b)
        local role = i % 5 < 2 and 'zone' or (i % 5 == 4 and b.aggr > 0.4) and 'hunt' or 'way'
        local r = #routes > 0 and routes[(i % #routes) + 1]
        local x, y, z, rmin, rmax = gx, gy, gz, 150, 900
        if role == 'hunt' then x, y, z, rmin, rmax = sx, sy, sz, 0, 1200
        elseif role == 'way' and r then
            local _, p = AI.stagePoint(r, r.pts[1][4] * AI.rnd(0.1, 0.4))
            x, y, z, rmin, rmax = p[1], p[2], p[3], 100, 700
        end
        b.chRole = role == 'zone' and role or nil
        local t
        if role == 'hunt' then t = { kind = 'roam', cx = x, cy = y, cz = z, rmin = rmin, rmax = rmax }
        else
            local s = AI.pickSpot(x, y, z, rmin, rmax, used, 150)
            used[#used + 1] = s
            t = AI.holdTask(s, role == 'zone' and 9999 or AI.rnd(35, 60), { x = gx, y = gy, z = gz, rmin = 150, rmax = 900, used = used, dur = 9999 })
            x, y, z = s.x, s.y, s.z
        end
        AI.routeFor(b, x, y, z, 2, function(_, mine) AI.setTask(b, mine[1] and AI.routeTask(mine[getRandomInt(1, #mine)], t, {}) or t) end, b)
    end) end
end

local AHEAD = { 300, 600, false, 900, 450, false, 750 }      -- how far in front of the VIP each bodyguard walks (false: next to him)
function AI.planGuards(tm, v)                                 -- Counter-Terrorists: a column around the VIP, most of them clear his way
    tm.plan = 'escort'
    local n = 0
    for _, bot in ipairs(tm.bots) do
        if bot == v then AI.setTask(bot, { kind = 'vip', far = 0 })
        else
            n = n + 1
            AI.setTask(bot, { kind = 'escort', ahead = AHEAD[(n - 1) % #AHEAD + 1], side = ({ 0, 1.5, -1.5, PI })[n % 4 + 1], follow = function() return v.alive and ships[v.sid] == v and v end })
        end
    end
end

function AI.planEscape(tm)                                    -- Terrorists: everybody to the zone, over different ways
    tm.plan = 'escape'
    local gx, gy, gz = ESC.goal()
    AI.head(tm.bots, gx, gy, gz)
    if #tm.bots > 0 then AI.routeFor(tm.bots[1], gx, gy, gz, 3, function(_, r) for _, b in ipairs(tm.bots) do
        local t = { kind = 'goto', x = gx, y = gy, z = gz, arrive = 12, esc = true, nxt = { kind = 'roam', cx = gx, cy = gy, cz = gz, rmin = 0, rmax = 300, home = { x = gx, y = gy, z = gz, rmin = 0, rmax = 500, dur = 9999 } } }
        AI.setTask(b, r[1] and AI.routeTask(r[getRandomInt(1, #r)], t, { esc = true }) or t)      -- (esc: he does not turn back for a noise)
    end end) end
end

-- ----- every other mode: hold, hunt, roam
function AI.planElim(tm, team)
    local bots = tm.bots
    if #bots == 0 then return end
    tm.plan = team == 0 and 'hunt' or 'hold'
    local ex, ey, ez = BSP.spawn(1 - team, 1)
    local mx, my, mz = BSP.spawn(team, 1)
    AI.head(bots, ex, ey, ez)
    local routes
    AI.routeFor(bots[1], ex, ey, ez, 3, function(_, r) routes = r end)
    for _, bot in ipairs(bots) do AI.later(bot, function(b)
        local hunter = (team == 0 and b.aggr > 0.25) or b.aggr > 0.8
        if hunter then
            local roam = { kind = 'roam', cx = ex, cy = ey, cz = ez, rmin = 0, rmax = 2200 }
            AI.setTask(b, routes[1] and AI.routeTask(routes[getRandomInt(1, #routes)], roam, {}) or roam)
        else
            local s = AI.pickSpot(mx, my, mz, 300, 1100, {}, 100)
            AI.setTask(b, AI.holdTask(s, AI.rnd(15, 35), { x = mx, y = my, z = mz, rmin = 300, rmax = 1100, used = {}, dur = AI.rnd(15, 35) }))
        end
    end) end
end

-- ---------- the team brain: runs a few times a second ----------------------------------------------------------------------
function AI.tick(dt)
    if not (isBotAuthority() and BSP) then return end
    AI.runJob()                                                 -- (also while everybody waits for the round to start)
    if game.phase ~= PH_LIVE then return end
    AI.clockT = (AI.clockT or 0) - dt
    if AI.clockT > 0 then return end
    AI.clockT = 0.25
    if not AI.team[0] then AI.newRound() end                    -- we took over from another host in the middle of a round
    if not AI.planned then return end
    for team = 0, 1 do
        local tm = AI.team[team]
        if tm then
            if game.mode == 'bomb' then (team == 0 and AI.tickBombT or AI.tickBombCT)(tm)
            elseif game.mode == 'hostage' then (team == 0 and AI.tickHostageT or AI.tickHostageCT)(tm) end
        end
    end
end

function AI.stagedCount(tm, tag)
    local n, total = 0, 0
    for _, b in ipairs(tm.bots) do
        if b.alive then
            local t = b.ai.task
            if t and (t.tag == tag or (t.nxt and t.nxt.tag == tag)) then      -- (there, or still on the way there)
                total = total + 1
                if t.tag == tag and t.arrived then n = n + 1 tm.firstStaged = tm.firstStaged or clock end
            end
        end
    end
    return n, total
end

function AI.releaseNades(tm, id, tx, ty, tz)                  -- flashes (or smokes) thrown just as the push starts
    for _, b in ipairs(tm.bots) do
        if b.alive and b.inv[id] and AI.chance(0.75) then AI.throw(b, id, tx + AI.rnd(-60, 60), ty + AI.rnd(-60, 60), tz, clock + AI.rnd(0.2, 1.4)) end
    end
end

function AI.tickBombT(tm)
    -- the carrier died before planting: the closest living Terrorist takes over
    if not bomb.planted and tm.plant then
        local plantTask = function() return { kind = 'plant', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, face = AI.rnd(-3, 3) } end
        local holder = ships[bomb.carrier or '']
        if holder and holder.isBot and holder.alive then
            if holder ~= tm.carrier or not (holder.ai.task and holder.ai.task.kind == 'plant') then   -- picked it up: go and plant it
                tm.carrier, tm.pickBot = holder, nil
                local t = holder.ai.task
                if not (t and (t.kind == 'plant' or t.kind == 'route' or t.kind == 'wait')) or holder ~= tm.carrier then AI.setTask(holder, plantTask()) end
            end
        elseif bomb.dropped and bomb.dropped.ground then
            -- the bomb is on the floor (it has stopped moving): the closest Terrorist goes and picks it up, then plants it
            local job = tm.pickBot and tm.pickBot.alive and tm.pickBot.ai.task
            if not (job and job.pick) then
                local best, bd = nil, 1e9
                for _, b in ipairs(tm.bots) do
                    if b.alive then
                        local d = AI.d2(b.x, b.y, bomb.dropped.x, bomb.dropped.y)
                        if d < bd then best, bd = b, d end
                    end
                end
                tm.pickBot = best
                if best then AI.setTask(best, { kind = 'goto', x = bomb.dropped.x, y = bomb.dropped.y, z = bomb.dropped.z, arrive = 6, pick = true, nxt = plantTask() }) end
            end
        end
        -- everybody hurries when the round is running out
        if not tm.hurry and AI.timeLeft() < 30 then
            tm.hurry, tm.released = true, true
            for _, b in ipairs(tm.bots) do
                local t = b.ai.task
                if b.alive and t and (t.kind == 'wait') then AI.finish(b) end
            end
        end
        if not tm.released and tm.plan == 'default' then
            if AI.timeLeft() < CFG.round - tm.execAt then
                tm.released = true
                AI.releaseNades(tm, W_FLASH, tm.plant.x, tm.plant.y, tm.plant.z)
            end
        elseif not tm.released and tm.plan ~= 'rush' then
            local n, total = AI.stagedCount(tm, 'stage')
            local first = tm.firstStaged
            if total > 0 and ((n >= total) or (first and clock - first > 14)) then
                tm.released = true
                if tm.plant then AI.releaseNades(tm, W_FLASH, tm.plant.x, tm.plant.y, tm.plant.z) end
            end
        end
    end
    -- the bomb went down: hold angles on it
    if bomb.planted and not tm.planted then
        tm.planted = true
        local live = AI.botsAlive(0)
        AI.assign(live, bomb.x, bomb.y, bomb.z, 140, 900, 150, function(b, s)
            local far = b.aggr < 0.35 and AI.chance(0.5)
            if far then s = AI.pickSpot(bomb.x, bomb.y, bomb.z, 700, 1300, {}, 100) end
            AI.setTask(b, AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.4) }))
            b.ai.inv = nil
        end)
    end
end

function AI.retakeRoute(tm, b, routes)                        -- to a place some way off the bomb, there to wait for the others
    local r = routes[getRandomInt(1, max(1, #routes))]
    if not r then return end
    local _, sp = AI.stagePoint(r, AI.rnd(800, 1100))
    AI.setTask(b, AI.routeTask(r, { kind = 'wait', tag = 'retake', x = sp[1], y = sp[2], z = sp[3], face = 0, max = 18, crouch = AI.chance(0.5),
        cond = function() return tm.released end, nxt = { kind = 'defuse' } }, { sneakRem = 1300 }))
end

function AI.tickBombCT(tm)
    -- who is where: rotate when the enemy shows up at one site
    local c = tm.contact
    if not bomb.planted and c and clock - c.t < 5 and c.t ~= tm.lastContact then
        tm.lastContact = c.t
        local best, bd = nil, 1500
        for _, letter in ipairs({ 'A', 'B' }) do
            local gx, gy = BSP.siteGoal(letter)
            local d = AI.d2(gx, gy, c.x, c.y)
            if d < bd then best, bd = letter, d end
        end
        if best then
            local there = 0
            for _, b in ipairs(tm.bots) do if b.alive and tm.region[b] == best then there = there + 1 end end
            local moved = 0
            for _, b in ipairs(tm.bots) do
                if b.alive and tm.region[b] ~= best and not b.ai.vis and moved < 2 and (tm.region[b] == 'M' or AI.chance(b.teamwork * 0.55)) then
                    local gx, gy, gz = BSP.siteGoal(best)
                    local home = { x = gx, y = gy, z = gz, rmin = 200, rmax = 850, used = {}, dur = AI.rnd(15, 40) }
                    local t = b.ai.task
                    if not (t and (t.kind == 'plant' or t.kind == 'defuse')) then
                        AI.later(b, function()
                            local s = AI.pickSpot(gx, gy, gz, 200, 850, {}, 100)
                            local hold = AI.holdTask(s, home.dur, home)
                            AI.setTask(b, hold)
                            AI.routeFor(b, s.x, s.y, s.z, 1, function(_, r)       -- (a task from after this goes first)
                                if r[1] and b.ai.task == hold then AI.setTask(b, AI.routeTask(r[1], hold, {})) end
                            end, b)
                        end)
                        tm.region[b] = best
                        moved = moved + 1
                    end
                end
            end
        end
    end
    -- the bomb is down: gather, then retake together
    if bomb.planted and not bomb.defused then
        if not tm.retake then
            tm.retake = clock
            tm.waiting = 0
            for _, bot in ipairs(tm.bots) do
                if bot.alive then
                    tm.waiting = tm.waiting + 1
                    AI.setTask(bot, { kind = 'defuse' })                                  -- (already on his way while the route is worked out)
                    bot.ai.inv = nil
                    AI.routeFor(bot, bomb.x, bomb.y, bomb.z, 2, function(_, r)
                        tm.waiting = tm.waiting - 1
                        if bot.alive and not tm.released then AI.retakeRoute(tm, bot, r) end
                    end)
                end
            end
        end
        if not tm.released then
            local n, total = AI.stagedCount(tm, 'retake')
            local aliveCT, aliveT = AI.alive(1), AI.alive(0)
            local pressure = AI.bombLeft() < 24
            if total > 0 and tm.waiting == 0 and (n >= min(total, 3) and (n >= total or clock - (tm.firstStaged or clock) > 4) or pressure or aliveT == 0 or clock - tm.retake > 22) then
                tm.released = true
                local defuser, bd = nil, 1e9
                for _, b in ipairs(tm.bots) do
                    if b.alive then
                        local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
                        if d < bd then defuser, bd = b, d end
                    end
                end
                tm.defuser = defuser
                local covers = {}
                for _, b in ipairs(tm.bots) do if b.alive and b ~= defuser then covers[#covers + 1] = b end end
                AI.assign(covers, bomb.x, bomb.y, bomb.z, 150, 700, 120, function(b, s)
                    AI.setTask(b, AI.holdTask(s, 9999, nil, { crouch = false }))
                end)
                if defuser then AI.setTask(defuser, { kind = 'defuse' }) end
                AI.releaseNades(tm, W_FLASH, bomb.x, bomb.y, bomb.z)
                for _, b in ipairs(tm.bots) do
                    if b.alive and b.inv[W_SMOKE] and AI.chance(0.5) then AI.throw(b, W_SMOKE, bomb.x, bomb.y, bomb.z, clock + AI.rnd(0.3, 1.2)) end
                end
            end
        elseif tm.defuser and not tm.defuser.alive then       -- the defuser died: the next one steps up
            local best, bd = nil, 1e9
            for _, b in ipairs(tm.bots) do
                if b.alive then
                    local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
                    if d < bd then best, bd = b, d end
                end
            end
            tm.defuser = best
            if best then AI.setTask(best, { kind = 'defuse' }) end
        end
    end
end

function AI.tickHostageT(tm)
    -- a hostage was taken: the nearest Terrorists go after it, the rest cover the rescue zone
    for i, h in ipairs(hosts) do
        if h.state == 1 and not tm['taken' .. i] then
            tm['taken' .. i] = clock
            local live = AI.botsAlive(0)
            table.sort(live, function(p, q) return AI.d2(p.x, p.y, h.x, h.y) < AI.d2(q.x, q.y, h.x, h.y) end)
            for k, b in ipairs(live) do
                if k <= 2 then
                    b.ai.inv = { x = h.x, y = h.y, z = h.jumpZ, t = clock, dur = 10 }
                    AI.setTask(b, { kind = 'goto', x = h.x, y = h.y, z = h.jumpZ, arrive = 120, nxt = { kind = 'roam', cx = h.x, cy = h.y, cz = h.jumpZ, rmin = 0, rmax = 1500 } })
                end
            end
        elseif h.state == 1 then
            tm.chase = tm.chase or {}
            local lead = ships[h.leader]
            if lead then                                          -- keep the hunters pointed at where the leader is now
                for _, b in ipairs(tm.bots) do
                    local t = b.alive and b.ai.task
                    if t and t.kind == 'goto' and t.arrive == 120 then t.x, t.y, t.z = lead.x, lead.y, lead.jumpZ end
                end
            end
        elseif h.state == 0 then
            tm['taken' .. i] = nil
        end
    end
end

function AI.taken(b, i)                                      -- is another bot on his way to hostage i?
    local tm = AI.team[1]
    local r = tm and tm.rescuer and tm.rescuer[i]
    return r and r ~= b and r.alive
end

local function hasHostage(b, i)                              -- is hostage i (or any, without i) anywhere on this bot's list?
    local t = b.ai and b.ai.task
    while t do
        if (t.kind == 'hostage' or t.kind == 'lead') and (not i or t.i == i) then return true end
        t = t.nxt
    end
    return false
end

function AI.tickHostageCT(tm)
    if not tm.released then
        local n, total = AI.stagedCount(tm, 'stage')
        local first = tm.firstStaged
        local escortsDone = true
        for _, b in ipairs(tm.bots) do
            local t = b.alive and b.ai.task
            if t and t.kind == 'hold' and not t.arrived and b ~= (tm.rescuer and tm.rescuer[1]) then escortsDone = false end
        end
        if total > 0 and (n >= total and escortsDone or (first and clock - first > 12)) then tm.released = true
        elseif total == 0 then tm.released = true end
    end
    -- a hostage with nobody on the way: the closest free Counter-Terrorist takes it
    for i, h in ipairs(hosts) do
        if h.state == 0 and not (tm.rescuer and tm.rescuer[i] and tm.rescuer[i].alive and hasHostage(tm.rescuer[i], i)) then
            local best, bd = nil, 1e9
            for _, b in ipairs(tm.bots) do
                if b.alive and not hasHostage(b) then
                    local d = AI.d2(b.x, b.y, h.x, h.y)
                    if d < bd then best, bd = b, d end
                end
            end
            if best then
                tm.rescuer = tm.rescuer or {}
                tm.rescuer[i] = best
                AI.setTask(best, { kind = 'hostage', i = i })
            end
        end
    end
end

-- /bot_info: what is each bot up to
function AI.describe()
    local lines = {}
    for team = 1, 0, -1 do
        local tm = AI.team[team]
        if tm then
            lines[#lines + 1] = (team == 1 and 'CT' or 'T') .. ' plan: ' .. tostring(tm.plan) .. (tm.site and (' site ' .. tm.site) or '')
            for _, b in ipairs(tm.bots) do
                local t = b.ai and b.ai.task
                lines[#lines + 1] = string.format('  %s skill %.2f aggr %.2f %s %s', b.name, b.skill or 0, b.aggr or 0, b.alive and 'alive' or 'dead',
                    t and t.kind or 'idle')
            end
        end
    end
    return lines
end


function updateBot(b, dt)
    AI.update(b, dt)
end
