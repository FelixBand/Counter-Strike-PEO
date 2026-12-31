-- (engine/raw) A map without its looks, straight from the .bsp and the .nav: collision, bot navigation, spawns, zones, doors, triggers, sounds...
-- RAW.world(map) gives the sections as tables of rows: engine/bsp_world.lua and GM.section take those. What a map can't say itself goes in
-- data/<map>/map.txt, if there is one: @gamemode, @weapons and @mode, each with its lines under it.
local B = RAW.module('bsp')
local i32, u16, f32, u8, str = RAW.i32, RAW.u16, RAW.f32, RAW.u8, RAW.str
local floor, ceil, abs, max, min, sqrt, rad, huge = math.floor, math.ceil, math.abs, math.max, math.min, math.sqrt, math.rad, math.huge
local match, gsub, lower, sub = string.match, string.gsub, string.lower, string.sub
local M = {}

local function set(words) local t = {} for w in string.gmatch(words, '%S+') do t[w] = true end return t end
local DOOR = set 'func_door func_door_rotating'
local SOLID = set 'func_wall func_breakable func_door func_door_rotating func_button func_pushable'
local UNSEEN = set 'aaatrigger clip null origin hint skip bevel sky'
local SPAWNS = {}
for team, words in pairs({ t = 'info_player_deathmatch info_player_terrorist info_player_team1', ct = 'info_player_start info_player_counterterrorist info_player_team2',
        other = 'info_player_coop info_player_teamspawn info_ctfspawn info_ctfspawn_team1 info_ctfspawn_team2 info_spawn info_player_spawn' }) do
    for w in pairs(set(words)) do SPAWNS[w] = team end
