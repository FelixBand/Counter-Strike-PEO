-- (engine/raw) The pictures of the sprites (.spr), of decals.wad, the empty shells, the scope and the HUD of 1.6.
-- Drawn here, because the game lights walls with them and has no picture for it: the round glows, the sparks and the speck of `effects`.
-- images/hud_source.png (dev-tools/hud_source.py) is the look of Counter-Strike: Source, the other half of the HUD sheet.
local i32, i16, byte, floor, max, min = RAW.i32, RAW.i16, string.byte, math.floor, math.max, math.min
local M, FX = {}, 'cstrike/generated/fx/'

-- ===== the files ============================================================================================================
local opened = {}
function M.drop() opened = {} end
local function own(file)                                    -- what valve has under this name is the one of Half-Life: another picture
    local path = RAW.find(file)
    local low = path and string.lower(path)
    return path and (string.find(low, '/cstrike/', 1, true) or string.find(low, '/cstrike_hd/', 1, true)) and path
end
local function find(name)
    local path = RAW.find('sprites/' .. name .. '.spr')
    if path then return path end
    for dir in pairs(RAW.list('sprites')) do                -- (a map can keep its own in a folder: the name in BSP.sprites has lost it)
        path = not string.find(dir, '.', 1, true) and RAW.find('sprites/' .. dir .. '/' .. name .. '.spr')
        if path then return path end
    end
