addHaxeLibrary("IntMap", "haxe.ds") addHaxeLibrary("StringMap", "haxe.ds")
-- Everything that is specific to a GoldSrc map (.bsp): hull collision and player movement, bot navigation on the
-- .nav mesh, and the 3D view (Away3D, the engine behind Psych Online's 3D stages). Loaded by engine/map.lua.
-- Coordinates are port coordinates (see engine/raw/world.lua): x right, y "down" on the radar, z up. One unit = 1 GoldSrc unit.
local ctx = ...
local PHYS = ctx.PHYS
local sqrt, cos, sin, tan, floor, max, min, abs, huge = math.sqrt, math.cos, math.sin, math.tan, math.floor, math.max,
    math.min, math.abs, math.huge

local W = {}
-- how long the 3D loads take (the game's script engine is slow): logged next to each "3D ..." message
local osClock = (type(os) == 'table' and os.clock) or function() return 0 end
local function took(t0, text) return string.format(' [%.1f s, %.1f MB]', osClock() - t0, #(text or '') / 1048576) end
local name = ctx.map

-- ===== map data ==============================================================================================================
local sec = RAW.world(name)                                 -- (out of the .bsp and the .nav: engine/raw/world.lua)
if not sec then return nil end

-- planes / nodes use the file's 0-based numbering
local pnx, pny, pnz, pd, clipTree, drawTree = unpack(sec.hulls)
local BR = sec.hulls.brush                                  -- a Source map: brushes are traced, not clip hulls (see sweep below)

local EMPTY, SOLID, SKY = -1, -2, -6
local function solidContents(c) return c == SOLID or c == SKY end

local function contentsAt(T, num, x, y, z)
    while num >= 0 do
        local p = T.p[num]
        if pnx[p] * x + pny[p] * y + pnz[p] * z - pd[p] < 0 then num = T.b[num] else num = T.a[num] end
    end
    return num
end

-- ===== SV_RecursiveHullCheck =================================================================================================
local DIST_EPSILON = 0.03125
local T, head, tr                                          -- the hull being traced and its result

local function check(num, f1, f2, x1, y1, z1, x2, y2, z2)
    if num < 0 then
        if solidContents(num) then tr.startsolid = true else tr.allsolid = false end
        return true
    end
    local p = T.p[num]
    local nx, ny, nz, d = pnx[p], pny[p], pnz[p], pd[p]
    local t1 = nx * x1 + ny * y1 + nz * z1 - d
    local t2 = nx * x2 + ny * y2 + nz * z2 - d
    if t1 >= 0 and t2 >= 0 then return check(T.a[num], f1, f2, x1, y1, z1, x2, y2, z2) end
    if t1 < 0 and t2 < 0 then return check(T.b[num], f1, f2, x1, y1, z1, x2, y2, z2) end

    local frac = t1 < 0 and (t1 + DIST_EPSILON) / (t1 - t2) or (t1 - DIST_EPSILON) / (t1 - t2)
    frac = max(0, min(1, frac))
    local fm = f1 + (f2 - f1) * frac
    local mx, my, mz = x1 + (x2 - x1) * frac, y1 + (y2 - y1) * frac, z1 + (z2 - z1) * frac
    local near, far = T.a[num], T.b[num]
    if t1 < 0 then near, far = far, near end

    if not check(near, f1, fm, x1, y1, z1, mx, my, mz) then return false end
    if not solidContents(contentsAt(T, far, mx, my, mz)) then return check(far, fm, f2, mx, my, mz, x2, y2, z2) end
    if tr.allsolid then return false end

    if t1 >= 0 then tr.nx, tr.ny, tr.nz = nx, ny, nz else tr.nx, tr.ny, tr.nz = -nx, -ny, -nz end
    while solidContents(contentsAt(T, head, mx, my, mz)) do          -- shouldn't happen, but back up if it does
        frac = frac - 0.1
        if not (frac >= 0) then break end                          -- (also when a coordinate is not a number)
        fm = f1 + (f2 - f1) * frac
        mx, my, mz = x1 + (x2 - x1) * frac, y1 + (y2 - y1) * frac, z1 + (z2 - z1) * frac
    end
    tr.fraction, tr.x, tr.y, tr.z = fm, mx, my, mz
    return false
end

local D = { list = {}, byName = {}, buttons = {}, pending = {}, acts = {}, broken = {} }       -- doors, buttons, triggers (see ===== doors below)
local models = sec.models                                  -- world first, then solid brush entities (crates that break...)
local MARGIN = { [0] = 1, [1] = 40, [3] = 24 }

-- hull 0 = a point, 1 = standing player, 3 = ducked player. Coordinates are the hull's centre.
-- A trace is called thousands of times a second (movement, bots' line of sight, shots), so it builds no tables: the result is one of POOL_N
-- tables used in turn (the caller reads it before the next few traces; none keeps one longer) and the per-brush result is one scratch table.
-- Allocating them was about 2 MB of garbage a second: the garbage collector then ran every few seconds and the game stuttered.
local POOL_N, POOL, pooled = 32, {}, 0
for i = 1, POOL_N do POOL[i] = { fraction = 1, x = 0, y = 0, z = 0, nx = 0, ny = 0, nz = 0, startsolid = false, allsolid = false } end
local SCRATCH = { fraction = 1, x = 0, y = 0, z = 0, nx = 0, ny = 0, nz = 0, startsolid = false, allsolid = true }


-- ===== a Source map: the brushes of a leaf, as in the Quake 3 trace (CM_TraceThroughTree) ===================================
-- The tree is walked with the box of the hull as an offset on every plane; in a leaf every brush is tested with its planes pushed out by the box.
local sweepRoot, pointHit
if BR then
    local TP, TA, TB = BR.tree.p, BR.tree.a, BR.tree.b
    local leafFirst, leafCount, leafBrush = BR.leafFirst, BR.leafCount, BR.leafBrush
    local bFirst, bNum, bKind, sidePlane = BR.brushFirst, BR.brushNum, BR.brushKind, BR.sidePlane
    local EPS, HALF = DIST_EPSILON, { [0] = { 0, 0, 0 }, [1] = { 16, 16, 36 }, [3] = { 16, 16, 18 } }
    local ALLOW = { shot = {}, noglass = {}, player = {} }         -- kind -> does it stop the trace (kinds: 1 solid, 2 window, 4 grate, 8 player clip, 16 moveable)
    for k = 0, 31 do
        local s, w, g, p, m = k % 2 == 1, floor(k / 2) % 2 == 1, floor(k / 4) % 2 == 1, floor(k / 8) % 2 == 1, floor(k / 16) % 2 == 1
        ALLOW.shot[k], ALLOW.noglass[k], ALLOW.player[k] = s or m or w, s or m, s or m or w or g or p
    end
    local allow, ex, ey, ez, stamp, seen = ALLOW.shot, 0, 0, 0, 0, {}
    local X1, Y1, Z1, X2, Y2, Z2
    local function throughBrush(bi)
        local enter, leave, startOut, getOut, cx, cy, cz = -1, 1, false, false, 0, 0, 0
        local first = bFirst[bi]
        for s = first, first + bNum[bi] - 1 do
            local p = sidePlane[s]
            local nx, ny, nz = pnx[p], pny[p], pnz[p]
            local dist = pd[p] + ex * abs(nx) + ey * abs(ny) + ez * abs(nz)
            local d1 = nx * X1 + ny * Y1 + nz * Z1 - dist
            local d2 = nx * X2 + ny * Y2 + nz * Z2 - dist
            if d2 > 0 then getOut = true end
            if d1 > 0 then startOut = true end
            if d1 > 0 and (d2 >= EPS or d2 >= d1) then return end
            if d1 > 0 or d2 > 0 then
                if d1 > d2 then
                    local f = (d1 - EPS) / (d1 - d2)
                    if f < 0 then f = 0 end
                    if f > enter then enter, cx, cy, cz = f, nx, ny, nz end
                else
                    local f = (d1 + EPS) / (d1 - d2)
                    if f > 1 then f = 1 end
                    if f < leave then leave = f end
                end
            end
        end
        if not startOut then
            tr.startsolid = true
            if not getOut then tr.allsolid = true end
            return
        end
        if enter < leave and enter > -1 and enter < tr.fraction then
            tr.fraction, tr.nx, tr.ny, tr.nz = enter < 0 and 0 or enter, cx, cy, cz
        end
    end
    local function throughLeaf(leaf)
        local first = leafFirst[leaf]
        for i = first, first + leafCount[leaf] - 1 do
            local bi = leafBrush[i]
            if seen[bi] ~= stamp then
                seen[bi] = stamp
                if bNum[bi] > 0 and allow[bKind[bi]] then throughBrush(bi) end
            end
        end
    end
    local function walk(num, p1f, p2f, x1, y1, z1, x2, y2, z2)
        if tr.fraction <= p1f then return end
        if num < 0 then return throughLeaf(-1 - num) end
        local p = TP[num]
        local nx, ny, nz, d = pnx[p], pny[p], pnz[p], pd[p]
        local t1, t2 = nx * x1 + ny * y1 + nz * z1 - d, nx * x2 + ny * y2 + nz * z2 - d
        local off = ex * abs(nx) + ey * abs(ny) + ez * abs(nz)
        if t1 >= off + 1 and t2 >= off + 1 then return walk(TA[num], p1f, p2f, x1, y1, z1, x2, y2, z2) end
        if t1 < -off - 1 and t2 < -off - 1 then return walk(TB[num], p1f, p2f, x1, y1, z1, x2, y2, z2) end
        local side, frac, frac2
        if t1 < t2 then
            local idist = 1 / (t1 - t2)
            side, frac2, frac = 1, (t1 + off + EPS) * idist, (t1 - off + EPS) * idist
        elseif t1 > t2 then
            local idist = 1 / (t1 - t2)
            side, frac2, frac = 0, (t1 - off - EPS) * idist, (t1 + off + EPS) * idist
        else
            side, frac, frac2 = 0, 1, 0
        end
        frac, frac2 = max(0, min(1, frac)), max(0, min(1, frac2))
        local midf = p1f + (p2f - p1f) * frac
        local mx, my, mz = x1 + frac * (x2 - x1), y1 + frac * (y2 - y1), z1 + frac * (z2 - z1)
        walk(side == 0 and TA[num] or TB[num], p1f, midf, x1, y1, z1, mx, my, mz)
        midf = p1f + (p2f - p1f) * frac2
        mx, my, mz = x1 + frac2 * (x2 - x1), y1 + frac2 * (y2 - y1), z1 + frac2 * (z2 - z1)
        walk(side == 0 and TB[num] or TA[num], midf, p2f, mx, my, mz, x2, y2, z2)
    end
    -- fills tr (set by the caller, like check does): fraction, x y z, nx ny nz, startsolid, allsolid
    function sweepRoot(hull, head, x1, y1, z1, x2, y2, z2, skipGlass)
        local h = HALF[hull]
        ex, ey, ez = h[1], h[2], h[3]
        allow = hull == 0 and (skipGlass and ALLOW.noglass or ALLOW.shot) or ALLOW.player
        stamp = stamp + 1
        X1, Y1, Z1, X2, Y2, Z2 = x1, y1, z1, x2, y2, z2
        tr.allsolid = false
        walk(head, 0, 1, x1, y1, z1, x2, y2, z2)
        if tr.allsolid then tr.fraction = 0 end
        local f = tr.fraction
        tr.x, tr.y, tr.z = x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f
    end
    function pointHit(hull, head, x, y, z)                  -- is the hull, with its centre here, in a brush of this model?
        local keep = tr
        tr = SCRATCH
        tr.fraction, tr.nx, tr.ny, tr.nz, tr.startsolid, tr.allsolid = 1, 0, 0, 0, false, false
        sweepRoot(hull, head, x, y, z, x, y, z)
        local hit = tr.startsolid
        tr = keep
        return hit
    end
end

local function trace(hull, x1, y1, z1, x2, y2, z2, worldOnly, skipGlass)
    pooled = pooled % POOL_N + 1
    local best = POOL[pooled]
    best.fraction, best.x, best.y, best.z, best.nx, best.ny, best.nz, best.startsolid, best.allsolid, best.brk, best.door = 1, x2, y2, z2, 0, 0, 0, false, false, nil, nil
    local lox, hix, loy, hiy, loz, hiz = min(x1, x2), max(x1, x2), min(y1, y2), max(y1, y2), min(z1, z2), max(z1, z2)
    local m = MARGIN[hull] + 24
    T = hull == 0 and drawTree or clipTree
    for i = 1, worldOnly and 1 or #models do
        local r = models[i]
        if i == 1 or (not r.broken and not (skipGlass and r[skipGlass]) and hix > r[5] - m and lox < r[8] + m and hiy > r[6] - m and loy < r[9] + m and hiz > r[7] - 48
                and loz < r[10] + 48) then
            head = r[hull + 1]
            tr = SCRATCH
            tr.fraction, tr.x, tr.y, tr.z, tr.nx, tr.ny, tr.nz, tr.startsolid, tr.allsolid = 1, x2, y2, z2, 0, 0, 0, false, true
            if BR then sweepRoot(hull, head, x1, y1, z1, x2, y2, z2, skipGlass) else check(head, 0, 1, x1, y1, z1, x2, y2, z2) end
            if tr.startsolid then best.startsolid = true end
            if tr.allsolid then
                best.allsolid, best.fraction, best.x, best.y, best.z = true, 0, x1, y1, z1
                best.brk = r.brk
            elseif tr.fraction < best.fraction then
                best.fraction, best.x, best.y, best.z = tr.fraction, tr.x, tr.y, tr.z
                best.nx, best.ny, best.nz = tr.nx, tr.ny, tr.nz
                best.brk = r.brk                                -- nil unless this is a breakable (grate, glass, crate...)
            end
        end
    end
    local ds = D.list                                       -- doors: traced in their own space, where the brush model is at rest
    for i = 1, worldOnly and 0 or #ds do
        local d = ds[i]
        if not d.passable and not (skipGlass and d[skipGlass]) and hix > d.bx0 - m and lox < d.bx1 + m and hiy > d.by0 - m and loy < d.by1 + m and hiz > d.bz0 - 48
                and loz < d.bz1 + 48 then
            local cx, cy, cz, cr, sr, tx, ty = d.cx, d.cy, d.cz, d.cr, d.sr, d.tx, d.ty
            local ax, ay, bx, by = x1 - cx, y1 - cy, x2 - cx, y2 - cy
            head = d.h[hull + 1]
            tr = SCRATCH
            tr.fraction, tr.x, tr.y, tr.z, tr.nx, tr.ny, tr.nz, tr.startsolid, tr.allsolid = 1, x2, y2, z2, 0, 0, 0, false, true
            local u1, v1, w1, u2, v2, w2 = cr * ax + sr * ay + tx, -sr * ax + cr * ay + ty, z1 - cz, cr * bx + sr * by + tx, -sr * bx + cr * by + ty, z2 - cz
            if BR then sweepRoot(hull, head, u1, v1, w1, u2, v2, w2, skipGlass) else check(head, 0, 1, u1, v1, w1, u2, v2, w2) end
            if tr.startsolid then best.startsolid = true end
            if tr.allsolid then
                best.allsolid, best.fraction, best.x, best.y, best.z = true, 0, x1, y1, z1
                best.brk = d.brk
            elseif tr.fraction < best.fraction then
                local f = tr.fraction
                best.fraction, best.x, best.y, best.z = f, x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f
                best.nx, best.ny, best.nz = cr * tr.nx - sr * tr.ny, sr * tr.nx + cr * tr.ny, tr.nz
                best.brk, best.door = d.brk, d                  -- (brk: a crate that can be pushed and broken)
            end
        end
    end
    if W.props and not worldOnly and skipGlass ~= 'clear' then W.propTrace(best, hull, x1, y1, z1, x2, y2, z2) end      -- barrels and boxes (engine/props.lua): sets best.prop
    return best
end
W.trace = trace

function W.trace(h, x1, y1, z1, x2, y2, z2) return trace(h, x1, y1, z1, x2, y2, z2) end

-- a MOVETYPE_TOSS point (the dropped bomb): gravity 800, it slides along what it hits and stops at its first floor contact
function W.toss(x, y, z, vx, vy, vz, dt)
    vz = vz - 800 * dt
    local nx, ny, nz = x + vx * dt, y + vy * dt, z + vz * dt
    local t = trace(0, x, y, z, nx, ny, nz)
    if t.fraction >= 1 then return nx, ny, nz, vx, vy, vz, false end
    if t.startsolid or t.allsolid then return x, y, z, 0, 0, 0, true end
    if (t.nz or 0) > 0.7 then return t.x, t.y, t.z, 0, 0, 0, true end
    local d = vx * (t.nx or 0) + vy * (t.ny or 0) + vz * (t.nz or 0)
    return t.x, t.y, t.z, vx - (t.nx or 0) * d, vy - (t.ny or 0) * d, vz - (t.nz or 0) * d, false
end
function W.los(x1, y1, z1, x2, y2, z2) return trace(0, x1, y1, z1, x2, y2, z2).fraction >= 1 end
-- what the bots see with (UTIL_TraceLine ignore_glass): translucent breakables do not block it. Unbreakable glass is FL_WORLDBRUSH and does.
function W.sight(x1, y1, z1, x2, y2, z2) return trace(0, x1, y1, z1, x2, y2, z2, false, 'glass').fraction >= 1 end
-- a glow (engine/lights.lua) shines through more: every brush with a rendermode, so fences and wires too, and models (PM_GLASS_IGNORE, PM_STUDIO_IGNORE)
function W.glowSight(x1, y1, z1, x2, y2, z2) return trace(0, x1, y1, z1, x2, y2, z2, false, 'clear').fraction >= 1 end

-- horizontal distance a bullet flies before it meets the map
function W.bulletDistance(x, y, z, dx, dy, slope, flat)
    local t = trace(0, x, y, z, x + dx * flat, y + dy * flat, z + slope * flat)
    return flat * t.fraction
end

function W.onFloor(s)                                      -- a floor within a step under the whole body, not just under its middle
    local half = s.duck and 18 or 36
    local t = trace(s.duck and 3 or 1, s.x, s.y, s.jumpZ + half + 2, s.x, s.y, s.jumpZ + half - 20)
    return t.startsolid or t.fraction < 1
end

function W.floorUnder(x, y, z)                             -- height of the ground below a point
    local t = trace(0, x, y, z + 8, x, y, z - 2000)
    return t.z
end

-- ===== doors, buttons and trigger volumes (func_door, func_door_rotating, func_button, trigger_multiple / once) =============
-- Every door is a brush model with its own clip hulls. It is traced in its own space: the point is moved
-- back by the door's current offset and turned back by its angle, so a swinging or sliding door collides like the real thing.
-- The game script calls W.doorTick every frame and W.use when a body presses E; the result is the same on every client because
-- touches come from positions everybody can see, and the host's door snapshot (W.doorSnapshot) corrects any drift.
local function bit(v, b) return floor(v / b) % 2 == 1 end
local TOUCH, USE_REACH = 18, 72

function D.place(d)
    local p = d.p
    d.cx, d.cy, d.cz = d.px + d.mx * p, d.py + d.my * p, d.pz + d.mz * p
    d.rot = d.kind == 1 and p * d.phiOpen or 0
    d.cr, d.sr = cos(d.rot), sin(d.rot)
    d.moved = true
end

function D.reset()
    for _, d in ipairs(D.list) do
        d.startOpen = bit(d.flags, 1) and d.kind == 1       -- (a sliding one has its ends swapped, below)
        d.p, d.state, d.sign, d.timer = d.startOpen and 1 or 0, d.startOpen and 2 or 0, 1, nil
        d.noTimer = d.startOpen
        d.phiOpen = -math.rad(d.turn)
        D.place(d)
    end
    for _, b in ipairs(D.buttons) do b.cd, b.fired, b.lit = 0, false, false end
    D.pending = {}
end

for i, r in ipairs(sec.doors or {}) do
    local d = { id = i, kind = r[1], h = { r[2], r[3], r[4], r[5] }, px = r[6], py = r[7], pz = r[8], tx = r[9], ty = r[10],
        mx = r[11], my = r[12], mz = r[13], turn = r[14], speed = max(1, r[15]), wait = r[16], flags = r[17],
        bx0 = r[18], by0 = r[19], bz0 = r[20], bx1 = r[21], by1 = r[22], bz1 = r[23],
        rx0 = r[24], ry0 = r[25], rz0 = r[26], rx1 = r[27], ry1 = r[28], rz1 = r[29], name = r[30], target = r[31],
        moveSnd = tonumber(r[32]) or 0, stopSnd = tonumber(r[33]) or 0 }
    if d.kind == 0 and bit(d.flags, 1) then                                          -- SF_DOOR_START_OPEN: the open place is where it rests, and a trip goes
        d.px, d.py, d.pz = d.px + d.mx, d.py + d.my, d.pz + d.mz                     -- to the other end and comes back (the lift of as_oilrig)
        d.rx0, d.ry0, d.rz0, d.rx1, d.ry1, d.rz1 = d.rx0 + d.mx, d.ry0 + d.my, d.rz0 + d.mz, d.rx1 + d.mx, d.ry1 + d.my, d.rz1 + d.mz
        d.mx, d.my, d.mz = -d.mx, -d.my, -d.mz
    end
    d.passable = bit(d.flags, 8)                                                     -- curtains: you walk straight through
    d.len = d.kind == 1 and abs(d.turn) or sqrt(d.mx * d.mx + d.my * d.my + d.mz * d.mz)
    d.radius = (d.bx1 - d.bx0) / 2
    d.vertical = d.kind == 0 and d.mz ~= 0
    d.touches = d.kind ~= 2 and d.name == '-' and not bit(d.flags, 256)             -- no name and not "use only": opens when touched
    d.useOnly = d.kind ~= 2 and bit(d.flags, 256)
    D.list[i] = d
    if d.name ~= '-' then D.byName[d.name] = D.byName[d.name] or {}; table.insert(D.byName[d.name], d) end
end
for i, r in ipairs(sec.usables or {}) do
    local b = { id = i, kind = r[1], x0 = r[2], y0 = r[3], z0 = r[4], x1 = r[5], y1 = r[6], z1 = r[7], flags = r[8], wait = r[9],
        delay = r[10], name = r[11], target = r[12], sounds = tonumber(r[13]) or 0, cd = 0, fired = false }
    b.touch = b.kind == 2 or bit(b.flags, 256)
    D.buttons[i] = b
end
D.reset()

-- the door's box right now (rest box moved by the open fraction); rotating doors: a circle round the pivot, read by the callers
local function doorBox(d)
    local p = d.p
    return d.rx0 + d.mx * p, d.ry0 + d.my * p, d.rz0 + d.mz * p, d.rx1 + d.mx * p, d.ry1 + d.my * p, d.rz1 + d.mz * p
end
D.box = doorBox                                            -- (the bots look for closed doors: gamemodes/counter-strike/ai.lua)

local function near(d, x, y, z, margin)                    -- is a body (feet at z, 72 tall) touching the door?
    local x0, y0, z0, x1, y1, z1 = doorBox(d)
    if z + 72 < z0 - 2 or z > z1 + 2 then return false end
    if d.kind == 1 then
        local dx, dy = x - d.px, y - d.py
        local r = d.radius + margin
        return dx * dx + dy * dy < r * r
    end
    return x > x0 - margin and x < x1 + margin and y > y0 - margin and y < y1 + margin
end

-- the sounds of doors and buttons (CBaseDoor::Spawn, ButtonSound): the files are the Half-Life ones (valve/sound)
local have = {}
local function sound(path, x, y)
    if have[path] == nil then have[path] = checkFileExists('sounds/' .. path .. '.ogg') and true or false end
    if have[path] then playAt(path, x, y, 1500, 1) end
end
local BUTTON_SOUND = { 'button1', 'button2', 'button3', 'button4', 'button5', 'button6', 'button7', 'button8', 'button9', 'button10', 'button11',
    'latchlocked1', 'latchunlocked1', 'lightswitch2', [21] = 'lever1', [22] = 'lever2', [23] = 'lever3', [24] = 'lever4', [25] = 'lever5' }
local function buttonSound(n, x, y) sound('cstrike/buttons/' .. (BUTTON_SOUND[n] or 'button9'), x, y) end      -- ButtonSound (an unknown number: button9)
local function doorSound(d, name, n)
    if n and n > 0 and n <= (name == 'doormove' and 10 or 8) then
        local x0, y0, _, x1, y1 = doorBox(d)
        sound('cstrike/doors/' .. name .. n, (x0 + x1) / 2, (y0 + y1) / 2)
    end
end

local function inBox(b, x, y, z, margin)
    return x > b.x0 - margin and x < b.x1 + margin and y > b.y0 - margin and y < b.y1 + margin and z + 72 > b.z0 and z < b.z1 + 2
end

function D.open(d, who)                                    -- DoorActivate: open, or extend the wait, or (toggle doors) close
    if d.kind == 2 then return end
    if d.state == 1 then return end
    if d.state == 2 then
        if d.noTimer or bit(d.flags, 32) then d.state, d.noTimer = 3, false doorSound(d, 'doormove', d.moveSnd)
        elseif d.wait >= 0 then d.timer = d.wait end
        return
    end
    if d.state == 0 then
        d.sign = 1
        if d.kind == 1 and who and not bit(d.flags, 16) then       -- swing away from whoever opened it
            local vx, vy = who.x - d.px, who.y - d.py
            local fx, fy = cos(who.ang or 0), sin(who.ang or 0)
            if vx * fy - vy * fx > 0 then d.sign = -1 end
        end
        d.phiOpen = -math.rad(d.turn) * d.sign
    end
    d.state = 1                                            -- closed or closing: (re)open
    if (d.unlocked or 0) > 0 then buttonSound(d.unlocked, d.px, d.py) end
    doorSound(d, 'doormove', d.moveSnd)
end

function D.fire(name, who)
    for _, d in ipairs(D.byName[name] or {}) do D.open(d, who) end
    for _, r in ipairs(D.acts[name] or {}) do              -- the rest of what has that name (@logic)
        if r[1] == 'relay' then D.pending[#D.pending + 1] = { t = r[3], name = r[4], who = who }
        elseif r[1] == 'sound' then if W.onSound then W.onSound(r) end
        elseif r[1] == 'view' then if W.onView then W.onView(r, who) end
        elseif r[1] == 'boom' then
            W.explode(r[3], r[4], r[5], r[6] * 3.5, r[6])
            if W.onExplode then W.onExplode(r[3], r[4], r[5], r[6]) end
        elseif r[1] == 'break' then D.shatter(r[3])
        end
    end
end

local function push(b, who, delay)
    if delay > 0 then D.pending[#D.pending + 1] = { t = delay, name = b.target, who = who }
    else D.fire(b.target, who) end
end

function D.press(b, who)                                   -- a button or trigger goes off
    if b.cd > 0 or b.fired then return false end
    if b.wait < 0 then b.fired = true else b.cd = max(b.wait, 0.05) end
    b.lit = not b.lit
    if b.kind == 1 then
        if not b.logic or b.sounds > 0 then buttonSound(b.sounds, (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2) end
    end
    if b.message and W.onMessage then W.onMessage(b.message, who) end
    push(b, who, b.delay)
    return true
end

-- E: the closest button or use-only door in front of you. Returns kind ('B' button, 'D' door) and its id, for the network
function D.use(x, y, eyeZ, yaw, who)                       -- without who it only says what there is to use
    local best, bk, bd = nil, nil, USE_REACH
    local fx, fy = cos(yaw or 0), sin(yaw or 0)
    local function consider(kind, id, x0, y0, z0, x1, y1, z1, cx, cy)
        local dx, dy, dz = max(x0 - x, 0, x - x1), max(y0 - y, 0, y - y1), max(z0 - eyeZ, 0, eyeZ - z1)
        local dist = sqrt(dx * dx + dy * dy + dz * dz)
        if dist >= bd then return end
        local ux, uy = cx - x, cy - y
        local len = sqrt(ux * ux + uy * uy)
        if dist > 24 and len > 1 and (ux * fx + uy * fy) / len < 0.3 then return end          -- behind you
        best, bk, bd = id, kind, dist
    end
    for _, b in ipairs(D.buttons) do
        if b.kind == 1 and not b.touch and b.cd <= 0 and not b.fired then
            consider('B', b.id, b.x0, b.y0, b.z0, b.x1, b.y1, b.z1, (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2)
        end
    end
    for _, d in ipairs(D.list) do
        if d.useOnly then
            if d.kind == 1 then
                consider('D', d.id, d.px - d.radius, d.py - d.radius, d.rz0, d.px + d.radius, d.py + d.radius, d.rz1, d.px, d.py)
            else
                local x0, y0, z0, x1, y1, z1 = doorBox(d)
                consider('D', d.id, x0, y0, z0, x1, y1, z1, (x0 + x1) / 2, (y0 + y1) / 2)
            end
        end
    end
    if not best then return nil end
    if who then D.useById(bk, best, who) end
    return bk, best
end

function D.useById(kind, id, who)                          -- also the receiving end of another player's E
    id = tonumber(id)
    if kind == 'B' then
        local b = D.buttons[id]
        if b then D.press(b, who) end
    elseif kind == 'D' then
        local d = D.list[id]
        if d then D.open(d, who) end
    end
end

-- does the door's hull contain this body right now?
local function hits(d, s)
    if d.passable then return false end
    local hull, half = 1, 36
    if s.hullDuck then hull, half = 3, 18 end
    local qx, qy = s.x - d.cx, s.y - d.cy
    local px, py, pz = d.cr * qx + d.sr * qy + d.tx, -d.sr * qx + d.cr * qy + d.ty, s.jumpZ + half - d.cz
    if BR then return pointHit(hull, d.h[hull + 1], px, py, pz) end
    return solidContents(contentsAt(clipTree, d.h[hull + 1], px, py, pz))
end

-- does this body push against the door itself (not just stand near it)?
local touching = {}
local function against(d, s)
    local x, y, hit = s.x, s.y, false
    touching.hullDuck, touching.jumpZ = s.hullDuck, s.jumpZ
    for i = 0, 3 do
        touching.x, touching.y = x + (i == 0 and 3 or i == 1 and -3 or 0), y + (i == 2 and 3 or i == 3 and -3 or 0)
        hit = hit or hits(d, touching)
    end
    return hit
end

function D.tick(dt, bodies, own)
    if #D.list + #D.buttons + #D.pending == 0 then return end
    local alive = {}
    for _, s in ipairs(bodies) do if s.alive then alive[#alive + 1] = s end end
    -- buttons and trigger volumes
    for _, b in ipairs(D.buttons) do
        if b.cd > 0 then b.cd = b.cd - dt end
        if b.touch and b.cd <= 0 and not b.fired then
            for _, s in ipairs(alive) do
                if inBox(b, s.x, s.y, s.jumpZ, b.kind == 1 and 20 or b.message and 22 or 16) then D.press(b, s) break end      -- (a volume is touched by the body: 16 = half its width; the clip brush before a locked door keeps you up to 5 units further off)
            end
        end
    end
    for i = #D.pending, 1, -1 do
        local q = D.pending[i]
        q.t = q.t - dt
        if q.t <= 0 then table.remove(D.pending, i) D.fire(q.name, q.who) end
    end
    -- doors
    for _, d in ipairs(D.list) do
        if d.touches and bit(d.flags, 32) then              -- "toggle": it waits for the next touch to close, so a touch counts once
            local touch
            for _, s in ipairs(alive) do if near(d, s.x, s.y, s.jumpZ, TOUCH) and against(d, s) then touch = s break end end
            if touch and not d.touched and (d.state == 0 or d.state == 2) then D.open(d, touch) end
            d.touched = touch ~= nil
        elseif d.touches and d.state ~= 1 and (d.state ~= 2 or d.wait >= 0) then
            for _, s in ipairs(alive) do
                if near(d, s.x, s.y, s.jumpZ, TOUCH) then D.open(d, s) break end
            end
        elseif d.kind ~= 2 and not d.touches and not d.useOnly and (d.locked or 0) > 0 then      -- worked from elsewhere: it only rattles (DoorTouch)
            d.rattle = (d.rattle or 0) - dt
            for _, s in ipairs(alive) do
                if d.rattle <= 0 and near(d, s.x, s.y, s.jumpZ, TOUCH) and against(d, s) then d.rattle = 3 buttonSound(d.locked, d.px, d.py) end
            end
        end
        local old = d.p
        if d.state == 2 then
            if d.timer and not d.noTimer then
                d.timer = d.timer - dt
                if d.timer <= 0 then d.state, d.timer = 3, nil doorSound(d, 'doormove', d.moveSnd) end
            end
        elseif d.state == 1 or d.state == 3 then
            local step = d.len > 0 and d.speed * dt / d.len or 1
            local oldTop = select(6, doorBox(d))
            local riders = {}
            if d.vertical then
                local x0, y0, z0, x1, y1, z1 = doorBox(d)
                for _, s in ipairs(alive) do
                    if (s.onGround or not own(s)) and s.jumpZ > z1 - 26 and s.jumpZ < z1 + 6 and s.x > x0 - 8 and s.x < x1 + 8 and s.y > y0 - 8
                            and s.y < y1 + 8 then riders[#riders + 1] = s end
                end
            end
            d.p = d.state == 1 and min(1, d.p + step) or max(0, d.p - step)
            D.place(d)
            local lift = select(6, doorBox(d)) - oldTop
            for _, s in ipairs(riders) do if own(s) then s.jumpZ = s.jumpZ + lift end end   -- (the others tell us where they are)
            local blocked = false
            for _, s in ipairs(alive) do
                local rider = false
                for _, r in ipairs(riders) do if r == s then rider = true end end
                if not rider and hits(d, s) then blocked = s break end
            end
            if blocked then                                -- somebody is in the way: back off and go the other way
                d.p = old
                D.place(d)
                if d.wait >= 0 then d.state = d.state == 1 and 3 or 1 end      -- (one that never comes back by itself keeps pushing)
                if (d.dmg or 0) > 0 and own(blocked) and W.onTouchHurt then W.onTouchHurt(blocked, d.dmg, 'legs') end
            elseif d.p >= 1 then
                d.p, d.state = 1, 2
                d.timer = d.wait >= 0 and not bit(d.flags, 32) and d.wait or nil
                doorSound(d, 'doorstop', d.stopSnd)
                D.place(d)
            elseif d.p <= 0 then
                d.p, d.state = 0, 0
                D.place(d)
                doorSound(d, 'doorstop', d.stopSnd)
            end
        end
    end
    if type(_G.w3Door) == 'function' then
        for _, d in ipairs(D.list) do
            if d.moved then
                d.moved = false
                w3Door(d.id, d.cx, d.cz, -d.cy, math.deg(d.rot))
            end
        end
    end
end

function D.snapshot()
    local out = {}
    for _, d in ipairs(D.list) do
        if d.kind ~= 2 then out[#out + 1] = string.format('%d:%d:%.2f:%d', d.id, d.state, d.p, d.sign) end
    end
    return table.concat(out, ',')
end

function D.apply(str)                                      -- the host's view of every door (sent every 2 s)
    for item in string.gmatch(str or '', '[^,]+') do
        local id, st, p, sg = string.match(item, '(%d+):(%d):([%d%.]+):(-?%d)')
        local d = D.list[tonumber(id or 0)]
        if d then
            st, p, sg = tonumber(st), tonumber(p), tonumber(sg)
            if st ~= d.state or sg ~= d.sign or abs(p - d.p) > 0.12 then
                d.state, d.p, d.sign = st, p, sg
                d.phiOpen = -math.rad(d.turn) * sg
                d.noTimer = false
                if st == 2 and d.wait >= 0 and not bit(d.flags, 32) then d.timer = d.wait end
                D.place(d)
            end
        end
    end
end

function D.draw()                                          -- put every door mesh where it belongs (after the view exists)
    if type(_G.w3Door) ~= 'function' then return end
    for _, d in ipairs(D.list) do d.moved = false w3Door(d.id, d.cx, d.cz, -d.cy, math.deg(d.rot)) end
end

D.hits = hits
W.doors = D
W.sprites = sec.sprites or {}                              -- env_glow, env_sprite (engine/lights.lua)
for _, r in ipairs(sec.clear or {}) do                      -- the brushes a glow shines through: 0 a row of @models, 1 a door
    local b = r[1] == 1 and D.list[r[2]] or r[1] == 0 and models[r[2]]
    if b then b.clear = true end
end
W.ambients = sec.ambients or {}                            -- ambient_generic: x y z volume pitch flags wav (engine/map.lua AMB)
function W.nearTrigger(x, y, z)                              -- a trigger volume that works a door is within reach (a keypad)
    for _, b in ipairs(D.buttons) do if b.kind == 2 and not b.logic and inBox(b, x, y, z, 48) then return true end end
    return false
end
D.drawAll = D.draw
W.doorTick, W.use, W.doorReset, W.doorSnapshot, W.doorApply = D.tick, D.use, D.reset, D.snapshot, D.apply
W.useById = D.useById

-- ===== what else the map's triggers do (@logic; the rows are made by logicRows in engine/raw/world.lua) ====================
-- Sounds, chains of relays, security cameras, explosions, trigger_hurt, sparks. Like the doors, every client works them out from
-- the positions it sees. Names lead to rows in D.acts, which D.fire reads.
do
    local starts, sites, hurts, sparks, loops, hurtIn = {}, {}, {}, {}, {}, 0
    for _, r in ipairs(sec.logic or {}) do
        local k = r[1]
        local box = { kind = k == 'button' and 1 or 2, x0 = r[2], y0 = r[3], z0 = r[4], x1 = r[5], y1 = r[6], z1 = r[7], arg = r[8] }
        if k == 'trigger' or k == 'button' then
            local b = box
            b.id, b.flags, b.wait, b.delay, b.target, b.logic, b.cd, b.fired = #D.buttons + 1, r[8], r[9], r[10], r[11], true, 0, false
            b.touch = k == 'trigger' or bit(b.flags, 256)
            if k == 'button' then b.sounds = tonumber(r[12]) or 0
            elseif r[12] ~= '-' then b.message = string.gsub(tostring(r[12]), '_', ' ') end
            D.buttons[b.id] = b
        elseif k == 'start' then starts[#starts + 1] = r
        elseif k == 'broken' then D.broken[r[2]] = r[3]
        elseif k == 'door' then
            local d = D.list[r[2]]
            if d then d.dmg, d.locked, d.unlocked = r[3], r[4], r[5] end
        elseif k == 'bomb' then sites[#sites + 1] = box
        elseif k == 'hurt' then hurts[#hurts + 1] = box
        elseif k == 'spark' then sparks[#sparks + 1] = { x = r[2], y = r[3], z = r[4], wait = r[5], t = math.random() * r[5] }
        elseif r[2] then
            D.acts[r[2]] = D.acts[r[2]] or {}
            table.insert(D.acts[r[2]], r)
            if k == 'sound' and not bit(r[8], 32) and not bit(r[8], 16) then loops[#loops + 1] = r end
        end
    end

    function W.doorTick(dt, bodies, own)
        D.tick(dt, bodies, own)
        hurtIn = hurtIn - dt
        if #hurts > 0 and hurtIn <= 0 then                  -- CBaseTrigger::HurtTouch: half the damage, twice a second
            hurtIn = 0.5
            for _, b in ipairs(hurts) do
                for _, s in ipairs(bodies) do
                    if s.alive and own(s) and inBox(b, s.x, s.y, s.jumpZ, 16) and W.onTouchHurt then W.onTouchHurt(s, b.arg / 2, 'legs') end
                end
            end
        end
        for _, k in ipairs(sparks) do                       -- env_spark
            k.t = k.t - dt
            if k.t <= 0 then
                k.t = 0.1 + math.random() * k.wait
                sound('cstrike/buttons/spark' .. math.random(6), k.x, k.y)
                if type(_G.FX) == 'table' and FX.sparks then FX.sparks(k.x, k.y, k.z, 0, 0, 1, 8) end
            end
        end
    end

    function W.bombed(x, y, z)                              -- the bomb went off: func_bomb_target fires its target
        for _, b in ipairs(sites) do if inBox(b, x, y, z, 32) then D.fire(b.arg) return end end
    end

    function W.doorReset()
        D.reset()
        for _, r in ipairs(loops) do if W.onSound then W.onSound(r, true) end end      -- a radio that was shot plays again
        for _, r in ipairs(starts) do D.pending[#D.pending + 1] = { t = r[2], name = r[3] } end
    end
end

-- ===== breakables (func_breakable: vent grates, glass, crates) =====================================================================
-- A breakable is a solid brush model (one of @models) with health. Bullets, the knife and grenades hurt it; when it breaks it leaves
-- the collision (the trace skips it) and the screen. Every client runs the same shots, so they break it together, and the host's
-- snapshot (added to the door snapshot) catches anyone who disagreed. A new round puts them all back.
-- "Only trigger" ones (the walls and crates of a bomb site) nothing hurts: a trigger or the bomb breaks them (D.shatter, from @logic).
local B = { list = {}, byId = {}, clock = 0 }

for _, r in ipairs(sec.breakables or {}) do
    local m = models[r[1]]
    if m then
        local b = { id = r[5], m = m, hp0 = r[2], hp = r[2], material = r[3], flags = r[4], alpha = r[6], directed = r[7] == 1,
            magnitude = r[8] or 0, tag = r[9] or 1000 + r[5] }
        if bit(b.flags, 1) then b.only, b.hp0, b.hp = true, 1e8, 1e8 end
        m.brk = b.id
        m.glass = (b.alpha ~= nil and b.alpha < 255) or (b.alpha == nil and b.material == 0)   -- rendermode texture/additive: you see through it
        B.list[#B.list + 1] = b
        B.byId[b.id] = b
    end
end

function B.show(b, on)
    if type(_G.w3Show) == 'function' then w3Show(b.tag, on) end
end

function B.reset()
    if W.gibs then W.gibs.list = {} end
    for _, b in ipairs(B.list) do
        if b.m.broken then b.m.broken = false B.show(b, true) end
        b.hp, b.fall = b.hp0, nil
    end
end

-- CBreakable::TakeDamage + Die. (ox, oy, oz): where the damage came from (the shooter, the explosion).
function B.hurt(id, amount, ox, oy, oz)                    -- true when this broke it
    local b = B.byId[id]
    if not b or b.m.broken or not amount or amount <= 0 or b.only and amount < 1e9 then return false end
    b.hp = b.hp - amount
    if b.hp > 0 then
        W.gibs.sndDamage(b)
        return false
    end
    local m = b.m
    m.broken = true
    B.show(b, false)
    W.gibs.burst(b, ox, oy, oz)
    local cx, cy, cz = (m[5] + m[8]) / 2, (m[6] + m[9]) / 2, (m[7] + m[10]) / 2
    if b.material ~= 5 and W.onBreak then W.onBreak(cx, cy, cz, b.material) end      -- TheBots->OnEvent(EVENT_BREAK_*): not for ceiling tiles
    if D.broken[id] then D.fire(D.broken[id]) end
    if b.magnitude > 0 then                                -- explodemagnitude: an env_explosion where it stood (ExplosionCreate)
        W.explode(cx, cy, cz, b.magnitude * 3.5, b.magnitude)
        if W.onExplode then W.onExplode(cx, cy, cz, b.magnitude) end
    end
    return true
end

-- a bullet from (x, y, z): how far it flies before the map stops it. It hurts a breakable it meets (damage) and goes on through it
-- once that breaks. Second result: the trace that stopped it (what it hit), nil when nothing did.
function W.shoot(x, y, z, dx, dy, slope, flat, damage)
    local used, ox, oy, oz = 0, x, y, z
    for _ = 1, 4 do
        local rem = flat - used
        if rem <= 0 then return flat end
        local t = trace(0, x, y, z, x + dx * rem, y + dy * rem, z + slope * rem)
        local dist, brk, hx, hy, hz = used + rem * t.fraction, t.brk, t.x, t.y, t.z      -- B.hurt traces again (the debris): read t first
        if W.props and t.prop and damage and damage > 0 then W.onProp(t.prop, damage, dx, dy, slope) end
        if not brk or not damage or damage <= 0 or not B.hurt(brk, damage, ox, oy, oz) then return dist, t.fraction < 1 and t or nil end
        x, y, z, used = hx, hy, hz, dist
    end
    return used
end

function W.explode(x, y, z, radius, damage)                  -- an explosion: everything breakable within reach and in sight
    for _, b in ipairs(B.list) do
        local m = b.m
        if not m.broken and not b.only then
            local px, py, pz = max(m[5], min(x, m[8])), max(m[6], min(y, m[9])), max(m[7], min(z, m[10]))
            local d = sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2)
            if d < radius then
                local t = trace(0, x, y, z, px, py, pz)
                if t.fraction >= 1 or t.brk == b.id then B.hurt(b.id, damage * (1 - d / radius), x, y, z) end
            end
        end
    end
end

-- CBreakable::BreakTouch for a grenade: anything see-through breaks when a grenade touches it
function W.nadeTouch(id, x, y, z)
    local b = B.byId[id]
    if b and b.m.glass and not b.only then B.hurt(id, 1e9, x, y, z) end
end

-- CBreakable::Use: something the map set off breaks it. One after the other: a dozen crates full of debris in one frame would be felt
function D.shatter(id)
    local b = B.byId[id]
    if not b or b.m.broken or b.fall then return end
    B.nextFall = max(B.clock, B.nextFall or 0) + 0.03
    b.fall = B.nextFall
end

-- spawnflags 2 ("touch"): run into it fast enough (speed * 0.01 >= its health) and it breaks, cutting you for a quarter of that;
-- spawnflags 4 ("pressure"): stand on top of it and it creaks, then breaks 0.1 s later. bodies: everybody; own(s): ours to hurt.
function W.breakTick(dt, bodies, own)
    B.clock = B.clock + dt
    for _, b in ipairs(B.list) do
        local m = b.m
        if b.fall and B.clock >= b.fall then
            b.fall = nil
            B.hurt(b.id, 1e9)
        elseif not m.broken and not b.fall and not b.only and (bit(b.flags, 2) or bit(b.flags, 4)) then
            for _, s in ipairs(bodies) do
                if s.alive and s.x > m[5] - 17 and s.x < m[8] + 17 and s.y > m[6] - 17 and s.y < m[9] + 17 and s.jumpZ < m[10] + 1
                        and s.jumpZ + 72 > m[7] - 1 then
                    if bit(b.flags, 2) and own(s) then
                        local dmg = (s.hitSpeed or 0) * 0.01          -- (the speed left after the collision is next to nothing)
                        if dmg >= b.hp then
                            B.hurt(b.id, dmg, s.x, s.y, s.jumpZ + 36)
                            if W.onTouchHurt then W.onTouchHurt(s, dmg / 4) end
                            break
                        end
                    end
                    if bit(b.flags, 4) and s.jumpZ >= m[10] - 2 then
                        W.gibs.sndDamage(b)
                        b.fall = B.clock + 0.1
                        break
                    end
                end
            end
        end
    end
end

function B.snapshot()
    local out = {}
    for _, b in ipairs(B.list) do if b.m.broken then out[#out + 1] = b.id end end
    return #out > 0 and table.concat(out, ',') or '-'
end

function B.apply(str)
    for id in string.gmatch(str or '', '%d+') do
        local b = B.byId[tonumber(id)]
        if b and b.only then                                 -- (whoever joins later finds them gone: no blast)
            if not b.m.broken and not b.fall then b.m.broken = true B.show(b, false) end
        else B.hurt(tonumber(id), 1e9) end
    end
end

W.breakables = B

-- ===== break debris: TE_BREAKMODEL as R_BreakModel spawns it and HUD_TempEntUpdate moves it ==================================
local G = { list = {}, loaded = {}, clock = 0, drawn = false, MAX = 160 }
local GIB_NAMES = { [0] = 'glass', 'wood', 'metalplate', 'flesh', 'cinder', 'ceiling', 'computer', 'glass', 'rock' }
local BUST = { [0] = { 'bustglass1', 'bustglass2' }, { 'bustcrate1', 'bustcrate2' }, { 'bustmetal1', 'bustmetal2' },
    { 'bustflesh1', 'bustflesh2' }, { 'bustconcrete1', 'bustconcrete2' }, { 'bustceiling' }, { 'bustmetal1', 'bustmetal2' },
    { 'bustglass1', 'bustglass2' }, { 'bustconcrete1', 'bustconcrete2' } }
local GLASS, WOOD, METAL = { 'glass1', 'glass2', 'glass3' }, { 'wood1', 'wood2', 'wood3' }, { 'metal1', 'metal2', 'metal3' }
local FLESH = { 'flesh1', 'flesh2', 'flesh3', 'flesh5', 'flesh6', 'flesh7' }
local CONCRETE = { 'concrete1', 'concrete2', 'concrete3' }
local HITS = { [0] = GLASS, WOOD, METAL, FLESH, CONCRETE, {}, GLASS, GLASS, CONCRETE }           -- DamageSound
local BOUNCE = { [0] = GLASS, WOOD, METAL, FLESH, CONCRETE, {}, METAL, GLASS, CONCRETE }         -- BREAK_* of Die()

local function rnd(a, b) return a + (b - a) * math.random() end

local function gibSound(list, x, y, dist, volume, pitch)
    if #list > 0 and W.playAt then W.playAt('cstrike/debris/' .. list[math.random(#list)], x, y, dist, volume, pitch) end
end

function G.load(material)                                   -- the pieces it falls into
    if G.loaded[material] then return G.loaded[material] end
    if type(w3GibLoad) ~= 'function' then return 0 end
    local n = GIB_NAMES[material] or 'glass'
    local text = RAW.get('text', 'models/gibs/' .. n .. 'gibs.txt') or ''        -- (without its .mdl: plain coloured shards)
    local colors = { [0] = 0xA8C8D0, 0x8A6236, 0x70747A, 0x8A2020, 0x8C8880, 0xC8C4B4, 0x50545A, 0xA8C8D0, 0x6E645A }
    G.loaded[material] = w3GibLoad(material, text, 'cstrike/generated/models/gib_' .. n, colors[material] or 0x808080) or 0
    return G.loaded[material]
end

function G.sndDamage(b)
    if b.hitAt == G.clock then return end                   -- one sound per volley (shotgun pellets)
    b.hitAt = G.clock
    local m = b.m
    local pitch = math.random(0, 2) > 0 and 100 or 95 + math.random(0, 34)
    gibSound(HITS[b.material] or {}, (m[5] + m[8]) / 2, (m[6] + m[9]) / 2, 1500, rnd(0.75, 1), pitch / 100)
end

function G.burst(b, ox, oy, oz)
    local m, mat = b.m, b.material
    local sx, sy, sz = m[8] - m[5], m[9] - m[6], m[10] - m[7]
    local cx, cy, cz = m[5] + sx / 2, m[6] + sy / 2, m[7] + sz / 2
    local pitch = 95 + math.random(0, 29)
    if pitch > 97 and pitch < 103 then pitch = 100 end
    gibSound(BUST[mat] or {}, cx, cy, 2000, min(1, rnd(0.85, 1) + abs(b.hp) / 100), pitch / 100)
    local dvx, dvy, dvz = 0, 0, 0                           -- explosion "directed": Die() gives the shards g_vecAttackDir * 200, which
    if b.directed and ox then                               -- TakeDamage set to (attacker origin - centre of the breakable)
        local dx, dy, dz = ox - cx, oy - cy, oz - cz
        local l = sqrt(dx * dx + dy * dy + dz * dz)
        if l > 0 then dvx, dvy, dvz = dx / l * 200, dy / l * 200, dz / l * 200 end
    end
    local bodies = G.load(mat)
    if bodies < 1 then return end
    local count = min(100, floor((sx * sy + sy * sz + sx * sz) / (3 * 12 * 12)))      -- SHARD_VOLUME 12
    for _ = 1, count do
        local x, y, z, ok
        for _ = 1, 32 do                                    -- a spot in the box that is not inside the world
            x, y, z = cx + rnd(-0.5, 0.5) * sx, cy + rnd(-0.5, 0.5) * sy, cz + rnd(-0.5, 0.5) * sz
            if not trace(0, x, y, z, x, y, z + 0.1, true).startsolid then ok = true break end
        end
        if ok then
            if #G.list >= G.MAX then table.remove(G.list, 1) end
            local p = { x = x, y = y, z = z, vx = dvx + rnd(-100, 100), vy = dvy + rnd(-100, 100), vz = dvz + rnd(0, 100),
                rx = 0, ry = 0, rz = 0, ax = 0, ay = 0, az = 0, mat = mat, body = math.random(0, bodies - 1),
                base = (mat == 0 or mat == 7) and 128 / 255 or 1, die = G.clock + 2.5 + rnd(0, 1), live = true }
            if math.random(0, 255) < 200 then p.ax, p.ay, p.az = rnd(-256, 255), rnd(-256, 255), rnd(-256, 255) end
            G.list[#G.list + 1] = p
        end
    end
end

local function gibMove(p, dt)
    local px, py, pz = p.x, p.y, p.z
    p.x, p.y, p.z = px + p.vx * dt, py + p.vy * dt, pz + p.vz * dt
    p.rx, p.ry, p.rz = p.rx + p.ax * dt, p.ry + p.ay * dt, p.rz + p.az * dt
    local t = trace(0, px, py, pz, p.x, p.y, p.z, true)
    if t.fraction < 1 then
        p.x, p.y, p.z = t.x, t.y, t.z
        local damp, zvel = 0.5, abs(p.vz)
        if t.nz > 0.9 and p.vz <= 0 and p.vz >= -dt * 800 * 3 then          -- come to rest on the floor
            damp, p.live, p.rx, p.rz, p.ax, p.ay, p.az = 0, false, 0, 0, 0, 0, 0
        end
        if damp > 0 and math.random(0, 5) == 0 then
            gibSound(BOUNCE[p.mat] or {}, p.x, p.y, 1200, 0.8 * min(1, zvel / 450),
                math.random(0, 3) == 0 and math.random(95, 105) / 100 or 1)
        end
        if damp ~= 0 then
            local d = (p.vx * t.nx + p.vy * t.ny + p.vz * t.nz) * 2
            p.vx, p.vy, p.vz = p.vx - t.nx * d, p.vy - t.ny * d, p.vz - t.nz * d
            p.ry = -p.ry
        end
        p.vx, p.vy, p.vz = p.vx * damp, p.vy * damp, p.vz * damp
        p.rx, p.ry, p.rz = p.rx * 0.9, p.ry * 0.9, p.rz * 0.9
    end
    if p.live then p.vz = p.vz - 800 * 0.5 * dt end          -- FTENT_SLOWGRAVITY
end

function W.gibTick(dt)
    G.clock = G.clock + dt
    local out, k = {}, 0
    for i = #G.list, 1, -1 do
        local p = G.list[i]
        local life = p.die - G.clock
        local alpha = life < 0 and p.base * (1 + life * 0.5) or p.base                -- FTENT_FADEOUT, fadeSpeed 0.5
        if alpha <= 0 then table.remove(G.list, i)
        elseif p.live then gibMove(p, dt) end
    end
    for _, p in ipairs(G.list) do
        local alpha = p.base * min(1, 1 + (p.die - G.clock) * 0.5)
        local v = { p.x, p.z, -p.y, p.rx, p.ry, p.rz, p.mat, p.body, max(1, math.ceil(alpha * 8)) }
        for j = 1, 9 do out[k + j] = v[j] end
        k = k + 9
    end
    if (k > 0 or G.drawn) and type(w3Gibs) == 'function' then w3Gibs(out) end
    G.drawn = k > 0
end
W.gibs = G


-- the breakable in a walker's way: (x, y, feet z), walking towards (dx, dy). Returns its id and a point on it.
function W.blocker(x, y, z, dx, dy, goingDown)
    for _, h in ipairs({ 24, 44, 8, 60 }) do
        for _, side in ipairs({ 0, -12, 12 }) do
            local sx, sy = x - dy * side, y + dx * side
            local t = trace(0, sx, sy, z + h, sx + dx * 56, sy + dy * 56, z + h)
            if t.brk and t.fraction < 1 and W.breakableUp(t.brk) then return t.brk, t.x + dx, t.y + dy, t.z end
        end
    end
    if goingDown then                                        -- a grate or pane under our feet, on the way down
        local t = trace(0, x + dx * 12, y + dy * 12, z + 8, x + dx * 12, y + dy * 12, z - 32)
        if t.brk and t.fraction < 1 and W.breakableUp(t.brk) then return t.brk, t.x, t.y, t.z - 1 end
    end
end

-- worth shooting at: still there, and not one of the "breakables" a map gives 100000000 health so that only a trigger breaks it
function W.breakableUp(id) local b = B.byId[id] return b ~= nil and not b.m.broken and b.hp0 < 10000 end

-- ===== brushes that move and are no doors (@movers, see moverRows in engine/raw/world.lua; engine/movers.lua moves them) ===========
-- They stand in the list of doors as doors nothing opens: the trace and the renderer treat them alike.
W.movers = {}
for _, r in ipairs(sec.movers or {}) do
    if r[1] == #D.list + 1 then                              -- (the mesh knows them by that number)
        local d = { id = r[1], kind = 2, mover = r[2], h = { r[3], r[4], r[5], r[6] }, px = r[7], py = r[8], pz = r[9], tx = r[10], ty = r[11],
            bx0 = r[12], by0 = r[13], bz0 = r[14], bx1 = r[15], by1 = r[16], bz1 = r[17], speed = r[18], passable = r[2] == 3, path = {},
            rx0 = r[12], ry0 = r[13], rz0 = r[14], rx1 = r[15], ry1 = r[16], rz1 = r[17],
            mx = 0, my = 0, mz = 0, p = 0, turn = 0, flags = 0, state = 0, sign = 1, wait = -1, len = 0, radius = 0, name = '-' }
        if models[r[19]] then models[r[19]].broken = true end      -- (it was a fixed brush: the trace meets the mover instead)
        if r[20] > 0 then                                    -- SF_PUSH_BREAKABLE
            local b = { id = #B.list + 1, m = { 0, 0, 0, 0, r[12], r[13], r[14], r[15], r[16], r[17] }, hp0 = r[20], hp = r[20], material = r[21], flags = 0,
                alpha = 255, magnitude = 0, tag = d.id }
            B.list[#B.list + 1], B.byId[b.id], d.brk, d.box = b, b, b.id, b.m
        end
        D.place(d)
        D.list[d.id], W.movers[#W.movers + 1] = d, d
    end
end
for _, r in ipairs(sec.paths or {}) do
    local d = D.list[r[1]]
    if d and d.path then d.path[#d.path + 1] = { x = r[2], y = r[3], z = r[4], fire = r[5] ~= '-' and r[5] or nil } end
end

do
    local doorSnapshot, doorApply, doorReset = D.snapshot, D.apply, W.doorReset
    function W.doorSnapshot() return doorSnapshot() .. '~' .. B.snapshot() end
    function W.doorApply(str)
        local doors, brk = string.match(str or '', '^([^~]*)~?(.*)$')
        doorApply(doors)
        B.apply(brk)
    end
    function W.doorReset() doorReset() B.reset() end
end

-- ===== player movement (pm_shared) ===========================================================================================
local function hullOf(s) if s.hullDuck then return 3, 18 end return 1, 36 end

local flyMove                                               -- PM_FlyMove: slide along whatever we run into. air: PM_FlyMove's other
do                                                          -- branch, for who has no ground under him (walls only take the speed into them)
    local PL = {}                                           -- the normals we slid along, three numbers each (reused: no garbage)
    flyMove = function(hull, x, y, z, vx, vy, vz, dt, air)
        local n, moved, time = 0, 0, dt
        local px, py, pz, ox, oy, oz = vx, vy, vz, vx, vy, vz              -- the speed we came with, and at the last place we got away from
        for _ = 1, 4 do
            if vx == 0 and vy == 0 and vz == 0 then break end
            local t = trace(hull, x, y, z, x + vx * time, y + vy * time, z + vz * time)
            if t.allsolid then return x, y, z, 0, 0, 0 end
            if t.fraction > 0 then
                x, y, z, n, moved = t.x, t.y, t.z, 0, moved + t.fraction
                ox, oy, oz = vx, vy, vz
            end
            if t.fraction >= 1 then break end
            time = time * (1 - t.fraction)
            PL[n + 1], PL[n + 2], PL[n + 3] = t.nx, t.ny, t.nz
            n = n + 3
            local ok = false
            for i = 1, n, 3 do
                local a, b, c = PL[i], PL[i + 1], PL[i + 2]
                local back = ox * a + oy * b + oz * c
                vx, vy, vz = ox - a * back, oy - b * back, oz - c * back
                if air then
                    if c > 0.7 then ox, oy, oz = vx, vy, vz end
                else
                    ok = true
                    for j = 1, n, 3 do
                        if j ~= i and vx * PL[j] + vy * PL[j + 1] + vz * PL[j + 2] < 0 then ok = false break end
                    end
                    if ok then break end
                end
            end
            if air then
                ox, oy, oz = vx, vy, vz
            else
                if not ok then
                    if n ~= 6 then vx, vy, vz = 0, 0, 0 break end
                    local cx, cy, cz = PL[2] * PL[6] - PL[3] * PL[5], PL[3] * PL[4] - PL[1] * PL[6], PL[1] * PL[5] - PL[2] * PL[4]      -- slide along the crease
                    local d = cx * vx + cy * vy + cz * vz
                    vx, vy, vz = cx * d, cy * d, cz * d
                end
                if vx * px + vy * py + vz * pz <= 0 then vx, vy, vz = 0, 0, 0 break end
            end
        end
        if moved == 0 then vx, vy, vz = 0, 0, 0 end
        return x, y, z, vx, vy, vz
    end
end

local function free(hull, x, y, z) return not trace(hull, x, y, z, x, y, z).startsolid end

local function unstick(hull, x, y, z)
    if free(hull, x, y, z) then return x, y, z end
    for d = 1, 18 do
        if free(hull, x, y, z + d) then return x, y, z + d end
    end
    for d = 2, 24, 2 do
        for _, o in ipairs({ { d, 0 }, { -d, 0 }, { 0, d }, { 0, -d } }) do
            if free(hull, x + o[1], y + o[2], z) then return x + o[1], y + o[2], z end
        end
    end
    return x, y, z
end

-- ===== ladders (func_ladder; CS 1.6 nav files carry none, so they come from the BSP, see ladderRows in engine/raw/world.lua) ============
-- a ladder is a thin slab; n = the side you climb it from (outward normal); the top platform lies behind it, along -n
local ladders = {}
for _, r in ipairs(sec.ladders or {}) do
    local L = { x0 = r[1], y0 = r[2], z0 = r[3], x1 = r[4], y1 = r[5], z1 = r[6], axis = r[7], side = r[8], bot = r[9], top = r[10],
        [0] = r[11], [1] = r[12], [3] = r[13] }                             -- its own trees: hull 0 in @nodes, standing and ducked in @clip (older maps have none)
    L.nx, L.ny = L.axis == 0 and L.side or 0, L.axis == 1 and L.side or 0
    L.cx, L.cy = (L.x0 + L.x1) / 2, (L.y0 + L.y1) / 2
    L.thin = L.axis == 0 and (L.x1 - L.x0) or (L.y1 - L.y0)
    ladders[#ladders + 1] = L
end
W.ladders = ladders
local CLIMB = 200

local function touchLadder(x, y, feet, m)
    for _, L in ipairs(ladders) do
        if x >= L.x0 - m and x <= L.x1 + m and y >= L.y0 - m and y <= L.y1 + m and feet + 70 >= L.z0 and feet <= L.z1 + 8 then
            return L
        end
    end
end

-- PM_Ladder, PM_LadderMove: the keys push you along the ladder's face, the part of the push that goes into the ladder becomes climbing
function ladders.move(s, dt, jump, hull, half, x, y, z)
    local L
    if s.ladderCool <= 0 then
        for _, l in ipairs(ladders) do                                      -- the middle of the hull in the ladder, grown by the hull
            if x > l.x0 - 16 and x < l.x1 + 16 and y > l.y0 - 16 and y < l.y1 + 16 and z > l.z0 - half and z < l.z1 + half
                    and (not l[hull] or BR or contentsAt(clipTree, l[hull], x, y, z) ~= EMPTY) then L = l break end      -- (a ladder can stand at an angle in its box)
        end
    end
    if not L then s.ladder = nil return false end
    -- the face we are at: where a line from us to the middle of the ladder enters it
    local dx, dy, dz = L.cx - x, L.cy - y, (L.z0 + L.z1) / 2 - z
    local best, nx, ny, nz = 0, s.ladderNX or L.nx, s.ladderNY or L.ny, 0
    local function face(d, from, lo, hi, a, b, c)
        if d == 0 then return end
        local t = ((d > 0 and lo or hi) - from) / d
        if t > best then
            local k = d > 0 and -1 or 1
            best, nx, ny, nz = t, a * k, b * k, c * k
        end
    end
    if L[0] and not BR then
        T, head, tr = drawTree, L[0], SCRATCH
        tr.fraction, tr.startsolid, tr.allsolid = 1, false, true
        check(head, 0, 1, x, y, z, L.cx, L.cy, z + dz)
        if tr.fraction < 1 and not tr.allsolid then nx, ny, nz = tr.nx, tr.ny, tr.nz end
    else
        face(dx, x, L.x0, L.x1, 1, 0, 0)
        face(dy, y, L.y0, L.y1, 0, 1, 0)
        face(dz, z, L.z0, L.z1, 0, 0, 1)
    end
    if nz == 0 then s.ladderNX, s.ladderNY = nx, ny end
    s.ladder = L
    if jump then                                                            -- off it
        s.ladder, s.ladderCool, s.onGround = nil, 0.2, false
        s.vx, s.vy, s.jumpVZ = nx * 270, ny * 270, nz * 270
        return false
    end
    local li = s.ladderIn
    local speed = min(CLIMB, s.topSpeed or CLIMB) * (s.hullDuck and PHYS.duckScale or 1)
    local cp, sp, ca, sa = cos(li.pitch), sin(li.pitch), cos(li.yaw), sin(li.yaw)
    local vx, vy, vz = (ca * cp * li.fw - sa * li.st) * speed, (sa * cp * li.fw + ca * li.st) * speed, sp * li.fw * speed
    if vx ~= 0 or vy ~= 0 or vz ~= 0 then
        local into = vx * nx + vy * ny + vz * nz
        local flat = sqrt(1 - nz * nz)
        local ux, uy, uz = 0, 0, 0                                          -- up along the face
        if flat > 0 then ux, uy, uz = -nx * nz / flat, -ny * nz / flat, (1 - nz * nz) / flat end
        vx, vy, vz = vx - nx * into - ux * into, vy - ny * into - uy * into, vz - nz * into - uz * into
        if into > 0 and s.onGround then vx, vy, vz = vx + nx * CLIMB, vy + ny * CLIMB, vz + nz * CLIMB end      -- walking away from its foot
    end
    x, y, z, vx, vy, vz = flyMove(hull, x, y, z, vx, vy, vz, dt)
    local g = trace(hull, x, y, z, x, y, z - 2)
    s.onGround = vz <= 180 and g.fraction < 1 and g.nz >= 0.7
    if s.onGround and vz <= 0 and not g.startsolid then z = g.z end
    s.x, s.y, s.jumpZ, s.vx, s.vy, s.jumpVZ = x, y, z - half, vx, vy, vz
    return true
end

-- returns true when the ladder handled this tick. The rest is for bots: they climb straight up or down (s.ladderWant)
local function ladderTick(s, dt, wantDuck, jump, hull, half, x, y, z)
    s.ladderCool = max(0, (s.ladderCool or 0) - dt)
    if s.ladderIn then return ladders.move(s, dt, jump, hull, half, x, y, z) end
    local L = s.ladder
    local feet = z - half
    if not L then
        if s.ladderCool > 0 then return false end
        local cand, fromTop = nil, false
        if (s.ladderWant or 0) < 0 then                             -- standing where the top lets out: climb down from there (before its back is grabbed, that ends on the floor at once)
            for _, T in ipairs(ladders) do
                local p = T.land
                if p and (x - p[1]) ^ 2 + (y - p[2]) ^ 2 < 36 * 36 and abs(feet - p[3]) < 24 then cand, fromTop = T, true break end
            end
        end
        if not cand then
            cand = touchLadder(x, y, feet, 24)
            if cand and trace(0, x, y, z, cand.cx, cand.cy, max(cand.z0, min(cand.z1, z)), true).fraction < 0.99 then cand = nil end      -- (behind a wall; not the wall its middle lies on)
        end
        if not cand then return false end
        local dir = s.ladderWant or 0
        -- func_ladder brushes are climbable from either face. The exported side is only a
        -- preferred normal (useful for bot/nav data), not a restriction on player approach.
        local face = 1
        if (x - cand.cx) * cand.nx + (y - cand.cy) * cand.ny < 0 then face = -1 end
        if fromTop then dir, face = -1, 1 end
        if dir == 0 then return false end
        L = cand
        local nx, ny = L.nx * face, L.ny * face
        s.ladderNX, s.ladderNY = nx, ny
        s.ladder, s.ladderDir, s.ladderLastZ, s.ladderStall = L, dir, nil, 0
        s.onGround, s.vx, s.vy, s.jumpVZ = false, 0, 0, 0
        if fromTop then z, x, y = L.topZ + half - 14, L.cx, L.cy end
        if fromTop or (x - L.cx) ^ 2 + (y - L.cy) ^ 2 < 60 * 60 then   -- hang on its face, as close to the wall as the hull allows
            for d = 0, L.thin / 2 + 32 do
                local ex, ey = L.cx + nx * d, L.cy + ny * d
                if free(hull, ex, ey, z) and trace(hull, ex, ey, z, ex, ey, z + dir * 24).fraction == 1 then x, y = ex, ey break end    -- (beside the rim at the top, not on it)
            end
            -- If the preferred face is obstructed, keep the player's actual approach
            -- position; never snap them into the train/carriage collision hull.
        end
        if L.axis == 0 then y = max(L.y0, min(L.y1, y)) else x = max(L.x0, min(L.x1, x)) end
        feet = z - half
    end
    local nx, ny = s.ladderNX or L.nx, s.ladderNY or L.ny
    local dir = s.ladderWant or 0
    if not touchLadder(x, y, feet, 28) then                             -- slid out of reach
        s.vx, s.vy, s.jumpVZ = 0, 0, 0
        s.ladder, s.ladderCool, s.ladderNX, s.ladderNY = nil, 0.45, nil, nil
        s.x, s.y, s.jumpZ = x, y, feet
        return false, true
    end
    s.ladderDir = dir ~= 0 and dir or s.ladderDir
    -- GoldSrc-style ladder exit: let normal movement and collision carry the player off the ladder.
    -- The ladder ends when touchLadder() no longer finds it; gravity and the
    -- ordinary hull collision then determine whether the player reaches the platform.
    if free(hull, x - nx * 2, y - ny * 2, z) then x, y = x - nx * 2, y - ny * 2 end     -- keep hugging the wall
    local nx2, ny2, nz2 = flyMove(hull, x, y, z, 0, 0, dir * CLIMB * (wantDuck and 0.34 or 1), dt)
    if dir < 0 then
        local g = trace(hull, nx2, ny2, nz2, nx2, ny2, nz2 - 3)
        if g.fraction < 1 and g.nz >= 0.7 then                              -- reached the floor
            s.ladder, s.ladderCool = nil, 0.3
            s.x, s.y, s.jumpZ, s.vx, s.vy, s.jumpVZ = nx2, ny2, nz2 - half, 0, 0, 0
            return false, true
        end
    end
    s.x, s.y, s.jumpZ = nx2, ny2, nz2 - half
    s.vx, s.vy, s.jumpVZ, s.onGround = 0, 0, 0, false
    return true
end


-- ===== water (pm_shared.c: PM_CheckWater, PM_WaterMove, PM_CheckWaterJump, PM_WaterJump and the swimming part of PM_Jump) =============
-- Water comes from two places, like in the engine: leaves of the world whose contents are water, and func_water brushes. A func_water
-- is a volume of its own that does not block anything: a point is in it when it is inside the brush (its own drawing tree) and
-- the entity's skin (-3 water, -4 slime, -5 lava) is then its contents. @water rows: head node, contents, fog r g b density, box.
local CONTENTS_WATER, CONTENTS_SLIME = -3, -4
local waters, worldWater = {}, false
for _, r in ipairs(sec.water or {}) do
    waters[#waters + 1] = { head = r[1], skin = r[2], fr = r[3], fg = r[4], fb = r[5], dens = r[6], x0 = r[7], y0 = r[8], z0 = r[9],
        x1 = r[10], y1 = r[11], z1 = r[12] }
end
for _, t in ipairs({ drawTree.a, drawTree.b }) do
    for _, c in pairs(t) do if c <= -3 and c > -15 and c ~= SKY then worldWater = true end end
end
W.hasWater = #waters > 0 or worldWater
local RANK = { [-3] = 1, [-4] = 2, [-5] = 3 }                -- RankForContents: the stronger liquid wins where volumes overlap
local function isLiquid(c) return c <= -3 and c > -15 and c ~= SKY end

-- PM_PointContents: the world, then every func_water the point is in
local function pointContents(x, y, z, want)
    local c = contentsAt(drawTree, 0, x, y, z)
    local vol
    for i = 1, #waters do
        local v = waters[i]
        if x >= v.x0 and x <= v.x1 and y >= v.y0 and y <= v.y1 and z >= v.z0 and z <= v.z1
                and contentsAt(drawTree, v.head, x, y, z) ~= EMPTY then
            vol = vol or v
            if (RANK[v.skin] or 0) > (RANK[c] or 0) then c = v.skin vol = v end
        end
    end
    if want then return c, vol end
    return c
end
W.pointContents = pointContents

-- the fog of the water around a point (Xash3D: the colour and density kept in the palette of the water texture), nil when dry
function W.waterFog(x, y, z)
    if not W.hasWater then return nil end
    local c, vol = pointContents(x, y, z, true)
    if not isLiquid(c) then return nil end
    local r, g, b, d = 0, 0, 0, 0
    if vol and vol.dens > 0 then r, g, b, d = vol.fr, vol.fg, vol.fb, vol.dens end
    if d == 0 then r, g, b, d = 40, 70, 100, 60 end          -- no texture colour found (its .wad is missing)
    return r, g, b, d * 0.000025, c
end

local function sound(s, kind) if W.sound then W.sound(s, kind) end end

-- PM_CheckWater. (x, y, z) is the centre of the hull; view is the eye above it
local function checkWater(s, x, y, z, half, view)
    local lvl, typ = 0, EMPTY
    local c = pointContents(x, y, z - half + 1)
    if isLiquid(c) then
        typ, lvl = c, 1                                        -- feet in it
        if isLiquid(pointContents(x, y, z)) then               -- the middle of the hull: waist
            lvl = 2
            if isLiquid(pointContents(x, y, z + view)) then lvl = 3 end     -- the eyes
        end
    end
    s.waterlevel, s.watertype = lvl, typ
    return lvl, typ
end

-- PM_CheckWaterJump: swimming into a ledge you can get your head over, you hop out
local function checkWaterJump(s, half, x, y, z, fx, fy)
    if (s.wjTime or 0) > 0 then return end
    if s.jumpVZ < -180 then return end                         -- just jumped in
    local cur = sqrt(s.vx * s.vx + s.vy * s.vy)
    local fl = sqrt(fx * fx + fy * fy)
    if fl < 1e-6 then return end
    fx, fy = fx / fl, fy / fl
    if cur ~= 0 and (s.vx * fx + s.vy * fy) / cur < 0 then return end     -- backing into the water
    local sz = z + 8                                           -- WJ_HEIGHT
    local t1 = trace(0, x, y, sz, x + fx * 24, y + fy * 24, sz)
    if t1.fraction < 1 and abs(t1.nz) < 0.1 then               -- facing a near vertical wall
        sz = z + half                                          -- the top of the head
        local t2 = trace(0, x, y, sz, x + fx * 24, y + fy * 24, sz)
        if t2.fraction == 1 then
            s.wjTime, s.jumpVZ = 2.0, 225
            s.wjDX, s.wjDY = -50 * t1.nx, -50 * t1.ny
        end
    end
end

-- PM_WaterMove. dx, dy, dz: where the keys point (a unit vector, pitch included); wishSpeed: how fast (0 = no keys).
-- Returns the new position, or nil when it did not move (wishspeed under 0.1 returns before the move, as in the original)
local function waterMove(s, dt, hull, x, y, z, dx, dy, dz, wishSpeed)
    local wvx, wvy, wvz = dx * wishSpeed, dy * wishSpeed, dz * wishSpeed
    if wishSpeed <= 0 then wvz = wvz - 60 end                  -- no keys: drift towards the bottom
    local ws = sqrt(wvx * wvx + wvy * wvy + wvz * wvz) * 0.8   -- "slow us down a bit"
    local vx, vy, vz = s.vx, s.vy, s.jumpVZ
    local speed = sqrt(vx * vx + vy * vy + vz * vz)
    local newspeed = 0
    if speed > 0 then                                          -- water friction (sv_friction, not the ground's stop speed)
        newspeed = max(0, speed - dt * speed * PHYS.friction)
        local k = newspeed / speed
        vx, vy, vz = vx * k, vy * k, vz * k
    end
    s.vx, s.vy, s.jumpVZ = vx, vy, vz
    if ws < 0.1 then return end
    local add = ws - newspeed
    if add > 0 then
        local len = sqrt(wvx * wvx + wvy * wvy + wvz * wvz)
        local acc = min(PHYS.accel * ws * dt, add)
        s.vx, s.vy, s.jumpVZ = vx + acc * wvx / len, vy + acc * wvy / len, vz + acc * wvz / len
    end
    -- assume it is a stair or a slope: press down from a step height above the destination
    local ex, ey, ez = x + s.vx * dt, y + s.vy * dt, z + s.jumpVZ * dt
    local t = trace(hull, ex, ey, ez + 19, ex, ey, ez)
    if not t.startsolid and not t.allsolid then return t.x, t.y, t.z end
    local fx, fy, fz, nvx, nvy, nvz = flyMove(hull, x, y, z, s.vx, s.vy, s.jumpVZ, dt, not s.onGround)
    s.vx, s.vy, s.jumpVZ = nvx, nvy, nvz
    return fx, fy, fz
end

local DUCK_TIME = 0.4
W.DUCK_TIME = DUCK_TIME

-- One tick. s: x, y, jumpZ (feet), vx, vy, jumpVZ, onGround, hullDuck
function W.move(s, dt, wishX, wishY, wishSpeed, wantDuck, jump, duckScale, walking, walkScale)
    s.hitSpeed = sqrt(s.vx * s.vx + s.vy * s.vy + (s.jumpVZ or 0) ^ 2)      -- what we run into something with (W.breakTick)
    s.stamina = max(0, (s.stamina or 0) - dt)               -- fuser2: how long the last jump still slows you
    if wishSpeed > 0 then s.topSpeed = wishSpeed end
    if wantDuck and not s.hullDuck then                     -- PM_Duck: on the ground it takes a moment, in the air it is instant
        s.duckT = (s.duckT or 0) + dt
        if not s.onGround or s.duckT >= DUCK_TIME then
            s.hullDuck, s.duckT = true, 0
            if not s.onGround then s.jumpZ = s.jumpZ + 18 end   -- ducking in the air pulls your feet up (crouch jump)
        end
    elseif not wantDuck and (s.duckT or 0) > 0 then         -- let go before the stance change was done
        -- GoldSrc (PM_Duck / PM_UnDuck, the "double duck"): the player is put up by the 18 units a finished crouch would have taken off, although
        -- the crouch never finished: a jolt upwards and a fall back to the floor. Kept so it can be put back (this is what the original does):
        -- s.duckT = 0
        -- if s.isLocal and s.onGround and not trace(1, s.x, s.y, s.jumpZ + 54, s.x, s.y, s.jumpZ + 54).startsolid then
        --     s.jumpZ, s.onGround = s.jumpZ + 18, false
        -- end
        -- This port: the stance change runs backwards instead (the view follows it, see updateMe), the feet never leave the floor. 1.6 times as
        -- fast as it went down: the steepest part of its spline then moves the view as fast as it rises after a finished crouch (140 units/s).
        s.duckT = max(0, s.duckT - dt * 1.6)
    elseif not wantDuck and s.hullDuck then
        -- Half-Life-style PM_UnDuck: test the full standing hull before
        -- changing stance. If it overlaps a ceiling, stay ducked in place.
        local z = s.onGround and s.jumpZ or s.jumpZ - 18
        local standZ = z + 36
        local headroom = trace(1, s.x, s.y, standZ, s.x, s.y, standZ)
        if not headroom.startsolid and not headroom.allsolid then
            s.hullDuck, s.jumpZ = false, z
        end
    end
    s.duck = s.hullDuck
    -- Apply movement speed from the stance the hull check actually accepted.
    if s.hullDuck or (s.duckT or 0) > 0 then
        wishSpeed = wishSpeed * (duckScale or 1)
    elseif walking then
        wishSpeed = wishSpeed * (walkScale or 1)
    end
    s.pushX, s.pushY = wishX * wishSpeed, wishY * wishSpeed      -- (what it wants to push: engine/movers.lua)
    local hull, half = hullOf(s)
    local x, y, z = unstick(hull, s.x, s.y, s.jumpZ + half)
    if #ladders > 0 then
        local handled, changed = ladderTick(s, dt, s.hullDuck, jump, hull, half, x, y, z)
        if handled then setFlag(s, FLAG.hop, false) return end
        if changed then x, y, z = s.x, s.y, s.jumpZ + half end
    end

    local view = (s.hullDuck and 30 or 53) - half              -- the eye above the middle of the hull
    local lvl, oldLvl = 0, 0
    if W.hasWater then
        s.swimT = max(0, (s.swimT or 0) - dt)
        lvl = checkWater(s, x, y, z, half, view)                -- PM_CatagorizePosition starts with this
        oldLvl = lvl
        local li = s.ladderIn
        -- water jump: leaping out of the water onto a ledge. Gravity only counts while we are out of it (PM_AddCorrectGravity)
        if (s.wjTime or 0) > 0 then
            local vz = s.jumpVZ
            if lvl < 2 then vz = vz - PHYS.gravity * dt / 2 end
            s.wjTime = min(s.wjTime, 10) - dt
            if s.wjTime < 0 or lvl == 0 then s.wjTime = 0 end
            s.vx, s.vy = s.wjDX, s.wjDY
            local nvx, nvy, nvz
            x, y, z, nvx, nvy, nvz = flyMove(hull, x, y, z, s.vx, s.vy, vz, dt, true)
            s.vx, s.vy, s.jumpVZ = nvx, nvy, nvz
            checkWater(s, x, y, z, half, view)
            s.onGround = false
            s.x, s.y, s.jumpZ = x, y, z - half
            return
        end
        if lvl >= 2 then                                        -- swimming
            local fx, fy = wishX, wishY                         -- flat forward: where we look (bots: where they go)
            local dx, dy, dz = wishX, wishY, 0
            if li then
                fx, fy = cos(li.yaw), sin(li.yaw)
                if li.fw ~= 0 or li.st ~= 0 then                -- forward includes the pitch: look down and swim down
                    local cp, sp, ca, sa = cos(li.pitch), sin(li.pitch), cos(li.yaw), sin(li.yaw)
                    local ax, ay, az = ca * cp * li.fw - sa * li.st, sa * cp * li.fw + ca * li.st, sp * li.fw
                    local l = sqrt(ax * ax + ay * ay + az * az)
                    dx, dy, dz = ax / l, ay / l, az / l
                end
            end
            if lvl == 2 then checkWaterJump(s, half, x, y, z, fx, fy) end
            if s.jumpVZ < 0 and (s.wjTime or 0) > 0 then s.wjTime = 0 end
            if (li and li.swim) or not li then   -- the jump key held (bots: always, they want the surface)
                if (s.wjTime or 0) > 0 then
                    s.wjTime = max(0, s.wjTime - dt)
                else
                    s.onGround = false
                    s.jumpVZ = s.watertype == CONTENTS_WATER and 100 or (s.watertype == CONTENTS_SLIME and 80 or 50)
                    if s.swimT <= 0 then s.swimT = 1 sound(s, 'wade') end
                end
            end
            local nx, ny, nz = waterMove(s, dt, hull, x, y, z, dx, dy, dz, wishSpeed)
            if nx then x, y, z = nx, ny, nz end
            local g = trace(hull, x, y, z, x, y, z - 2)         -- PM_CatagorizePosition: no snapping to the floor while swimming
            s.onGround = s.jumpVZ <= 180 and g.fraction < 1 and g.nz >= 0.7
            if s.onGround then s.wjTime = 0 end
            setFlag(s, FLAG.hop, false)
            local nl = checkWater(s, x, y, z, half, view)
            if (oldLvl == 0) ~= (nl == 0) then sound(s, 'wade') end
            s.x, s.y, s.jumpZ = x, y, z - half
            return
        end
    end

    local fall = s.onGround and 0 or -s.jumpVZ              -- flFallVelocity
    if jump and s.onGround then
        local speed, top = sqrt(s.vx * s.vx + s.vy * s.vy), PHYS.hopCap * (s.topSpeed or 250)
        if speed > top then s.vx, s.vy = s.vx * 0.8 * top / speed, s.vy * 0.8 * top / speed end      -- PM_PreventMegaBunnyJumping
        s.jumpVZ, s.onGround = PHYS.jump * (1 - 0.19 * s.stamina), false
        s.stamina = 1.3158
        setFlag(s, FLAG.hop, true)
    end

    if s.onGround then
        local speed = sqrt(s.vx * s.vx + s.vy * s.vy)
        if speed > 0 then
            local friction = PHYS.friction                  -- PM_Friction: twice as much when you are about to walk off an edge
            local ex, ey, ez = x + s.vx / speed * 16, y + s.vy / speed * 16, z - half
            local e = trace(hull, ex, ey, ez, ex, ey, ez - 34)
            if e.fraction >= 1 and not e.startsolid then friction = friction * 2 end
            local keep = max(0, speed - max(speed, PHYS.stopSpeed) * friction * dt) / speed
            -- The original scales the speed once per frame, for a jump just made (PM_WalkMove) and a hit just taken
            -- (m_flVelocityModifier); 100 frames a second here, whatever the real rate.
            if s.stamina > 0 then keep = keep * (1 - 0.19 * s.stamina) ^ (dt * 100) end
            if (s.slow or 1) < 1 then keep = keep * s.slow ^ (dt * 100) end
            s.vx, s.vy = s.vx * keep, s.vy * keep
        end
    end
    if wishSpeed > 0 then
        local capped = s.onGround and wishSpeed or min(wishSpeed, PHYS.airCap)
        local add = capped - (s.vx * wishX + s.vy * wishY)
        if add > 0 then
            local push = min(add, (s.onGround and PHYS.accel or PHYS.airAccel) * wishSpeed * dt)
            s.vx, s.vy = s.vx + push * wishX, s.vy + push * wishY
        end
    end

    if s.onGround then
        if s.slow then s.slow = min(1, s.slow + dt) end
        s.jumpVZ = 0
        if s.vx ~= 0 or s.vy ~= 0 then
            -- PM_WalkMove: slide, and also try the same from one step (18) higher; keep whichever got further
            local ax, ay, az, avx, avy = flyMove(hull, x, y, z, s.vx, s.vy, 0, dt)
            local up = trace(hull, x, y, z, x, y, z + 18)
            local bx, by, bz, bvx, bvy = flyMove(hull, up.x, up.y, up.z, s.vx, s.vy, 0, dt)
            local down = trace(hull, bx, by, bz, bx, by, bz - 18)
            local stepped = down.fraction < 1 and down.nz >= 0.7 and not down.startsolid
            if stepped and (down.x - x) ^ 2 + (down.y - y) ^ 2 > (ax - x) ^ 2 + (ay - y) ^ 2 then
                x, y, z, s.vx, s.vy = down.x, down.y, down.z, bvx, bvy
            else
                x, y, z, s.vx, s.vy = ax, ay, az, avx, avy
            end
            -- Going down you follow a ramp, but run off a step and fall (the original finds the floor within 2 units, 100 times a second)
            -- shortcut: bots stay glued to stairs, their path following was tuned on it; drop this when they steer in the air
            local g = trace(hull, x, y, z, x, y, z - (s.isBot and 18 or 200 * dt))
            if g.fraction < 1 and g.nz >= 0.7 and not g.startsolid then x, y, z = g.x, g.y, g.z end
        end
    else
        local vz = s.jumpVZ - PHYS.gravity * dt / 2
        local nvx, nvy, nvz
        x, y, z, nvx, nvy, nvz = flyMove(hull, x, y, z, s.vx, s.vy, vz, dt, true)
        s.vx, s.vy, s.jumpVZ = nvx, nvy, nvz - PHYS.gravity * dt / 2
    end

    local g = trace(hull, x, y, z, x, y, z - 2)             -- PM_CategorizePosition
    local nl = W.hasWater and checkWater(s, x, y, z, half, view) or 0
    if s.jumpVZ <= 180 and g.fraction < 1 and g.nz >= 0.7 then
        s.onGround, s.jumpVZ = true, 0
        s.wjTime = 0                                        -- standing on something ends a water jump
        if not g.startsolid and nl < 2 then z = g.z end     -- (not while swimming: that would glue us to the bottom)
    else
        s.onGround = false
    end
    if nl ~= oldLvl and (nl == 0 or oldLvl == 0) then sound(s, 'wade') end    -- PM_PlayWaterSounds: in or out of the water
    s.x, s.y, s.jumpZ = x, y, z - half
    if s.onGround then setFlag(s, FLAG.hop, false) end
    if s.onGround and fall > 290 and nl == 0 and W.onLand then W.onLand(s, fall) end      -- PM_CheckFalling
end

-- ===== spawns and bomb sites ==================================================================================================
local spawns = { [0] = {}, [1] = {} }
for _, r in ipairs(sec.spawns) do table.insert(spawns[r[1]], { r[2], r[3], r[4], r[5] }) end

-- A map with no spawn entities (or only one team's) still has to put people somewhere: the other team's, or floor found by looking.
local fallbackSpawns
local function findFloorSpawns()
    if fallbackSpawns then return fallbackSpawns end
    local w, h = sec.meta[1][1], sec.meta[1][2]
    local found, step = {}, 160
    for x = step / 2, w, step do
        for y = step / 2, h, step do
            local z = 2400
            while z > -2400 do
                if contentsAt(drawTree, 0, x, y, z) == EMPTY and free(1, x, y, z) then
                    local t = trace(1, x, y, z, x, y, z - 600)
                    if t.fraction < 1 and t.nz >= 0.9 and not t.startsolid and free(1, x, y, t.z + 1) then
                        found[#found + 1] = { x, y, t.z - 36, 0 }
                        z = t.z - 120                                  -- (another floor further down, in the same column)
                    else
                        z = z - 48
                    end
                else
                    z = z - 48
                end
            end
        end
    end
    local cx, cy = w / 2, h / 2
    local zs = {}                                               -- low ground first (rooftops are not where anybody is meant to start)
    for i, p in ipairs(found) do zs[i] = p[3] end
    table.sort(zs)
    local zlow = zs[max(1, floor(#zs / 10))] or 0
    local function rank(p) return math.sqrt((p[1] - cx) ^ 2 + (p[2] - cy) ^ 2) + 3 * math.abs(p[3] - zlow) end
    table.sort(found, function(a, b) return rank(a) < rank(b) end)
    fallbackSpawns = {}
    for _, p in ipairs(found) do                                -- the ones nearest the middle, not on top of each other
        local ok = true
        for _, q in ipairs(fallbackSpawns) do
            if (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 < 300 * 300 and math.abs(p[3] - q[3]) < 200 then ok = false break end
        end
        if ok then fallbackSpawns[#fallbackSpawns + 1] = p end
        if #fallbackSpawns >= 16 then break end
    end
    if #fallbackSpawns == 0 then fallbackSpawns[1] = { cx, cy, 0, 0 } end
    return fallbackSpawns
end

function W.spawn(team, i)
    local list = spawns[team]
    if #list == 0 then list = spawns[1 - team] end
    if #list == 0 then list = findFloorSpawns() end
    local p = list[((i - 1) % #list) + 1]
    local t = trace(1, p[1], p[2], p[3] + 37, p[1], p[2], p[3] - 200)
    local z = t.startsolid and p[3] or t.z - 36
    return p[1], p[2], z, p[4]
end

-- buy zones: func_buyzone brushes (team -1 both, 0 T, 1 CT). A map without any gets one around each spawn, like the real game
local buyZones = sec.buyzones or {}
function W.inBuyZone(x, y, z, team)
    for _, b in ipairs(buyZones) do
        if (b[1] < 0 or b[1] == team) and x >= b[2] and x <= b[5] and y >= b[3] and y <= b[6] and z >= b[4] - 60 and z <= b[7] + 60 then
            return true
        end
    end
    if #buyZones == 0 then
        if W.mode == 'sandbox' then return true end
        for _, p in ipairs(spawns[team] or {}) do
            local dx, dy = x - p[1], y - p[2]
            if dx * dx + dy * dy < 360 * 360 and math.abs(z - p[3]) < 100 then return true end
        end
    end
    return false
end

local sites = {}
for _, r in ipairs(sec.sites) do sites[r[1]] = { r[2], r[3], r[4], r[5], r[6], r[7] } end

function W.inSite(x, y, z)
    for letter, b in pairs(sites) do
        if x >= b[1] and x <= b[4] and y >= b[2] and y <= b[5] and z >= b[3] - 40 and z <= b[6] + 40 then return letter end
    end
    return nil
end

-- ===== navigation ============================================================================================================
local areas, grid = {}, {}
local stand = {}                                            -- the areas the players can walk to (and back from)
local CELL = 256
for i, r in ipairs(sec.nav or {}) do
    local a = { i = i, x0 = r[1], y0 = r[2], x1 = r[3], y1 = r[4], z00 = r[5], z10 = r[6], z01 = r[7], z11 = r[8],
        attr = r[9], links = {} }
    for k = 10, #r do a.links[#a.links + 1] = r[k] end
    a.cx, a.cy = (a.x0 + a.x1) / 2, (a.y0 + a.y1) / 2
    a.cz = (a.z00 + a.z10 + a.z01 + a.z11) / 4
    areas[i] = a
    for gx = floor(a.x0 / CELL), floor(a.x1 / CELL) do
        for gy = floor(a.y0 / CELL), floor(a.y1 / CELL) do
            local k = gx * 1000 + gy
            grid[k] = grid[k] or {}
            table.insert(grid[k], a)
        end
    end
end

W.hasNav = #areas > 0                                      -- no nav mesh: a sandbox map, no bots (everything else works)

local function heightIn(a, x, y)
    local u = max(0, min(1, (x - a.x0) / max(1, a.x1 - a.x0)))
    local v = max(0, min(1, (y - a.y0) / max(1, a.y1 - a.y0)))
    return (a.z00 * (1 - u) + a.z10 * u) * (1 - v) + (a.z01 * (1 - u) + a.z11 * u) * v
end

-- ladders join two nav areas (both ways); a route over a ladder costs extra
local ladderOf = {}
local function climb(L, face, worldOnly)                    -- how much of the ladder a (crouched) body can climb on this side of it, 0..1
    local best, z0, z1 = 0, max(L.z0, areas[L.bot].cz) + 20, max(L.z1, areas[L.top].cz) + 20
    for d = 0, L.thin / 2 + 32, 2 do
        local x, y = L.cx + L.nx * face * d, L.cy + L.ny * face * d
        local t = trace(3, x, y, z0, x, y, z1, worldOnly)
        if not t.startsolid then best = max(best, t.fraction) end
    end
    return best
end
for _, L in ipairs(ladders) do
    local lo, hi = areas[L.bot], areas[L.top]
    if lo and hi and climb(L, -1, true) > climb(L, 1, true) then L.nx, L.ny, L.side = -L.nx, -L.ny, -L.side end      -- the open side is the other one (de_train)
    if lo and hi and climb(L, 1, true) > 0.9 then
        L.shut = climb(L, 1) <= 0.9                          -- under a hatch
        local tx, ty = L.cx - L.nx * (L.thin / 2 + 22), L.cy - L.ny * (L.thin / 2 + 22)
        L.topZ, L.botZ = heightIn(hi, tx, ty), heightIn(lo, L.cx + L.nx * (L.thin / 2 + 22), L.cy + L.ny * (L.thin / 2 + 22))
        local best, bd = nil, 1e18                                   -- where the top of the ladder lets you out: a standable spot in the top area
        for px = hi.x0 + 2, hi.x1 - 2, 6 do
            for py = hi.y0 + 2, hi.y1 - 2, 6 do
                local d = (px - L.cx) ^ 2 + (py - L.cy) ^ 2
                if d < bd and d < 260 * 260 then
                    local pz = heightIn(hi, px, py) + 37
                    if free(1, px, py, pz + 20) then
                        local t = trace(1, px, py, pz + 20, px, py, pz - 40)           -- the real floor (nav heights are approximate)
                        if t.fraction < 1 and t.nz >= 0.7 and not t.startsolid then best, bd = { px, py, t.z - 36 }, d end
                    end
                end
            end
        end
        L.land = best
        if best then                                              -- (a ladder with no way off at the top is for players only)
            table.insert(lo.links, hi.i)
            table.insert(hi.links, lo.i)
            ladderOf[lo.i * 4096 + hi.i], ladderOf[hi.i * 4096 + lo.i] = L, L
        end
    end
end

local function areaAt(x, y, z)
    local best, bd = nil, huge
    for _, a in ipairs(grid[floor(x / CELL) * 1000 + floor(y / CELL)] or {}) do
        if x >= a.x0 and x <= a.x1 and y >= a.y0 and y <= a.y1 then
            local h = heightIn(a, x, y)
            local d = h > z + 24 and (h - z) * 4 or abs(z - h)
            if d < bd then best, bd = a, d end
        end
    end
    if best and bd < 120 then return best end
    for _, a in ipairs(areas) do                            -- off the mesh: closest area
        local px, py = max(a.x0, min(a.x1, x)), max(a.y0, min(a.y1, y))
        local d = (px - x) ^ 2 + (py - y) ^ 2
        if d < bd then
            d = d + ((heightIn(a, px, py) - z) * 3) ^ 2
            if d < bd then best, bd = a, d end
        end
    end
    return best
end

-- the name of the place (the nav mesh's "place", such as BombsiteA or LongHall) at a point, or nil. The stock CS 1.6 nav files carry
-- no place names (only Condition Zero's do), so on those maps this is always nil and the bots only use the lines that need no place.
-- sec.navplace: one name, or -, per nav area in the order of sec.nav, when the nav mesh had some.
local placeNames = {}
for i, r in ipairs(sec.navplace or {}) do if r[1] and r[1] ~= '-' then placeNames[i] = tostring(r[1]) end end
W.hasPlaces = next(placeNames) ~= nil
function W.placeAt(x, y, z)
    if not W.hasPlaces then return nil end
    local a = areaAt(x, y, z)
    return a and placeNames[a.i] or nil
end

local siteGoal = {}
W.sites = sites
function W.siteGoal(letter)                                 -- a spot bots can stand on inside the site
    if siteGoal[letter] then return unpack(siteGoal[letter]) end
    local b = sites[letter] or sites.A or sites.B            -- (a map with one site: it is both)
    if not b then return 0, 0, 0 end                         -- maps without bomb sites
    local cx, cy = (b[1] + b[4]) / 2, (b[2] + b[5]) / 2
    local best, bd = nil, huge
    for _, a in ipairs(stand) do
        local d = (a.cx - cx) ^ 2 + (a.cy - cy) ^ 2 + ((a.cz - b[3]) * 2) ^ 2
        if d < bd then best, bd = a, d end
    end
    if not best then                                          -- no nav: the middle of the site, on the floor
        best = { cx = cx, cy = cy, cz = W.floorUnder(cx, cy, (b[3] + b[6]) / 2 + 40) }
    end
    siteGoal[letter] = { best.cx, best.cy, best.cz }
    return best.cx, best.cy, best.cz
end

-- ===== game mode, hostages, rescue zones ======================================================================================
W.mode = (sec.mode and sec.mode[1] and sec.mode[1][1]) or 'bomb'
W.hostageSpawns = sec.hostages or {}
local rescue = sec.rescue or {}
if W.mode == 'hostage' and #rescue == 0 and spawns[1] and spawns[1][1] then   -- no func_hostage_rescue (cs_assault): the CT spawn, as in the original
    local p = spawns[1][1]
    rescue = { { p[1] - 256, p[2] - 256, p[3] - 72, p[1] + 256, p[2] + 256, p[3] + 72 } }
end
W.vipZones, W.escapeZones, W.vipStart = sec.vipzone or {}, sec.escapezone or {}, sec.vipstart and sec.vipstart[1]      -- as_ and es_ maps
function W.inBoxes(boxes, x, y, z, m)
    m = m or 0
    for _, b in ipairs(boxes) do
        if x >= b[1] - m and x <= b[4] + m and y >= b[2] - m and y <= b[5] + m and z >= b[3] - 60 and z <= b[6] + 60 then return true end
    end
    return false
end
function W.inRescue(x, y, z, m) return W.inBoxes(rescue, x, y, z, m) end
function W.boxGoal(boxes)                                  -- where bots walk to for the first of these boxes: its middle, or the walkable spot closest to it
    local b = boxes[1]
    if not b then return nil end
    local cx, cy, cz = (b[1] + b[4]) / 2, (b[2] + b[5]) / 2, (b[3] + b[6]) / 2
    local gx, gy, gz, bd = cx, cy, nil, huge
    for _, a in ipairs(areas) do
        local x, y = max(a.x0, min(a.x1, cx)), max(a.y0, min(a.y1, cy))
        local d = (x - cx) ^ 2 + (y - cy) ^ 2 + ((a.cz - cz) * 2) ^ 2
        if d < bd then gx, gy, gz, bd = x, y, a.cz, d end
    end
    return gx, gy, W.floorUnder(gx, gy, (gz or cz) + 40)
end
function W.rescueGoal() return W.boxGoal(rescue) end
function W.floorAt(x, y, z) return W.floorUnder(x, y, z + 40) end

local paths = {}
local badAreas = {}                                         -- areas where bots got stuck (ladders, odd drops): routes avoid them
local PF = { f = {}, i = {}, g = {}, seen = {}, done = {}, parent = {}, stamp = 0 }      -- (one set of tables for every search: no garbage)
for i, a in ipairs(areas) do                                -- what a step to each neighbour costs, worked out once
    a.costs = {}
    for k, j in ipairs(a.links) do
        local b = areas[j]
        a.costs[k] = b and sqrt((a.cx - b.cx) ^ 2 + (a.cy - b.cy) ^ 2 + (a.cz - b.cz) ^ 2) + (ladderOf[i * 4096 + j] and (ladderOf[i * 4096 + j].shut and 4000 or 250) or 0) + (b.cz - a.cz > 30 and 150 or 0)
    end
end
-- Roofs and closed rooms have nav areas too: a bot that wants to go there never arrives. What the spawns reach counts, by the same steps as findPath.
do
    local back = {}
    for i in ipairs(areas) do back[i] = {} end
    for i, a in ipairs(areas) do
        for k, j in ipairs(a.links) do if a.costs[k] and areas[j] then table.insert(back[j], i) end end
    end
    local function flood(from, next)
        local seen, list, k = { [from] = true }, { from }, 1
        while list[k] do
            for _, j in ipairs(next(list[k])) do
                if not seen[j] then seen[j] = true list[#list + 1] = j end
            end
            k = k + 1
        end
        return seen
    end
    local function ahead(i)
        local out, a = {}, areas[i]
        for k, j in ipairs(a.links) do if a.costs[k] and areas[j] then out[#out + 1] = j end end
        return out
    end
    local function step(a, b, any)                                -- can a player get from a into b, although the mesh has no link? (a gap, or a crouch jump)
        local x0, x1, y0, y1 = max(a.x0, b.x0), min(a.x1, b.x1), max(a.y0, b.y0), min(a.y1, b.y1)
        if max(x0 - x1, y0 - y1) > 80 then return end
        for k = 0, 4 do                                      -- (along the whole edge: a crate may stand in the middle of it)
            local mx, my = x0 + (x1 - x0) * k / 4, y0 + (y1 - y0) * k / 4
            local ax, ay, bx, by = max(a.x0, min(a.x1, mx)), max(a.y0, min(a.y1, my)), max(b.x0, min(b.x1, mx)), max(b.y0, min(b.y1, my))
            local za, zb = heightIn(a, ax, ay), heightIn(b, bx, by)
            for up = 24, 42, 18 do                           -- (crouched: hull 3 is 18 up and down; on stairs a body already stands on the next tread)
            local top = max(za, zb) + up
            if (any or zb - za <= 58 and za - zb <= 120) and not trace(3, ax, ay, top, ax, ay, top, true).startsolid
                and not trace(3, bx, by, top, bx, by, top, true).startsolid and trace(3, ax, ay, top, bx, by, top, true).fraction == 1
                and trace(3, ax, ay, za + up, ax, ay, top, true).fraction == 1 and trace(3, bx, by, top, bx, by, zb + up, true).fraction == 1 then     -- (no floor in between; doors and glass do not count)
                return max(x0 - x1, y0 - y1, 0) + abs(zb - za)
            end
            end
        end
    end
    for i, a in ipairs(areas) do                             -- a link where a body does not fit through (a railing, a crate) or that is a deep fall: only when there is no other way
        for k, j in ipairs(a.links) do
            if a.costs[k] and areas[j] and not ladderOf[i * 4096 + j] and (a.cz - areas[j].cz > 220 or not step(a, areas[j], true)) then a.costs[k] = a.costs[k] + 4000 end
        end
    end
    local home = {}
    for team = 0, 1 do
        local p = spawns[team][1]
        home[team] = p and areaAt(p[1], p[2], p[3])
    end
    for team = 0, 1 do                                       -- a team that has no way to the other one (cs_backalley, de_piranesi): find the missing link
        local h, o = home[team], home[1 - team]
        for _ = 1, h and o and 12 or 0 do                    -- (it may take a few steps over small bits of floor)
            local to, best, a, b = flood(h.i, ahead), huge, nil, nil
            if to[o.i] then break end
            for i in pairs(to) do
                for j, n in ipairs(areas) do
                    local d = not to[j] and step(areas[i], n)
                    if d and d < best then best, a, b = d, areas[i], n end
                end
            end
            if not a then break end
            table.insert(a.links, b.i)
            a.costs[#a.links] = sqrt((a.cx - b.cx) ^ 2 + (a.cy - b.cy) ^ 2) + 50
            table.insert(back[b.i], a.i)
        end
    end
    for team = 0, 1 do
        local a = home[team]
        if a and not a.stand then
            local floor1 = flood(a.i, function(i)              -- without the ladders
                local out = {}
                for _, j in ipairs(ahead(i)) do if not ladderOf[i * 4096 + j] then out[#out + 1] = j end end
                return out
            end)
            local to = flood(a.i, function(i)                 -- up a ladder the mesh may go on through a clip wall (the roofs of de_inferno): check those steps
                local out = {}
                for _, j in ipairs(ahead(i)) do if floor1[j] or ladderOf[i * 4096 + j] or step(areas[i], areas[j], true) then out[#out + 1] = j end end
                return out
            end)
            local from = flood(a.i, function(i) return back[i] end)
            for i in pairs(to) do if from[i] then areas[i].stand = true end end
        end
    end
    for _, a in ipairs(areas) do if a.stand then stand[#stand + 1] = a end end
    if #stand == 0 then stand = areas end
end
W.standing, W.areaAt = #stand, areaAt

local function reachable(a)                                 -- the area itself, or the closest one to it that can be reached
    if not a or a.stand then return a end
    if not a.near then
        local bd = huge
        for _, s in ipairs(stand) do
            local d = (s.cx - a.cx) ^ 2 + (s.cy - a.cy) ^ 2 + ((s.cz - a.cz) * 2) ^ 2
            if d < bd then a.near, bd = s, d end
        end
    end
    return a.near
end

local function findPath(from, to, pen)                      -- A*; pen: extra cost per area (used to find alternative routes)
    to = reachable(to)
    local key = from.i * 4096 + to.i
    if not pen and paths[key] ~= nil then return paths[key] end
    local hf, hi, g, seen, done, parent, goal, tx, ty = PF.f, PF.i, PF.g, PF.seen, PF.done, PF.parent, to.i, to.cx, to.cy
    local stamp = PF.stamp + 1
    PF.stamp = stamp
    local n, found = 1, false                                -- the open list: a heap in two flat arrays (hf the cost, hi the area)
    hf[1], hi[1], g[from.i], seen[from.i] = 0, from.i, 0, stamp
    while n > 0 do
        local i = hi[1]
        local lf, li, p = hf[n], hi[n], 1
        n = n - 1
        while true do                                        -- take the top off: the last one sinks down from there
            local c = p * 2
            if c > n then break end
            if c < n and hf[c + 1] < hf[c] then c = c + 1 end
            if lf <= hf[c] then break end
            hf[p], hi[p], p = hf[c], hi[c], c
        end
        hf[p], hi[p] = lf, li
        if i == goal then found = true break end
        if done[i] ~= stamp then
            done[i] = stamp
            local a, gi = areas[i], g[i]
            local links, costs = a.links, a.costs
            for k = 1, #links do
                local j = links[k]
                if done[j] ~= stamp and costs[k] then
                    local cost = gi + costs[k] + (pen and pen[j] or 0) + (badAreas[j] or 0) * 4000
                    if seen[j] ~= stamp or cost < g[j] then
                        local b = areas[j]
                        g[j], seen[j], parent[j] = cost, stamp, i
                        local fc = cost + sqrt((b.cx - tx) ^ 2 + (b.cy - ty) ^ 2)
                        n = n + 1
                        local c = n
                        while c > 1 do
                            local q = floor(c / 2)
                            if hf[q] <= fc then break end
                            hf[c], hi[c], c = hf[q], hi[q], q
                        end
                        hf[c], hi[c] = fc, j
                    end
                end
            end
        end
    end
    local path = false
    if found then
        local len, i = 1, goal
        while i ~= from.i do i, len = parent[i], len + 1 end
        path, i = {}, goal
        for k = len, 1, -1 do path[k], i = areas[i], parent[i] end
    end
    if not pen then paths[key] = path end
    return path
end

local function crossing(a, b, x, y)                         -- where to walk to get from area a into area b
    local function span(lo1, hi1, lo2, hi2, v)
        local lo, hi = max(lo1, lo2), min(hi1, hi2)
        if hi - lo > 40 then lo, hi = lo + 18, hi - 18 else lo = (lo + hi) / 2 hi = lo end
        return max(lo, min(hi, v))
    end
    local tx, ty
    if min(a.x1, b.x1) - max(a.x0, b.x0) > min(a.y1, b.y1) - max(a.y0, b.y0) then      -- they meet along x
        tx = span(a.x0, a.x1, b.x0, b.x1, x)
        ty = b.cy > a.cy and b.y0 + min(24, (b.y1 - b.y0) / 2) or b.y1 - min(24, (b.y1 - b.y0) / 2)
    else
        ty = span(a.y0, a.y1, b.y0, b.y1, y)
        tx = b.cx > a.cx and b.x0 + min(24, (b.x1 - b.x0) / 2) or b.x1 - min(24, (b.x1 - b.x0) / 2)
    end
    return tx, ty
end

local searchedAt
-- Which way a bot should go to reach (gx, gy, gz): a unit direction, plus whether to jump and whether to duck
function W.steer(b, gx, gy, gz, clock)
    local goal = areaAt(gx, gy, gz)
    local here = areaAt(b.x, b.y, b.jumpZ)
    local n = b.nav
    if not n or n.goal ~= goal then n = { goal = goal, at = 1, check = clock, x = b.x, y = b.y, dodge = 0 } b.nav = n end
    local onPath = false
    if n.path then
        for k = n.at, min(#n.path, n.at + 3) do
            if n.path[k] == here then n.at, onPath = k, true end
        end
    end
    if not onPath and (b.onGround or not n.path) and here and goal then
        if paths[here.i * 4096 + goal.i] ~= nil or searchedAt ~= clock then      -- one new search a frame for all bots together
            if paths[here.i * 4096 + goal.i] == nil then searchedAt = clock end
            local p = findPath(here, goal)
            if p then n.path, n.at = p, 1 end
        elseif not n.path then                               -- not his turn yet
            n.check = clock
            return 0, 0, false, false
        end
    end
    local tx, ty, jump, duck = gx, gy, false, false
    local nxt = n.path and n.path[n.at + 1]
    local lad = b.ladder
    if lad then                                              -- hanging on a ladder: keep going the way we started
        b.ladderWant = b.ladderDir or 1
        n.check, n.x, n.y = clock, b.x, b.y
        if n.lz ~= b.jumpZ then n.lz, n.lt = b.jumpZ, clock end
        if clock - n.lt > 2 then                             -- no way through: let go, and not here again
            W.markBad(b)
            b.ladder, b.ladderCool, b.ladderNX, b.ladderNY = nil, 1.5, nil, nil
        elseif clock - n.lt > 0.2 then n.low = clock + 1 end  -- something above: crouch
        return -lad.nx, -lad.ny, false, (n.low or 0) > clock
    end
    local rung = nxt and ladderOf[n.path[n.at].i * 4096 + nxt.i]
    if rung then
        local up = rung.bot == n.path[n.at].i
        local px, py = rung.land[1], rung.land[2]             -- down: from where the top lets out
        if up then
            px, py = rung.cx + rung.nx * (rung.thin / 2 + 18), rung.cy + rung.ny * (rung.thin / 2 + 18)
            if rung.axis == 0 then py = max(rung.y0 + 6, min(rung.y1 - 6, py)) else px = max(rung.x0 + 6, min(rung.x1 - 6, px)) end
        end
        local d2 = (px - b.x) ^ 2 + (py - b.y) ^ 2
        n.check, n.x, n.y = clock, b.x, b.y                   -- (waiting at a ladder is not being stuck)
        if d2 > 22 * 22 then
            local len = sqrt(d2)
            return (px - b.x) / len, (py - b.y) / len, false, false
        end
        b.ladderWant = up and 1 or -1
        local sx, sy = -rung.nx, -rung.ny                       -- up: push into it from the front; down: from behind
        if not up then sx, sy = rung.nx, rung.ny end
        return sx, sy, false, false
    end
    if nxt then
        tx, ty = crossing(n.path[n.at], nxt, b.x, b.y)
        local rise = heightIn(nxt, tx, ty) - b.jumpZ
        local near = (tx - b.x) ^ 2 + (ty - b.y) ^ 2 < 56 * 56
        jump = near and (rise > 20 or (nxt.attr % 4) >= 2)
        duck = (nxt.attr % 2) == 1 or (n.path[n.at].attr % 2) == 1
        local a = n.path[n.at]
        if a == here and b.onGround and b.jumpZ - heightIn(a, b.x, b.y) > 60 then tx, ty, jump = nxt.cx, nxt.cy, false end   -- on a railing or a crate above it: step off first
    end
    local dx, dy = tx - b.x, ty - b.y
    local len = sqrt(dx * dx + dy * dy)
    if len < 1 then n.vs, n.sampT, n.stuck = nil, nil, nil return 0, 0, jump, duck end
    dx, dy = dx / len, dy / len
    -- CCSBot::StuckCheck: average speed over the last second (z ignored while airborne); under 20 u/s means stuck until we are
    -- more than 75 units from where it started (ResetStuckMonitor)
    if clock - (n.sampT or -9) > 0.6 then n.vs, n.sampT, n.sx, n.sy = {}, clock, b.x, b.y end
    if clock - n.sampT >= 0.1 then
        local v = sqrt((b.x - n.sx) ^ 2 + (b.y - n.sy) ^ 2) / (clock - n.sampT)
        n.vs[#n.vs + 1] = v
        if #n.vs > 10 then table.remove(n.vs, 1) end
        n.sampT, n.sx, n.sy = clock, b.x, b.y
        -- (the real nav mesh never makes a bot pace back and forth between two areas; ours can, and that is not slow, it just goes nowhere,
        -- so a second of walking that ends within 12 units of where it began counts as stuck too)
        if clock - (n.cT or clock) >= 1 then
            n.going = (b.x - n.cX) ^ 2 + (b.y - n.cY) ^ 2 < 144
            n.cT = nil
        end
        if not n.cT then n.cT, n.cX, n.cY = clock, b.x, b.y end
        if not n.stuck and #n.vs >= 10 then
            local sum = 0
            for _, x in ipairs(n.vs) do sum = sum + x end
            if sum / #n.vs < 20 or n.going then
                n.going = false
                n.stuck, n.stX, n.stY, n.stJump, n.wigT = clock, b.x, b.y, clock + getRandomFloat(0, 0.5), 0
                n.path = nil                                   -- (and plan again from here)
            end
        end
    end
    if n.stuck and (b.ladder or (b.x - n.stX) ^ 2 + (b.y - n.stY) ^ 2 > 75 * 75) then n.stuck, n.vs = nil, {} end
    b.stuckFor = n.stuck and clock - n.stuck or 0
    if n.lastArea ~= here then n.lastArea, n.areaT = here, clock       -- CCSBot giveUpDuration: 5 s without entering a new area, plan again
    elseif clock - n.areaT > 5 and not b.ladder then
        n.areaT = clock
        n.path = nil
    end
    -- CCSBot::MoveTowardsPosition: look ahead along the way to the goal; jump up a step, or off an edge we would drop from
    if not b.ladder and b.onGround and (nxt == nil or floor(nxt.attr / 8) % 2 == 0) then
        local function ground(dist)
            local px, py = b.x + dx * dist, b.y + dy * dist
            local t = trace(0, px, py, b.jumpZ + 58, px, py, b.jumpZ - 400)
            if t.startsolid then return b.jumpZ + 99 end
            return t.fraction < 1 and t.z or b.jumpZ - 999, px, py
        end
        local cur = n.path and n.path[n.at]
        local function disc(dist, onlyDown)
            local g, px, py = ground(dist)
            local dz = g - b.jumpZ
            if dz > 18 and dz <= 58 and not onlyDown then
                -- (the real game only meets steps that the nav mesh has an area for, so a crate nobody paths over is walked around)
                local a = areaAt(px, py, g)
                return a ~= nil and (a == nxt or a == cur or a == here) and abs(heightIn(a, px, py) - g) < 30
            end
            return dz < -41.8 and dz > -900
        end
        if len > 24 and (disc(80, true) or disc(30, false) or disc(10, true)) then jump = true end
    end
    if n.stuck then                                          -- CCSBot::Wiggle: random strafing, and hopping every second or two
        if clock >= n.wigT then n.wigT, n.wigDir = clock + getRandomFloat(0.5, 1.5), getRandomInt(0, 3) end
        local d = n.wigDir
        if d == 2 then dx, dy = -dx, -dy elseif d == 0 then dx, dy = -dy, dx elseif d == 3 then dx, dy = dy, -dx end
        if clock >= n.stJump then jump, n.stJump = true, clock + getRandomFloat(1, 2) end
    end
    if not b.onGround and b.jumpVZ > -50 then duck = true end   -- crouch-jump onto ledges
    return dx, dy, jump, duck
end

-- ===== helpers for the bot AI ================================================================================================
local function plen(p)
    local d = 0
    for i = 2, #p do d = d + sqrt((p[i].cx - p[i - 1].cx) ^ 2 + (p[i].cy - p[i - 1].cy) ^ 2 + (p[i].cz - p[i - 1].cz) ^ 2) end
    return d
end

function W.pathDist(x1, y1, z1, x2, y2, z2)                 -- walking distance over the nav mesh (nil when unreachable)
    local a, b = areaAt(x1, y1, z1), areaAt(x2, y2, z2)
    if not (a and b) then return nil end
    if a == b then return sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2) end
    local p = findPath(a, b)
    return p and plen(p) or nil
end

function W.ahead(x, y, z, gx, gy, gz, d)                    -- the point d further along the way from here to there (for bodyguards)
    local a, b = areaAt(x, y, z), areaAt(gx, gy, gz)
    local p = a and b and findPath(a, b)
    if not p then return nil end
    for i = 2, #p do
        local q = p[i]
        d = d - sqrt((q.cx - x) ^ 2 + (q.cy - y) ^ 2 + (q.cz - z) ^ 2)
        x, y, z = q.cx, q.cy, q.cz
        if d <= 0 then break end
    end
    return x, y, z
end

-- up to n clearly different routes between two points, each a list of waypoints {x, y, z, remaining distance}
function W.routes(x1, y1, z1, x2, y2, z2, n)
    local f, t = areaAt(x1, y1, z1), areaAt(x2, y2, z2)
    local out = {}
    if not (f and t) then return out end
    local pen, used, shortest = {}, {}, nil
    for attempt = 1, (n or 3) * 3 do
        local p = findPath(f, t, attempt > 1 and pen or nil)
        if not p then break end
        if W.pause then W.pause() end                        -- (in a coroutine: the next search in the next frame)
        local len = plen(p)
        shortest = shortest or len
        local shared = 0
        for _, a in ipairs(p) do if used[a.i] then shared = shared + 1 end end
        if #p > 1 and len <= shortest * 1.9 and (#out == 0 or shared / #p < 0.72) then
            local pts, acc = {}, 0
            for i = 2, #p do
                acc = acc + sqrt((p[i].cx - p[i - 1].cx) ^ 2 + (p[i].cy - p[i - 1].cy) ^ 2 + (p[i].cz - p[i - 1].cz) ^ 2)
                if acc >= 320 or i == #p then pts[#pts + 1] = { p[i].cx, p[i].cy, p[i].cz, len - acc } acc = acc + 0 end
                if acc >= 320 then acc = 0 end
            end
            -- remaining distance must be measured from the start, so recompute it from the waypoints
            local run = 0
            for i = 1, #pts do
                local px, py, pz = i == 1 and p[1].cx or pts[i - 1][1], i == 1 and p[1].cy or pts[i - 1][2], i == 1 and p[1].cz or pts[i - 1][3]
                run = run + sqrt((pts[i][1] - px) ^ 2 + (pts[i][2] - py) ^ 2 + (pts[i][3] - pz) ^ 2)
                pts[i][4] = max(0, len - run)
            end
            out[#out + 1] = { len = len, pts = pts }
            for _, a in ipairs(p) do used[a.i] = true end
            if #out >= (n or 3) then break end
        end
        for _, a in ipairs(p) do
            pen[a.i] = (pen[a.i] or 0) + 420
            for _, j in ipairs(a.links) do pen[j] = (pen[j] or 0) + 110 end
        end
    end
    return out
end

function W.clearBad() badAreas, paths = {}, {} end
local function dropPaths(a)                                 -- forget the ways through this area (the others are still the best ones)
    for key, p in pairs(paths) do
        for i = 1, p and #p or 0 do if p[i] == a then paths[key] = nil break end end
    end
end

function W.markBad(b)                                      -- this bot is stuck: avoid the area it is in and the one it is heading for
    local here = areaAt(b.x, b.y, b.jumpZ)
    local n = b.nav
    if n and n.path and n.path[n.at + 1] then
        local nxt = n.path[n.at + 1]
        badAreas[nxt.i] = (badAreas[nxt.i] or 0) + 1
        dropPaths(nxt)
        for k, j in ipairs(n.path[n.at].links) do              -- (and this step for the rest of the map, more each time: a fence the mesh does not know)
            if j == nxt.i and n.path[n.at].costs[k] then n.path[n.at].costs[k] = min(8000, n.path[n.at].costs[k] * 1.5 + 150) end
        end
    elseif here then
        badAreas[here.i] = (badAreas[here.i] or 0) + 1
        dropPaths(here)
    end
    b.nav = nil
end

local pool = {}
local OFFS = { [0] = 0, -0.3, 0.3 }
-- a random place with a view of (tx, ty, tz), not within `spacing` of the `used` ones: {x, y, z, face, dist}
function W.holdSpot(tx, ty, tz, rmin, rmax, used, spacing)
    local n = 0
    for i, a in ipairs(stand) do
        local d2 = (a.cx - tx) ^ 2 + (a.cy - ty) ^ 2
        if d2 >= rmin * rmin and d2 <= rmax * rmax and abs(a.cz - tz) < 170 and a.attr % 2 == 0 then
            local short = min(a.x1 - a.x0, a.y1 - a.y0)
            if short > 24 then n = n + 1 pool[n] = i * 4 end
            if short > 60 then pool[n + 1], pool[n + 2] = i * 4 + 1, i * 4 + 2 n = n + 2 end
        end
    end
    local second
    for try = 1, min(n, 40) do                              -- (a line of sight is the expensive part: try places until one is good)
        local r = getRandomInt(try, n)
        pool[try], pool[r] = pool[r], pool[try]
        local a, off = stand[floor(pool[try] / 4)], OFFS[pool[try] % 4]
        local px, py = a.cx + off * (a.x1 - a.x0), a.cy + off * (a.y1 - a.y0)
        local fine = true
        for _, u in ipairs(used or {}) do if (u.x - px) ^ 2 + (u.y - py) ^ 2 < spacing * spacing then fine = false break end end
        if fine or not second then
            local pz = heightIn(a, px, py)
            if W.los(px, py, pz + 53, tx, ty, tz + 45) then
                local s = { x = px, y = py, z = pz, face = math.atan2(ty - py, tx - px), dist = sqrt((px - tx) ^ 2 + (py - ty) ^ 2) }
                if fine then return s end
                second = s
            end
        end
    end
    return second
end

function W.coverSpot(x, y, z, ex, ey, ez, rmax)              -- the nearest place around us that the enemy position cannot see
    local n = 0
    for _, a in ipairs(stand) do
        local d2 = (a.cx - x) ^ 2 + (a.cy - y) ^ 2
        if d2 < rmax * rmax and abs(a.cz - z) < 120 then n = n + 1 pool[n] = a a.coverD = d2 end
    end
    for _ = 1, min(n, 24) do                                -- nearest first
        local k = 1
        for i = 2, n do if pool[i].coverD < pool[k].coverD then k = i end end
        local a = pool[k]
        pool[k], n = pool[n], n - 1
        if not W.los(a.cx, a.cy, a.cz + 45, ex, ey, ez + 45) then return a.cx, a.cy, a.cz end
    end
end

local siteSpotCache = {}
function W.siteSpots(letter)                                -- standing places inside a bomb site (for planting)
    if siteSpotCache[letter] then return siteSpotCache[letter] end
    local b, list = sites[letter] or sites.A or sites.B, {}
    if b then
        for _, a in ipairs(stand) do
            if a.cx >= b[1] and a.cx <= b[4] and a.cy >= b[2] and a.cy <= b[5] and a.cz >= b[3] - 40 and a.cz <= b[6] + 40 then
                list[#list + 1] = { x = a.cx, y = a.cy, z = a.cz }
            end
        end
    end
    if #list == 0 then local x, y, z = W.siteGoal(letter) list[1] = { x = x, y = y, z = z } end
    siteSpotCache[letter] = list
    return list
end

function W.randomSpot(x, y, z, rmin, rmax)                  -- any standing place in a ring around a point
    local pick, n = nil, 0
    for _, a in ipairs(stand) do
        local d = sqrt((a.cx - x) ^ 2 + (a.cy - y) ^ 2)
        if d >= rmin and d <= rmax and abs(a.cz - z) < 200 and (a.attr % 2) == 0 then
            n = n + 1
            if getRandomInt(1, n) == 1 then pick = a end
        end
    end
    if pick then return pick.cx, pick.cy, pick.cz end
end


-- ===== radar ===================================================================================================================
W.radarScale = sec.meta[1][3]
W.radarImage = 'maps/' .. name .. '/radar'
W.radarW, W.radarH = floor(sec.meta[1][1] * sec.meta[1][3] + 0.5), floor(sec.meta[1][2] * sec.meta[1][3] + 0.5)      -- radar.png size in pixels
-- the big copy (4x) the circular minimap scrolls over
W.radarHi = 'maps/' .. name .. '/radar_hi'

-- ===== 3D view (Away3D) =======================================================================================================
local FOCAL = 640                                           -- tan(hfov / 2) = 1 at 1280 wide, same as the weapon sprites

-- A button whose texture has a second series (+0name, +aname) shows that one from the press until it can be used again (a toggle button: until the next press). Its mesh header ends
-- with the corner of its brush; the meshes that move are counted as w3Init does.
do
    local shown = {}
    function W.findPressed(text)
        local i, n = -1, 0
        for line in string.gmatch(text, '([^\n]*)\n') do
            n = n + 1
            local h = {}
            if n % 3 == 2 then for w in string.gmatch(line, '%S+') do h[#h + 1] = tonumber(w) end end
            if #h >= 12 then
                i = i + 1
                for _, b in ipairs(h[9] > 0 and D.buttons or {}) do
                    if abs(b.x0 - h[13]) + abs(b.y0 - h[14]) + abs(b.z0 - h[15]) < 0.5 then shown[#shown + 1] = { i = i, b = b, on = false } break end
                end
            end
        end
    end
    function W.drawPressed()
        for _, s in ipairs(shown) do
            local b = s.b
            local on = b.fired or b.cd > 0
            if bit(b.flags, 32) and not b.fired then on = b.lit end                 -- a toggle button stays so until the next press
            if on ~= s.on then s.on = on w3Pressed(s.i, on) end
        end
    end
end

function W.createView()
    addHaxeLibrary('FlxGroup3D', 'flx3d')
    addHaxeLibrary('Mesh', 'away3d.entities')
    addHaxeLibrary('Geometry', 'away3d.core.base')
    addHaxeLibrary('CompactSubGeometry', 'away3d.core.base')
    addHaxeLibrary('SubGeometry', 'away3d.core.base')
    addHaxeLibrary('TextureMaterial', 'away3d.materials')
    addHaxeLibrary('ColorMaterial', 'away3d.materials')
    addHaxeLibrary('RectangleBitmapTexture', 'away3d.textfield')
    addHaxeLibrary('PerspectiveLens', 'away3d.cameras.lenses')
    addHaxeLibrary('FloatVector', 'openfl._Vector')
    addHaxeLibrary('IntVector', 'openfl._Vector')
    addHaxeLibrary('Vector3D', 'openfl.geom')
    addHaxeLibrary('Matrix3D', 'openfl.geom')
    addHaxeLibrary('BitmapData', 'openfl.display')
    addHaxeLibrary('ColorTransform', 'openfl.geom')
    addHaxeLibrary('NullBounds', 'away3d.bounds')
    addHaxeLibrary('BoundingSphere', 'away3d.bounds')
    runHaxeCode([==[
        var W3 = { quads: new StringMap(), doors: new IntMap(), skyFaces: null, posesBuilt: 0, vmTarget: null, vmUp: null };
        game.variables.set('w3', W3);

        function subGeometry(v, idx) {
            var sub = new CompactSubGeometry();
            sub.updateData(new FloatVector(0, false, v, true));
            sub.updateIndexData(new IntVector(0, false, idx, true));
            return sub;
        }
        // This script is interpreted: a loop over every vertex takes milliseconds, which is a stutter when it happens in play.
        // split and map are compiled code, so long lists of numbers are read with those.
        function floats(line) { return StringTools.trim(line).split(' ').map(Std.parseFloat); }
        function ints(line) { return StringTools.trim(line).split(' ').map(Std.parseInt); }
        function mesh(v, idx, material) {
            var geom = new Geometry();
            var sub = subGeometry(v, idx);
            geom.addSubGeometry(sub);
            var m = new Mesh(geom, material);
            W3.view.scene.addChild(m);
            return { mesh: m, sub: sub };
        }
        function textured(path, masked) {
            var bmp = game.variables.get('csRaw').bitmap(path);
            if (bmp == null) throw 'missing image ' + path;
            var mat = new TextureMaterial(new RectangleBitmapTexture(bmp), true, false, false);
            if (masked) mat.alphaThreshold = 0.5;
            mat.bothSides = true;
            return mat;
        }

        // The lines of the mesh and those of the lightmap layer (engine/raw/mesh.lua): lists, with lists of numbers in them
        createCallback('w3Init', function(name:String, lines, lightLines) {
            var log = '';
            try {
                var made = game.variables.get('csRaw');
                var head = lines[0].split(' ');
                var data = { sky: Std.parseInt(head[0]), pages: Std.parseInt(head[1]), meshes: [], v2: head.length > 3 };
                var n = Std.parseInt(head[2]);
                for (k in 0...n) {
                    var h = lines[1 + k * 3].split(' ');
                    var v = lines[2 + k * 3];
                    var ix = lines[3 + k * 3];
                    var lv = null;                              // lightmap-layer vertices
                    if (lightLines[k] != null && lightLines[k] != '') lv = lightLines[k];
                    data.meshes.push({ tex: Std.parseInt(h[0]), v: v, lv: lv, i: ix, door: h.length > 3 ? Std.parseInt(h[3]) : 0, kind: h.length > 4 ? Std.parseInt(h[4]) : 0, alpha: h.length > 5 ? Std.parseInt(h[5]) : 255,
                        wave: h.length > 19 ? { m: null, au: Std.parseFloat(h[10]), av: Std.parseFloat(h[11]), u: Std.parseFloat(h[12]), v: Std.parseFloat(h[13]), w: Std.parseFloat(h[14]), h: Std.parseFloat(h[15]),
                            l: Std.parseInt(h[16]), r: Std.parseInt(h[17]), t: Std.parseInt(h[18]), b: Std.parseInt(h[19]) } : null,
                        move: h.length > 11 ? { sub: null, on: false, shown: -1, cols: Std.parseInt(h[6]), n: Std.parseInt(h[7]), alt: Std.parseInt(h[8]), rate: Std.parseFloat(h[9]), du: Std.parseFloat(h[10]), dv: Std.parseFloat(h[11]) } : null });
                }
                log += 'parsed ' + n + ' meshes; ';
                var group = new FlxGroup3D();
                game.add(group);
                W3.group = group;
                W3.view = group.view;
                W3.view.mouseEnabled = false;
                W3.view.mouseChildren = false;
                W3.view.stage3DProxy.color = data.sky;
                W3.lens = new PerspectiveLens(58.72);
                W3.lens.near = 8;
                W3.lens.far = 14000;
                W3.view.camera.lens = W3.lens;

                var pages = [];
                var pageTex = [];
                for (i in 0...data.pages) {
                    var abmp = made.bitmap('maps/' + name + '/atlas' + i);
                    if (abmp == null) throw 'missing image atlas' + i;
                    var rt = new RectangleBitmapTexture(abmp);
                    pageTex.push(rt);
                    var pm = new TextureMaterial(rt, true, false, false);
                    pm.alphaThreshold = 0.5;
                    pm.bothSides = false;                        // the engine draws the sides that face you: the back of de_chateau's ivy lies in the wall and fights with it
                    pages.push(pm);
                }
                // lit faces are drawn twice: the texture times 1.75 (the game's overbright), then the lightmap multiplied over it
                var litPages = [];
                var lightMat = null;
                var holesMat = null;                             // the lightmap over textures with holes (kind 5): only where they were drawn
                if (data.v2 && Std.parseInt(head[3]) > 0) {
                    try {
                        var lps = [];
                        for (rt in pageTex) {
                            var lp = new TextureMaterial(rt, true, false, false);
                            // Leave the albedo unmodified. Overbright belongs in the lightmap multiply pass.
                            lp.bothSides = true;
                            lps.push(lp);
                        }
                        var lbmp = made.bitmap('maps/' + name + '/lightmap');
                        if (lbmp == null) throw 'missing image lightmap';
                        var lm2 = new TextureMaterial(new RectangleBitmapTexture(lbmp), true, false, false);
                        lm2.blendMode = 9;                       // BlendMode.MULTIPLY: on desktop openfl's BlendMode is an Int underneath, a string never matches
                        lm2.colorTransform = new ColorTransform(1.75, 1.75, 1.75, 1); // GoldSrc overbright, applied with the lightmap rather than to bare textures
                        lm2.bothSides = true;
                        litPages = lps;
                        lightMat = lm2;
                        var hm = new TextureMaterial(lm2.texture, true, false, false);
                        hm.blendMode = 9;
                        hm.colorTransform = new ColorTransform(0.875, 0.875, 0.875, 1);
                        hm.depthCompareMode = 1;                 // Context3DCompareMode.EQUAL
                        hm._screenPass.depthCompareMode = 1;
                        hm._screenPass._blendFactorSource = 1;             // DESTINATION_COLOR, over the SOURCE_COLOR of MULTIPLY: twice the product, so up to 1.75 x the texture (as when it was baked)
                        holesMat = hm;
                    } catch (e:Dynamic) {
                        log += 'lightmap off (' + Std.string(e) + '); ';   // draw the plain textures rather than nothing
                    }
                }
                W3.litPages = litPages;
                W3.lightMat = lightMat;
                W3.holesMat = holesMat;
                W3.lightMeshes = [];
                var sky = new ColorMaterial(data.sky);
                sky.bothSides = true;
                W3.skyMeshes = [];
                W3.pages = pages;
                W3.moving = [];
                W3.stepping = [];                                // (those of W3.moving that are not water)
                W3.waves = [[], [], [], [], [], []];             // the water, a sixth of it a frame: all of it at once cost 1 ms and hitches (de_torn)
                W3.waveCount = 0;
                W3.waveTurn = 0;
                W3.quarter = [0.0, 0.0, 0.0, 0.0];
                W3.world = [];
                // translucent water (kind 2) and glass (kind 3, any brush entity with rendermode texture/additive): the page's texture drawn
                // blended at the brush's renderamt. Blended materials are drawn after the
                // opaque ones and do not write depth, so the floor shows through and nothing z-fights with it.
                var waterMats = new StringMap();
                function waterMat(page:Int, alpha:Int, glass:Bool) {
                    var key = (glass ? 'g' : '') + page + ':' + alpha;
                    var wm = waterMats.get(key);
                    if (wm == null) {
                        wm = new TextureMaterial(pageTex[page], true, false, false);
                        wm.alphaBlending = true;
                        wm.alpha = alpha / 255;
                        wm.bothSides = !glass;                   // glass (kind 3) is a closed brush: the engine draws the sides that face you, once
                        waterMats.set(key, wm);
                    }
                    return wm;
                }
                // light rays (kind 4, rendermode additive): the texture times the brush's renderamt is added to what is behind it
                function rayMat(page:Int, alpha:Int) {
                    var key = 'r' + page + ':' + alpha;
                    var rm = waterMats.get(key);
                    if (rm == null) {
                        rm = new TextureMaterial(pageTex[page], true, false, false);
                        rm.blendMode = 0;                        // BlendMode.ADD
                        rm.alpha = alpha / 255;
                        rm.bothSides = false;                    // a ray is a closed brush: the engine draws the sides that face you, once
                        waterMats.set(key, rm);
                    }
                    return rm;
                }
                for (m in data.meshes) {
                    var mat = m.tex < 0 ? sky : m.kind == 4 ? rayMat(Std.int(m.tex), m.alpha) : (m.kind >= 2 && m.kind < 5 ? waterMat(Std.int(m.tex), m.alpha, m.kind == 3) : (m.kind == 1 && lightMat != null ? litPages[Std.int(m.tex)] : pages[Std.int(m.tex)]));
                    var made = mesh(m.v, m.i, mat);
                    W3.world.push(made.mesh);
                    if (m.move != null) {                          // a texture that moves (see w3Camera)
                        mat.animateUVs = true;
                        m.move.sub = made.mesh.subMeshes.iterator().next();     // (a Vector: [0] gives null here)
                        W3.moving.push(m.move);
                        if (m.wave != null) {                      // (the submesh makes its matrix at the first change, and keeps it)
                            m.move.sub.offsetU = 1;
                            m.wave.m = m.move.sub.uvTransform;
                            W3.waves[W3.waveCount % 6].push(m.wave);
                            W3.waveCount++;
                        } else W3.stepping.push(m.move);
                    }
                    var parts = [made.mesh];
                    if ((m.kind == 5 ? holesMat : m.kind == 1 ? lightMat : null) != null && m.lv != null) {         // the lightmap layer: the same triangles, so the depths are identical
                        var lm = mesh(m.lv, m.i, m.kind == 5 ? holesMat : lightMat);
                        W3.world.push(lm.mesh);
                        W3.lightMeshes.push(lm.mesh);
                        parts.push(lm.mesh);
                        lm.mesh.bounds = new NullBounds(true);
                        lm.mesh.zOffset = -1000000;                // the first of the see-through things: drawn later it darkens smoke and sprites in front of the wall
                    }
                    if (m.door > 0) {                              // a door: its vertices are relative to its origin, w3Door places it
                        var list = W3.doors.get(m.door);
                        if (list == null) { list = []; W3.doors.set(m.door, list); }
                        for (pm in parts) list.push(pm);
                    }
                    made.mesh.bounds = new NullBounds(true);      // never frustum-cull the map
                    if (m.tex < 0) { made.mesh.visible = false; W3.skyMeshes.push(made.mesh); }   // the clear colour is the sky
                }

                W3.mats = [
                    new ColorMaterial(0xFFD27A),                   // 0 tracer
                    new ColorMaterial(0xFF2010),                   // 1 the bomb's light
                    new ColorMaterial(0xB4B8B8, 0.9),              // 2 smoke
                    new ColorMaterial(0x4A5A3A),
                    new ColorMaterial(0xFFA030, 0.7),
                    new ColorMaterial(0xFFFFFF, 0.8)
                ];
                for (m in W3.mats) m.bothSides = true;
                for (i in 2...6) { var cm = W3.mats[i]; cm.alphaBlending = (i != 3); }
                log += 'built; stage ' + FlxG.stage.stageWidth + 'x' + FlxG.stage.stageHeight;
                return 'ok: ' + log;
            } catch (e:Dynamic) {
                return 'error: ' + log + Std.string(e);
            }
        });

        // a textured or coloured quad: 4 corners (top left, top right, bottom left, bottom right) as x,y,z, then u0 v0 u1 v1
        createCallback('w3Quad', function(id:String, mat:Int, p) {
            // (p is read with an iterator, never p[i]: on the older script engines every index read costs time proportional to the array)
            var pit = p.iterator();
            var pos = [];
            for (k in 0...12) pos.push(pit.next());
            var ua = pit.next(); var ta = pit.next(); var ub = pit.next(); var tb = pit.next();
            var cit = pos.iterator();
            var v = [];
            for (k in 0...4) {
                v.push(cit.next()); v.push(cit.next()); v.push(cit.next());
                v.push(0); v.push(1); v.push(0); v.push(1); v.push(0); v.push(0);
                v.push(k % 2 == 0 ? ua : ub); v.push(k < 2 ? ta : tb); v.push(0); v.push(0);
            }
            var q = W3.quads.get(id);
            if (q == null) {
                q = mesh(v, [0, 1, 2, 1, 3, 2], W3.mats[mat]);
                q.mat = mat;
                W3.quads.set(id, q);
            } else {
                q.sub.updateData(new FloatVector(0, false, v, true));
                if (q.mat != mat) { q.mesh.material = W3.mats[mat]; q.mat = mat; }
            }
            q.mesh.visible = true;
        });
        
        // ---- the effect sprites (engine/raw/sprites.lua): one atlas, drawn by w3Quad with a material per fade level so every
        // sprite can fade on its own. Materials FX_BLEND + 0..7 are blended (alpha 1/8 .. 8/8), FX_ADD + 0..7 additive.
        createCallback('w3FxLoad', function(img:String) {
            try {
                var bmp = game.variables.get('csRaw').bitmap(img);
                if (bmp == null) return 'error: missing image ' + img;
                var tex = new RectangleBitmapTexture(bmp);
                var first = W3.mats.length;
                for (additive in 0...2) {
                    for (i in 0...8) {
                        var m = new TextureMaterial(tex, true, false, false);
                        m.alphaBlending = true;
                        m.alpha = (i + 1) / 8;
                        m.bothSides = true;
                        if (additive == 1) m.blendMode = 0;              // BlendMode.ADD (openfl's BlendMode is an Int underneath, see the lightmap)
                        W3.mats.push(m);
                    }
                }
                return 'ok ' + first;
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });

        // A smoke cloud: 20 sprites of 320 units that keep their place in the world, one material for all of them so they fade together.
        // They are made once per cloud and only moved and turned after that: w3Quad would send 20 lists of corners every frame.
        // p: x, up, z, speed x, speed z, seconds until it reaches a wall, then the speed it bounces off with and for how long, for each sprite
        createCallback('w3Smoke', function(slot:Int, mat:Int, u0:Float, v0:Float, u1:Float, v1:Float, p) {
            if (W3.smokes == null) W3.smokes = new IntMap();
            var s = W3.smokes.get(slot);
            if (s == null) {
                var m = new TextureMaterial(W3.mats[mat].texture, true, false, false);
                m.alphaBlending = true;
                m.bothSides = true;
                // rendercolor 210 - 230. As an offset: the texture's own white is multiplied by its alpha already, which made the smoke dark
                m.colorTransform = new ColorTransform(0, 0, 0, 1, 220, 220, 220, 0);
                var v = [];
                for (k in 0...4) {
                    v.push(k % 2 == 0 ? -160 : 160); v.push(k < 2 ? 160 : -160); v.push(0);
                    v.push(0); v.push(1); v.push(0); v.push(1); v.push(0); v.push(0);
                    v.push(k % 2 == 0 ? u0 : u1); v.push(k < 2 ? v0 : v1); v.push(0); v.push(0);
                }
                var first = mesh(v, [0, 1, 2, 1, 3, 2], m).mesh;
                s = { mat: m, on: true, puffs: [{ mesh: first, x: 0.0, z: 0.0, vx: 0.0, vz: 0.0, stop: 0.0, bx: 0.0, bz: 0.0, back: 0.0 }] };
                for (i in 1...20) {
                    var c = new Mesh(first.geometry, m);
                    W3.view.scene.addChild(c);
                    s.puffs.push({ mesh: c, x: 0.0, z: 0.0, vx: 0.0, vz: 0.0, stop: 0.0, bx: 0.0, bz: 0.0, back: 0.0 });
                }
                W3.smokes.set(slot, s);
            }
            var pit = p.iterator();
            for (q in s.puffs) {
                q.x = pit.next(); q.mesh.y = pit.next(); q.z = pit.next();
                q.vx = pit.next(); q.vz = pit.next(); q.stop = pit.next();
                q.bx = pit.next(); q.bz = pit.next(); q.back = pit.next();
            }
        });
        createCallback('w3SmokeDraw', function(slot:Int, t:Float, alpha:Float) {
            var s = W3.smokes.get(slot);
            var show = alpha > 0;
            if (s.on != show) { s.on = show; for (q in s.puffs) q.mesh.visible = show; }
            if (!show) return;
            if (s.mat.alpha != alpha) s.mat.alpha = alpha;
            var cam = W3.view.camera;
            var rx = cam.rotationX;
            var ry = cam.rotationY;
            var rz = cam.rotationZ;
            for (q in s.puffs) {
                var m = q.mesh;
                var k = t < q.stop ? t : q.stop;
                var b = t - k < q.back ? t - k : q.back;
                m.x = q.x + q.vx * k + q.bx * b;
                m.z = q.z + q.vz * k + q.bz * b;
                m.rotationX = rx;
                m.rotationY = ry;
                m.rotationZ = rz;
            }
        });

        // OpenFL's 2D renderer and Stage3D/Away3D share the GL context.
        // Chat, HUD sprites and other 2D draws can change GL bindings without
        // updating Context3D's private state cache.
        var w3InvalidFramebuffer:Dynamic = {};

        createCallback('w3Invalidate', function() {
            try {
                var ctx = W3.view.stage3DProxy.context3D;
                var st = Reflect.field(ctx, '__contextState');
                if (st == null) return;

                // Context3D.clear() must restore write access before clearing.
                for (f in [
                    'depthMask',
                    'colorMaskRed', 'colorMaskGreen',
                    'colorMaskBlue', 'colorMaskAlpha'
                ]) {
                    Reflect.setField(st, f, false);
                }
                Reflect.setField(st, 'stencilWriteMask', 0);

                // Force Context3D to re-apply the render state after OpenFL.
                for (f in [
                    'shader', 'program',
                    'depthCompareMode', 'culling',
                    'blendSourceRGBFactor', 'blendDestinationRGBFactor',
                    'blendSourceAlphaFactor', 'blendDestinationAlphaFactor',
                    'stencilCompareMode', 'stencilTriangleFace',
                    'stencilPass', 'stencilDepthFail', 'stencilFail',
                    'stencilReferenceValue', 'stencilReadMask',
                    'renderToTexture', 'renderToTextureAntiAlias',
                    'renderToTextureDepthStencil', 'renderToTextureSurfaceSelector',
                    'backBufferEnableDepthAndStencil'
                ]) {
                    Reflect.setField(st, f, null);
                }

                // Critical: OpenFL can bind its own buffers while drawing 2D.
                // Away3D must not trust the old cached buffer bindings.
                Reflect.setField(st, '__currentGLArrayBuffer', null);
                Reflect.setField(st, '__currentGLElementArrayBuffer', null);

                // A sentinel is important here: null might actually be the
                // valid primary framebuffer, so null would not force a rebind.
                Reflect.setField(st, '__currentGLFramebuffer', w3InvalidFramebuffer);

                // Force the GL enable/disable calls to be issued again.
                for (f in [
                    '__enableGLScissorTest',
                    '__enableGLDepthTest',
                    '__enableGLCullFace',
                    '__enableGLBlend',
                    '__enableGLStencilTest',
                    '__frontFaceGLCCW',
                    '__glBlendEquation'
                ]) {
                    Reflect.setField(st, f, null);
                }

                // Force the scissor state and rectangle to be re-applied.
                Reflect.setField(st, 'scissorEnabled', null);
                var scissor = Reflect.field(st, 'scissorRectangle');
                if (scissor != null) {
                    scissor.setTo(-1, -1, -1, -1);
                }
            } catch (e:Dynamic) {}
        });
        createCallback('w3Lightmap', function(on:Bool) {
            W3.lightOn = on;
            for (m in W3.lightMeshes) m.visible = on && !(m.extra != null && m.extra.gone == true);
        });
        createCallback('w3Exposure', function(tex:Float, light:Float) {
            if (W3.lightMat == null || W3.litPages == null) return false;
            for (lp in W3.litPages) lp.colorTransform = new ColorTransform(tex, tex, tex, 1);
            W3.lightMat.colorTransform = new ColorTransform(light, light, light, 1);
            if (W3.holesMat != null) W3.holesMat.colorTransform = new ColorTransform(light / 2, light / 2, light / 2, 1);
            return true;
        });
        // ---- real 3D players (engine/raw/players.lua): one shared geometry per pose, swapped on the soldier's two meshes
        // A pose is only turned into a mesh when somebody first needs it (geoAt). The file holds ~1000 poses per team (the pitch bank
        // alone is 800 of them, 90 % of the numbers), but a soldier only ever shows a handful, so loading no longer parses them all.
        function geoAt(team:Int, no:Int) {
            var md = W3.models.get(team);
            var g = md.geo.get(no);
            if (g == null) { g = md.make(no); md.geo.set(no, g); }
            return g;
        }
        createCallback('w3ModelsLoad', function(team:Int, text:String, img:String) {
            try {
                var lines = text.split('\n');
                var head = lines[0].split(' ');
                var n = Std.parseInt(head[0]);
                var pitchCount = head.length > 3 ? Std.parseInt(head[3]) : 0;
                var pitchStart = head.length > 4 ? Std.parseInt(head[4]) : 24;
                var pitchPoseCount = head.length > 5 ? Std.parseInt(head[5]) : 0;
                var flatStart = head.length > 9 ? Std.parseInt(head[8]) : 0;       // the upper bodies without pitch (reloads, knife, grenade): their hands come after those of the pitch ones
                var flatCount = head.length > 9 ? Std.parseInt(head[9]) : 0;
                var aimCount = head.length > 11 ? Std.parseInt(head[10]) : 28;         // the aim poses from pitchStart on, and where the 4 of the knife and the grenades start
                var extraAt = head.length > 11 ? Std.parseInt(head[11]) : 62;
                var total = n + pitchCount * pitchPoseCount;      // pose number: the base poses, then the pitch bank sample by sample
                // finish() in engine/raw/players.lua: a pose is the pose it shares its texture spots and triangles with, then its positions. Only the positions
                // are parsed for every pose: a whole vertex list took 15 to 30 ms, a stutter each time somebody first died or crouched.
                var shared = new IntMap();
                // the file's lines by number. makePose runs every time a pose is first shown, and lines[i] of an array this long costs time
                // proportional to its length on the older script engines (tens of ms per pose); a map answers at once. (Filled by iterating.)
                var lineAt = new IntMap();
                var lineNo = 0;
                for (ln in lines) { lineAt.set(lineNo, ln); lineNo++; }
                var timerCls = null;                      // (only for r_profile: if it cannot be found the timers just stay off)
                try { timerCls = Type.resolveClass('haxe.Timer'); } catch (e:Dynamic) { timerCls = null; }
                W3.timer = timerCls;
                function makePose(no:Int) {
                    var prof = timerCls != null && game.variables.get('csProf') == true;        // r_profile 1: say where the time of a slow pose goes
                    var t0 = prof ? timerCls.stamp() : 0.0;
                    var b = Std.parseInt(lineAt.get(1 + no * 3));
                    var s = shared.get(b);
                    var fresh = s == null;
                    if (fresh) {
                        s = { uv: new FloatVector(0, false, floats(lineAt.get(1 + b * 3).split('|')[1]), true), idx: new IntVector(0, false, ints(lineAt.get(3 + b * 3)), true) };
                        shared.set(b, s);
                    }
                    var t1 = prof ? timerCls.stamp() : 0.0;
                    var posList = W3.given != null ? W3.given : floats(lineAt.get(2 + no * 3));
                    var t2 = prof ? timerCls.stamp() : 0.0;
                    var sub = new SubGeometry();
                    sub.updateVertexData(new FloatVector(0, false, posList, true));
                    sub.updateUVData(s.uv);
                    sub.updateIndexData(s.idx);
                    var g = new Geometry();
                    g.addSubGeometry(sub);
                    if (prof) {
                        var t3 = timerCls.stamp();
                        if (t3 - t0 > 0.005) trace('[pose] slot ' + team + ' no ' + no + ': ' + posList.length + ' floats' + (fresh ? ' (+ shared uv/idx)' : '') + ' | shared ' + Std.int((t1 - t0) * 1000) + ' ms, positions ' + Std.int((t2 - t1) * 1000) + ' ms, geometry ' + Std.int((t3 - t2) * 1000) + ' ms');
                    }
                    return g;
                }
                if (W3.models == null) {
                    W3.models = new IntMap();     // slot -> record; 0 T, 1 CT, 2-3 hostages, 4-5 bomb, 6-8 grenades, 9 shield, 12 VIP
                    W3.bodies = new StringMap();
                }
                // geo: the poses built so far (pose number -> geometry). A map and a record, never arrays: on the older script engines
                // reading a[i] of a long array costs time proportional to its length, and this is read for every player every frame.
                W3.models.set(team, { geo: new IntMap(), make: makePose, base: n, mat: textured(img, true), pitchCount: pitchCount, pitchStart: pitchStart, pitchPoseCount: pitchPoseCount, total: total, lazy: head[7] == 'lazy', flatStart: flatStart, flatCount: flatCount, aimCount: aimCount, extraAt: extraAt });
                geoAt(team, 0);                                // (a bad file fails here, at load, not later)
                return 'ok ' + n + ' poses, ' + pitchCount + ' pitch samples';
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        // a pose of a model that is read from the original .mdl: its positions come when w3Body asks for them (it returns slot * 10000 + pose)
        createCallback('w3Pose', function(slot:Int, no:Int, positions:Array<Float>) {
            W3.given = positions;
            geoAt(slot, no);
            W3.given = null;
        });
        // ---- weapons in the soldiers' hands (engine/raw/players.lua): one geometry per p_ model, parented to the torso mesh
        function parseHands(text) {
            var lines = text.split('\n');
            var head = lines[0].split(' ');
            var rows = new IntMap();       // pitch sample -> (hand pose -> its 12 matrix floats)
            for (r in 0...(Std.parseInt(head[1]) + 1)) {
                var row = [];
                for (s in lines[1 + r].split(' ')) if (s != '') row.push(Std.parseFloat(s));
                var mats = new IntMap();
                for (h in 0...Std.int(row.length / 12)) mats.set(h, row.slice(h * 12, h * 12 + 12));
                rows.set(r, mats);
            }
            return { count: Std.parseInt(head[0]), rows: rows };
        }
        createCallback('w3WeaponsLoad', function(text:String, img:String, handsT:String, handsCT:String) {
            try {
                var lines = text.split('\n');
                var n = Std.parseInt(lines[0]);
                var geos = [];
                for (w in 0...n) {
                    var g = new Geometry();
                    g.addSubGeometry(subGeometry(floats(lines[2 + w * 3]), ints(lines[3 + w * 3])));
                    geos.push(g);
                }
                W3.weaponGeo = geos;
                W3.weaponCount = n;
                W3.weaponMap = new IntMap();
                for (w in 0...n) W3.weaponMap.set(w, geos[w]);
                W3.weaponMat = textured(img, true);
                // (a map, not an array: on the older script engines hands[i] costs time proportional to the data inside the element: ~45 ms for these)
                W3.hands = new IntMap();
                W3.hands.set(0, parseHands(handsT));
                W3.hands.set(1, parseHands(handsCT));
                return 'ok ' + n + ' weapons';
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        // the hands of the shield poses (model slot 9), one row for all of them
        createCallback('w3ShieldOf', function(team:Int, slot:Int) {         // the body of a class with the shield is in this slot
            if (W3.shieldOf == null) W3.shieldOf = new IntMap();
            W3.shieldOf.set(team, slot);
        });
        createCallback('w3ShieldHands', function(text:String) {
            if (W3.hands == null) W3.hands = new IntMap();
            W3.hands.set(2, parseHands(text));
        });
        createCallback('w3Body', function(id:String, team:Int, legs:Int, torso:Int, x:Float, y:Float, z:Float, dz:Float, yawLeg:Float, yawTorso:Float, pitch:Float, weapon:Int) {
            var md = W3.models == null ? null : W3.models.get(team);
            if (md == null) return -1;
            var want = -1;
            var T = W3.timer;                                    // r_profile 1: a slow call says which part of it was slow
            var prof = T != null && game.variables.get('csProf') == true;
            var tA = prof ? T.stamp() : 0.0;
            var tGeo = 0.0; var tSet = 0.0; var tBuilt = ''; var tNew = false;
            var tPos = 0.0; var tGunNew = 0.0; var tHands = 0.0; var tMat = 0.0; var tXf = 0.0; var tGunGeo = 0.0; var tVis = 0.0;
            var b = W3.bodies.get(id);
            if (b == null || b.team != team) {
                tNew = true;
                if (b != null) { W3.view.scene.removeChild(b.parts[0].m); W3.view.scene.removeChild(b.parts[1].m); }
                b = { team: team, parts: [], shielded: false };
                for (k in 0...2) {
                    var m = new Mesh(geoAt(team, 0), md.mat);
                    m.bounds = new NullBounds(true);
                    W3.view.scene.addChild(m);
                    b.parts.push({ m: m, pose: 0, pitchIndex: -1, slot: team });
                }
                W3.bodies.set(id, b);
            }
            var tB = prof ? T.stamp() : 0.0;
            var poses = [legs, torso];
            var yaws = [yawLeg, yawTorso];
            var shieldSlot = (W3.shieldOf != null && W3.shieldOf.exists(team)) ? W3.shieldOf.get(team) : 9;        // (a class of the `model` command has its own, in a slot of its own)
            var shielded = torso >= 2000 && W3.models.get(shieldSlot) != null;      // an upper body with the shield: pose torso - 2000 of its slot, pitch included
            b.shielded = shielded;
            for (k in 0...2) {
                var part = b.parts[k];
                if (poses[k] < 0) { part.m.visible = false; continue; }
                part.m.visible = true;
                var no = poses[k];                                // the pose in the file: only the one that is shown gets built
                var pitchIndex = -1;
                var slot = team;
                if (k == 1 && shielded) { slot = shieldSlot; no -= 2000; }
                else if (k == 1 && md.pitchCount > 0) {
                    var pitchPose = -1;
                    if (poses[k] >= md.pitchStart && poses[k] < md.pitchStart + md.aimCount) pitchPose = poses[k] - md.pitchStart;
                    else if (poses[k] >= md.extraAt && poses[k] < md.extraAt + 4) pitchPose = md.aimCount + poses[k] - md.extraAt;
                    if (pitchPose >= 0 && pitchPose < md.pitchPoseCount) {
                        var pitchDegrees = Math.max(-15.0, Math.min(15.0, -pitch * 57.29578));
                        pitchIndex = Std.int(Math.floor((pitchDegrees + 15.0) * (md.pitchCount - 1) / 30.0 + 0.5));
                        no = md.base + pitchIndex * md.pitchPoseCount + pitchPose;
                    }
                }
                // building a pose takes a few ms: one per frame at most, the others keep the pose they have one frame longer
                // The picture and the triangles of an upper body belong together: the shield's is 512 x 704, the body's 512 x 512, and the texture spots (u, v) of one
                // drawn on the other are somebody else's pixels. So the picture changes in the very moment the geometry does, never before it is there.
                var built = W3.models.get(slot).geo.exists(no);
                var slotChanged = k == 1 && part.slot != slot;
                if (!built && W3.models.get(slot).lazy) {            // (these are quick: three a frame)
                    if (want < 0 && W3.posesBuilt < 3) { W3.posesBuilt++; want = slot * 10000 + no; }
                } else if ((part.pose != poses[k] || part.pitchIndex != pitchIndex || slotChanged) && (built || W3.posesBuilt < 1)) {
                    if (!built) W3.posesBuilt++;
                    var tg0 = prof ? T.stamp() : 0.0;
                    var geoNow = geoAt(slot, no);
                    var tg1 = prof ? T.stamp() : 0.0;
                    part.m.geometry = geoNow;
                    if (slotChanged) { part.m.material = W3.models.get(slot).mat; part.slot = slot; }
                    if (prof) { tGeo += tg1 - tg0; tSet += T.stamp() - tg1; tBuilt += ' part' + k + ' ' + slot + '/' + no + (built ? '' : ' (built now)'); }
                    part.pose = poses[k];
                    part.pitchIndex = pitchIndex;
                }
                var tp0 = prof ? T.stamp() : 0.0;
                part.m.x = x; part.m.y = z + (k == 1 ? dz : 0); part.m.z = -y;
                part.m.rotationY = yaws[k] * 57.29578;
                if (prof) tPos += T.stamp() - tp0;
            }
            // the weapon: a child of the torso mesh, placed by the hand matrix of the torso pose (and pitch sample)
            var tC = prof ? T.stamp() : 0.0;
            var tp = poses[1];
            var hi = -1;
            var mdT = W3.models.get(team);
            var aimN = mdT != null ? mdT.aimCount : 28;
            var extraN = mdT != null ? mdT.extraAt : 62;
            if (tp >= 24 && tp < 24 + aimN) hi = tp - 24;
            else if (tp >= extraN && tp < extraN + 4) hi = aimN + tp - extraN;
            else if (shielded) hi = tp - 2000;
            else if (md.flatCount > 0 && tp >= md.flatStart && tp < md.flatStart + md.flatCount) hi = md.pitchPoseCount + tp - md.flatStart;
            var hand = team >= 12 ? 1 : team;                     // (12: the VIP, 13 and up: the classes of the `model` command: bodies of their own, with the hands of a CT)
            if (weapon >= 0 && hi >= 0 && hand < 2 && W3.weaponGeo != null && weapon < W3.weaponCount && W3.hands != null) {
                var tn0 = prof ? T.stamp() : 0.0;
                if (b.gun == null) {
                    b.gun = new Mesh(W3.weaponMap.get(weapon), W3.weaponMat);
                    b.gun.bounds = new NullBounds(true);
                    b.parts[1].m.addChild(b.gun);
                    b.gunKey = -1; b.gunWeapon = weapon;
                }
                if (prof) tGunNew += T.stamp() - tn0;
                var pi = b.parts[1].pitchIndex;
                var key = hi * 64 + pi + 1 + (shielded ? 100000 : 0);
                if (b.gunKey != key) {
                    var tk0 = prof ? T.stamp() : 0.0;
                    var hm = W3.hands.get(shielded ? 2 : hand).rows.get(pi >= 0 ? pi + 1 : 0).get(hi).iterator();
                    var raw = [hm.next(), hm.next(), hm.next(), 0, hm.next(), hm.next(), hm.next(), 0, hm.next(), hm.next(), hm.next(), 0, hm.next(), hm.next(), hm.next(), 1];
                    var tk1 = prof ? T.stamp() : 0.0;
                    var handMatrix = new Matrix3D(new FloatVector(0, false, raw, true));
                    var tk2 = prof ? T.stamp() : 0.0;
                    b.gun.transform = handMatrix;
                    b.gunKey = key;
                    if (prof) { var tk3 = T.stamp(); tHands += tk1 - tk0; tMat += tk2 - tk1; tXf += tk3 - tk2; }
                }
                var tq0 = prof ? T.stamp() : 0.0;
                if (b.gunWeapon != weapon) { b.gun.geometry = W3.weaponMap.get(weapon); b.gunWeapon = weapon; }
                if (prof) tGunGeo += T.stamp() - tq0;
                var tv0 = prof ? T.stamp() : 0.0;
                b.gun.visible = true;
                if (prof) tVis += T.stamp() - tv0;
            } else if (b.gun != null) b.gun.visible = false;
            if (prof) {
                var tD = T.stamp();
                if (tD - tA > 0.008) trace('[body] ' + id + ' took ' + Std.int((tD - tA) * 1000) + ' ms: ' + (tNew ? 'new body ' : '') + Std.int((tB - tA) * 1000) + ' ms, getting the geometry '
                    + Std.int(tGeo * 1000) + ' ms, mesh.geometry = ... ' + Std.int(tSet * 1000) + ' ms, position/rotation ' + Std.int(tPos * 1000) + ' ms, weapon ' + Std.int((tD - tC) * 1000)
                    + ' ms (new gun mesh ' + Std.int(tGunNew * 1000) + ', hand matrix lookup ' + Std.int(tHands * 1000) + ', Matrix3D ' + Std.int(tMat * 1000) + ', gun.transform = ' + Std.int(tXf * 1000)
                    + ', gun.geometry = ' + Std.int(tGunGeo * 1000) + ', gun.visible = ' + Std.int(tVis * 1000) + ') |' + tBuilt);
            }
            return want;
        });
        // Dropped weapons reuse the p_ weapon geometry, detached from the player hand mesh.
        var csDroppedWeaponMeshes = new StringMap();
        createCallback('w3DropWeapon', function(id:String, weapon:Int, x:Float, y:Float, z:Float, yaw:Float) {
            if (W3.weaponGeo == null || W3.weaponMat == null || weapon < 0 || weapon >= W3.weaponCount || W3.view == null) return;
            var m = csDroppedWeaponMeshes.get(id);
            if (m == null) {
                m = new Mesh(W3.weaponMap.get(weapon), W3.weaponMat);
                m.bounds = new NullBounds(true);
                W3.view.scene.addChild(m);
                csDroppedWeaponMeshes.set(id, m);
            } else if (m.geometry != W3.weaponMap.get(weapon)) {
                m.geometry = W3.weaponMap.get(weapon);
            }
            m.x = x; m.y = z + 2.0; m.z = -y;
            m.rotationY = yaw * 57.29578;
            m.rotationZ = 90;
            m.visible = true;
        });
        createCallback('w3DropWeaponHide', function(id:String) {
            var m = csDroppedWeaponMeshes.get(id);
            if (m != null) {
                if (W3.view != null && W3.view.scene != null) W3.view.scene.removeChild(m);
                csDroppedWeaponMeshes.remove(id);
            }
        });
        // ---- first-person weapon (engine/raw/viewmodels.lua): one mesh per weapon whose vertex positions are copied from the frame
        // (W.vm works the vertices out; here they are only turned into numbers and uploaded)
        // A plain SubGeometry keeps the positions apart, so a new pose is 3 numbers per vertex instead of 13.
        createCallback('w3VMLoad', function(i:Int, pose:Array<Float>, uv:Array<Float>, idx:String, img:String) {
            try {
                var sub = new SubGeometry();
                sub.updateVertexData(new FloatVector(0, false, pose, true));
                sub.updateUVData(new FloatVector(0, false, uv, true));
                sub.updateIndexData(new IntVector(0, false, ints(idx), true));
                var geom = new Geometry();
                geom.addSubGeometry(sub);
                if (W3.vmMat == null) W3.vmMat = new StringMap();       // (the shield's weapons share one picture)
                var mat = W3.vmMat.get(img);
                if (mat == null) {
                    mat = textured(img, true);
                    mat.colorTransform = new ColorTransform(0.9, 0.9, 0.9, 1);  // (a little darker: it has no shading of its own)
                    W3.vmMat.set(img, mat);
                }
                var vm = new Mesh(geom, mat);
                vm.bounds = new NullBounds(true);
                vm.visible = false;
                W3.view.scene.addChild(vm);
                if (W3.vm == null) W3.vm = new IntMap();
                W3.vm.set(i, { mesh: vm, sub: sub, mat: mat, poses: new IntMap(), key: -1 });
                return 'ok';
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        // key: which pose, vertices: its positions the first time it is shown (kept here afterwards); x y z: where the mesh sits, tx ty tz: a point it looks at,
        // ux uy uz: the up axis of the view (see W.vm), roll: its roll (the camera's, plus the bob of the weapon),
        // s: the sprite scale, scale: world scale about the eye
        createCallback('w3VM', function(i:Int, key:Int, vertices:Array<Float>, x:Float, y:Float, z:Float, tx:Float, ty:Float, tz:Float, ux:Float, uy:Float, uz:Float, roll:Float, s:Float, scale:Float, lr:Float, lg:Float, lb:Float) {
            var e = W3.vm.get(i);
            if (W3.vmShown != e) {
                if (W3.vmShown != null) W3.vmShown.mesh.visible = false;
                W3.vmShown = e;
            }
            if (vertices != null) e.poses.set(key, new FloatVector(0, false, vertices, true));
            if (e.key != key) {
                e.sub.updateVertexData(e.poses.get(key));
                e.key = key;
            }
            // the light where the player stands (W.vm): the picture is multiplied by it (0.9: a little darker, it has no shading of its own)
            if (W3.vmLit != e.mat || W3.vmLr != lr || W3.vmLg != lg || W3.vmLb != lb) {
                e.mat.colorTransform = new ColorTransform(0.9 * lr, 0.9 * lg, 0.9 * lb, 1);
                W3.vmLit = e.mat; W3.vmLr = lr; W3.vmLg = lg; W3.vmLb = lb;
            }
            var m = e.mesh;
            m.x = x; m.y = y; m.z = z;
            if (W3.vmTarget == null) { W3.vmTarget = new Vector3D(); W3.vmUp = new Vector3D(); }
            W3.vmTarget.setTo(tx, ty, tz);
            W3.vmUp.setTo(ux, uy, uz);
            m.lookAt(W3.vmTarget, W3.vmUp);                  // (the camera is turned the same way: lookAt, then roll)
            if (roll != 0) m.roll(roll);
            m.scaleX = scale * s; m.scaleY = scale * s; m.scaleZ = scale;
            m.visible = true;
        });
        createCallback('w3VMHide', function() {
            if (W3.vmShown != null) W3.vmShown.mesh.visible = false;
        });
        createCallback('w3Near', function(n:Float) { W3.lens.near = n; });
        createCallback('w3BodyHide', function(id:String) {
            if (W3.bodies == null) return;
            var b = W3.bodies.get(id);
            if (b != null) { b.parts[0].m.visible = false; b.parts[1].m.visible = false; }
        });
        createCallback('w3Door', function(id:Int, x:Float, y:Float, z:Float, rot:Float) {
            var list = W3.doors.get(id);
            if (list == null) return;
            for (m in list) { m.x = x; m.y = y; m.z = z; m.rotationY = rot; }
        });
        createCallback('w3Show', function(id:Int, on:Bool) {          // a breakable breaks (or comes back with the new round)
            var list = W3.doors.get(id);
            if (list == null) return;
            for (m in list) {
                if (m.extra == null) m.extra = { gone: false };
                m.extra.gone = !on;
                m.visible = on && (W3.lightOn != false || W3.lightMeshes.indexOf(m) < 0);
            }
        });
        // break debris: one set of shapes and eight opacity steps per material, meshes are pooled
        createCallback('w3GibLoad', function(mat:Int, text:String, img:String, color:Int) {
            if (W3.gibs == null) { W3.gibs = new IntMap(); W3.gibPool = new IntMap(); W3.gibPoolN = 0; }
            var shapes = [];
            var mats = [];
            if (text != '') {
                var lines = text.split('\n');
                var n = Std.parseInt(lines[0]);
                for (b in 0...n) {
                    var f = lines[1 + b * 2].split(' ');
                    var v = [];
                    var idx = [];
                    for (k in 0...Std.int(f.length / 5)) {
                        v.push(Std.parseFloat(f[k * 5])); v.push(Std.parseFloat(f[k * 5 + 1])); v.push(Std.parseFloat(f[k * 5 + 2]));
                        v.push(0); v.push(1); v.push(0); v.push(1); v.push(0); v.push(0);
                        v.push(Std.parseFloat(f[k * 5 + 3])); v.push(Std.parseFloat(f[k * 5 + 4])); v.push(0); v.push(0);
                    }
                    for (s in lines[2 + b * 2].split(' ')) idx.push(Std.parseInt(s));
                    shapes.push({ v: v, idx: idx });
                }
                for (a in 1...9) { var m = textured(img, false); m.alpha = a / 8; mats.push(m); }
            } else {
                for (size in [3.0, 4.5, 6.0]) {
                    var v = [];
                    for (p in [[-size, 0.0, -size * 0.6], [size, 0.0, -size * 0.3], [0.0, 1.0, size]]) {
                        v.push(p[0]); v.push(p[1]); v.push(p[2]);
                        v.push(0); v.push(1); v.push(0); v.push(1); v.push(0); v.push(0); v.push(0); v.push(0); v.push(0); v.push(0);
                    }
                    shapes.push({ v: v, idx: [0, 1, 2] });
                }
                for (a in 1...9) { var m = new ColorMaterial(color, a / 8); m.bothSides = true; mats.push(m); }
            }
            var geoms = [];
            for (s in shapes) {
                var g = new Geometry();
                g.addSubGeometry(subGeometry(s.v, s.idx));
                geoms.push(g);
            }
            W3.gibs.set(mat, { geoms: geoms, mats: mats });
            return geoms.length;
        });
        // the props (engine/props.lua): a shape per kind, all of one picture; y is up here and the map's y is turned round
        createCallback('w3PropMesh', function(kind:Int, v, idx) {
            try {
                if (W3.propGeo == null) { W3.propGeo = new IntMap(); W3.propMat = textured('props', false); W3.props = new IntMap(); }
                var g = new Geometry();
                g.addSubGeometry(subGeometry(v, idx));
                W3.propGeo.set(kind, g);
                return 'ok';
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        createCallback('w3Prop', function(id:Int, kind:Int, x:Float, y:Float, z:Float, yaw:Float, tilt:Float) {
            if (W3.propGeo == null || W3.propGeo.get(kind) == null) return;
            var m = W3.props.get(id);
            if (m == null) {
                m = new Mesh(W3.propGeo.get(kind), W3.propMat);
                W3.view.scene.addChild(m);
                W3.props.set(id, m);
            }
            m.geometry = W3.propGeo.get(kind);
            m.x = x; m.y = z; m.z = -y;
            m.rotationX = tilt * 57.29578;                        // tips over its edge first, then turned to where it goes (the engine turns x, y, z)
            m.rotationY = yaw * 57.29578 + 90;
        });
        createCallback('w3PropHide', function(id:Int) {
            var m = W3.props == null ? null : W3.props.get(id);
            if (m == null) return;
            W3.view.scene.removeChild(m);
            W3.props.remove(id);
        });
        createCallback('w3Gibs', function(d) {
            if (W3.gibPool == null) return;
            var n = Std.int(d.length / 9);
            var dit = n > 0 ? d.iterator() : null;                 // (an iterator: d[i] of a long array is slow on the older script engines)
            for (i in 0...n) {
                var gx = dit.next(); var gy = dit.next(); var gz = dit.next();
                var grx = dit.next(); var gry = dit.next(); var grz = dit.next();
                var set = W3.gibs.get(Std.int(dit.next()));
                var geo = set.geoms[Std.int(dit.next())];
                var mat = set.mats[Std.int(dit.next()) - 1];
                var m = W3.gibPool.get(i);
                if (m == null) {
                    m = new Mesh(geo, mat);
                    W3.view.scene.addChild(m);
                    W3.gibPool.set(i, m);
                    if (i >= W3.gibPoolN) W3.gibPoolN = i + 1;
                }
                if (m.geometry != geo) m.geometry = geo;
                if (m.material != mat) m.material = mat;
                m.x = gx; m.y = gy; m.z = gz;
                m.rotationX = grx; m.rotationY = gry; m.rotationZ = grz;
                m.visible = true;
            }
            for (i in n...W3.gibPoolN) W3.gibPool.get(i).visible = false;
        });
        createCallback('w3Sky', function(on:Bool) {
            for (m in W3.skyMeshes) m.visible = on;
        });
        createCallback('w3Clear', function(rgb:Int) {
            W3.view.stage3DProxy.color = rgb;
        });
        createCallback('w3Hide', function(id:String) {
            var q = W3.quads.get(id);
            if (q != null) q.mesh.visible = false;
        });

        // The sky box (what GoldSrc / Xash3D draw for the "sky" faces of a map): six faces of a cube around the camera. The cube moves
        // with the camera and never turns, so the sky shows the view's rotation but no parallax. Its distance is larger than anything
        // in the map, so it is only ever seen where nothing else was drawn: through the sky faces. `paths` are the six images in the
        // order of the faces; `v` holds 6 faces x 4 corners x (x, y, z, u, v), relative to the camera, in the renderer's axes.
        createCallback('w3SkyBox', function(paths:String, half:Float, v) {
            try {
                var names = paths.split(',');
                if (W3.skyFaces != null) for (m in W3.skyFaces) W3.view.scene.removeChild(m);
                W3.skyFaces = [];
                for (f in 0...6) {
                    var q = [];
                    for (k in 0...4) {
                        var o = (f * 4 + k) * 5;
                        q.push(v[o]); q.push(v[o + 1]); q.push(v[o + 2]);
                        q.push(0); q.push(1); q.push(0); q.push(1); q.push(0); q.push(0);
                        q.push(v[o + 3]); q.push(v[o + 4]); q.push(0); q.push(0);
                    }
                    var made = mesh(q, [0, 1, 2, 0, 2, 3], textured(names[f], false));
                    made.mesh.bounds = new NullBounds(true);
                    W3.skyFaces.push(made.mesh);
                }
                if (W3.lens.far < half * 1.75) W3.lens.far = half * 1.75;     // the cube's corners must stay inside the far plane
                return 'ok';
            } catch (e:Dynamic) {
                W3.skyFaces = null;
                return 'error: ' + Std.string(e);
            }
        });
        createCallback('w3SkyBoxShow', function(on:Bool) {
            if (W3.skyFaces != null) for (m in W3.skyFaces) m.visible = on;
        });

        createCallback('w3Camera', function(x:Float, y:Float, z:Float, tx:Float, ty:Float, tz:Float, fov:Float, roll:Float) {
            W3.posesBuilt = 0;                                    // (once per frame, see w3Body)
            var view = W3.view;
            W3.lens.fieldOfView = fov;
            view.camera.x = x;
            view.camera.y = y;
            view.camera.z = z;
            view.camera.lookAt(new Vector3D(tx, ty, tz));
            if (roll != 0) view.camera.roll(roll);
            if (W3.skyFaces != null) for (m in W3.skyFaces) { m.x = x; m.y = y; m.z = z; }
            // the textures that move: frame n of a strip, or (n = 0) a slide. One whose button is pressed shows the other series, behind the first
            var time = FlxG.game.ticks / 1000;
            for (t in W3.stepping) {
                if (t.n == 0) {
                    var at = -time * t.rate;
                    t.sub.offsetU = (at - Math.floor(at)) * t.du;
                    continue;
                }
                var f = Std.int(time * t.rate);
                f = t.on && t.alt > 0 ? t.n + f % t.alt : f % t.n;
                if (f == t.shown) continue;
                t.shown = f;
                t.sub.offsetU = f % t.cols * t.du;
                t.sub.offsetV = Std.int(f / t.cols) * t.dv;
            }
            // water: the picture of every cell is sheared between the waves on its sides (EmitWaterPolys)
            if (W3.waveCount > 0) {
                W3.waveTurn = (W3.waveTurn + 1) % 6;
                var q = W3.quarter;
                q[0] = Math.sin(time); q[1] = Math.cos(time); q[2] = -q[0]; q[3] = -q[1];
                for (c in W3.waves[W3.waveTurn]) {
                    var m = c.m;
                    m.b = (q[c.b] - q[c.t]) * c.au / c.h;
                    m.tx = q[c.t] * c.au - m.b * c.v;
                    m.c = (q[c.r] - q[c.l]) * c.av / c.w;
                    m.ty = q[c.l] * c.av - m.c * c.u;
                }
            }
        });
        createCallback('w3Pressed', function(i:Int, on:Bool) { W3.moving[i].on = on; });
    ]==])
    local mesh = RAW.get('text', 'maps/' .. name .. '/mesh.txt')              -- (tables: engine/raw/mesh.lua)
    if not mesh then return 'maps/' .. name .. ' has no walls to draw: its .bsp could not be read' end
    if type(w3Init) ~= 'function' then return 'the 3D setup script did not run' end
    local t0 = osClock()
    local result = w3Init(name, mesh.lines, mesh.lights)
    debugPrint('3D view: ' .. tostring(result) .. took(t0))
    if type(result) == 'string' and string.sub(result, 1, 2) == 'ok' then
        W.findPressed(mesh.heads)
        W.skyLoad(name)
        W.doors.drawAll()
        for _, b in ipairs(B.list) do W.gibs.load(b.material) end       -- now, not at the first break
        return '', result
    end
    return tostring(result)
end

-- ===== sky box (Xash3D: ref/gl/gl_warp.c MakeSkyVec, ref/common/ref_skybox.c, engine/client/dll_int/ref_common.c) ============
-- maps/<name>/sky.txt (made by engine/raw/mesh.lua) holds "<skyname> <half the edge of the cube>"; the faces are gfx/env/<skyname><suffix>.tga.
-- The faces of the cube, in the engine's order (+x, -x, +y, -y, +z, -z) and the file each one shows (r_skyTexOrder over rt, bk, lf, ft, up, dn):
function W.skyLoad(mapName)
    if type(w3SkyBox) ~= 'function' then return end
    -- (locals of the function: the chunk is near Lua's limit of 200)
    local SKY_FILES = { 'rt', 'lf', 'bk', 'ft', 'up', 'dn' }
    local SKY_ST = { { 3, -1, 2 }, { -3, 1, 2 }, { 1, 3, 2 }, { -1, -3, 2 }, { -2, -1, 3 }, { 2, -1, -3 } }      -- st_to_vec
    local SKY_CORNERS = { { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } }
    local text = RAW.get('text', 'maps/' .. mapName .. '/sky.txt')
    if not text then return end                                         -- no such sky: the flat sky colour stays
    local sky, half = string.match(text, '(%S+)%s+(%S+)')
    half = tonumber(half) or 4096
    local paths = {}
    for i, suffix in ipairs(SKY_FILES) do
        paths[i] = 'skybox/' .. sky .. suffix
        if not RAW.get('image', paths[i]) then return end
    end
    local v = {}
    for f = 1, 6 do
        for _, c in ipairs(SKY_CORNERS) do
            local s, t = c[1], c[2]
            local b = { s * half, t * half, half }
            local p = {}
            for j = 1, 3 do
                local k = SKY_ST[f][j]
                p[j] = k < 0 and -b[-k] or b[k]
            end
            local u = math.min(math.max((s + 1) * 0.5, 1 / 512), 511 / 512)        -- "avoid bilerp seam"
            local w = 1 - math.min(math.max((t + 1) * 0.5, 1 / 512), 511 / 512)
            -- GoldSrc (x, y, z up) -> renderer (x, up, y), the same as the map's own vertices
            v[#v + 1] = p[1] v[#v + 1] = p[3] v[#v + 1] = p[2] v[#v + 1] = u v[#v + 1] = w
        end
    end
    local r = w3SkyBox(table.concat(paths, ','), half, v)
    debugPrint('sky box "' .. sky .. '": ' .. tostring(r))
    W.hasSkyBox = type(r) == 'string' and string.sub(r, 1, 2) == 'ok'
end
function W.skyBox(on) if W.hasSkyBox then w3SkyBoxShow(on) end end         -- (hidden under water: the view is cleared to the fog colour)

local lastCamera = { x = 0, y = 0, z = 0, yaw = 0, pitch = 0, roll = 0 }      -- (the view model sits on it)
-- port (x, y, z) -> renderer (x, up, -y)
function W.camera(x, y, z, yaw, pitch, zoomTan, roll)
    lastCamera.x, lastCamera.y, lastCamera.z, lastCamera.yaw, lastCamera.pitch, lastCamera.roll = x, y, z, yaw, pitch, roll or 0
    local cp = cos(pitch)
    local tx, ty, tz = x + cos(yaw) * cp * 100, y + sin(yaw) * cp * 100, z + sin(pitch) * 100
    w3Camera(x, z, -y, tx, tz, -ty, math.deg(2 * math.atan(360 / FOCAL * zoomTan)), roll or 0)
    W.drawPressed()
    if W.drawSprites then W.drawSprites(x, y, z, yaw, pitch, zoomTan) end
end

-- ===== first-person weapons as 3D models: the mesh sits at the eye, scaled down so that it fits between the lens' near plane and the walls
-- Poses between two frames are blended in VM_STEPS sub-steps. The frames (engine/raw/viewmodels.lua) hold whole hundredths of a unit, so a blend is a whole number of
-- 1/(100 * VM_STEPS) units, and the scale of the mesh turns it back into units.
local VM_STEPS = 3
local vmModels = {}
local function vmRow(e, f)                                  -- the vertices of a frame, worked out when it is first needed
    if not e.rows[f] then e.rows[f] = e.row(f) end
    return e.rows[f]
end
local function vmPose(e, key, map)                          -- the vertex positions of pose `key`
    local f, t = floor(key / VM_STEPS), key % VM_STEPS
    local a, b, s = vmRow(e, f), vmRow(e, min(e.nf - 1, f + 1)), VM_STEPS - t
    local out = {}
    for k = 1, #map do
        local o, i = map[k], k * 3
        out[i - 2], out[i - 1], out[i] = a[o + 1] * s + b[o + 1] * t, a[o + 2] * s + b[o + 2] * t, a[o + 3] * s + b[o + 3] * t
    end
    return out
end
local VM_SCALE, vmLoaded, vmNear = 0.5, {}, false
function W.vmLoad(slot)                                     -- false when this weapon has no view model
    if vmLoaded[slot] == nil then
        local t0 = osClock()
        local e, uv, index, image = RAW.view(slot)
        local r = e and w3VMLoad(slot, vmPose(e, 0, e.map), uv, index, image)
        if e then debugPrint('3D view model ' .. RAW.VIEWS[slot] .. ': ' .. tostring(r) .. took(t0)) end
        vmModels[slot], vmLoaded[slot] = e, type(r) == 'string' and string.sub(r, 1, 2) == 'ok'
    end
    return vmLoaded[slot]
end
-- bob: V_CalcBob of the client (engine/viewmodel.lua), bare: without the silencer. What V_CalcRefdef does with it to the gun is here: it moves bob * 0.4 along the
-- direction of the view and is turned by bob * 0.5 in yaw, bob * 1 in roll and bob * 0.3 in pitch (the gun's angles are the view's plus those: yaw about the
-- vertical, then pitch, then roll, as GoldSrc does). The vertical part of the bob is the eye's as well and so does not show against the screen.
-- Under it stays the place the mesh was fitted to the sprites at: 13 pixels lower (a pitch about the eye) and 3.5% bigger.
local VM_BASE_PITCH = math.atan(13 / FOCAL)
-- The light on the view model: what R_LightPoint finds of the map under the player (engine/raw/light.lua), as the lightmaps are shown on the map's own
-- faces (the gamma of the lightmaps, then the overbright), but not above what a plain picture is: 0 to 255 of a lightmap -> 0.25 to 1. It follows the
-- light a little late, so that crossing a shadow is a dimming and not a jump.
local litNow, litAim, litAt, litBad = { 1, 1, 1 }, { 1, 1, 1 }, { 1e9, 1e9, 1e9 }, false
local function litOf(c) return max(0.25, min(1, (c / 255) ^ 0.8 * 1.75)) end
local function viewLight(c)
    if not litBad and (abs(c.x - litAt[1]) > 6 or abs(c.y - litAt[2]) > 6 or abs(c.z - litAt[3]) > 6) then
        litAt[1], litAt[2], litAt[3] = c.x, c.y, c.z
        local ok, r, g, b = pcall(function() return RAW.module('light').at(name, c.x, c.y, c.z) end)
        if not ok then litBad = true debugPrint('view model light: ' .. tostring(r)) r = nil end
        if r then litAim[1], litAim[2], litAim[3] = litOf(r), litOf(g), litOf(b) else litAim[1], litAim[2], litAim[3] = 1, 1, 1 end
    end
    for i = 1, 3 do litNow[i] = litNow[i] + (litAim[i] - litNow[i]) * 0.2 end
    -- (rounded: the renderer is only told when it changes)
    return floor(litNow[1] * 50 + 0.5) / 50, floor(litNow[2] * 50 + 0.5) / 50, floor(litNow[3] * 50 + 0.5) / 50
end
function W.vm(slot, frame, bob, bare)
    if not vmNear then vmNear = true w3Near(VM_SCALE * 2) end   -- the sprite renderer dropped everything closer than 2 units
    local e = vmModels[slot]
    local key = floor(max(0, min(e.nf - 1, frame)) * VM_STEPS + 0.5)
    local map = e.map
    if bare and e.off then map, key = e.off, key + e.nf * VM_STEPS end
    local vertices = not e.sent[key] and vmPose(e, key % (e.nf * VM_STEPS), map) or nil
    e.sent[key] = true
    local c = lastCamera
    local rad = math.rad
    -- forward of the view, the engine's pitch counts up; GoldSrc yaw counts to the left, its pitch down, its roll to the right
    local cp = cos(c.pitch)
    local fx, fy, fz = cos(c.yaw) * cp, sin(c.yaw) * cp, sin(c.pitch)
    local push = bob * 0.4 * VM_SCALE                          -- (the mesh is VM_SCALE times the size, about the eye)
    local yaw = c.yaw - rad(bob * 0.5)
    local pitch = c.pitch - rad(bob * 0.3) - VM_BASE_PITCH
    local roll = c.roll + bob * 1                              -- (the engine's roll turns the other way than GoldSrc's: strafing left is positive)
    local px, py, pz = c.x + fx * push, c.y + fy * push, c.z + fz * push
    local cp2 = cos(pitch)
    -- The gun's own up axis (renderer: x, up, -y), perpendicular to its look direction. Away3D's lookAt uses the world up (0, 1, 0) by default:
    -- near straight down, bob pushes the gun's pitch past -90 degrees, the two become parallel and lookAt flips the gun 180 degrees.
    -- This axis is (0, 1, 0) at level aim and stays smooth through the vertical.
    local ux, uy, uz = -sin(pitch) * cos(yaw), cos(pitch), sin(pitch) * sin(yaw)
    -- renderer: (x, up, -y)
    w3VM(slot, key, vertices, px, pz, -py, px + cos(yaw) * cp2 * 100, pz + sin(pitch) * 100, -(py + sin(yaw) * cp2 * 100), ux, uy, uz, roll, 1.035, VM_SCALE / (100 * VM_STEPS), viewLight(c))
end
function W.vmHide()
    if not vmNear then return end
    vmNear = false
    w3VMHide()
    w3Near(8)
end

function W.sky(on) w3Sky(on) end
function W.clearColor(rgb) if type(w3Clear) == 'function' then w3Clear(rgb) end end         -- the colour the 3D view is cleared to (the sky)
function W.lightmap(on) if type(w3Lightmap) == 'function' then w3Lightmap(on) end end
function W.exposure(tex, light) if type(w3Exposure) == 'function' then return w3Exposure(tex, light) end return false end
function W.invalidate() w3Invalidate() end

local shown = {}
local function quad(id, mat, p) shown[id] = true w3Quad(id, mat, p) end
local function hide(id) if shown[id] then shown[id] = false w3Hide(id) end end
W.hide = hide

local modelsLoaded, modelsError = false, nil
local weaponsOk, hostagesOk, shieldOk = false, false, false -- the p_ models, the hostages, the upper bodies with the shield
local VIP_SLOT, vipModel = 12, false                        -- the VIP's model; a map without one never loads it
local bombModels = 0
local nadeModels = {}                                       -- team slot (6 HE, 7 flash, 8 smoke) -> true when the w_ model is loaded
-- a model file (three lines per pose: info, vertices "x y z u v", triangles) with the 13 numbers Away3D keeps per vertex written out
local function modelText(text)
    local out = {}
    for line in string.gmatch(text .. '\n', '([^\n]*)\n') do
        if #out > 1 and #out % 3 == 2 then line = string.gsub(line, '(%S+ %S+ %S+) (%S+ %S+)', '%1 0 1 0 1 0 0 %2 0 0') end
        out[#out + 1] = line
    end
    return table.concat(out, '\n')
end
local function good(r) return type(r) == 'string' and string.sub(r, 1, 2) == 'ok' end
local function body(slot, key)                              -- puts models/players3d/<key> (engine/raw/players.lua) in a slot: true, or false and why not
    local t0, text = osClock(), RAW.get('text', 'models/players3d/' .. key .. '.txt')
    if not text then return false, 'its .mdl could not be read' end
    local r = w3ModelsLoad(slot, text, 'cstrike/generated/models/' .. key)
    debugPrint('3D models ' .. key .. ': ' .. tostring(r) .. took(t0, text))
    return good(r), tostring(r)
end
-- loads the 3D players, hostages, bomb and weapons once; returns an error text when the player models are missing
local function loadModels()
    if modelsLoaded then return modelsError end
    modelsLoaded = true
    for team, key in pairs({ [0] = 't', [1] = 'ct' }) do
        local ok, err = body(team, key)
        if not ok then
            modelsError = 'no 3D model ' .. key .. ': ' .. err
            debugPrint(modelsError)
            return modelsError
        end
    end
    local function weapon(name) return RAW.get('text', 'models/weapons3d/' .. name .. '.txt') end
    local t0, held, t, ct = osClock(), weapon('p_weapons'), weapon('hands_t'), weapon('hands_ct')
    if held and t and ct then
        local r = w3WeaponsLoad(modelText(held), 'cstrike/generated/models/p_weapons', t, ct)
        debugPrint('3D weapons: ' .. tostring(r) .. took(t0))
        weaponsOk = good(r)
    end
    local shield = weaponsOk and weapon('hands_shield')
    if shield and body(9, 'ct_shield') then
        shieldOk = true
        w3ShieldHands(shield)
    end
    if W.mode == 'vip' then vipModel = body(VIP_SLOT, 'vip') end                -- the VIP's own body, only where there is one
    for skin = 0, 1 do hostagesOk = body(2 + skin, 'h' .. skin) or hostagesOk end
    for slot, key in pairs({ [4] = 'c4', [5] = 'pack' }) do if body(slot, key) then bombModels = bombModels + 1 end end      -- planted, and the backpack
    for slot, key in pairs({ [6] = 'he', [7] = 'flash', [8] = 'smoke' }) do nadeModels[slot] = body(slot, key) or nil end
    return nil
end

function W.shields() return not loadModels() and shieldOk end       -- are the upper bodies with the shield there?

-- weapon: zero-based index into the p_ weapon models (after those of RAW.VIEWS: 29 USP and 30 M4A1 without silencer, 31 the shield on the ground)
local RAW_BODY = { [0] = 't', 'ct', 'h0', 'h1', [9] = 'ct_shield', [VIP_SLOT] = 'vip' }
local function showBody(...)                                -- w3Body, with the poses it does not have yet
    local want = w3Body(...)
    while want and want >= 0 do
        local slot, no = floor(want / 10000), want % 10000
        w3Pose(slot, no, RAW.module('players').pose(RAW_BODY[slot], no))
        want = w3Body(...)
    end
end
local bodyShown = {}              -- slot -> whether its body is on screen; hiding one that is hidden already is a call for nothing
-- the classes of the `model` command (engine/models.lua): slots 13 and up in the order they are first worn, each loaded then. false: it could not be made
local MODEL_SLOT, modelLoaded, nextSlot = {}, {}, 13
local function modelSlot(name)
    if modelLoaded[name] == nil then
        local slot = nextSlot
        nextSlot = nextSlot + 1
        MODEL_SLOT[name] = slot
        RAW_BODY[slot] = 'm_' .. name
        modelLoaded[name] = body(slot, 'm_' .. name)
    end
    return modelLoaded[name] and MODEL_SLOT[name] or nil
end
local SHIELD_SLOT = {}                                        -- class -> the slot of its upper bodies with the shield, or false (then those of the default CT)
local function shieldSlot(name, slot)
    if SHIELD_SLOT[name] == nil then
        local at = nextSlot
        nextSlot = nextSlot + 1
        RAW_BODY[at] = 'm_' .. name .. '_shield'
        if body(at, 'm_' .. name .. '_shield') then
            SHIELD_SLOT[name] = at
            if type(w3ShieldOf) == 'function' then w3ShieldOf(slot, at) end
        else SHIELD_SLOT[name] = false end
    end
end
function W.hasModel(name) return not loadModels() and modelSlot(name) ~= nil end
function W.soldier(slot, team, legs, torso, aimYaw, legYaw, dz, x, y, z, camX, camY, pitch, weapon, vip, model)
    if loadModels() then return end
    if model and not (vip and vipModel) then
        team = modelSlot(model) or team
        if shieldOk and torso >= 2000 and team >= 13 then shieldSlot(model, team) end      -- (the first time one is seen with the shield: its own upper body is made)
    end
    if vip and vipModel then team = VIP_SLOT end
    bodyShown[slot] = true
    showBody('P' .. slot, team, legs, torso, x, y, z, dz, legYaw, aimYaw, pitch or 0, (weaponsOk and weapon) or -1)
end

-- a hostage is only ever a 3D model (poses 0-5 crouching, 6-9 standing, 10-17 walking, 18-23 dying, 24-27 flinching). Returns false when the models are not there.
function W.hostage(slot, skin, pose, yaw, x, y, z)
    if loadModels() or not hostagesOk then return false end
    bodyShown[slot] = true
    showBody('P' .. slot, 2 + skin, -1, pose, x, y, z, 0, yaw, yaw, 0, -1)
    return true
end

function W.hideSoldier(slot)
    if modelsLoaded and bodyShown[slot] ~= false then
        bodyShown[slot] = false
        w3BodyHide('P' .. slot)
    end
end
function W.hideSlots(a, b) for i = a, b do W.hideSoldier(i) end end

function W.tracer(slot, x1, y1, z1, x2, y2, z2, camX, camY, camZ)
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    local ex, ey, ez = camX - x1, camY - y1, camZ - z1
    local sx, sy, sz = dy * ez - dz * ey, dz * ex - dx * ez, dx * ey - dy * ex
    local l = sqrt(sx * sx + sy * sy + sz * sz)
    if l < 1e-3 then hide('B' .. slot) return end
    sx, sy, sz = sx / l * 0.5, sy / l * 0.5, sz / l * 0.5
    quad('B' .. slot, 0, { x1 + sx, z1 + sz, -(y1 + sy), x2 + sx, z2 + sz, -(y2 + sy),
        x1 - sx, z1 - sz, -(y1 - sy), x2 - sx, z2 - sz, -(y2 - sy), 0, 0, 1, 1 })
end

function W.bomb(show, x, y, z, blink, dropped)         -- w_c4.mdl planted, w_backpack.mdl on the ground, with a blinking light on the C4
    if loadModels() or bombModels < 2 then return end
    if not show then hide('c3') w3BodyHide('C4') return end
    w3Body('C4', dropped and 5 or 4, -1, 0, x, y, z, 0, dropped and 0.6 or 0, 0, 0, -1)
    if blink and not dropped then
        quad('c3', 1, { x - 1.2, z + 6.8, -(y - 1.2), x + 1.2, z + 6.8, -(y - 1.2), x - 1.2, z + 6.8, -(y + 1.2), x + 1.2, z + 6.8, -(y + 1.2), 0, 0, 1, 1 })
    else hide('c3') end
end

-- a camera facing square (grenades, smoke, explosions)
local function puff(id, mat, x, y, z, half, camX, camY, up)
    local nx, ny = camX - x, camY - y
    local d = sqrt(nx * nx + ny * ny)
    if d < 1 then hide(id) return end
    nx, ny = nx / d, ny / d
    local rx, ry = ny * half, -nx * half
    local top, bottom = z + half * (up or 1), z - half * (up or 1)
    quad(id, mat, { x - rx, top, -(y - ry), x + rx, top, -(y + ry), x - rx, bottom, -(y - ry), x + rx, bottom, -(y + ry), 0, 0, 1, 1 })
end

-- ---- the effect sprites (engine/raw/sprites.lua)
local fx, fxState, FX_BLEND, FX_ADD = {}, 0, 0, 0
local function loadFx()                                     -- once; false when there are none (flat squares are drawn then)
    if fxState ~= 0 then return fxState == 1 end
    fxState = -1
    local text = RAW.get('text', 'models/fx/sprites.txt')
    if type(w3FxLoad) ~= 'function' or not text then return false end
    local r = w3FxLoad('cstrike/generated/fx/sprites')
    debugPrint('effect sprites: ' .. tostring(r))
    local base = tonumber(string.match(tostring(r), '^ok (%d+)'))
    if not base then return false end
    FX_BLEND, FX_ADD = base, base + 8
    local lines = {}
    for ln in string.gmatch(text, '[^\r\n]+') do lines[#lines + 1] = ln end
    local aw, ah, n = string.match(lines[1], '(%d+) (%d+) (%d+)')
    aw, ah = tonumber(aw), tonumber(ah)
    local at = 2
    for _ = 1, tonumber(n) do
        local name, mode, count, w, h = string.match(lines[at], '(%S+) (%d+) (%d+) (%d+) (%d+)')
        local sp = { add = mode == '1', w = tonumber(w), h = tonumber(h), frames = {} }
        for i = 1, tonumber(count) do
            local x, y, fw, fh = string.match(lines[at + i], '(%d+) (%d+) (%d+) (%d+)')
            x, y, fw, fh = tonumber(x), tonumber(y), tonumber(fw), tonumber(fh)
            sp.frames[i] = { x / aw, y / ah, (x + fw) / aw, (y + fh) / ah }
        end
        fx[name] = sp
        at = at + 1 + tonumber(count)
    end
    fxState = 1
    return true
end

-- a sprite frame (1-based) as a square that faces the camera. scale: world units per sprite pixel (GoldSrc: the sprite's scale);
-- (x, y, z) is the middle. alpha 0..1 fades it in eighths.
local function sprite(id, name, frame, x, y, z, scale, camX, camY, alpha)
    local sp = fx[name]
    if not sp or alpha <= 0.01 or frame < 1 or frame > #sp.frames then hide(id) return end
    local nx, ny = camX - x, camY - y
    local d = sqrt(nx * nx + ny * ny)
    if d < 1 then hide(id) return end
    local hw, hh = sp.w * scale / 2, sp.h * scale / 2
    local rx, ry = ny / d * hw, -nx / d * hw
    local f = sp.frames[frame]
    local level = min(8, max(1, math.ceil(alpha * 8)))
    quad(id, (sp.add and FX_ADD or FX_BLEND) + level - 1, { x - rx, z + hh, -(y - ry), x + rx, z + hh, -(y + ry), x - rx, z - hh, -(y - ry), x + rx, z - hh, -(y + ry), f[1], f[2], f[3], f[4] })
end

local nadeBody = {}
function W.nade(slot, kind, x, y, z, camX, camY, spin)     -- kind: 10 HE, 11 flash, 12 smoke; the real w_*.mdl
    if not loadModels() and nadeModels[6] then
        local m = nadeModels[kind - 4] and (kind - 4) or 6                     -- no smoke grenade model: the HE one
        w3Body('G' .. slot, m, -1, 0, x, y, z - 4, 0, 0, spin or 0, 0, -1)
        nadeBody[slot] = true
        hide('N' .. slot)
        return
    end
    puff('N' .. slot, 3, x, y, z + 2, 2.6, camX, camY)
end
function W.hideNade(slot)
    hide('N' .. slot)
    if nadeBody[slot] then nadeBody[slot] = false w3BodyHide('G' .. slot) end
end

-- A dropped firearm uses its real third-person p_ mesh, laid on the floor.
function W.dropWeapon(uid, model, x, y, z, yaw, camX, camY)
    local id = 'DW' .. tostring(uid)
    if not loadModels() and weaponsOk and type(_G.w3DropWeapon) == 'function' then
        hide(id)
        w3DropWeapon(tostring(uid), model, x, y, z, yaw or 0)
    else
        puff(id, 3, x, y, z + 1, 2.8, camX, camY)
    end
end
function W.hideDropWeapon(uid)
    hide('DW' .. tostring(uid))
    if type(_G.w3DropWeaponHide) == 'function' then w3DropWeaponHide(tostring(uid)) end
end

-- an explosion: age in seconds since it went off. HE: the fireball (CS plays zerogxplode.spr at scale 3) and steam that rises after
-- it; flash: a glow that is gone in a quarter of a second.
function W.blast(slot, kind, x, y, z, r, camX, camY, age)
    local id = 'E' .. slot
    if age and loadFx() then
        if kind == 10 then
            local k = r / 70
            local f = floor(age * 15) + 1
            sprite(id, 'zerogxplode', f, x, y, z + 48 * k, 3.0 * k, camX, camY, 1)
            local t = age - 0.25
            sprite(id .. 's', 'steam1', floor(max(t, 0) * 12) + 1, x, y, z + 40 * k + max(t, 0) * 45, 3.2 * k, camX, camY, t > 0 and 0.85 or 0)
        else
            sprite(id, 'glow01', 1, x, y, z + 24, 4.0 * (0.6 + age * 2), camX, camY, 1 - age / 0.25)
            hide(id .. 's')
        end
        return
    end
    puff(id, kind == 10 and 4 or 5, x, y, z + r * 0.4, r, camX, camY)
end
function W.hideBlast(slot) hide('E' .. slot) hide('E' .. slot .. 's') end

-- the bomb going off: a big fireball, a few more around it, and black smoke over the crater (age in seconds)
local BOMB_BLASTS = { { 120, 40, 0.10 }, { -110, 70, 0.20 }, { 40, -130, 0.30 }, { -60, -90, 0.42 } }
function W.bombBlast(age, x, y, z, camX, camY)
    if not loadFx() then return end
    sprite('X1', 'fexplo', floor(age * 15) + 1, x, y, z + 190, 5.0, camX, camY, 1)
    for i, b in ipairs(BOMB_BLASTS) do
        local t = age - b[3]
        sprite('X' .. (i + 1), 'zerogxplode', t >= 0 and floor(t * 15) + 1 or 0, x + b[1], y + b[2], z + 90, 4.0, camX, camY, 1)
    end
    local t = age - 0.6
    sprite('X6', 'black_smoke1', t >= 0 and floor(t * 10) + 1 or 0, x, y, z + 220 + max(t, 0) * 40, 6.0, camX, camY, 0.8)
end
function W.hideBombBlast() for i = 1, 6 do hide('X' .. i) end end

-- the smoke grenade (EV_CreateSmoke of the original): 20 gas_puff_01 sprites at scale 5, within 100 units of it and 30 above the floor,
-- that hang there and drift a little. All of them opaque for 15 seconds, then alpha - 18 (of 255) per second. sm: one of `smokes`
local smokeBorn = {}                                        -- slot -> when the cloud in it went off, nil while it is hidden
function W.smoke(slot, sm, now, camX, camY)
    local t = now - sm.born
    if not loadFx() then
        for i = 1, 5 do
            local a = i * 1.257
            puff('S' .. slot .. '_' .. i, 2, sm.x + cos(a) * 70, sm.y + sin(a) * 70, sm.z + 60, 90, camX, camY)
        end
        return
    end
    if smokeBorn[slot] ~= sm.born then
        smokeBorn[slot] = sm.born
        local p, f, z = {}, fx.gas_puff_01.frames[1], sm.z + 30
        for i = 0, 19 do
            local x, y = sm.x, sm.y
            if i > 0 then x, y = x + rnd(-100, 100), y + rnd(-100, 100) end
            local vx, vy = math.random(-5, 5), math.random(-5, 5)
            local hit = trace(0, x, y, z, x + vx * 30, y + vy * 30, z)
            local stop, bx, by, back = hit.fraction * 30, 0, 0, 0
            if stop < 30 and not hit.startsolid then                              -- (FTENT_COLLIDEWORLD: off the wall without losing speed)
                local d = 2 * (vx * hit.nx + vy * hit.ny)
                bx, by = vx - d * hit.nx, vy - d * hit.ny
                local hx, hy = hit.x + hit.nx, hit.y + hit.ny
                hit = trace(0, hx, hy, z, hx + bx * 30, hy + by * 30, z)
                back = hit.startsolid and 0 or hit.fraction * 30                  -- shortcut: it stays at a second wall, add bounces if somebody sees it
            end
            p[#p + 1] = x p[#p + 1] = z p[#p + 1] = -y p[#p + 1] = vx p[#p + 1] = -vy p[#p + 1] = stop
            p[#p + 1] = bx p[#p + 1] = -by p[#p + 1] = back
        end
        w3Smoke(slot, FX_BLEND, f[1], f[2], f[3], f[4], p)
    end
    w3SmokeDraw(slot, t, max(0.001, min(1, 1 - (t - 15) * 18 / 255)))
    for i = 1, 2 do                                         -- what still comes out of the grenade: 25 frames per second, rising
        local s = sm.trail[i]
        if s then
            local age = now - s.t
            sprite('S' .. slot .. '_' .. i, 'black_smoke' .. min(s.pic or 1, 3), floor(age * 25) + 1, s.x + cos(s.a) * 11 * age, s.y + sin(s.a) * 11 * age,
                   s.z + 21 * max(0, age - 0.28) ^ 2, 1, camX, camY, 0.36)
        end
    end
end
function W.hideSmoke(slot)
    if smokeBorn[slot] then smokeBorn[slot] = nil w3SmokeDraw(slot, 0, 0) end
    for i = 1, 5 do hide('S' .. slot .. '_' .. i) end
end

-- everything that is read from disk, while the match is loading: the first time a weapon is drawn or something explodes is no time to do it
function W.preload()
    loadModels()
    loadFx()
    for slot = 1, #RAW.VIEWS do W.vmLoad(slot) end
end

return W
