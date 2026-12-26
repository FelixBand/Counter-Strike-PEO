-- Brushes that move and are no doors (@movers in world.txt, W.movers in maps/bsp_world.lua): crates you push (func_pushable), a brush that
-- turns (func_rotating), a bird on its round (func_tracktrain). The last two follow from the shared clock and need no messages.
-- A crate slides along with whoever walks into it. Everybody works that out from the bodies he sees, so it answers at once; the host's KM
-- message (every crate that is not at home: id, how far it is moved, its speed) settles it, five times a second while one moves.
-- shortcut: a crate has no rider (you stand still while it slides away under you), do that when a map asks for it
local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt
local HALF, TALL, GAP = 16, 72, 4                            -- a body; and how far ahead of it a crate already moves (a low one would be stepped on)
local crates, others = {}, {}
local due, told = 0, false                                   -- when the host speaks again; is anything away from home?

local function own(s) return not RP.replay and (s == me or (s.isBot and isBotAuthority())) end
local function overlaps(d, s) return s.x > d.x0 - HALF + 0.5 and s.x < d.x1 + HALF - 0.5 and s.y > d.y0 - HALF + 0.5 and s.y < d.y1 + HALF - 0.5
    and s.jumpZ < d.z1 - 1 and s.jumpZ + TALL > d.z0 + 1 end

-- it stands dx, dy, dz away from home
local function put(d, dx, dy, dz)
    d.mx, d.my, d.mz, d.p = dx, dy, dz, 1
    d.x0, d.y0, d.z0, d.x1, d.y1, d.z1 = d.rx0 + dx, d.ry0 + dy, d.rz0 + dz, d.rx1 + dx, d.ry1 + dy, d.rz1 + dz
    d.bx0, d.by0, d.bz0, d.bx1, d.by1, d.bz1 = d.x0, d.y0, d.z0, d.x1, d.y1, d.z1
    local m = d.box                                          -- (what bullets and explosions break)
    if m then m[5], m[6], m[7], m[8], m[9], m[10] = d.x0, d.y0, d.z0, d.x1, d.y1, d.z1 end
    BSP.doors.place(d)
end

local function home(d)
    d.vx, d.vy, d.vz, d.moving, d.seen, d.mine = 0, 0, 0, false, 0, -9
    d.word = false
    d.ex, d.ey, d.ez = 0, 0, 0
    put(d, 0, 0, 0)
end

-- how much of a step along one axis there is room for: rays from its middle line out to the corners of that side
local function room(d, step, alongX)
    local cx, cy = (d.x0 + d.x1) / 2, (d.y0 + d.y1) / 2
    local reach = (alongX and d.x1 - d.x0 or d.y1 - d.y0) / 2 + abs(step) + 0.1
    local to = step > 0 and reach or -reach
    local side, best = (alongX and d.y1 - d.y0 or d.x1 - d.x0) / 2 - 1, 1
    for i = -1, 1, 2 do
        for j = 0, 1 do
            local z = j == 0 and d.z0 + 4 or d.z1 - 2
            local t = alongX and BSP.trace(0, cx, cy + side * i, z, cx + to, cy + side * i, z) or BSP.trace(0, cx + side * i, cy, z, cx + side * i, cy + to, z)
            if t.allsolid then return 0 end
            best = min(best, t.fraction)
        end
    end
    if best >= 1 then return step end
    local free = max(0, best * reach - (reach - abs(step)))
    return step > 0 and free or -free
end

local function inTheWay(d, dx, dy)                           -- would it slide into somebody it doesn't touch yet?
    for _, s in ipairs(order) do
        if s.alive and s.jumpZ < d.z1 - 1 and s.jumpZ + TALL > d.z0 + 1 and not overlaps(d, s) and s.x > d.x0 + dx - HALF and s.x < d.x1 + dx + HALF
                and s.y > d.y0 + dy - HALF and s.y < d.y1 + dy + HALF then return true end
    end
    return false
end

local function slide(d, dt)
    local was = d.passable
    d.passable = true                                        -- (its own rays must not meet itself)
    local z = d.z0 + 6
    d.vz = d.vz - PHYS.gravity * dt
    local fall, floorAt = min(0, d.vz * dt), nil
    for i = 0, 4 do                                          -- the ground under its middle and its corners
        local x = i == 0 and (d.x0 + d.x1) / 2 or i % 2 == 0 and d.x1 - 1 or d.x0 + 1
        local y = i == 0 and (d.y0 + d.y1) / 2 or i > 2 and d.y1 - 1 or d.y0 + 1
        local t = BSP.trace(0, x, y, z, x, y, d.z0 + fall - 0.5)
        if t.fraction < 1 and not t.startsolid then floorAt = max(floorAt or -1e9, t.z) end
    end
    local dz = fall
    if floorAt then dz, d.vz = floorAt - d.z0, 0 end
    local dx, dy = d.vx * dt, d.vy * dt
    if dx ~= 0 then
        local r = inTheWay(d, dx, 0) and 0 or room(d, dx, true)
        if r ~= dx then dx, d.vx = r, 0 end
    end
    if dy ~= 0 then
        local r = inTheWay(d, 0, dy) and 0 or room(d, dy, false)
        if r ~= dy then dy, d.vy = r, 0 end
    end
    d.passable = was
    put(d, d.mx + dx, d.my + dy, d.mz + dz)
    local v = sqrt(d.vx * d.vx + d.vy * d.vy)
    if floorAt and not d.pushed then                         -- SV_Friction
        local k = v > 0 and max(0, v - max(v, 100) * 4 * dt) / v or 0
        d.vx, d.vy, v = d.vx * k, d.vy * k, v * k
    end
    if floorAt and v < 1 then d.vx, d.vy, d.moving = 0, 0, false due = 0 end
    if d.z0 < -8000 then home(d) end
    if v > 30 and floorAt and clock > (d.sound or 0) then
        d.sound = clock + 0.7                                -- CPushable::Move
        playAt('cstrike/debris/pushbox' .. getRandomInt(1, 3), (d.x0 + d.x1) / 2, (d.y0 + d.y1) / 2, 1250, 0.5, nil, d.z0)
    end