end
local function open(name)                                   -- { path, format, type, colours = { r, g, b, ... } from 0, frames = { { at, w, h }, ... } } or nil
    if opened[name] ~= nil then return opened[name] or nil end
    local path = find(name)
    opened[name] = false
    if not path then return end
    local d = RAW.read(path, 0, 44)
    if string.sub(d, 1, 4) ~= 'IDSP' or i32(d, 4) ~= 2 then error(path .. ' is not a version 2 sprite', 0) end
    local s, n, count = { path = path, type = i32(d, 8), format = i32(d, 12), colours = {}, frames = {} }, i32(d, 28), i16(d, 42 - 2)
    if n < 1 or n > 1000 or count < 1 or count > 256 then error(path .. ' is broken', 0) end
    d = RAW.read(path, 42, count * 3)
    for i = 1, count * 3 do s.colours[i - 1] = byte(d, i) end
    s.count = count
    local at = 42 + count * 3
    local function frame(h)                                 -- h: its place and size
        local w, tall = i32(h, #h - 8), i32(h, #h - 4)
        if w < 1 or tall < 1 or w > 2046 or tall > 2046 or #s.frames >= 1000 then error(path .. ' is broken', 0) end
        s.frames[#s.frames + 1] = { path = path, at = at, w = w, h = tall }
        at = at + w * tall
    end
    while #s.frames < n do
        d = RAW.read(path, at, 20)
        if i32(d, 0) == 0 then at = at + 20 frame(d)
        else                                                -- a group: a number of frames, their times, the frames
            local many = i32(d, 4)
            if many < 1 or many > 1000 then error(path .. ' is broken', 0) end
            at = at + 8 + 4 * many
            for _ = 1, many do d = RAW.read(path, at, 16) at = at + 16 frame(d) end
        end
    end
    opened[name] = s
    return s
end

-- 256 x r g b a for the game. how(r, g, b, a) may change a colour, which comes as the format of the sprite says
local ADDITIVE, INDEXALPHA, ALPHATEST = 1, 2, 3
local function palette(s, how)
    local t, c, last = {}, s.colours, (s.count - 1) * 3
    for i = 0, 255 do
        local k = s.format == INDEXALPHA and last or min(i * 3, last)
        local r, g, b, a = c[k], c[k + 1], c[k + 2], 255
        if s.format == INDEXALPHA then a = i elseif s.format == ADDITIVE then a = max(r, g, b) elseif s.format == ALPHATEST and i == 255 then a = 0 end
        if how then r, g, b, a = how(r, g, b, a) end
        t[i * 4 + 1], t[i * 4 + 2], t[i * 4 + 3], t[i * 4 + 4] = floor(r), floor(g), floor(b), floor(a)
    end
    return RAW.encode(t, 1024)
end
local function white(_, _, _, a) return 255, 255, 255, a end

-- the pieces of a picture: { w, h, slot, x, y (its place in the slot), turn (see below) }
-- load: the frames { path, at, w, h } of one file -> their pieces. A picture for each of them is slow (a millisecond), so the part of the file from
-- the first to the last goes in as one tall picture, the bytes between them too. A frame then starts somewhere in a row, and goes on in the next.
local function load(cmds, frames, colours)
    local out, order, first, last = {}, {}, 1, nil
    for i in ipairs(frames) do order[i] = i end
    table.sort(order, function(a, b) a, b = frames[a], frames[b] if a.w ~= b.w then return a.w < b.w end return a.at < b.at end)
    for i, at in ipairs(order) do
        local f, n, start = frames[at], frames[order[i + 1]], frames[order[first]]
        last = max(last or 0, f.at + f.w * f.h)
        if not n or n.w ~= f.w or n.at - last > 8192 or f.w > start.at then
            local w, slot = f.w, 's' .. #cmds
            local from = start.at - (start.at - last) % w   -- it ends where the last frame does: the file may end there too
            cmds[#cmds + 1] = { 'indexed', slot, f.path, from, w, (last - from) / w, colours }
            for k = first, i do
                local g = frames[order[k]]
                out[order[k]] = { w = w, h = g.h, slot = slot, x = (g.at - from) % w, y = floor((g.at - from) / w), turn = w }
            end
            first, last = i + 1, nil
        end
    end
    return out
end
local function put(cmds, p, x, y, sx, sy, w, h)             -- a piece, or a part of it, to x, y
    local fx, fy = p.x + (sx or 0), p.y + (sy or 0)
    w, h = w or p.w, h or p.h
    if p.turn and fx >= p.turn then fx, fy = fx - p.turn, fy + 1 end
    local left = p.turn and min(w, p.turn - fx) or w
    cmds[#cmds + 1] = { 'copy', p.slot, x, y, fx, fy, left, h }
    if left < w then cmds[#cmds + 1] = { 'copy', p.slot, x + left, y, 0, fy + 1, w - left, h } end
end
local function bordered(cmds, p, x, y)                      -- with a border of its own outer pixels: no seams
    for _, a in ipairs({ { 0, 0, 1 }, { 1, 0, p.w }, { p.w + 1, p.w - 1, 1 } }) do
        for _, b in ipairs({ { 0, 0, 1 }, { 1, 0, p.h }, { p.h + 1, p.h - 1, 1 } }) do put(cmds, p, x + a[1], y + b[1], a[2], b[2], a[3], b[3]) end
    end
end
local function power(n) local p = 1 while p < n do p = p * 2 end return p end

-- ===== sprites.png and map_sprites.png ======================================================================================
local function atlas(name, names, opaque)                   -- a sprite that is not there is left out
    local items, cells, cmds = {}, {}, {}
    for _, n in ipairs(names) do
        local s = open(n)
        if s then
            local colours = palette(s, opaque and s.format == ADDITIVE and function(r, g, b) return r, g, b, 255 end)
            local item = { name = n, mode = s.format == ADDITIVE and 1 or 0, type = s.type, frames = load(cmds, s.frames, colours) }
            items[#items + 1] = item
            for i, p in ipairs(item.frames) do cells[#cells + 1] = { p.h, p.w, #items, i, p } end
        end
    end
    if #items == 0 then error('no sprites', 0) end
    table.sort(cells, function(a, b)                        -- shelves, the tallest first
        for k = 1, 4 do if a[k] ~= b[k] then return a[k] > b[k] end end
        return false
    end)
    local side, tall = 128, nil
    repeat
        side = side * 2
        if side > 2048 then error('the sprites do not fit', 0) end
        local x, y, row = 0, 0, 0
        for _, c in ipairs(cells) do
            local h, w, p = c[1] + 2, c[2] + 2, c[5]
            if x + w > side then x, y, row = 0, y + row, 0 end
            p.ax, p.ay = x, y
            x, row = x + w, max(row, h)
        end
        tall = y + row
        for _, c in ipairs(cells) do if c[2] + 2 > side then tall = side + 1 end end
    until tall <= side
    tall = power(tall)
    local lines = { side .. ' ' .. tall .. ' ' .. #items }
    for _, item in ipairs(items) do
        lines[#lines + 1] = item.name .. ' ' .. item.mode .. ' ' .. #item.frames .. ' ' .. item.frames[1].w .. ' ' .. item.frames[1].h .. ' ' .. item.type
        for _, p in ipairs(item.frames) do
            local x, y = p.ax, p.ay
            lines[#lines + 1] = x + 1 .. ' ' .. y + 1 .. ' ' .. p.w .. ' ' .. p.h
            bordered(cmds, p, x, y)
        end
    end
    RAW.picture(FX .. name, side, tall, cmds)
    return table.concat(lines, '\n') .. '\n'
end
local SPRITES = { 'zerogxplode', 'fexplo', 'steam1', 'glow01', 'gas_puff_01', 'black_smoke1', 'black_smoke2', 'black_smoke3' }
local function onMap()                                      -- the sprites of this map
    local names, seen = {}, {}
    for _, r in ipairs(BSP and BSP.sprites or {}) do
        if not seen[r[4]] then seen[r[4]] = true names[#names + 1] = r[4] end
    end
    table.sort(names)
    return names
end

-- ===== effects.png ==========================================================================================================
local SHELLS = { { 'pistol', 'pshell' }, { 'rifle', 'rshell' }, { 'big', 'rshell_big' }, { 'shotgun', 'shotgunshell' } }
local DECALS = ' shot1 shot2 shot3 shot4 shot5 break1 break2 break3 bproof1 blood1 blood2 blood3 blood4 blood5 blood6 scorch1 scorch2 smscorch1 smscorch2 '
local PUFFS = { { 'stone', 'wall_puff1', 0.30, 232, 230, 224 }, { 'wood', 'wall_puff3', 0.42, 214, 160, 100 }, { 'dust', 'wall_puff2', 0.20, 216, 212, 204 } }

-- weights of Pillow's BILINEAR for n pixels made into 36: for each of them the first pixel and the shares
local known = {}
local function shares(n)
    if known[n] then return known[n] end
    local out, scale = {}, n / 36
    local support = max(scale, 1)
    for i = 0, 35 do
        local mid = (i + 0.5) * scale
        local from, to, t, sum = max(floor(mid - support + 0.5), 0), min(floor(mid + support + 0.5), n), {}, 0
        for x = from, to - 1 do
            local v = max(1 - math.abs((x - mid + 0.5) / support), 0)
            t[#t + 1], sum = v, sum + v
        end
        for k = 1, #t do t[k] = floor(t[k] / sum * 4194304 + 0.5) end
        out[i] = { from, t }
    end
    known[n] = out
    return out
end
local function shrink(f, alpha)                             -- the opacity of a frame at 36 x 36, from 0; alpha: index -> opacity
    local d, across, down, rows, out = RAW.read(f.path, f.at, f.w * f.h), shares(f.w), shares(f.h), {}, {}
    for y = 0, f.h - 1 do
        for i = 0, 35 do
            local sum, at, t = 2097152, y * f.w + across[i][1], across[i][2]
            for k = 1, #t do sum = sum + alpha[byte(d, at + k)] * t[k] end
            rows[y * 36 + i] = min(255, floor(sum / 4194304))
        end
    end
    for j = 0, 35 do
        local from, t = down[j][1], down[j][2]
        for i = 0, 35 do
            local sum = 2097152
            for k = 1, #t do sum = sum + rows[(from + k - 1) * 36 + i] * t[k] end
            out[j * 36 + i] = min(255, floor(sum / 4194304))
        end
    end
    return out
end

-- 24 glows of 32 x 32 (a dynamic light loses brightness in a straight line; it fades by taking another tile), four sparks (a streak that cools
-- down) of 32 x 8 on top of each other, the speck of 4 x 4 and an empty tile under it
local GLOWS = { { 'white', 255, 255, 255 }, { 'muzzle', 255, 214, 150 }, { 'fire', 255, 176, 70 } }
local SPARKS = { { 255, 250, 214 }, { 255, 224, 130 }, { 255, 170, 60 }, { 190, 88, 24 } }
local function drawn(cmds, tile)
    local t, n = {}, 0
    local function pixel(r, g, b, a) t[n + 1], t[n + 2], t[n + 3], t[n + 4] = floor(r), floor(g), floor(b), floor(a) n = n + 4 end
    for y = 0, 31 do
        for _, c in ipairs(GLOWS) do
            for k = 1, 8 do
                for x = 0, 31 do
                    local dx, dy = (x + 0.5) / 16 - 1, (y + 0.5) / 16 - 1
                    local v = max(1 - math.sqrt(dx * dx + dy * dy), 0) * k / 8
                    pixel(c[2] * v, c[3] * v, c[4] * v, 255)
                end
            end
        end
        local c, across = SPARKS[floor(y / 8) + 1], math.abs((y % 8 + 0.5) / 4 - 1)
        for x = 0, 31 do
            local along = (x + 0.5) / 32
            pixel(c[1], c[2], c[3], 255 * min(max(1.25 - across * (1.4 + 2 * (1 - along)), 0), 1) * min(along * 1.6, 1))
        end
        for _ = 1, 4 do pixel(60, 56, 50, y < 4 and 200 or 0) end
    end
    cmds[#cmds + 1] = { 'pixels', 'drawn', 804, 32, 4, RAW.encode(t, n) }
    for i, c in ipairs(GLOWS) do
        for k = 1, 8 do tile(c[1] .. k, { slot = 'drawn', x = (i * 8 + k - 9) * 32, y = 0, w = 32, h = 32 }) end
    end
    for k = 1, 4 do tile('spark' .. k, { slot = 'drawn', x = 768, y = k * 8 - 8, w = 32, h = 8 }) end
    tile('speck', { slot = 'drawn', x = 800, y = 0, w = 4, h = 4 })
end

local function effects()
    local cmds, order, tiles = {}, {}, {}
    local function tile(name, p)
        if tiles[name] == nil then order[#order + 1] = name end
        tiles[name] = p
    end
    local function need(name, count)                        -- what the files do not have is not seen
        for i = 1, count or 1 do
            local n = count and name .. i or name
            if not tiles[n] then tile(n, { slot = 'drawn', x = 800, y = 8, w = 4, h = 4 }) end
        end
    end
    drawn(cmds, tile)
    local wad = own('decals.wad')
    if wad then                                             -- a decal has one colour, the last of its palette; the index of a pixel is how opaque it is
        local d = RAW.read(wad, 0, 12)
        local count, found, colour = i32(d, 4), {}, {}
        if string.sub(d, 1, 4) ~= 'WAD3' or count < 0 or count > 20000 then error(wad .. ' is not a WAD3 file', 0) end
        local list = RAW.read(wad, i32(d, 8), count * 32)
        for i = 0, count - 1 do
            local name = string.gsub(string.lower(RAW.str(list, i * 32 + 16, 16)), '^{+', '')
            if string.find(DECALS, ' ' .. name .. ' ', 1, true) then
                local at = i32(list, i * 32)
                local t = RAW.read(wad, at + 16, 12)
                local w, h = i32(t, 0), i32(t, 4)
                if w < 1 or h < 1 or w > 510 or h > 512 then error(wad .. ': ' .. name .. ' is broken', 0) end
                local r, g, b = byte(RAW.read(wad, at + 42 + w * h * 85 / 64 + 765, 3), 1, 3)
                local key = r * 65536 + g * 256 + b
                if not found[key] then found[key], colour[#colour + 1] = {}, { key, r, g, b } end
                table.insert(found[key], { name = name, path = wad, at = at + i32(t, 8), w = w, h = h })
                tile(name, false)
            end
        end
        for _, c in ipairs(colour) do
            local ramp = palette({ format = INDEXALPHA, count = 1, colours = { [0] = c[2], c[3], c[4] } })
            for i, p in ipairs(load(cmds, found[c[1]], ramp)) do tile(found[c[1]][i].name, p) end
        end
    end
    for n in string.gmatch(DECALS, '%S+') do need(n) end
    local sheet, x = {}, 0                                  -- the puffs of a wall that is hit: smaller, of one colour each
    for _, p in ipairs(PUFFS) do
        local s = open(p[2])
        if s then
            local alpha = {}
            for i = 0, 255 do
                local k = min(i, s.count - 1) * 3
                alpha[i] = s.format == INDEXALPHA and i or s.format == ADDITIVE and max(s.colours[k], s.colours[k + 1], s.colours[k + 2])
                    or s.format == ALPHATEST and i == 255 and 0 or 255
            end
            for i = 1, #s.frames, 3 do
                sheet[#sheet + 1] = { shrink(s.frames[i], alpha), p }
                tile(p[1] .. (i + 2) / 3, { slot = 'puffs', x = x, y = 0, w = 36, h = 36 })
                x = x + 36
            end
        end
        need(p[1], 10)
    end
    if x > 0 then
        local t, n = {}, 0
        for y = 0, 35 do
            for _, one in ipairs(sheet) do
                local v, p = one[1], one[2]
                for k = 0, 35 do
                    t[n + 1], t[n + 2], t[n + 3], t[n + 4] = p[4], p[5], p[6], floor(v[y * 36 + k] * p[3] + 1e-6)
                    n = n + 4
                end
            end
        end
        cmds[#cmds + 1] = { 'pixels', 'puffs', x, 36, 4, RAW.encode(t, n) }
    end
    for _, b in ipairs({ { 'spray', 'bloodspray', 2, 5 }, { 'blot', 'blood', 3, 3 } }) do
        local s = open(b[2])
        if s then
            local colours = palette(s, function(r, g, bl, a)
                local lum = max(r, g, bl) / 255
                return lum * 150 + 26, lum * 8, lum * 6, a
            end)
            local frames = {}
            for i = 1, #s.frames, b[3] do frames[#frames + 1] = s.frames[i] end
            for i, p in ipairs(load(cmds, frames, colours)) do tile(b[1] .. i, p) end
        end
        need(b[1], b[4])
    end

    local shells = {}
    for _, name in ipairs(SHELLS) do
        local mdl = RAW.module('mdl')
        local m, corners = mdl.open('models/' .. name[2] .. '.mdl'), {}
        if m then
            local r = m:model(1, 0)
            local v, mid = mdl.skin(r, m:world(m:pose(m.seqs[1], 0))), {}
            for c = 0, 2 do                                 -- it tumbles around its middle
                local lo, hi = math.huge, -math.huge
                for i = c, r.n * 3 - 1, 3 do lo, hi = min(lo, v[i]), max(hi, v[i]) end
                mid[c] = (lo + hi) / 2
            end
            for _, mesh in ipairs(r.meshes) do
                local tex = m:texture(mesh.skinref)
                local skin = 'skin_' .. tex.name
                local c = RAW.read(m.path, tex.at + tex.w * tex.h, 768)
                local s = { count = 256, format = tex.flags % 128 >= 64 and ALPHATEST or 0, colours = {} }
                for i = 1, 768 do s.colours[i - 1] = byte(c, i) end
                tile(skin, load(cmds, { { path = m.path, at = tex.at, w = tex.w, h = tex.h } }, palette(s))[1])
                for i = 1, #mesh, 4 do
                    local k = mesh[i] * 3
                    corners[#corners + 1] = { skin, v[k] - mid[0], v[k + 2] - mid[2], v[k + 1] - mid[1], mesh[i + 2], mesh[i + 3] }
                end
            end
        end
        if #corners > 0 then shells[#shells + 1] = { name[1], corners } end
    end

    local place = {}
    for i, n in ipairs(order) do place[i] = { n, i, tiles[n] } end
    table.sort(place, function(a, b) if a[3].h ~= b[3].h then return a[3].h > b[3].h end return a[2] < b[2] end)
    local ax, ay, shelf, lines = 0, 0, 0, { '' }
    for _, e in ipairs(place) do
        local p = e[3]
        if p.w > 510 then error(e[1] .. ' is too wide', 0) end
        if ax + p.w + 2 > 512 then ax, ay, shelf = 0, ay + shelf + 2, 0 end
        p.ax, p.ay = ax, ay
        put(cmds, p, ax + 1, ay)                            -- its last column and row once more, so the filter never picks up the neighbour
        put(cmds, p, ax, ay + 1)
        put(cmds, p, ax, ay)
        if string.sub(e[1], 1, 5) ~= 'skin_' then lines[#lines + 1] = e[1] .. ' ' .. ax .. ' ' .. ay .. ' ' .. p.w .. ' ' .. p.h end
        ax, shelf = ax + p.w + 2, max(shelf, p.h)
    end
    local tall = power(ay + shelf)
    if tall > 2048 then error('the effects do not fit', 0) end
    lines[1] = '512 ' .. tall
    for _, s in ipairs(shells) do
        local t = {}
        for i, c in ipairs(s[2]) do
            local p = tiles[c[1]]
            t[i] = string.format('%.2f %.2f %.2f %.5f %.5f', c[2], c[3], c[4], (p.ax + c[5]) / 512, (p.ay + c[6]) / tall)
        end
        lines[#lines + 1] = 'shell ' .. s[1]
        lines[#lines + 1] = table.concat(t, ' ')
    end
    RAW.picture(FX .. 'effects', 512, tall, cmds)
    return table.concat(lines, '\n') .. '\n'
end

-- a text and its picture belong together: whichever is asked for first makes both
local function pair(name, has, make)
    RAW.text[#RAW.text + 1] = { '^models/fx/' .. name .. '%.txt$', has = has, make = make }
    RAW.image[#RAW.image + 1] = { '^' .. FX .. name .. '$', has = has, make = function() return RAW.get('text', 'models/fx/' .. name .. '.txt') and true end }
end
local function any(names) for _, n in ipairs(names) do if find(n) then return true end end end
pair('sprites', function() return any(SPRITES) end, function() return atlas('sprites', SPRITES) end)
pair('map_sprites', function() return any(onMap()) end, function() return atlas('map_sprites', onMap(), true) end)
pair('effects', function() return true end, effects)

-- ===== the pictures of the HUD ===============================================================================================
local function image(name, has, make) RAW.image[#RAW.image + 1] = { '^' .. FX .. name .. '$', has = has, make = make } end
image('muzzle', function() return own('sprites/muzzleflash2.spr') and own('sprites/muzzleflash3.spr') end, function()        -- cells of 72 x 72 with the flash in the middle
    local cmds = {}
    for row = 0, 1 do
        local s = open('muzzleflash' .. row + 2)
        local colours = palette(s, function(r, g, b)        -- additive: the brightness goes into the alpha, the colour stays full
            local k = s.format == INDEXALPHA and 1 or max(r, g, b, 1)
            return r * 255 / k, g * 255 / k, b * 255 / k, max(r, g, b)
        end)
        for col, p in ipairs(load(cmds, { s.frames[1], s.frames[2], s.frames[3] }, colours)) do
            if p.w > 72 or p.h > 72 then error('a muzzle flash of more than 72 pixels', 0) end
            put(cmds, p, col * 72 - 72 + floor((72 - p.w) / 2), row * 72 + floor((72 - p.h) / 2))
        end
    end
    return RAW.picture(FX .. 'muzzle', 216, 144, cmds)
end)
image('flashlight', function() return own('sprites/640hud7.spr') end, function()   -- flash_empty, flash_full, flash_beam of sprites/hud.txt; the game colours them
    local s = open('640hud7')
    local f = s.frames[1]
    if f.w < 192 or f.h < 57 then error('640hud7 is too small', 0) end
    return RAW.picture(FX .. 'flashlight', 80, 32, { { 'indexed', 's', f.path, f.at + 25 * f.w, f.w, 32, palette(s, white) },
        { 'copy', 's', 0, 0, 112, 0, 32, 32 }, { 'copy', 's', 32, 0, 160, 0, 32, 32 }, { 'copy', 's', 64, 0, 144, 0, 16, 32 } })
end)

local function rects(file)                                  -- hud.txt / weapon_*.txt: name -> { sprite, x, y, w, h }, the rows for 640
    local out, path = {}, RAW.find('sprites/' .. file .. '.txt')
    for line in string.gmatch(path and RAW.read(path) or '', '[^\r\n]+') do
        local n, res, s, x, y, w, h = string.match(line, '^%s*(%S+)%s+(%d+)%s+(%S+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)')
        if res == '640' then out[n] = { s, tonumber(x), tonumber(y), tonumber(w), tonumber(h) } end
    end
    return out
end
-- The sheet of the HUD: the look of Source, and under it the pictures of 1.6, white so that the game can tint them: the names of hud.txt,
-- d_<weapon> its death notice, w_ and s_<weapon> the weapon list (normal, picked), a_<weapon> its ammo, pain_0 .. 3 (front, right, back, left).
local HUD = 'cross dollar minus plus suit_full suithelmet_full stopwatch divider buyzone c4 defuser rescue escape vipsafety bombticking bombticking1 '
    .. 'bucket1 bucket2 bucket3 bucket4 bucket5 d_skull d_headshot'
local GUNS = 'usp ak47 m3 awp glock18 deagle mp5 m4a1 knife hegrenade flashbang smokegrenade p228 fiveseven elite xm1014 tmp mac10 ump45 p90 '
    .. 'galil famas sg552 aug scout sg550 g3sg1 m249 c4'
local OWN = 'images/hud_source'
local function sheet()
    local cmds, hud, want, sheets = { { 'file', 'own', 'hud_source' }, { 'copy', 'own', 0, 0 } }, rects('hud'), {}, {}
    local xml, tall = string.gsub(RAW.file(OWN .. '.xml'), '</TextureAtlas>%s*$', ''), 0
    for y, h in string.gmatch(xml, ' y="(%d+)" width="%d+" height="(%d+)"') do tall = max(tall, y + h + 1) end
    local function add(name, r)
        if not r then return end
        local key = r[1] .. ' ' .. (r[6] or 1)
        if sheets[key] == nil then
            local s = open(r[1])
            local f = s and s.frames[r[6] or 1]
            sheets[key] = f and load(cmds, { f }, palette(s, function(red, g, b) return 255, 255, 255, max(red, g, b) end))[1] or false
        end
        local p = sheets[key]
        local w, h = r[4] or p and p.w, r[5] or p and p.h
        if p and r[2] + w <= p.w and r[3] + h <= p.h then want[#want + 1] = { name, p, r[2], r[3], w, h } end
    end
    for i = 0, 9 do add('number_' .. i, hud['number_' .. i]) end
    for n in string.gmatch(HUD, '%S+') do add(n, hud[n]) end
    for gun in string.gmatch(GUNS, '%S+') do
        local t = rects('weapon_' .. (gun == 'mp5' and 'mp5navy' or gun))
        add('w_' .. gun, t.weapon)
        add('s_' .. gun, t.weapon_s)
        add('a_' .. gun, t.ammo)
        add('d_' .. gun, hud['d_' .. (({ mp5 = 'mp5navy', hegrenade = 'grenade' })[gun] or gun)])
    end
    for i = 0, 3 do add('pain_' .. i, { '640_pain', 0, 0, nil, nil, i + 1 }) end
    for i, name in ipairs({ 'dot', 'dot_up', 'dot_down' }) do want[#want + 1] = { name, i, 0, 0, 8, 8 } end     -- the marks of the radar: rectangles in 1.6 too

    table.sort(want, function(a, b) if a[6] ~= b[6] then return a[6] > b[6] end if a[5] ~= b[5] then return a[5] > b[5] end return a[1] < b[1] end)
    local lines, x, y, row, placed = { (xml) }, 0, tall, 0, {}
    for _, r in ipairs(want) do
        local name, p, w, h = r[1], r[2], r[5], r[6]
        local key = type(p) == 'table' and table.concat({ p.slot, p.x, p.y, r[3], r[4], w, h }, ' ') or name
        if not placed[key] then                             -- (guns with the same ammo share one)
            if x + w + 1 > 1024 then x, y, row = 0, y + row, 0 end
            placed[key] = { x, y }
            if type(p) == 'table' then put(cmds, p, x, y, r[3], r[4], w, h)
            elseif p == 1 then cmds[#cmds + 1] = { 'rect', x + 1, y + 1, 6, 6, '0xffffffff' }
            else
                cmds[#cmds + 1] = { 'rect', x, y + (p == 2 and 1 or 4), 8, 3, '0xffffffff' }
                cmds[#cmds + 1] = { 'rect', x + 3, y + (p == 2 and 4 or 0), 2, 4, '0xffffffff' }
            end
            x, row = x + w + 1, max(row, h + 1)
        end
        local at = placed[key]
        lines[#lines + 1] = string.format('<SubTexture name="%s" x="%d" y="%d" width="%d" height="%d"/>', name, at[1], at[2], w, h)
    end
    RAW.picture(FX .. 'hud', 1024, y + row, cmds)
    return table.concat(lines, '\n') .. '\n</TextureAtlas>\n'
end
RAW.text[#RAW.text + 1] = { '^images/' .. FX .. 'hud%.xml$', has = function() return true end, make = sheet }
image('hud', function() return true end, function() return RAW.get('text', 'images/' .. FX .. 'hud.xml') and true end)

-- the scope: four quarters of a circle of 256 x 256. The rows of a .tga go from the bottom up, so each quarter is the one of the other half
image('scope', function() return own('sprites/scope_arc.tga') end, function()
    local cmds = {}
    for _, q in ipairs({ { '_nw', 0, 256 }, { '_ne', 256, 256 }, { '_sw', 0, 0 }, { '', 256, 0 } }) do
        local path = own('sprites/scope_arc' .. q[1] .. '.tga')
        local d = path and RAW.read(path, 0, 18)
        if not d or byte(d, 3) ~= 2 or byte(d, 17) ~= 32 or i16(d, 12) ~= 256 or i16(d, 14) ~= 256 then error('scope_arc' .. q[1] .. '.tga is not the one of the game', 0) end
        cmds[#cmds + 1] = { 'raw', 'q' .. q[1], path, 18 + byte(d, 1), 256, 256 }
        cmds[#cmds + 1] = { 'copy', 'q' .. q[1], q[2], q[3] }
    end
    cmds[#cmds + 1] = { 'rect', 0, 256, 512, 1, '0xff000000' }
    cmds[#cmds + 1] = { 'rect', 256, 0, 1, 512, '0xff000000' }
    return RAW.picture(FX .. 'scope', 512, 512, cmds)
end)
return M
