-- bots that listen to the radio of a human teammate (the X, C and V menus, also a guest's), and how many bots there are.
-- Who answers and what they do follows the original bots (CCSBot::RespondToRadioCommands): near enough, not in a fight, not busy with the bomb.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

ORD = { wait = {} }

cvar('bot_quota', -1, { min = -1, max = 32, help = 'keep this many bots in the game (-1: leave it to /bot_add)' })
cvar('bot_defer_to_human', 0, { help = 'bots leave the bomb and the hostages to the humans of their team' })

-- [page][line of the radio menu] = { what to do, how many bots at most, how far away they still react }
local ORDERS = {
    { { 'follow', 2, 1800 }, { 'push', 1, 1500 }, { 'hold', 3, 900 }, { 'follow', 4, 2600 }, { 'follow', 3, 1800 }, { 'help', 3, 2600 } },
    { { 'push', 5, 2600 }, { 'back', 5, 2600 }, { 'follow', 4, 2000 }, { 'hold', 4, 1500 }, { 'push', 5, 2600 }, { 'report', 3, 1e9 } },
    { [2] = { 'contact', 0, 0 }, [3] = { 'help', 3, 2600 }, [7] = { 'back', 5, 2600 } },
}

function ORD.hear(s, page, n)                                -- a player used the radio (runs for the host's own key and for a guest's message)
    if not (isBotAuthority() and BSP and s and s.alive) or s.isBot or game.phase ~= PH_LIVE or not (ORDERS[page] and ORDERS[page][n]) then return end
    if clock < (s.orderT or 0) then return end
    s.orderT = clock + 1
    ORD.wait[#ORD.wait + 1] = { s = s, o = ORDERS[page][n], at = clock + getRandomFloat(0.6, 1.4) }     -- (they let him finish the line)
end

local function follows(b, sid) local t = b.ai.task return t and t.kind == 'follow' and (not sid or t.sid == sid) end

local function follow(b, s, i, dur)
    local t = b.ai.task
    AI.setTask(b, { kind = 'follow', sid = s.sid, til = clock + dur, gap = 80 + 45 * i, side = ({ 0.7, -0.7, 2.6, -2.6, 0 })[i], nxt = follows(b) and t.nxt or t })
end

local DO = {}
function DO.follow(b, s, i) follow(b, s, i, getRandomFloat(60, 100)) end
function DO.help(b, s, i) follow(b, s, i, 25) end
function DO.hold(b, s, i, used)                              -- a place around him with a view of where he stands
    AI.setTask(b, AI.holdTask(AI.pickSpot(s.x, s.y, s.jumpZ, 60, 380, used, 90), getRandomFloat(30, 50), nil, { nxt = b.ai.task, order = true }))
end
function DO.back(b, s)                                       -- half of the way home, look back from there
    local hx, hy, hz = BSP.spawn(b.team, 1)
    AI.routeFor(b, hx, hy, hz, 1, function(_, routes)
        local r = routes[1]
        if not r then return end
        local _, p = AI.stagePoint(r, r.pts[1][4] * 0.5)
        local spot = { x = p[1], y = p[2], z = p[3], face = atan2(b.y - p[2], b.x - p[1]) }
        AI.setTask(b, { kind = 'goto', x = spot.x, y = spot.y, z = spot.z, nxt = AI.holdTask(spot, getRandomFloat(12, 20), nil, { nxt = b.ai.task }) })
    end, b)
end
function DO.push(b, s)                                       -- out of the hiding place, on to where the enemy is (or must be)
    local tm = AI.team[b.team]
    local c = tm and tm.contact
    local x, y, z
    if bomb.planted then x, y, z = bomb.x, bomb.y, bomb.z
    elseif c and clock - c.t < 12 then x, y, z = c.x, c.y, c.z
    elseif b.team == 0 and tm and tm.plant then x, y, z = tm.plant.x, tm.plant.y, tm.plant.z
    else x, y, z = BSP.spawn(1 - b.team, 1) end
    if tm then tm.released = true end                        -- (everybody who waits for the go)
    AI.routeFor(b, x, y, z, 2, function(_, r)
        local t = { kind = 'roam', cx = x, cy = y, cz = z, rmin = 0, rmax = 700, home = { x = x, y = y, z = z, rmin = 100, rmax = 900, dur = 15 } }
        AI.setTask(b, r[1] and AI.routeTask(r[getRandomInt(1, #r)], t, {}) or t)
    end, b)
end

local function free(b)                                       -- not busy with something that can not wait
    local a, t = b.ai, b.ai.task
    return not a.vis and not a.engaged and not (b.blind and b.blind > clock) and bomb.carrier ~= b.sid and not flagOn(b, FLAG.vip)
        and not (t and (t.kind == 'plant' or t.kind == 'defuse' or t.kind == 'lead' or t.kind == 'hostage' or t.kind == 'vip'))
end

function ORD.obey(s, what, most, range)
    if what == 'contact' then                                -- "Enemy spotted": the team brain knows of it
        local tm = AI.team[s.team]
        if tm then tm.contact = { x = s.x + cos(s.ang) * 500, y = s.y + sin(s.ang) * 500, z = s.jumpZ, t = clock } end
        return
    end
    local list = {}
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == s.team and b.ai then
            local d = AI.d2(b.x, b.y, s.x, s.y)
            if d < range and free(b) and not (what == 'follow' and follows(b, s.sid)) then list[#list + 1] = { b = b, d = d } end
        end
    end
    table.sort(list, function(p, q) return p.d < q.d end)
    local yes, no, used = 0, nil, {}
    for _, e in ipairs(list) do
        local b = e.b
        if yes >= most then break end
        if what == 'report' then
            yes = yes + 1
            if CH then CH.reportingIn(b) end
        elseif AI.chance(0.25 + 0.75 * b.teamwork) then
            yes = yes + 1
            DO[what](b, s, yes, used)
            local t = b.ai.task
            if what == 'hold' then used[#used + 1] = t end
            b.ai.inv = nil
            if yes <= 2 and CH then CH.affirmative(b) end     -- (not a choir)
        else no = no or b end
    end
    if yes == 0 and no and CH then CH.negative(no) end
end

-- the 'follow' task (AI.runTask): stay near him, do as he does, look where he does not
function ORD.follow(b, t, dt)
    local a, f = b.ai, ships[t.sid]
    if not f or not f.alive or f.team ~= b.team or clock > t.til then AI.finish(b) return end
    local d, dz = AI.d2(b.x, b.y, f.x, f.y), abs(b.jumpZ - f.jumpZ)
    if not t.lx or AI.d2(f.x, f.y, t.lx, t.ly) > 30 then t.lx, t.ly, t.moved = f.x, f.y, clock end
    if f.hp < (t.hp or 0) then a.alertUntil = clock + 4 end   -- he is hit
    t.hp = f.hp
    local still = clock - t.moved > 0.8
    if d > t.gap * (t.near and 1.7 or 1) or dz > 72 then
        t.near = false
        AI.moveTo(b, f.x, f.y, f.jumpZ, d > 350 and 1 or f.duck and 0.35 or 0.8, dt, t.gap * 0.9)
    else
        t.near = true
        if d < 44 and still and d > 1 then                    -- he comes our way: make room
            b.wx, b.wy, b.wspeed, b.wjump = (b.x - f.x) / d, (b.y - f.y) / d, 90, false
        end
        t.face = f.ang + t.side
        AI.scanLook(b, t)
        if clock - (f.shotAt or -99) < 2 then a.look = f.ang end   -- he is shooting: help him
    end
    if d < 400 then b.wduck = f.duck and true or false end
end

function ORD.defer(b)                                        -- bot_defer_to_human: is there a human who can do it?
    if CV.bot_defer_to_human ~= 1 then return false end
    for _, s in ipairs(order) do if not s.isBot and s.alive and s.team == b.team then return true end end
    return false
end

local quotaT = 0
local function quota()                                       -- one bot at a time, so that a big number is no stutter
    local want, have = CV.bot_quota, botCount()
    if want < 0 or want == have or not (BSP and BSP.hasNav) then return end
    if have < min(want, MAX_BOTS) then createBot(autoBotTeam())
    elseif have > want then
        local team, out = #teamMembers(0) > #teamMembers(1) and 0 or 1, nil
        for _, s in ipairs(order) do
            if s.isBot and (not out or (s.team == team and out.team ~= team) or (s.team == out.team and out.alive and not s.alive)) then out = s end
        end
        if bomb.carrier == out.sid then dropBomb(out, true) end
        removeShip(out)
    else return end
    broadcastBots()
end

GM.on('worldTick', function()
    if not isBotAuthority() then return end
    if clock >= quotaT then quotaT = clock + 0.2 quota() end
    local w = ORD.wait[1]
    if not w or clock < w.at then return end
    table.remove(ORD.wait, 1)
    if game.phase == PH_LIVE and w.s.alive and ships[w.s.sid] == w.s then ORD.obey(w.s, unpack(w.o)) end
end)
