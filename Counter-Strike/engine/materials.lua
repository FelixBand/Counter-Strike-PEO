-- what a surface is made of (metal, wood, tile ...): footsteps, impact sounds, penetration
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- Letters of the game's sound/materials.txt: C concrete, M metal, D dirt, V vent, G grate, T tile, S slosh, W wood, P computer, Y glass,
-- F flesh, N snow. maps/<map>/materials.txt (dev-tools/bsp2port.py) has every face that isn't concrete; without the file all is concrete.
MAT = { doors = {}, used = {}, CELL = 128 }

-- FireBullets3: what a wall leaves of the bullet's penetration power, and what its damage is multiplied by from there on
MAT.PEN = { M = { 0.15, 0.2 }, C = { 0.25 }, G = { 0.5, 0.4 }, V = { 0.5, 0.45 }, T = { 0.65, 0.3 }, P = { 0.4, 0.45 }, W = { 1, 0.6 } }

local function set(vol, pre, a, b)
    local list = { vol = vol }
    for i = a, b do list[#list + 1] = 'cstrike/' .. pre .. i end
    return list
end
-- PM_PlayStepSound (files 1, 3 with one foot, 2, 4 with the other) and EV_HLDM_PlayTextureSound; anything not listed sounds like concrete
local STEP = { C = set(0.5, 'player/pl_step', 1, 4), M = set(0.5, 'player/pl_metal', 1, 4), D = set(0.55, 'player/pl_dirt', 1, 4),
    V = set(0.7, 'player/pl_duct', 1, 4), G = set(0.5, 'player/pl_grate', 1, 4), T = set(0.5, 'player/pl_tile', 1, 4),
    S = set(0.5, 'player/pl_slosh', 1, 4), N = set(0.5, 'player/pl_snow', 1, 4) }
local HIT = { C = set(0.9, 'player/pl_step', 1, 2), M = set(0.9, 'player/pl_metal', 1, 2), D = set(0.9, 'player/pl_dirt', 1, 3),
    V = set(0.5, 'player/pl_duct', 1, 1), G = { vol = 0.9, 'cstrike/player/pl_grate1', 'cstrike/player/pl_grate4' },
    T = set(0.8, 'player/pl_tile', 1, 4), S = set(0.9, 'player/pl_slosh', 1, 4), W = set(0.9, 'debris/wood', 1, 3),
    Y = set(0.8, 'debris/glass', 1, 3), P = set(0.8, 'debris/glass', 1, 3), F = set(1, 'weapons/bullet_hit', 1, 2), N = set(0.7, 'player/pl_snow', 1, 6) }
local RIC, RIC_METAL = set(1, 'weapons/ric', 1, 5), set(1, 'weapons/ric_metal-', 1, 2)
RIC[6] = 'cstrike/weapons/ric_conc-1'
function MAT.preload(add)                                     -- the steps and hits on what this map is made of (reverb.lua decodes them ahead)
    for mat in pairs(MAT.used) do
        for _, list in ipairs({ STEP[mat] or STEP.C, HIT[mat] or HIT.C }) do for _, path in ipairs(list) do add(path) end end
    end
    for i = 1, #RIC do add(RIC[i]) end
end
local HEAR = 1250                                         -- ATTN_NORM

-- ===== the faces ============================================================================================================
-- A face is { x0, y0, z0, x1, y1, z1, letter, nx, ny, nz [, corners] } in a grid of 128 unit cells seen from above; a door's faces are in a
-- short list of their own, relative to its origin. A face without corners is a flat box along the axes: its bounds say it all.
local function addFace(row)
    local mat, door, rest = string.match(row, '^(%u)(%d*) (.+)')
    if not mat then return end
    MAT.used[mat] = true
    local p, n = {}, 0
    for v in string.gmatch(rest, '%S+') do n = n + 1 p[n] = tonumber(v) end
    if n < 6 or n % 3 ~= 0 or (n > 6 and n < 9) then return end
    local f = { 1e9, 1e9, 1e9, -1e9, -1e9, -1e9, mat, 0, 0, 0 }
    for i = 1, n, 3 do
        for k = 0, 2 do f[k + 1], f[k + 4] = min(f[k + 1], p[i + k]), max(f[k + 4], p[i + k]) end
    end
    if n == 6 then
        for k = 1, 3 do if f[k] == f[k + 3] then f[k + 7] = 1 break end end
    else
        local nx, ny, nz = 0, 0, 0
        for i = 1, n, 3 do                                -- Newell's normal: also right when three corners are in line
            local j = i + 3 > n and 1 or i + 3
            nx = nx + (p[i + 1] - p[j + 1]) * (p[i + 2] + p[j + 2])
            ny = ny + (p[i + 2] - p[j + 2]) * (p[i] + p[j])
            nz = nz + (p[i] - p[j]) * (p[i + 1] + p[j + 1])
        end
        local len = sqrt(nx * nx + ny * ny + nz * nz)
        if len < 1 then return end
        f[8], f[9], f[10], f[11] = nx / len, ny / len, nz / len, p
    end
    if door ~= '' then
        local id = tonumber(door)
        MAT.doors[id] = MAT.doors[id] or {}
        table.insert(MAT.doors[id], f)
        return
    end
    local C = MAT.CELL
    for cx = floor((f[1] - 1) / C), floor((f[4] + 1) / C) do
        for cy = floor((f[2] - 1) / C), floor((f[5] + 1) / C) do
            local key = cx * 4096 + cy
            local cell = MAT.grid[key]
            if not cell then cell = {} MAT.grid[key] = cell end
            cell[#cell + 1] = f
        end
    end
end

function MAT.load(count)                                    -- the next faces of the file, so many per frame
    for _ = 1, count do
        local row = MAT.rows and MAT.rows()
        if not row then MAT.rows = nil return end
        addFace(row)
    end
end

GM.on('mapLoaded', function()
    MAT.grid, MAT.doors, MAT.used, MAT.rows = {}, {}, {}, nil
    local file = 'maps/' .. tostring(_G.songPath) .. '/materials.txt'
    if BSP and checkFileExists(file) then MAT.rows = string.gmatch(getTextFromFile(file) or '', '[^\r\n]+') end
end, true)
GM.on('worldTick', function() if MAT.rows then MAT.load(150) end end, true)

-- the face of a list that has this point on it, with the normal the trace found; the points are whole units, so all of it has a unit of play
local function find(list, x, y, z, nx, ny, nz)
    local best, mat = 1.5, nil
    for i = 1, #list do
        local f = list[i]
        if x > f[1] - 1 and x < f[4] + 1 and y > f[2] - 1 and y < f[5] + 1 and z > f[3] - 1 and z < f[6] + 1 then
            local fx, fy, fz, p = f[8], f[9], f[10], f[11]
            if abs(fx * nx + fy * ny + fz * nz) > 0.9 then
                local qx, qy, qz = p and p[1] or f[1], p and p[2] or f[2], p and p[3] or f[3]
                local off = abs((x - qx) * fx + (y - qy) * fy + (z - qz) * fz)
                if off < best then
                    local inside = true
                    if p then
                        local n = #p
                        for a = 1, n, 3 do                -- outside one edge of a convex face = outside
                            local b = a + 3 > n and 1 or a + 3
                            local ex, ey, ez = p[b] - p[a], p[b + 1] - p[a + 1], p[b + 2] - p[a + 2]
                            local wx, wy, wz = x - p[a], y - p[a + 1], z - p[a + 2]
                            local side = (ey * wz - ez * wy) * fx + (ez * wx - ex * wz) * fy + (ex * wy - ey * wx) * fz
                            if side < 0 and side * side > ex * ex + ey * ey + ez * ez then inside = false break end
                        end
                    end
                    if inside then best, mat = off, f[7] end
                end
            end
        end
    end
    return mat
end

-- the letter of what a trace result hit, nil for the sky. Read t before the next traces: they are used in turn.
function MAT.hit(t)
    local x, y, z, nx, ny, nz, d = t.x, t.y, t.z, t.nx, t.ny, t.nz, t.door
    if d then
        local list = MAT.doors[d.id]
        if not list then return 'C' end
        local ax, ay = x - d.cx, y - d.cy
        return find(list, d.cr * ax + d.sr * ay, -d.sr * ax + d.cr * ay, z - d.cz, d.cr * nx + d.sr * ny, -d.sr * nx + d.cr * ny, nz) or 'C'
    end
    if not t.brk and BSP.pointContents(x - nx * 2, y - ny * 2, z - nz * 2) == -6 then return nil end
    local cell = MAT.grid and MAT.grid[floor(x / MAT.CELL) * 4096 + floor(y / MAT.CELL)]
    return cell and find(cell, x, y, z, nx, ny, nz) or 'C'
end

function MAT.at(x, y, z)                                    -- PM_CatagorizeTextureType: straight down from the middle of the body
    if not BSP or not BSP.trace then return 'C' end
    local t = BSP.trace(0, x, y, z + 18, x, y, z - 28)
    return t.fraction < 1 and not t.startsolid and MAT.hit(t) or 'C'
end

-- ===== footsteps ============================================================================================================
local function playStep(path, s, volume)
    if s == me then playCsSound(path, volume) else playAt(path, s.x, s.y, HEAR, volume, nil, s.jumpZ) end
end

function MAT.step(s, volume)                                -- one step on what is under the feet; the volume of a jump or a landing, else its own
    s.leftFoot = not s.leftFoot
    local mat = MAT.at(s.x, s.y, s.jumpZ)
    local set, n = STEP[mat] or STEP.C, (s.leftFoot and 0 or -1) + 2 * getRandomInt(1, 2)      -- (in the game getRandomInt(0, n) never gives 0)
    local path = set[n]
    if mat == 'T' and getRandomInt(1, 5) == 1 then path = 'cstrike/player/pl_tile5' end
    playStep(path, s, volume or set.vol)
end

-- PM_UpdateStepSound, for everybody on every client: a time per surface, whatever the speed. True when a step was made (the bots hear it).
function MAT.walk(s, dt)
    local rise = s.jumpZ - (s.pz or s.jumpZ)
    local climbing, wet = s.ladder and abs(rise) > 150 * dt, BSP and BSP.hasWater
    if s.alive and s.stood and not s.onGround and not s.ladder and rise > 120 * dt and s.speed > 150 and (s.waterlevel or 0) < 2 then
        MAT.step(s, 1)                                      -- PM_Jump: a jump out of a run is one loud step, any other makes no sound
    end
    s.pz, s.stood = s.jumpZ, s.onGround
    s.stepWait = max(0, s.stepWait - dt)
    if not s.alive or s.stepWait > 0 then return false end
    if not climbing and s.speed <= 150 then s.stepWait = 0.4 return false end        -- slow is silent, and the first step after it comes later
    if not climbing and not s.onGround then return false end
    s.stepWait = 0.3
    if climbing then
        s.stepWait = 0.45
        playStep('cstrike/player/pl_ladder' .. getRandomInt(1, 4), s, 0.35)
    elseif wet and BSP.pointContents(s.x, s.y, s.jumpZ + 14.4) == -3 then             -- knee deep (wade): one in four is silent
        s.stepWait, s.wade = 0.6, ((s.wade or 0) + 1) % 4
        if s.wade ~= 1 then playStep('cstrike/player/pl_wade' .. getRandomInt(1, 4), s, 0.65) end
    elseif wet and BSP.pointContents(s.x, s.y, s.jumpZ + 1) == -3 then                -- feet in it (slosh)
        playStep(STEP.S[getRandomInt(1, 4)], s, 0.5)
    else
        MAT.step(s)
    end
    return true
end

-- ===== bullets ==============================================================================================================
-- the sound of a bullet in a wall, and half the time it flies off with a ricochet. Buckshot: a few of the nine are enough.
function MAT.impact(t, mat)
    local now = nowMs()
    if now ~= MAT.frame then MAT.frame, MAT.sounds = now, 0 end
    if MAT.sounds >= 4 then return end
    MAT.sounds = MAT.sounds + 1
    local x, y, z = t.x, t.y, t.z
    if not t.brk or BSP.breakables.byId[t.brk].only then      -- (a breakable that feels it plays its own DamageSound: the same files)
        local set = HIT[mat] or HIT.C
        playAt(set[getRandomInt(1, #set)], x, y, HEAR, set.vol, (95 + getRandomInt(1, 16)) / 100, z)
    end
    if getRandomInt(1, 2) == 1 then
        local set = (mat == 'M' or mat == 'V') and RIC_METAL or RIC
        playAt(set[getRandomInt(1, #set)], x, y, HEAR, 1, nil, z)
    end
end