end
-- (bomb site A where the map doesn't say it)
local SITE_A = { de_aztec = { -2048, 1056 }, de_dust = { 1952, 608 }, de_inferno = { 288, 2784 }, de_vertigo = { -312, 208 } }

local function whole(v)                                     -- as Python rounds: a half goes to the even side
    local f = floor(v)
    local d = v - f
    if d > 0.5 or d == 0.5 and f % 2 == 1 then return f + 1 end
    return f
end
local function r1(v) return whole(v * 10) / 10 end
local function r2(v) return whole(v * 100) / 100 end
local function r3(v) return whole(v * 1000) / 1000 end
local function int(v) return v < 0 and ceil(v) or floor(v) end
local function bit(v, f) return floor(v / f) % 2 == 1 end
local function num(e, key, default)                         -- a key that isn't there, or no number: the default
    local v = tonumber(e[key])
    return v and v == v and max(-1e9, min(v, 1e9)) or default or 0
end
local function vec(s)
    local x, y, z, more = match(s or '', '^%s*(%S+)%s+(%S+)%s+(%S+)%s*(.*)$')
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if x and y and z and more == '' and abs(x) + abs(y) + abs(z) < 1e9 then return x, y, z end
    return 0, 0, 0
end
local function named(s) return 'n_' .. gsub(s, '%s+', '_') end
local function inside(x, y, z) return max(abs(x), abs(y), abs(z)) <= 32768 and x == x and y == y and z == z end      -- (a map can't be bigger)
local function given(s) return s and s ~= '' and named(s) or '-' end
local function has(s) return s ~= nil and s ~= '' end

-- ===== the .nav of CS 1.6 (version 5) =======================================================================================
local function readNav(map)
    local path = RAW.find('maps/' .. map .. '.nav')
    if not path then return {} end
    local d, at = RAW.read(path), 0
    if #d >= 8 and i32(d, 0) == -17958194 and i32(d, 4) ~= 5 then return RAW.module('source').nav(d) end        -- (Counter-Strike: Source)
    local function int4() at = at + 4 return i32(d, at - 4) end               -- (past the end: an error, and the map goes without bots)
    if int4() ~= -17958194 or int4() ~= 5 then error(path .. ' is not a nav mesh of version 5', 0) end          -- 0xFEEDFACE
    at = 14
    local places, areas = {}, {}
    for i = 1, u16(d, 12) do
        local n = u16(d, at)
        places[i] = str(d, at + 2, n)
        at = at + 2 + n
    end
    for i = 1, int4() do
        local a = { id = i32(d, at), attr = u8(d, at + 4), links = {} }
        a.x0, a.y0, a.z0, a.x1, a.y1, a.z1, a.nez, a.swz = f32(d, at + 5), f32(d, at + 9), f32(d, at + 13), f32(d, at + 17), f32(d, at + 21), f32(d, at + 25), f32(d, at + 29), f32(d, at + 33)
        at = at + 37
        if not (inside(a.x0, a.y0, a.z0) and inside(a.x1, a.y1, a.z1) and inside(a.nez, a.swz, 0)) then error('a broken area', 0) end
        for _ = 1, 4 do for _ = 1, int4() do a.links[#a.links + 1] = int4() end end
        at = at + 1 + u8(d, at) * 17                        -- hiding spots
        at = at + 1 + u8(d, at) * 14                        -- approach areas
        for _ = 1, int4() do at = at + 11 + u8(d, at + 10) * 5 end                              -- encounter paths
        a.place = places[u16(d, at)] or ''
        at = at + 2
        areas[i] = a
    end
    return areas
end

-- ===== parts of the map =====================================================================================================
local function brush(b, e)                                  -- the number and the row of the brush model of an entity
    local m = tonumber(match(e.model or '', '^%*(%d+)$'))
    if m and b.models[m] then return m, b.models[m] end
end
local function contents(b, m, x, y, z)                      -- of a point, in the drawing tree of model m
    local n = b.models[m][10]
    for _ = 1, 4096 do                                      -- (a broken map can go round in circles)
        if n < 0 then break end
        local node = b.nodes[n]
        local p = b.planes[node[1]]
        n = p[1] * x + p[2] * y + p[3] * z - p[4] >= 0 and node[2] or node[3]
    end
    return b.leafs[-1 - n]
end
local function box(b, m, e)                                 -- x0 y0 z0 x1 y1 z1 of a brush model where the port has it (e: moved by its origin)
    local x, y, z = 0, 0, 0
    if e then x, y, z = vec(e.origin) end
    m = b.models[m]
    return m[1] + x + b.ox, b.oy - m[5] - y, m[3] + z, m[4] + x + b.ox, b.oy - m[2] - y, m[6] + z
end
local function round6(x0, y0, z0, x1, y1, z1) return r2(x0), r2(y0), r2(z0), r2(x1), r2(y1), r2(z1) end
local function yaw(e)
    local _, a = match(e.angles or '', '(%S+)%s+(%S+)')
    return -rad(tonumber(a) or not e.angles and num(e, 'angle') or 0)
end

-- the trees for the traces, in the form bsp_world.lua keeps them. A tree that goes round in circles is refused: it would hang a trace.
local function hulls(b)
    if b.source then return RAW.module('vbsp').hulls(b, b.ox, b.oy) end         -- (brushes, not clip hulls)
    local d, n = b:lump(1), 0
    local nx, ny, nz, pd = {}, {}, {}, {}
    local ox, oy = b.ox, b.oy
    for o = 0, #d - 20, 20 do
        local x, y = f32(d, o), f32(d, o + 4)
        nx[n], ny[n], nz[n], pd[n] = x, -y, f32(d, o + 8), f32(d, o + 12) + x * ox - y * oy
        n = n + 1
    end
    local function tree(rows, leaf)
        local t, i, early = { p = {}, a = {}, b = {} }, 0, false
        while rows[i] do
            local r = rows[i]
            local p, front, back = r[1], r[2], r[3]
            if not nx[p] or front >= 0 and not rows[front] or back >= 0 and not rows[back] then error('a broken tree', 0) end
            early = early or front >= 0 and front <= i or back >= 0 and back <= i
            t.p[i], t.a[i], t.b[i] = p, front < 0 and leaf(front) or front, back < 0 and leaf(back) or back
            i = i + 1
        end
        -- some compilers let branches share a node, so one may lead back to an earlier number: fine, unless it comes round to itself
        local state, stack = {}, {}                         -- 1: on the way down, 2: done
        for root = 0, early and i - 1 or -1 do
            stack[1] = root
            while stack[1] do
                local k = stack[#stack]
                if state[k] then stack[#stack], state[k] = nil, 2
                else
                    state[k] = 1
                    for c = 2, 3 do
                        local to = rows[k][c]
                        if to >= 0 and state[to] == 1 then error('a broken tree', 0) end
                        if to >= 0 and not state[to] then stack[#stack + 1] = to end
                    end
                end
            end
        end
        return t, i
    end
    local clip, clips = tree(b.clip, function(c) return c end)
    local draw, nodes = tree(b.nodes, function(c) return b.leafs[-1 - c] or error('a broken tree', 0) end)
    return { nx, ny, nz, pd, clip, draw, planes = n, clips = clips, nodes = nodes }
end

-- the entities the other rows are about, found once: b.doors { { id, entity, model } }, b.breaks { + mesh tag }, b.moving { + kind }; b.solid, b.solidRow
local function stuck(b, e, m)                               -- a func_pushable that starts in the world never moves
    local x, y, z = vec(e.origin)
    x, y, z = x + m[1] + 16, y + m[2] + 16, z + m[3] + 19
    local n = b.models[0][13]
    for _ = 1, 4096 do
        if n < 0 then break end
        local c = b.clip[n]
        local p = b.planes[c[1]]
        n = p[1] * x + p[2] * y + p[3] * z - p[4] >= 0 and c[2] or c[3]
    end
    return n == -2
end
local function sort(b)
    b.doors, b.breaks, b.moving, b.solid, b.solidRow = {}, {}, {}, {}, {}
    local late, tags = {}, {}
    local function solid(i)
        local m = b.models[i]
        b.solid[#b.solid + 1] = { m[10], m[11], m[12], m[13], box(b, i) }
        b.solidRow[i] = #b.solid
    end
    solid(0)
    for _, e in ipairs(b.entities) do
        local cls, i = e.classname, brush(b, e)
        if i and DOOR[cls] then b.doors[#b.doors + 1] = { #b.doors + 1, e, i }
        elseif i and SOLID[cls] then solid(i) end
        if i and cls == 'func_breakable' and e.material ~= '7' then
            local list = bit(num(e, 'spawnflags'), 1) and late or b.breaks
            list[#list + 1] = { #list + 1, e, i, 1000 + #list + 1 }
        end
    end
    b.solidRow[0] = nil
    local n = #b.breaks
    for _, r in ipairs(late) do                             -- (only something else breaks these; one without a name never breaks: a wall)
        if has(r[2].targetname) then
            local id = #b.breaks + 1
            tags[r[2].targetname] = tags[r[2].targetname] or 1000 + id
            b.breaks[id] = { id, r[2], r[3], tags[r[2].targetname] }
        end
    end
    for _, e in ipairs(b.entities) do
        local i, m = brush(b, e)
        local kind, flags = i and ({ func_pushable = 1, func_rotating = 2, func_tracktrain = 3 })[e.classname], num(e, 'spawnflags')
        if kind and not (kind == 2 and (bit(flags, 4) or bit(flags, 8))) and not (kind == 3 and not bit(flags, 8)) and not (kind == 1 and stuck(b, e, m)) then
            b.moving[#b.moving + 1] = { #b.doors + #b.moving + 1, e, i, kind }
        end
    end
end

-- ===== the sections =========================================================================================================
-- the fog of a water texture: colour 3 of its palette and the red of colour 4. In the map itself, else in the .wad files: the ones the map names
-- go first, the last named first of all (as in the engine)
local function wadFog(b, name)
    local wads, own, n = {}, {}, 0
    for w in string.gmatch(lower((b.entities[1] or {}).wad or ''), '[^;]+') do n = n + 1 own[match(w, '[^\\/]*$')] = n end
    for file, path in pairs(RAW.list('')) do if sub(file, -4) == '.wad' then wads[#wads + 1] = { own[file] or 0, file, path } end end
    table.sort(wads, function(a, c) if a[1] ~= c[1] then return a[1] > c[1] end return a[2] < c[2] end)
    for _, w in ipairs(wads) do
        local head = RAW.read(w[3], 0, 12)
        local count = i32(head, 4)
        if sub(head, 1, 4) == 'WAD3' and count > 0 and count < 65536 then
            local dir = RAW.read(w[3], i32(head, 8), count * 32)
            for i = 0, count - 1 do
                if u8(dir, i * 32 + 12) == 0x43 and lower(str(dir, i * 32 + 16, 16)) == name then return w[3], i32(dir, i * 32) end
            end
        end
    end
end
local function fogOf(b, t)
    local path, at = b.path, t.at
    if not at then path, at = wadFog(b, t.name) end
    if not path then return end
    local head = RAW.read(path, at, 40)
    local w, h = i32(head, 16), i32(head, 20)
    local pal = RAW.read(path, at + i32(head, 36) + floor(w / 8) * floor(h / 8) + 2, 15)
    return u8(pal, 9), u8(pal, 10), u8(pal, 11), u8(pal, 12)
end
local function waterRows(b)
    local rows, done = {}, {}
    for _, e in ipairs(b.entities) do
        local i, m = brush(b, e)
        if i and e.classname == 'func_water' and int(num(e, 'skin')) < 0 then
            local r, g, blue, thick = 0, 0, 0, 0
            for f = m[15], m[15] + m[16] - 1 do
                local t = b.textures[b.texinfo[b.faces[f][5]][9]]
                if sub(t.name, 1, 1) == '!' or sub(t.name, 1, 5) == 'water' then
                    local ok, r1, g1, b1, d1 = pcall(fogOf, b, t)
                    if ok and r1 then r, g, blue, thick = r1, g1, b1, d1 break end
                end
            end
            if done[i] then table.remove(rows, done[i]) end
            rows[#rows + 1] = { m[10], int(num(e, 'skin')), r, g, blue, thick, round6(box(b, i)) }
            rows[#rows].model = i
        end
    end
    table.sort(rows, function(p, q) return p.model < q.model end)
    return rows
end

local function spawnRows(b)
    local lists = { t = {}, ct = {}, other = {} }
    for _, e in ipairs(b.entities) do
        local list = lists[SPAWNS[e.classname]]
        if list and e.origin then
            local x, y, z = vec(e.origin)
            list[#list + 1] = { 0, x + b.ox, b.oy - y, z - 36, yaw(e) }
        end
    end
    local proper, all = #lists.t > 1 and #lists.ct > 1, {}
    for _, k in ipairs({ 't', 'ct', 'other' }) do
        for _, r in ipairs(proper and k == 'other' and {} or lists[k]) do
            r[1] = proper and (k == 'ct' and 1 or 0) or #all % 2          -- (no proper set of both: all of them shared out)
            all[#all + 1] = r
        end
    end
    return all, proper
end

local function siteRows(b, areas)
    local signs, list = {}, {}
    for _, e in ipairs(b.entities) do
        local letter = e.classname == 'infodecal' and e.origin and match(lower(e.texture or ''), '^{site([ab])$')
        if letter then local x, y = vec(e.origin) signs[#signs + 1] = { string.upper(letter), x, y } end
    end
    for _, e in ipairs(b.entities) do
        local i, m = brush(b, e)
        if i and e.classname == 'func_bomb_target' then
            local cx, cy, letter = (m[1] + m[4]) / 2, (m[2] + m[5]) / 2, nil
            local function away(x, y) return sqrt((x - cx) ^ 2 + (y - cy) ^ 2) end
            for _, a in ipairs(areas) do
                local x, y = (a.x0 + a.x1) / 2, (a.y0 + a.y1) / 2
                if sub(a.place, 1, 8) == 'Bombsite' and x >= m[1] and x <= m[4] and y >= m[2] and y <= m[5] then letter = sub(a.place, -1) break end
            end
            local at = SITE_A[b.name]
            if not letter and at then letter = away(at[1], at[2]) < 300 and 'A' or 'B' end
            if not letter then
                local best = 512
                for _, s in ipairs(signs) do if away(s[2], s[3]) < best then best, letter = away(s[2], s[3]), s[1] end end
            end
            if not letter then                              -- bomb_a, target01, bp2
                local t = lower(e.target or '')
                for p = 1, #t do
                    local c, before = match(t, '^([ab12])_', p) or match(t, '^([ab12])$', p), sub(t, 1, p - 1)
                    before = c and gsub(before, '0$', '')
                    if c and (before == '' or match(before, '_$') or match(before, 'target$') or match(before, 'site$') or match(before, 'crates$')
                            or match(before, 'bomb$') or match(before, 'bp$')) then
                        letter = ({ ['1'] = 'A', ['2'] = 'B', a = 'A', b = 'B' })[c]
                        break
                    end
                end
            end
            list[#list + 1] = { letter, box(b, i) }
        end
    end
    local sites, rest = {}, {}                              -- one box a letter; what is left joins the nearest
    for _, r in ipairs(list) do
        if r[1] and not sites[r[1]] then sites[r[1]] = r else rest[#rest + 1] = r end
    end
    for _, r in ipairs(rest) do
        local free = not sites.A and 'A' or not sites.B and 'B'
        if free then
            r[1], sites[free] = free, r
        else
            local best, bd = nil, huge
            for _, s in pairs(sites) do
                local d = (s[2] + s[5] - r[2] - r[5]) ^ 2 + (s[3] + s[6] - r[3] - r[6]) ^ 2
                if d < bd then best, bd = s, d end
            end
            for k = 2, 4 do best[k], best[k + 3] = min(best[k], r[k]), max(best[k + 3], r[k + 3]) end
        end
    end
    local rows = {}
    for _, r in pairs(sites) do rows[#rows + 1] = r end
    table.sort(rows, function(p, q) return p[1] < q[1] end)
    return rows
end

local function navRows(b, areas)
    local index, nav, places, any = {}, {}, {}, false
    for i, a in ipairs(areas) do index[a.id] = i end
    for i, a in ipairs(areas) do
        local r, n = { a.x0 + b.ox, b.oy - a.y1, a.x1 + b.ox, b.oy - a.y0, a.swz, a.z1, a.z0, a.nez, a.attr }, 9
        for _, id in ipairs(a.links) do if index[id] then n = n + 1 r[n] = index[id] end end
        nav[i], places[i] = r, { a.place ~= '' and a.place or '-' }
        any = any or a.place ~= ''
    end
    return nav, any and places or nil
end

local function ladderRows(b, nav)
    local rows, mid = {}, {}
    for i, a in ipairs(nav) do mid[i] = (a[7] + a[8] + a[5] + a[6]) / 4 end
    for _, e in ipairs(b.entities) do
        local i, m = brush(b, e)
        if i and e.classname == 'func_ladder' then
            local x0, y0, z0, x1, y1, z1 = box(b, i)
            local axis = x1 - x0 < y1 - y0 and 0 or 1       -- (the way it is thin)
            local off, cx, cy = (axis == 0 and x1 - x0 or y1 - y0) / 2 + 22, (x0 + x1) / 2, (y0 + y1) / 2
            local side, bottom, top, best = nil, 0, 0, huge
            for s = 1, -1, -2 do
                local fx, fy = axis == 0 and cx + s * off or cx, axis == 1 and cy + s * off or cy
                for k, a in ipairs(nav) do
                    if mid[k] >= z0 - 70 and mid[k] <= z0 + 60 and fx >= a[1] - 16 and fx <= a[3] + 16 and fy >= a[2] - 16 and fy <= a[4] + 16
                            and abs(mid[k] - z0) < best then
                        best, side, bottom = abs(mid[k] - z0), s, k
                    end
                end
            end
            if side then
                best = huge
                for k, a in ipairs(nav) do
                    if k ~= bottom and mid[k] >= z1 - 55 and mid[k] <= z1 + 100 then
                        local d = sqrt((min(max(cx, a[1]), a[3]) - cx) ^ 2 + (min(max(cy, a[2]), a[4]) - cy) ^ 2)
                        if d < best and d <= 170 then best, top = d, k end
                    end
                end
            else                                            -- no area at its foot: only the players climb it, on the side that is open
                for s = -1, 1, 2 do
                    local fx, fy = axis == 0 and cx + s * off or cx, axis == 1 and cy + s * off or cy
                    if contents(b, 0, fx - b.ox, b.oy - fy, z0 + 40) == -1 then side = s end
                end
            end
            x0, y0, z0, x1, y1, z1 = round6(x0, y0, z0, x1, y1, z1)
            rows[#rows + 1] = { x0, y0, z0, x1, y1, z1, axis, side or 1, bottom, top, m[10], m[11], m[13] }
        end
    end
    return rows
end

local function doorRows(b)
    local rows = {}
    for n, door in ipairs(b.doors) do
        local e, m = door[2], b.models[door[3]]
        local x, y, z = vec(e.origin)
        local px, py, flags = x + b.ox, b.oy - y, int(num(e, 'spawnflags'))
        local x0, y0, z0, x1, y1, z1 = box(b, door[3], e)
        local rx0, ry0, rz0, rx1, ry1, rz1 = round6(x0, y0, z0, x1, y1, z1)
        local kind, mx, my, mz, turn = 0, 0, 0, 0, 0
        if e.classname == 'func_door' then
            local pitch, way = 0, num(e, 'angle')
            if has(e.angles) then pitch, way = vec(e.angles) end
            if way == -1 then mz = 1
            elseif way == -2 then mz = -1
            else
                pitch, way = rad(pitch), rad(way)
                mx, my, mz = math.cos(pitch) * math.cos(way), math.cos(pitch) * math.sin(way), -math.sin(pitch)
            end
            local far = abs(mx * (m[4] - m[1] - 2)) + abs(my * (m[5] - m[2] - 2)) + abs(mz * (m[6] - m[3] - 2)) - num(e, 'lip')
            far = max(0, min(far, 4096))
            mx, my, mz = mx * far, -my * far, mz * far
            x0, x1, y0, y1, z0, z1 = min(x0, x0 + mx), max(x1, x1 + mx), min(y0, y0 + my), max(y1, y1 + my), min(z0, z0 + mz), max(z1, z1 + mz)
        else
            kind = (bit(flags, 64) or bit(flags, 128)) and 2 or 1
            if kind == 1 then turn = num(e, 'distance', 90) * (bit(flags, 2) and -1 or 1) end
            local r = sqrt(max((x0 - px) ^ 2, (x1 - px) ^ 2) + max((y0 - py) ^ 2, (y1 - py) ^ 2))
            x0, x1, y0, y1 = px - r, px + r, py - r, py + r
        end
        x0, y0, z0, x1, y1, z1 = round6(x0, y0, z0, x1, y1, z1)
        rows[n] = { kind, m[10], m[11], m[12], m[13], r2(px), r2(py), r2(z), r2(b.ox), r2(b.oy), r3(mx), r3(my), r3(mz), r3(turn),
            num(e, 'speed', 100), num(e, 'wait', 4), flags, x0, y0, z0, x1, y1, z1, rx0, ry0, rz0, rx1, ry1, rz1,
            given(e.targetname), given(e.target), int(num(e, 'movesnd')), int(num(e, 'stopsnd')) }
    end
    return rows
end

local function breakableRows(b)
    local rows = {}
    for n, r in ipairs(b.breaks) do
        local e = r[2]
        local mode, alpha = num(e, 'rendermode'), int(num(e, 'renderamt', e.renderamt and 0 or 255))
        alpha = (mode == 2 or mode == 5) and alpha < 255 and max(0, alpha) or 255
        rows[n] = { b.solidRow[r[3]], max(1, num(e, 'health', 1)), int(num(e, 'material')), int(num(e, 'spawnflags')), n, alpha,
            lower(e.explosion or '') == 'directed' and 1 or 0, int(num(e, 'explodemagnitude')), r[4] ~= 1000 + n and r[4] or nil }
    end
    return rows
end

local function moverRows(b)
    local rows, paths, tracks = {}, {}, {}
    for _, e in ipairs(b.entities) do if e.classname == 'path_track' and has(e.targetname) then tracks[e.targetname] = e end end
    for k, r in ipairs(b.moving) do
        local n, e, i, kind = r[1], r[2], r[3], r[4]
        local m, flags = b.models[i], int(num(e, 'spawnflags'))
        local x, y, z = vec(e.origin)
        local x0, y0, z0, x1, y1, z1 = box(b, i, e)
        local speed = kind == 1 and 400 - min(num(e, 'friction'), 399) or num(e, 'speed')
        if kind == 2 then
            speed = not bit(flags, 1) and 0 or bit(flags, 2) and -speed or speed                 -- (one that waits for a trigger stands still)
            local far = sqrt(max(m[1] ^ 2, m[4] ^ 2) + max(m[2] ^ 2, m[5] ^ 2))
            x0, y0, x1, y1 = x + b.ox - far, b.oy - y - far, x + b.ox + far, b.oy - y + far
        end
        local at, seen = e.target, {}
        while kind == 3 and at and tracks[at] and not seen[at] do
            seen[at] = true
            local t = tracks[at]
            local tx, ty, tz = vec(t.origin)                -- (it rides 4 units above the track)
            paths[#paths + 1] = { n, r2(tx + b.ox), r2(b.oy - ty), r2(tz + num(e, 'height', 4)), given(t.message) }
            at = t.target
        end
        x0, y0, z0, x1, y1, z1 = round6(x0, y0, z0, x1, y1, z1)
        rows[k] = { n, kind, m[10], m[11], m[12], m[13], r2(x + b.ox), r2(b.oy - y), r2(z), r2(b.ox), r2(b.oy), x0, y0, z0, x1, y1, z1, speed,
            b.solidRow[i] or 0, kind == 1 and bit(flags, 128) and max(1, num(e, 'health', 1)) or 0, int(num(e, 'material')) }
    end
    return rows, paths
end

local function usableRows(b, doors)
    local rows = {}
    for _, e in ipairs(b.entities) do
        local cls, i = e.classname, brush(b, e)
        if i and doors[e.target] and (cls == 'func_button' or cls == 'trigger_multiple' or cls == 'trigger_once') then
            local button = cls == 'func_button'
            local x0, y0, z0, x1, y1, z1 = round6(box(b, i))
            rows[#rows + 1] = { button and 1 or 2, x0, y0, z0, x1, y1, z1, int(num(e, 'spawnflags')),
                cls == 'trigger_once' and -1 or num(e, 'wait', e.wait and 0 or button and 1 or 0.2), num(e, 'delay'), given(e.targetname), named(e.target),
                button and int(num(e, 'sounds')) or 0 }
        end
    end
    return rows
end

local function ambientRow(b, e)                             -- nil: a name with a space, or a sentence ("!...")
    local path = gsub(match(e.message or '', '^%s*(.-)%s*$'), '\\', '/')
    local low = lower(path)
    for _, start in ipairs({ '^cstrike/sound/', '^valve/sound/', '^sound/', '^cstrike/', '^valve/' }) do
        local _, to = string.find(low, start)
        if to then path, low = sub(path, to + 1), sub(low, to + 1) end
    end
    path = gsub(path, '^/+', '')
    if path == '' or match(path, '^[!*]') or match(path, '%s') then return end
    if lower(sub(path, -4)) == '.wav' then path = sub(path, 1, -5) end
    local x, y, z = vec(e.origin)
    return { r1(x + b.ox), r1(b.oy - y), r1(z), int(num(e, 'health', has(e.health) and 0 or e.health and 0 or 10)), int(num(e, 'pitch', 100)), int(num(e, 'spawnflags')), path }
end

local function spriteRows(b)
    local rows = {}
    for _, e in ipairs(b.entities) do
        local kind = e.classname
        if kind == 'env_glow' or kind == 'env_sprite' then
            local name = gsub(lower(match(gsub(e.model or '', '\\', '/'), '[^/]*$')), '%.spr$', '')
            local mode, amt = int(num(e, 'rendermode')), int(num(e, 'renderamt'))
            if name ~= '' and not match(name, '%s') and not (kind == 'env_sprite' and has(e.targetname) and not bit(int(num(e, 'spawnflags')), 1))
                    and not (mode ~= 0 and amt <= 0) then
                local x, y, z = vec(e.origin)
                local _, turn, roll = vec(e.angles)
                if kind == 'env_sprite' and roll == 0 then roll = turn end                       -- (CSprite::Spawn: the editor could only set the yaw)
                local r, g, blue = vec(e.rendercolor)
                r, g, blue = int(r), int(g), int(blue)
                if r == 0 and g == 0 and blue == 0 then r, g, blue = 255, 255, 255 end
                local scale = num(e, 'scale')
                rows[#rows + 1] = { r1(x + b.ox), r1(b.oy - y), r1(z), name, mode, mode ~= 0 and amt or 255, r, g, blue, scale ~= 0 and scale or 1, num(e, 'framerate'),
                    int(num(e, 'renderfx')), roll }
            end
        end
    end
    return rows
end
local function clearRows(b, sprites)                        -- what a glow shines through
    local glows, rows = false, {}
    for _, r in ipairs(sprites) do glows = glows or r[5] == 3 end
    if not glows then return rows end
    for _, e in ipairs(b.entities) do
        local i = brush(b, e)
        if i and b.solidRow[i] and int(num(e, 'rendermode')) ~= 0 then rows[#rows + 1] = { 0, b.solidRow[i] } end
    end
    for n, d in ipairs(b.doors) do if int(num(d[2], 'rendermode')) ~= 0 then rows[#rows + 1] = { 1, n } end end
    return rows
end

local NOT_TARGETS = set 'classname targetname origin spawnflags angles angle wait'
local GOES = { trigger = 11, relay = 4, start = 3, bomb = 8, broken = 3 }                        -- where the name stands that a row sets off
local LISTENS = set 'relay sound view boom break'
local function logicRows(b, doors, paths)
    local rows, names = {}, {}
    local function add(...) rows[#rows + 1] = { ... } end
    local function at(e) local x, y, z = vec(e.origin) return r1(x + b.ox), r1(b.oy - y), r1(z) end
    for _, e in ipairs(b.entities) do if has(e.targetname) then names[e.targetname] = e end end
    for n, d in ipairs(b.doors) do
        local dmg, locked, unlocked = int(num(d[2], 'dmg')), int(num(d[2], 'locked_sound')), int(num(d[2], 'unlocked_sound'))
        if dmg ~= 0 or locked ~= 0 or unlocked ~= 0 then add('door', n, dmg, locked, unlocked) end
    end
    for n, r in ipairs(b.breaks) do
        if has(r[2].target) then add('broken', n, named(r[2].target)) end
        if has(r[2].targetname) then add('break', named(r[2].targetname), n) end
    end
    for k, e in ipairs(b.entities) do
        local cls, target, name, i = e.classname, has(e.target) and e.target, has(e.targetname) and e.targetname, brush(b, e)
        local x0, y0, z0, x1, y1, z1
        if i then x0, y0, z0, x1, y1, z1 = round6(box(b, i, e)) end
        if (cls == 'trigger_multiple' or cls == 'trigger_once') and i and target and not doors[target] and not bit(num(e, 'spawnflags'), 2) then
            local message = gsub(match(e.message or '', '^%s*(.-)%s*$'), '%s+', '_')
            add('trigger', x0, y0, z0, x1, y1, z1, int(num(e, 'spawnflags')), cls == 'trigger_once' and -1 or num(e, 'wait', 0.2), num(e, 'delay'), named(target),
                message ~= '' and message or '-')
        elseif (cls == 'func_button' or cls == 'func_rot_button') and i and not doors[target] then
            add('button', x0, y0, z0, x1, y1, z1, int(num(e, 'spawnflags')), num(e, 'wait', 1), num(e, 'delay'), target and named(target) or '-', int(num(e, 'sounds')))
        elseif cls == 'multi_manager' and name then
            for _, key in ipairs(b.order[k]) do
                if not NOT_TARGETS[key] and tonumber(e[key]) then add('relay', named(name), num(e, key), named(match(key, '^[^#]*'))) end
            end
        elseif cls == 'trigger_relay' and name and target then add('relay', named(name), num(e, 'delay'), named(target))
        elseif cls == 'trigger_auto' and target then add('start', num(e, 'delay'), named(target))
        elseif cls == 'func_bomb_target' and i and target then add('bomb', x0, y0, z0, x1, y1, z1, named(target))
        elseif cls == 'ambient_generic' and name then
            local r = ambientRow(b, e)
            if r then add('sound', named(name), unpack(r)) end
        elseif cls == 'trigger_camera' and name then
            local dx, dy, dz, look = 1, 0, 0, names[target]
            if look then
                local x, y, z = vec(e.origin)
                dx, dy, dz = vec(look.origin)
                dx, dy, dz = dx - x, dy - y, dz - z
            end
            local x, y, z = at(e)
            add('view', named(name), x, y, z, r3(-math.atan2(dy, dx)), r3(math.atan2(dz, sqrt(dx * dx + dy * dy))), num(e, 'wait', 10))
        elseif cls == 'env_explosion' and name then
            local x, y, z = at(e)
            add('boom', named(name), x, y, z, int(num(e, 'iMagnitude')))
        elseif cls == 'trigger_hurt' and i and num(e, 'dmg') > 0 then add('hurt', x0, y0, z0, x1, y1, z1, num(e, 'dmg'))
        elseif cls == 'env_spark' and (not name or bit(num(e, 'spawnflags'), 64)) then
            local x, y, z = at(e)
            add('spark', x, y, z, num(e, 'MaxDelay'))
        end
    end
    -- what nothing listens to is left out, and what nothing sets off; again and again, until all that is left is of use
    local function keep(want)
        local out = {}
        for _, r in ipairs(rows) do if want(r) then out[#out + 1] = r end end
        local n = #rows
        rows = out
        return #out < n
    end
    keep(function(r) return r[1] ~= 'relay' or r[2] ~= r[4] end)                                -- (a manager that calls its own name is still busy: nothing happens)
    local function heard()                                  -- the names that lead to something, through any number of relays
        local live, more = {}, true
        for d in pairs(doors) do live[named(d)] = true end
        for _, r in ipairs(rows) do if LISTENS[r[1]] and r[1] ~= 'relay' then live[r[2]] = true end end
        while more do
            more = false
            for _, r in ipairs(rows) do if r[1] == 'relay' and live[r[4]] and not live[r[2]] then live[r[2]], more = true, true end end
        end
        return live
    end
    local again = true
    while again do
        local live, fired = heard(), {}
        local a = keep(function(r) return not GOES[r[1]] or live[r[GOES[r[1]]]] or r[1] == 'trigger' and r[12] ~= '-' end)
        for _, r in ipairs(rows) do
            if GOES[r[1]] then fired[r[GOES[r[1]]]] = true elseif r[1] == 'button' then fired[r[11]] = true end
        end
        for _, d in ipairs(b.doors) do if has(d[2].target) then fired[named(d[2].target)] = true end end
        for _, p in ipairs(paths) do fired[p[5]] = true end
        again = keep(function(r) return not LISTENS[r[1]] or fired[r[2]] end) or a
    end
    return rows
end

-- the lines of a section of data/<map>/map.txt
local function kept(text, name)
    local _, at = string.find(text, '\n@' .. name .. '[ \t]*\n')
    local rows = {}
    for line in string.gmatch(at and sub(text, at + 1, (string.find(text, '\n@', at, true) or #text + 1) - 1) or '', '[^\r\n]+') do
        local row = {}
        for word in string.gmatch(line, '%S+') do row[#row + 1] = word end
        if row[1] then rows[#rows + 1] = row end
    end
    return rows[1] and rows or nil
end

local function make(map)
    local b = B.open(map)
    if not b then return end
    local world = b.models[0]
    if not world then error('a map without a world', 0) end
    for _, m in pairs(b.models) do
        if not (inside(m[1], m[2], m[3]) and inside(m[4], m[5], m[6])) then error('a model without an end', 0) end
        for k = 10, 13 do if m[k] >= 0 and not ((k == 10 or b.source) and b.nodes or b.clip)[m[k]] then error('a model without a tree', 0) end end
    end
    b.ox, b.oy = 64 - world[1], world[5] + 64               -- every coordinate is positive then
    sort(b)
    local ok, areas = pcall(readNav, map)
    if not ok then debugPrint('original files: ' .. map .. '.nav: ' .. tostring(areas)) areas = {} end
    local own = 'data/' .. map .. '/map.txt'
    own = checkFileExists(own) and '\n' .. string.gsub(getTextFromFile(own), '\r', '') .. '\n' or ''
    local s, proper, doors = { hulls = hulls(b), models = b.solid }, nil, {}
    s.water = waterRows(b)
    s.spawns, proper = spawnRows(b)
    s.hostages, s.rescue, s.buyzones, s.vipzone, s.vipstart, s.escapezone, s.ambients, s.rooms = {}, {}, {}, {}, {}, {}, {}, {}
    local points = {}
    for _, e in ipairs(b.entities) do
        local cls, i = e.classname, brush(b, e)
        local x, y, z = vec(e.origin)
        local px, py = x + b.ox, b.oy - y
        if cls == 'hostage_entity' then s.hostages[#s.hostages + 1] = { px, py, z - 36, yaw(e) }
        elseif cls == 'info_hostage_rescue' then points[#points + 1] = { px - 64, py - 64, z - 40, px + 64, py + 64, z + 88 }
        elseif cls == 'info_vip_start' and e.origin then s.vipstart[#s.vipstart + 1] = { px, py, z - 36, yaw(e) }
        elseif cls == 'env_sound' then s.rooms[#s.rooms + 1] = { r1(px), r1(py), r1(z), int(num(e, 'radius')), int(num(e, 'roomtype')) }
        elseif cls == 'ambient_generic' then s.ambients[#s.ambients + 1] = ambientRow(b, e)
        elseif i and cls == 'func_hostage_rescue' then s.rescue[#s.rescue + 1] = { box(b, i) }
        elseif i and cls == 'func_vip_safetyzone' then s.vipzone[#s.vipzone + 1] = { box(b, i) }
        elseif i and cls == 'func_escapezone' then s.escapezone[#s.escapezone + 1] = { box(b, i) }
        elseif i and cls == 'func_buyzone' then
            s.buyzones[#s.buyzones + 1] = { ({ [1] = 0, [2] = 1 })[num(e, 'team')] or -1, round6(box(b, i)) }
        end
    end
    for _, p in ipairs(points) do s.rescue[#s.rescue + 1] = p end
    s.sites = siteRows(b, areas)
    s.nav, s.navplace = navRows(b, areas)
    s.ladders, s.doors, s.breakables = ladderRows(b, s.nav), doorRows(b), breakableRows(b)
    s.movers, s.paths = moverRows(b)
    for _, d in ipairs(b.doors) do if has(d[2].targetname) then doors[d[2].targetname] = true end end
    s.usables, s.sprites = usableRows(b, doors), spriteRows(b)
    s.clear, s.logic = clearRows(b, s.sprites), logicRows(b, doors, s.paths)
    local w, h = world[4] + b.ox, b.oy - world[2]
    s.areas = areas
    s.meta = { { w, h, 230 / max(w, h) } }
    local mode = s.sites[1] and 'bomb' or (s.hostages[1] or s.rescue[1]) and 'hostage' or s.vipstart[1] and 'vip' or s.escapezone[1] and 'escape'
        or (proper or s.buyzones[1]) and 'elim' or 'sandbox'
    s.mode = kept(own, 'mode') or { { mode } }
    s.gamemode, s.weapons = kept(own, 'gamemode') or mode == 'sandbox' and { { 'sandbox' } } or nil, kept(own, 'weapons')
    return s
end

local last, lastMap
function RAW.world(map)                                     -- nil: there is no such map
    if lastMap ~= map then
        last, lastMap = nil, map
        if RAW.on then
            local ok, s = pcall(make, map)
            if ok then last = s else debugPrint('original files: no world of ' .. map .. ' (' .. tostring(s) .. ')') end
        end
    end
    return last
end
function M.drop() last, lastMap = nil, nil end
local function there(map) return RAW.find('maps/' .. map .. '.bsp') ~= nil end

-- ===== the radar (images/maps/<map>/radar.png and radar_hi.png): the overview of the game, or else the floor of the map =========
local function overview(map, b, k)                          -- the commands that draw overviews/<map>.bmp at k pixels per unit
    local info, path = RAW.find('overviews/' .. map .. '.txt'), RAW.find('overviews/' .. map .. '.bmp')
    if not info or not path then return end
    info = RAW.read(info)
    local zoom, ox, oy = tonumber(match(info, '%f[%a]ZOOM%s+(%S+)')), match(info, '%f[%a]ORIGIN%s+(%S+)%s+(%S+)')
    ox, oy = tonumber(ox), tonumber(oy)
    local d = RAW.read(path, 0, 54)
    local at, w, h = i32(d, 10), i32(d, 18), i32(d, 22)
    if not (zoom and zoom > 0 and ox and oy and sub(d, 1, 2) == 'BM' and u16(d, 28) == 8 and i32(d, 30) == 0 and w > 0 and w % 4 == 0 and h > 0 and at >= 1078) then return end
    local colours, pal = {}, RAW.read(path, at - 1024, 1024)
    for i = 0, 1023, 4 do
        local blue, green, red = u8(pal, i), u8(pal, i + 1), u8(pal, i + 2)
        colours[i + 1], colours[i + 2], colours[i + 3], colours[i + 4] = red, green, blue, green == 255 and red == 0 and blue == 0 and 0 or 255      -- (pure green: nothing there)
    end
    -- 8192 / zoom units fit across it. Its rows go from the bottom up. The top is the north (+y) with ROTATED 1, else the east (+x)
    local u = 8192 / zoom / w
    local s, x, y = k * u, k * (b.ox + ox), k * (b.oy - oy)
    local m = match(info, '%f[%a]ROTATED%s+1') and { s, 0, 0, -s, x - s * w / 2, y + s * h / 2 } or { 0, s, s, 0, x - s * h / 2, y - s * w / 2 }
    return { { 'indexed', 'map', path, at, w, h, RAW.encode(colours, 1024) }, { 'draw', 'map', unpack(m) } }
end
local function floorCells(b)                                -- no nav: the highest floor in every 32 x 32 units, seen from above; runs of one height are one row
    local CELL, top, budget = 32, {}, 2e6
    local m = b.models[0]
    for f = m[15], m[15] + m[16] - 1 do
        local face = b.faces[f]
        local name, nz = b.textures[b.texinfo[face[5]][9]].name, b.planes[face[1]][3] * (face[2] ~= 0 and -1 or 1)
        local word = match(name, '^%a*')
        if nz >= 0.7 and not UNSEEN[word] and sub(name, 1, 1) ~= '{' and sub(name, 1, 12) ~= 'black_hidden' then
            local p = b.points(b, face)
            local x0, y0, x1, y1, cx, cy, z = huge, huge, -huge, -huge, 0, 0, 0
            for _, v in ipairs(p) do
                x0, y0, x1, y1 = min(x0, v[1]), min(y0, v[2]), max(x1, v[1]), max(y1, v[2])
                cx, cy, z = cx + v[1] / #p, cy + v[2] / #p, z + v[3] / #p
            end
            if #p >= 3 and contents(b, 0, cx, cy, z + 20) == -1 and contents(b, 0, cx, cy, z + 56) == -1 then        -- (else no headroom)
                local gx0, gx1, gy0, gy1 = floor((x0 - m[1]) / CELL), floor((x1 - m[1]) / CELL), floor((y0 - m[2]) / CELL), floor((y1 - m[2]) / CELL)
                local area, hit = 0, false
                for i, v in ipairs(p) do local w = p[i % #p + 1] area = area + v[1] * w[2] - w[1] * v[2] end
                local side = area > 0 and 1 or -1
                budget = budget - (gx1 - gx0 + 1) * (gy1 - gy0 + 1)
                if not (budget > 0) then error('too much floor', 0) end
                local function mark(gx, gy)
                    local row = top[gy] or {}
                    top[gy], row[gx], hit = row, max(row[gx] or -huge, z), true
                end
                for gy = gy0, gy1 do
                    local y = m[2] + (gy + 0.5) * CELL
                    for gx = gx0, gx1 do
                        local x, within = m[1] + (gx + 0.5) * CELL, true
                        for i, v in ipairs(p) do
                            local w = p[i % #p + 1]
                            if ((w[1] - v[1]) * (y - v[2]) - (w[2] - v[2]) * (x - v[1])) * side < 0 then within = false break end
                        end
                        if within then mark(gx, gy) end
                    end
                end
                if not hit then mark(floor((gx0 + gx1) / 2), floor((gy0 + gy1) / 2)) end         -- (thinner than a cell)
            end
        end
    end
    local out = {}
    for gy, row in pairs(top) do
        local run
        for gx = 0, floor((m[4] - m[1]) / CELL) do
            local z = row[gx] and whole(row[gx] / 16) * 16
            if z and run and run.z0 == z and run.gx == gx - 1 then run.x1, run.gx = run.x1 + CELL, gx
            elseif z then
                run = { x0 = m[1] + gx * CELL, y0 = m[2] + gy * CELL, x1 = m[1] + (gx + 1) * CELL, y1 = m[2] + (gy + 1) * CELL, z0 = z, gx = gx }
                out[#out + 1] = run
            end
        end
    end
    return out
end
RAW.image[#RAW.image + 1] = { '^maps/([^/]+)/radar(_?h?i?)$', has = function(map, big)
    return (big == '' or big == '_hi') and there(map)
end, make = function(map, big)
    local s, b = RAW.world(map), B.open(map)
    if not s then return end
    local w, h, scale = unpack(s.meta[1])
    local seen = overview(map, b, scale * (big == '' and 1 or 4))
    if seen then
        local f = big == '' and 1 or 4
        return RAW.picture('maps/' .. map .. '/radar' .. big, floor(w * scale + 0.5) * f, floor(h * scale + 0.5) * f, seen)
    end
    if not s.areas[1] then s.areas, s.cells = floorCells(b), true end
    local k, zs, list = scale * (big == '' and 1 or 4), {}, {}
    for i, a in ipairs(s.areas) do list[i], zs[i] = a, a.z0 end
    table.sort(zs)
    table.sort(list, function(p, q) return p.z0 < q.z0 end)
    local edge = s.cells and floor(#zs / 20) or 0           -- (the highest and lowest cells are roofs and pits)
    local low, high = zs[1 + edge] or 0, zs[#zs - edge] or 0
    local cmd = { { 'clear', '0xa0061e06' } }
    for i, a in ipairs(list) do                             -- darker is lower
        local t = max(0, min(1, (a.z0 - low) / max(high - low, 1)))
        local x0, y0, x1, y1 = whole((a.x0 + b.ox) * k), whole((b.oy - a.y1) * k), whole((a.x1 + b.ox) * k), whole((b.oy - a.y0) * k)
        local side = floor(30 + 60 * t)
        cmd[i + 1] = { 'rect', x0, y0, max(1, x1 - x0), max(1, y1 - y0), string.format('0xe1%02x%02x%02x', side, floor(90 + 120 * t), side) }
    end
    local f = big == '' and 1 or 4
    return RAW.picture('maps/' .. map .. '/radar' .. big, floor(w * scale + 0.5) * f, floor(h * scale + 0.5) * f, cmd)
end }

-- ===== materials.txt: the faces that are not concrete =========================================================================
local WORDS = { { 'V', 'duct vent' }, { 'G', 'grate grill flrgrt' }, { 'Y', 'glass window' }, { 'P', 'comp monitor' }, { 'N', 'snow' },
    { 'M', 'metal steel iron galv pipe fence chain ladder rail truck tank barrel locker' }, { 'W', 'wood plank crate crt door_w' }, { 'T', 'tile lino' },
    { 'D', 'dirt mud gravel grass' } }
local function guess(name)                                  -- without sound/materials.txt: what the texture is called
    for _, w in ipairs(WORDS) do for word in string.gmatch(w[2], '%S+') do if string.find(name, word, 1, true) then return w[1] end end end
end
local function letters()                                    -- texture (its first 12 characters) -> letter, of the game's sound/materials.txt
    local path, t = RAW.find('sound/materials.txt'), {}
    if not path then return setmetatable(t, { __index = function(_, name) return guess(name) end }) end
    for line in string.gmatch(RAW.read(path), '[^\r\n]+') do
        local letter, name = match(gsub(line, '//.*', ''), '^%s*(%a)%s+(%S+)')
        name = name and sub(lower(name), 1, 12)
        if name and not t[name] then t[name] = string.upper(letter) end
    end
    return t
end
-- Source: the $surfaceprop of a material -> the letter of the game's materials (what a step sounds like)
local SURFACE = { metal = 'M', metal_box = 'M', metalpanel = 'M', solidmetal = 'M', chainlink = 'M', canister = 'M', metalgrate = 'G', grate = 'G', metalvent = 'V', duct = 'V',
    dirt = 'D', gravel = 'D', sand = 'D', grass = 'D', mud = 'D', rock = 'D', wood = 'W', wood_crate = 'W', wood_box = 'W', wood_plank = 'W', wood_solid = 'W', wood_furniture = 'W',
    tile = 'T', ceiling_tile = 'T', glass = 'Y', glassbottle = 'Y', computer = 'P', snow = 'N', flesh = 'F', slime = 'S', water = 'S' }
local function surfaceLetter(b, src)
    if not b.source or not src then return end
    local ok, prop = pcall(function() local S = RAW.module('source') S.pak(b) local m = S.material(src) return m and m.surfaceprop end)
    return ok and prop and SURFACE[string.lower(prop)] or nil
end
RAW.text[#RAW.text + 1] = { '^maps/([^/]+)/materials%.txt$', has = there, make = function(map)
    local b, list = B.open(map), letters()
    local world = b.models[0]
    local mats, rows, seen = {}, {}, {}
    for i, t in pairs(b.textures) do
        local n = t.name
        if not UNSEEN[n] and sub(n, 1, 1) ~= '!' then
            n = gsub(gsub(n, '^[-+].', ''), '^[{!~ ]', '')
            local letter = surfaceLetter(b, t.src) or list[sub(n, 1, 12)]
            mats[i] = letter and string.find('MDVGTSWPYFN', letter, 1, true) and letter or nil
        end
    end
    if not b.doors then sort(b) end
    local own, models = {}, { 0 }
    for _, l in ipairs({ b.doors, b.moving }) do for _, r in ipairs(l) do own[r[3]] = r[1] end end
    for _, e in ipairs(b.entities) do local i = SOLID[e.classname] and brush(b, e) if i then models[#models + 1] = i end end
    for _, i in ipairs(models) do
        local m, id = b.models[i], own[i]
        local ox, oy = id and 0 or 64 - world[1], id and 0 or world[5] + 64
        for f = m[15], m[15] + m[16] - 1 do
            local face = b.faces[f]
            local mat = mats[b.texinfo[face[5]][9]]
            if mat then
                local p, n = {}, 0
                local x0, y0, z0, x1, y1, z1 = huge, huge, huge, -huge, -huge, -huge
                local pts = b.points(b, face)
                local last = pts[#pts]
                local lx, ly, lz = whole(last[1] + ox), whole(oy - last[2]), whole(last[3])
                for k = 1, #pts do
                    local x, y, z = whole(pts[k][1] + ox), whole(oy - pts[k][2]), whole(pts[k][3])
                    if x ~= lx or y ~= ly or z ~= lz then
                        p[n + 1], p[n + 2], p[n + 3] = x, y, z
                        n = n + 3
                        x0, y0, z0, x1, y1, z1 = min(x0, x), min(y0, y), min(z0, z), max(x1, x), max(y1, y), max(z1, z)
                    end
                    lx, ly, lz = x, y, z
                end
                local flat = (x0 == x1 and 1 or 0) + (y0 == y1 and 1 or 0) + (z0 == z1 and 1 or 0)
                if n >= 9 and flat < 2 then                 -- (else thinner than a unit)
                    if flat == 1 and n == 12 then           -- a box along the axes is only its two corners
                        local corner, different = true, true
                        for k = 1, 12, 3 do
                            corner = corner and (p[k] == x0 or p[k] == x1) and (p[k + 1] == y0 or p[k + 1] == y1) and (p[k + 2] == z0 or p[k + 2] == z1)
                            for q = k + 3, 12, 3 do different = different and (p[k] ~= p[q] or p[k + 1] ~= p[q + 1] or p[k + 2] ~= p[q + 2]) end
                        end
                        if corner and different then p = { x0, y0, z0, x1, y1, z1 } end
                    end
                    local row = mat .. (id or '') .. ' ' .. table.concat(p, ' ')
                    if not seen[row] then seen[row] = true rows[#rows + 1] = row end
                end
            end
        end
    end
    table.sort(rows)
    return table.concat(rows, '\n') .. '\n'
end }
return M