end

local function wake(d)
    if d.moving then return end
    d.moving, d.vz, due = true, 0, 0
    for _, o in ipairs(crates) do                            -- (what stands on it falls)
        if o ~= d and abs(o.z0 - d.z1) < 3 and o.x0 < d.x1 and o.x1 > d.x0 and o.y0 < d.y1 and o.y1 > d.y0 then wake(o) end
    end
end

-- does this body, on its way with (vx, vy), take the crate along?
local function press(d, s, vx, vy, dt, mine)
    local v = sqrt(vx * vx + vy * vy)
    local gap = HALF + GAP + v * dt
    if s.jumpZ > d.z1 - 2 or s.jumpZ + TALL < d.z0 + 2 or s.x < d.x0 - gap or s.x > d.x1 + gap or s.y < d.y0 - gap or s.y > d.y1 + gap then return end
    local ox = s.x < d.x0 and s.x - d.x0 or s.x > d.x1 and s.x - d.x1 or 0      -- the side it stands at
    local oy = s.y < d.y0 and s.y - d.y0 or s.y > d.y1 and s.y - d.y1 or 0
    if abs(ox) > abs(oy) then oy = 0 else ox = 0 end
    local nx, ny = ox < 0 and 1 or ox > 0 and -1 or 0, oy < 0 and 1 or oy > 0 and -1 or 0
    local into, deep = vx * nx + vy * ny, HALF - max(abs(ox), abs(oy))
    if not mine and nx + ny ~= 0 and deep > 0 and into >= 0 then      -- on his screen it is further on already
        into = max(into, deep * 8)
        vx, vy = nx ~= 0 and nx * into or vx, ny ~= 0 and ny * into or vy
        v = sqrt(vx * vx + vy * vy)
    end
    if into < 20 or into < v * 0.5 then return end           -- (walking past it)
    local k = min(1, d.speed / v)
    d.vx, d.vy, d.pushed = vx * k, vy * k, true
    if mine then d.mine = clock end
    d.seen = clock
    wake(d)
end

-- the host's word about a crate; while we push it ourselves he is a little behind, then it waits
local function settle(d)
    local ex, ey, ez = d.hx - d.mx, d.hy - d.my, d.hz - d.mz
    local far = max(abs(ex), abs(ey), abs(ez)) > 64
    if clock - d.mine < 0.5 and not far then return end
    d.word = false
    if far then d.ex, d.ey, d.ez = 0, 0, 0 put(d, d.hx, d.hy, d.hz) else d.ex, d.ey, d.ez = ex, ey, ez end
    d.vx, d.vy, d.vz = d.hvx, d.hvy, d.moving and d.vz or 0
    d.moving = d.vx ~= 0 or d.vy ~= 0 or d.moving and abs(d.vz) > 1
end

