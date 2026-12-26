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
HOST = { SLOTS = 8, FLINCH = 0.75 }                          -- SLOTS: bodies kept for them on the 3D side; the official maps have up to five
function resetHostages()
    hosts = {}
    if game.mode ~= 'hostage' or not BSP then return end
    for i, r in ipairs(BSP.hostageSpawns) do
        if i > HOST.SLOTS then break end
        local z = BSP.floorAt(r[1], r[2], r[3] + 40)
        hosts[i] = { id = i, x = r[1], y = r[2], jumpZ = z, sx = r[1], sy = r[2], sz = z, ang = r[4] or 0, tx = r[1], ty = r[2], tz = z,
            vx = 0, vy = 0, jumpVZ = 0, onGround = true, state = 0, leader = '', team = 1, alive = true, weapon = W_KNIFE, speed = 0,
            cycle = 0, moveYaw = 0, shotAt = -9, reloadUntil = 0, duck = false, sid = 'h' .. i, kills = 0, deaths = 0,
            hp = 100, seenHp = 100, fleeUntil = 0 }
    end
end

function useHostage(h, sid)                              -- authority: toggle following
    if h.state >= 2 then return end
    if h.state == 0 then h.state, h.leader = 1, sid if CH then CH.hostageUsed(h, sid) end
    elseif h.leader == sid then h.state, h.leader = 0, '' end
end

function sendHostages()
    for _, h in ipairs(hosts) do
        net(string.format('H|%d|%d|%d|%d|%.3f|%d|%s|%d', h.id, floor(h.x), floor(h.y), floor(h.jumpZ), h.ang, h.state, h.leader ~= '' and h.leader or '-',
            max(0, ceil(h.hp))))
    end
end

function rescuedCount()
    local n = 0
    for _, h in ipairs(hosts) do if h.state == 2 then n = n + 1 end end
    return n
end

function hostagesDone()                                  -- nobody left to rescue, and at least half of them made it
    if #hosts == 0 then return false end
    for _, h in ipairs(hosts) do if h.state < 2 then return false end end
    return rescuedCount() * 2 >= #hosts
end

-- ===== hurting them. The client of whoever did it pays the fine, the authority takes the health. =====
local function answersFor(s) return s and (s.isLocal or (s.isBot and isBotAuthority())) end

-- everywhere: every client runs this for the same hit (a grenade), so nobody has to be told
function HOST.hit(h, amount, sid, everywhere)
    local s = ships[sid]
    if answersFor(s) then
        s.money = max(0, s.money - 20 * floor(min(amount, h.hp)))
        if s == me and TR then TR.note('You injured a hostage!') end
    end
    if isBotAuthority() then HOST.hurt(h, amount, sid)
    elseif not everywhere then net(string.format('TH|%d|%.1f', h.id, amount)) end
end

function HOST.hurt(h, amount, sid)                       -- authority only
    if game.phase ~= PH_LIVE or h.state >= 2 then return end
    h.hp = h.hp - max(1, floor(amount))
    local s = ships[sid]
    if s and s.x then                                    -- run from him, if nobody is leading it
        local dx, dy = h.x - s.x, h.y - s.y
        local away = atan2(dy, dx)
        for i = 0, 6 do                                  -- straight away from him, or the first open direction to the left or right of it
            local a = away + ceil(i / 2) * (i % 2 == 0 and 0.7 or -0.7)
            h.fleeX, h.fleeY = cos(a), sin(a)
            if BSP.los(h.x, h.y, h.jumpZ + 30, h.x + h.fleeX * 90, h.y + h.fleeY * 90, h.jumpZ + 30) then h.fleeUntil = clock + 2 break end
        end
    end
    if h.hp > 0 then return end
    h.hp, h.state, h.leader, h.alive = 0, 3, '', false
    sendHostages()
    net('TD|' .. h.id .. '|' .. tostring(sid))
    HOST.died(sid)
end