local function crateTick(dt)
    for _, d in ipairs(crates) do
        if d.p == 0 then home(d) end                         -- a new round (D.reset)
        if d.word then settle(d) end
        d.pushed = false
    end
    for _, s in ipairs(order) do
        local vx, vy, mine = s.pushX, s.pushY, own(s)
        if not mine then                                     -- somebody else: from where he was a moment ago
            vx, vy = (s.x - (s.crateX or s.x)) / dt, (s.y - (s.crateY or s.y)) / dt
            if vx * vx + vy * vy > 250000 then vx, vy = 0, 0 end
        end
        s.crateX, s.crateY, s.pushX, s.pushY = s.x, s.y, nil, nil
        if s.alive and vx and (vx ~= 0 or vy ~= 0 or not mine) then
            for _, d in ipairs(crates) do if not (d.box and d.box.broken) then press(d, s, vx, vy, dt, mine) end end
        end
    end
    local away = false
    for _, d in ipairs(crates) do
        if d.moving then slide(d, dt) end
        if d.ex ~= 0 or d.ey ~= 0 or d.ez ~= 0 then          -- glide to where the host has it
            local k = min(1, dt * 8)
            local x, y, z = d.ex * k, d.ey * k, d.ez * k
            d.ex, d.ey, d.ez = d.ex - x, d.ey - y, d.ez - z
            if abs(d.ex) + abs(d.ey) + abs(d.ez) < 0.05 then x, y, z, d.ex, d.ey, d.ez = x + d.ex, y + d.ey, z + d.ez, 0, 0, 0 end
            put(d, d.mx + x, d.my + y, d.mz + z)
        end
        if d.mx ~= 0 or d.my ~= 0 or d.mz ~= 0 or d.moving then
            away = true
            if not isBotAuthority() and clock - d.seen > 6 then home(d) end      -- (the host never moved it)
        end
        d.passable = d.box and d.box.broken or false
        if not d.passable then
            for _, s in ipairs(order) do if s.alive and own(s) and overlaps(d, s) then d.passable = true break end end      -- whoever is in it can walk out
        end
    end
    due = due - dt
    if (away or told) and due <= 0 and isBotAuthority() then
        due, told = 2, away
        local n = 0
        for _, d in ipairs(crates) do
            if d.moving then due = 0.2 end
            if d.mx ~= 0 or d.my ~= 0 or d.mz ~= 0 then
                n = n + 1
                others[n] = string.format('%d:%.1f:%.1f:%.1f:%.0f:%.0f', d.id, d.mx, d.my, d.mz, d.vx, d.vy)
            end
        end
        for i = #others, n + 1, -1 do others[i] = nil end
        if sends() then net('KM|' .. table.concat(others, ',')) end
    end
end

onNet('KM', function(sid, v)
    if sid ~= authoritySid() or sid == meSid and not RP.replay or #crates == 0 then return end
    for _, d in ipairs(crates) do d.told = false end
    for row in string.gmatch(v[1] or '', '[^,]+') do
        local id, x, y, z, vx, vy = string.match(row, '^(%d+):(%-?[%d%.]+):(%-?[%d%.]+):(%-?[%d%.]+):(%-?%d+):(%-?%d+)$')
        id, x, y, z, vx, vy = tonumber(id), tonumber(x), tonumber(y), tonumber(z), tonumber(vx), tonumber(vy)
        local d = id and BSP.doors.list[id]
        if d and d.mover == 1 and x and y and z and vx and vy and max(abs(x), abs(y), abs(z)) < 16384 and max(abs(vx), abs(vy)) <= 400 then
            d.told, d.seen = true, clock
            d.word, d.hx, d.hy, d.hz, d.hvx, d.hvy = true, x, y, z, vx, vy
        end
    end
    for _, d in ipairs(crates) do                            -- one he doesn't name stands at home
        if not d.told and clock - d.mine > 0.5 and (d.mx ~= 0 or d.my ~= 0 or d.mz ~= 0) then home(d) end
    end
end)

-- ===== what turns or flies by the clock =====
local function turnTick(d)
    local a = -math.rad(d.speed * (nowMs() / 1000) % 360)
    if a == d.rot then return end
    d.rot, d.cr, d.sr, d.moved = a, math.cos(a), math.sin(a), true
    d.passable = false
    for _, s in ipairs(order) do                             -- it would close on somebody: he walks out of it
        if s.alive and own(s) and s.x > d.bx0 - HALF and s.x < d.bx1 + HALF and s.y > d.by0 - HALF and s.y < d.by1 + HALF and BSP.doors.hits(d, s) then d.passable = true break end
    end
end

local function along(d, at)                                  -- the place that far on its round; the third result: past which corner
    at = at % d.round
    local n = #d.path
    for i = 1, n do
        local a, b = d.path[i], d.path[i % n + 1]
        if at <= a.len or i == n then
            local k = min(1, at / a.len)
            return a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k, a.z + (b.z - a.z) * k, i
        end
        at = at - a.len
    end
end

local function flyTick(d)
    local at = nowMs() / 1000 * d.speed
    local x, y, z, i = along(d, at)
    local x2, y2 = along(d, at + 60)                          -- (it looks a little ahead, so it swings round its corners)
    d.cx, d.cy, d.cz, d.rot, d.moved = x, y, z, atan2(y2 - y, x2 - x) + math.pi, true      -- (a func_tracktrain is built facing west)
    if d.corner and d.corner ~= i and d.path[i].fire then BSP.doors.fire(d.path[i].fire) end
    d.corner = i
end

GM.on('mapLoaded', function()
    crates, due, told = {}, 0, false
    for _, d in ipairs(BSP and BSP.movers or {}) do
        if d.mover == 1 then crates[#crates + 1] = d home(d)
        elseif d.mover == 3 then
            d.round = 0
            for i, a in ipairs(d.path) do
                local b = d.path[i % #d.path + 1]
                a.len = max(0.01, sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + (b.z - a.z) ^ 2))
                d.round = d.round + a.len
            end
        end
    end
end, true)

GM.on('worldTick', function(dt)
    if not BSP or not BSP.movers or #BSP.movers == 0 or dt <= 0 then return end
    if #crates > 0 then crateTick(min(dt, 0.05)) end
    for _, d in ipairs(BSP.movers) do
        if d.mover == 2 and d.speed ~= 0 then turnTick(d) elseif d.mover == 3 and #d.path > 1 then flyTick(d) end
    end
end, true)