function HOST.died(sid)
    local s = ships[sid]
    pushFeed((s and s.name or '?') .. ' killed a hostage')
    if me and me.team == 1 then SFX.announce('hosdown') end
    if not answersFor(s) then return end
    s.money = max(0, s.money - 1500)
    if s == me and TR then TR.note('You killed a hostage!') end
    if TR then TR.strike(s, 'hostageKills', CV.mp_hostagepenalty or 0, 'Hostages killed') end
end

onNet('TH', function(sid, v)
    local h, amount = hosts[tonumber(v[1]) or 0], tonumber(v[2])
    if isBotAuthority() and h and ships[sid] and amount and amount > 0 and amount <= 800 then HOST.hurt(h, amount, sid) end
end)
onNet('TD', function(sid, v) if sid == authoritySid() then HOST.died(v[2]) end end)

function updateHostages(dt)
    if #hosts == 0 then return end
    local authority = (not RP.replay) and ((not online) or authoritySid() == meSid)
    local k = min(1, dt * 10)
    for _, h in ipairs(hosts) do
        if h.sndState ~= h.state then                        -- somebody starts or stops leading it (also on the clients that only watch)
            if h.sndState ~= nil and h.state < 2 then SFX.hostage(h) end
            if h.state == 3 then h.deadAt = clock playAt('cstrike/player/die' .. getRandomInt(1, 3), h.x, h.y, 1400, 1) end
            local l = ships[h.state == 1 and h.leader or h.lastLeader]
            if h.state == 1 then
                if l and not h.used then l.money = min(MAX_MONEY, l.money + 150) end                 -- the first to reach it
                h.used, h.lastLeader = true, h.leader
            elseif h.state == 2 and l then l.money = min(MAX_MONEY, l.money + 1000) end              -- and the one who brought it home
            h.sndState = h.state
        end
        if h.hp < h.seenHp and h.state < 2 then
            h.flinchAt = clock
            playAt('cstrike/player/pl_pain' .. getRandomInt(4, 7), h.x, h.y, 1300, 1)
        end
        h.seenHp = h.hp
        if authority then
            if h.state == 1 and game.phase == PH_LIVE then
                local l = ships[h.leader]
                if not (l and l.alive) then h.state, h.leader = 0, ''
                else
                    local d = sqrt((l.x - h.x) ^ 2 + (l.y - h.y) ^ 2)
                    local wx, wy, speed = 0, 0, 0
                    local jump, duck = false, false
                    if d > 100 then
                        local dx, dy, jmp
                        dx, dy, jmp, duck = BSP.steer(h, l.x, l.y, l.jumpZ, clock)
                        wx, wy, speed = dx, dy, 190
                        -- CHostageImprov::Jump: never more often than every 3 s, except when it is stuck (then every 0.75-1.2 s)
                        if jmp and h.onGround and clock >= (h.nextJump or 0) then
                            jump, h.nextJump = true, clock + ((h.stuckFor or 0) > 0.5 and getRandomFloat(0.75, 1.2) or 3)
                        end
                        if dx ~= 0 or dy ~= 0 then
                            h.moveYaw = atan2(dy, dx)
                            h.ang = h.ang + max(-6 * dt, min(6 * dt, angDiff(h.ang, h.moveYaw)))
                        end
                    end
                    BSP.move(h, dt, wx, wy, speed, duck, jump)
                    h.speed = sqrt(h.vx * h.vx + h.vy * h.vy)
                    h.cycle = h.cycle + h.speed * dt
                    if BSP.inRescue(h.x, h.y, h.jumpZ, 110) then h.state, h.leader = 2, '' sendHostages() end
                end
            else
                local wx, wy, speed = 0, 0, 0
                if h.state == 0 and clock < h.fleeUntil and BSP.floorUnder(h.x + h.fleeX * 40, h.y + h.fleeY * 40, h.jumpZ + 20) > h.jumpZ - 60 then
                    wx, wy, speed = h.fleeX, h.fleeY, 190          -- (not over an edge)
                    h.ang = atan2(wy, wx)
                else h.vx, h.vy = 0, 0 end
                h.speed = speed
                if game.phase == PH_LIVE then BSP.move(h, dt, wx, wy, speed, false, false) end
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
        if h.state < 2 and d < bd and abs(h.jumpZ - z) < 70 then best, bd = h, d end
    end
    return best
end
