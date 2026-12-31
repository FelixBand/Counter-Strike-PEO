-- (engine/raw) What is drawn of a map, out of its .bsp and the .wad files it names: its meshes, texture pages and lightmap page, and its sky.
--   * the meshes are handed over as tables (see w3Init in engine/bsp_world.lua): that many numbers as text take longer than all the rest;
--   * faces with holes in their texture (fences, plants) are cut along the repeats of the texture like the others, with a lightmap layer that only
--     touches the pixels they drew: kind 5.
local B = RAW.module('bsp')
local floor, ceil, max, min, abs, byte, char, sub, find, lower = math.floor, math.ceil, math.max, math.min, math.abs, string.byte, string.char, string.sub, string.find, string.lower
local i32 = RAW.i32
local INVISIBLE = { aaatrigger = true, clip = true, null = true, origin = true, hint = true, skip = true, bevel = true }
local DOORS = { func_door = true, func_door_rotating = true }
local DRAWN = { func_wall = true, func_breakable = true, func_door = true, func_door_rotating = true, func_button = true, func_pushable = true, func_illusionary = true, func_water = true }
local EXTRA = { func_rotating = true, func_tracktrain = true, func_pendulum = true, func_rot_button = true, func_conveyor = true }      -- drawn from a texture page of their own
local MOVERS = { func_pushable = 1, func_rotating = 2, func_tracktrain = 3 }
local BRK_BASE, PAD, SKY_COLOR = 1000, 2, 150 * 65536 + 176 * 256 + 205

local function even(x)                                      -- (round() of Python: a half goes to the even side)
    local r = floor(x + 0.5)
    return r - x == 0.5 and r % 2 == 1 and r - 1 or r
end
local function to6(x) return floor(x * 1000000 + 0.5) / 1000000 end
local function isWater(name) return byte(name) == 33 or sub(name, 1, 5) == 'water' or sub(name, 1, 5) == 'laser' end      -- the textures the engine draws as water
local function brush(b, e)                                  -- the number of an entity's brush model
    local m = tonumber(string.match(e.model or '', '^%*(%d+)$'))
    return m and m > 0 and b.models[m] and m or nil
end
local function conveyor(b, e) return e.classname == 'func_conveyor' and brush(b, e) and (tonumber(e.speed) or 0) ~= 0 end
local function whole(v, default) v = tonumber(v or default) return v and (v < 0 and ceil(v) or floor(v)) or default end

-- ===== the brush entities ===================================================================================================
local function seeThrough(b, mode)                          -- { model = alpha 0-254 } of rendermode 2 (texture: glass) or 5 (additive: light rays)
    local out = {}
    for _, e in ipairs(b.entities) do
        local m = brush(b, e)
        if m and (DRAWN[e.classname] or EXTRA[e.classname]) and e.classname ~= 'func_water' and tonumber(e.rendermode) == mode then
            local a = whole(e.renderamt, 255)
            if a < (mode == 5 and 256 or 255) then out[m] = max(0, a) end
        end
    end
    return out
end
local function waters(b)                                    -- { model = alpha 0-255 } of the func_water that are a volume (a negative skin), and their list
    local out, list = {}, {}
    for _, e in ipairs(b.entities) do
        local m = brush(b, e)
        if m and e.classname == 'func_water' and whole(e.skin, 0) < 0 then
            local mode = tonumber(e.rendermode)
            if not out[m] then list[#list + 1] = m end
            out[m] = (mode == 2 or mode == 5) and max(0, min(255, whole(e.renderamt, 255))) or 255
        end
    end
    return out, list
end
local function contents(b, model, x, y, z)                  -- of a point, walking the drawing tree of a model
    local at = b.models[model][10]
    for _ = 1, 4096 do                                      -- (a broken map can go round in circles)
        if at < 0 then return b.leafs[-1 - at] or -1 end
        local n = b.nodes[at]
        local p = n and b.planes[n[1]]
        if not p then return -1 end
        at = p[1] * x + p[2] * y + p[3] * z - p[4] >= 0 and n[2] or n[3]
    end
    return -1
end
local function stuck(b, e, m)                               -- a func_pushable that starts in a wall never moves (crate_stuck)
    local o = {}
    for v in string.gmatch(e.origin or '0 0 0', '%S+') do o[#o + 1] = tonumber(v) or 0 end
    local x, y, z = b.models[m][1] + (o[1] or 0) + 16, b.models[m][2] + (o[2] or 0) + 16, b.models[m][3] + (o[3] or 0) + 19
    local at = b.models[0][13]
    for _ = 1, 4096 do
        if at < 0 then return at == -2 end
        local n = b.clip[at]
        local p = n and b.planes[n[1]]
        if not p then return false end
        at = p[1] * x + p[2] * y + p[3] * z - p[4] >= 0 and n[2] or n[3]
    end
end
local function tags(b)                                      -- { model = mesh tag }: doors 1 .. n, then the brushes that move, breakables from BRK_BASE + 1
    local out, n, first, late, named = {}, 0, {}, {}, {}
    for _, e in ipairs(b.entities) do
        local m, flags = brush(b, e), whole(e.spawnflags, 0)
        if m and DOORS[e.classname] then n = n + 1 out[m] = n end
        if m and e.classname == 'func_breakable' and e.material ~= '7' then
            local t = flags % 2 == 1 and late or first
            t[#t + 1] = { m, e.targetname }
        end
    end
    for i, t in ipairs(first) do out[t[1]] = BRK_BASE + i end
    local k = #first
    for _, t in ipairs(late) do
        if t[2] and t[2] ~= '' then
            k = k + 1
            named[t[2]] = named[t[2]] or BRK_BASE + k
            out[t[1]] = named[t[2]]
        end
    end
    for _, e in ipairs(b.entities) do
        local m, kind, flags = brush(b, e), MOVERS[e.classname], whole(e.spawnflags, 0)
        if m and kind and not (kind == 2 and floor(flags / 4) % 4 ~= 0) and not (kind == 3 and floor(flags / 8) % 2 == 0) and not (kind == 1 and stuck(b, e, m)) then
            n = n + 1
            out[m] = n
        end
    end
    return out
end

-- ===== textures =============================================================================================================
-- { name, w, h, key, path, at (its pixels), pal (its palette): offsets in the file, cut = has holes }; the same picture is the same table
local function header(name, path, at, s, o)
    local w, h, m0, m3 = i32(s, o + 16), i32(s, o + 20), i32(s, o + 24), i32(s, o + 36)
    if w < 1 or h < 1 or w > 4096 or h > 4096 or m0 < 40 or m3 < 40 then error('the texture ' .. name .. ' is broken', 0) end
    return { name = name, w = w, h = h, path = path, at = at + m0, pal = at + m3 + floor(w / 8) * floor(h / 8) + 2 }
end
local function fromWad(path, want)                          -- the textures of a .wad whose names are keys of `want`; puts them there
    local s = RAW.read(path, 0, 12)
    if #s < 12 or sub(s, 1, 4) ~= 'WAD3' then return end
    local n, at = i32(s, 4), i32(s, 8)
    if n < 1 or n > 65536 then return end
    s = RAW.read(path, at, n * 32)
    for o = 0, #s - 32, 32 do
        if byte(s, o + 13) == 0x43 then
            local name = lower(RAW.str(s, o + 16, 16))
            if want[name] == false then
                local pos = i32(s, o)
                local ok, t = pcall(function() return header(name, path, pos, RAW.read(path, pos, 40), 0) end)
                if ok then want[name] = t end
            end
        end
    end
end
local function pixels(t)                                    -- its pixels and its palette, as strings (kept: few textures need them)
    if not t.px then
        t.px, t.colours = RAW.read(t.path, t.at, t.w * t.h), RAW.read(t.path, t.pal, 768)
        if #t.px < t.w * t.h or #t.colours < 768 then error('the texture ' .. t.name .. ' is cut off', 0) end
    end
    return t.px, t.colours
end
local function rgba(t)                                      -- the palette of a texture with holes, as csRawPic wants it: colour 255 is not there
    local _, pal = pixels(t)
    local p = {}
    for i = 0, 254 do p[i * 4 + 1], p[i * 4 + 2], p[i * 4 + 3] = byte(pal, i * 3 + 1, i * 3 + 3) p[i * 4 + 4] = 255 end
    for i = 1021, 1024 do p[i] = 0 end
    return RAW.encode(p, 1024)
end
local function flat(t)                                      -- a picture for a texture that is nowhere: a tinted checker, or plain light, black or white
    local name, sum = t.name, 0
    for i = 1, #name do sum = sum + byte(name, i) * (i + 2) end
    local a = { sum * 37 % 90 + 70, sum * 17 % 90 + 70, sum * 71 % 90 + 70 }
    local c = { floor(a[1] * 0.8), floor(a[2] * 0.8), floor(a[3] * 0.8) }
    if name == 'black' then a = { 0, 0, 0 } c = a elseif name == 'white' then a = { 235, 232, 215 } c = a
    elseif find(name, 'lgt', 1, true) or find(name, 'light', 1, true) then a = { 255, 236, 190 } c = a end
    a, c = string.rep(RAW.encode(a), 16), string.rep(RAW.encode(c), 16)
    local n, rows = ceil(t.w / 32), {}
    local one, two = sub(string.rep(a .. c, n), 1, t.w * 4), sub(string.rep(c .. a, n), 1, t.w * 4)
    for y = 0, t.h - 1 do rows[y + 1] = floor(y / 16) % 2 == 0 and one or two end
    return table.concat(rows)
end
local function black(t)                                     -- nothing in it gives light
    if t.black == nil then
        t.black = false
        if t.path then
            local px, pal = pixels(t)
            local used = {}
            for i = 1, #px do used[byte(px, i)] = true end
            t.black = true
            for i in pairs(used) do
                local r, g, b2 = byte(pal, i * 3 + 1, i * 3 + 3)
                if r + g + b2 > 0 and not (i == 255 and byte(t.name) == 123) then t.black = false end
            end
        end
    end
    return t.black
end
-- ----- a Source map: its materials have no picture here (VTF is not read yet): the .wad file textures that look most like them stand in
local FALLBACK = {                                          -- { words of the material name, patterns of the names in the .wad files }, the first rule that fits
    { 'glass window', { 'window', 'wnd', 'glass' } },
    { 'brick', { 'brick', 'brk' } },
    { 'dust sand desert adobe', { 'sand', 'dust' } },
    { 'concrete cement plaster stucco', { 'crete', 'concrete', 'cstrike_wr' } },
    { 'tile floor linoleum carpet', { 'tile', 'flr', 'carpet' } },
    { 'wood plywood crate plank board', { 'wood', 'crate', 'ply' } },
    { 'metal steel iron pipe vent duct tin rust', { 'metl', 'metal', 'mtl', 'duct', 'cstrike_me' } },
    { 'grass dirt ground gravel asphalt road mud snow', { 'grass', 'grss', 'dirt', 'grvl', 'gravel', 'asph', 'apht', 'road', 'mud', 'snow' } },
    { 'rock stone cliff cobble', { 'rk', 'rock', 'stone', 'cbbl' } },
    { 'ceiling', { 'ceil' } },
    { 'door', { 'door', 'dr1', 'dr2' } },
    { 'light lamp', { 'light', 'lgt' } },
    { 'sign poster', { 'sign' } },
    { 'cardboard box', { 'cardbox', 'bcrate' } },
    { 'wall', { 'crete', 'concrete', 'cstrike_wr' } },
}
local WATERS = { '!waterblue', '!watergreen', '!toxicgrn' }
local catalogue
local function wadNames()                                   -- { list of names, name -> { path, position } } of every texture in the .wad files
    if catalogue then return catalogue[1], catalogue[2] end
    local list, at = {}, {}
    local there, files = RAW.list(''), {}
    for name in pairs(there) do if sub(name, -4) == '.wad' then files[#files + 1] = name end end
    table.sort(files)
    for _, w in ipairs(files) do
        local ok = pcall(function()
            local s = RAW.read(there[w], 0, 12)
            if #s < 12 or sub(s, 1, 4) ~= 'WAD3' then return end
            local n, pos = i32(s, 4), i32(s, 8)
            if n < 1 or n > 65536 then return end
            s = RAW.read(there[w], pos, n * 32)
            for o = 0, #s - 32, 32 do
                if byte(s, o + 13) == 0x43 then
                    local name = lower(RAW.str(s, o + 16, 16))
                    if not at[name] then at[name] = { there[w], i32(s, o) } list[#list + 1] = name end
                end
            end
        end)
    end
    table.sort(list)
    catalogue = { list, at }
    return list, at
end
local function similar(mat)                                 -- the name of a .wad texture for a Source material, or nil
    local list, at = wadNames()
    if #list == 0 then return end
    local sum = 0
    for i = 1, #mat do sum = (sum * 31 + byte(mat, i)) % 1000003 end
    if sub(mat, 1, 1) == '!' or find(mat, 'water', 1, true) then return WATERS[sum % #WATERS + 1] end
    local words = {}
    for w in string.gmatch(mat, '%a+') do words[w] = true end
    local rule
    for _, r in ipairs(FALLBACK) do
        for w in string.gmatch(r[1], '%S+') do
            if find(mat, w, 1, true) then rule = r break end
        end
        if rule then break end
    end
    rule = rule or FALLBACK[#FALLBACK]
    local pick = {}
    for _, name in ipairs(list) do
        local c = byte(name)
        if c ~= 43 and c ~= 33 and c ~= 123 and c ~= 126 and c ~= 45 and name ~= 'sky' then
            for _, pat in ipairs(rule[2]) do
                if find(name, pat, 1, true) then pick[#pick + 1] = name break end
            end
        end
    end
    if #pick == 0 then return end
    return pick[sum % #pick + 1]
end
local function sourceTextures(b)                            -- the same two tables as textures(): the picture of a material is a .wad texture that looks like it
    local out, byName, list, said = {}, {}, b.textures, {}
    local _, at = wadNames()
    b.tscale = {}
    local real, Source = 0
    local haveSource = pcall(function() Source = RAW.module('source') Source.pak(b) end) and Source and Source.present()
    for k = 0, b.n.textures - 1 do
        local t = list[k]
        local found
        local mat = t.src and t.name ~= '!water' and haveSource and Source.material(t.src)
        if mat then
            found = { name = (mat.cut and '{' or '') .. t.name, w = mat.w, h = mat.h, rgba = mat.rgba, cut = mat.cut or false, glass = mat.glass, surfaceprop = mat.surfaceprop }
            real = real + 1
        elseif t.src then
            local name = similar(t.src)
            local w = name and at[name]
            if w then
                local ok, tex = pcall(function() return header(name, w[1], w[2], RAW.read(w[1], w[2], 40), 0) end)
                found = ok and tex or nil
            end
        end
        if found then
            out[k] = found
            b.tscale[k] = { found.w / max(1, t.w), found.h / max(1, t.h) }
        else
            local w, h = max(1, min(t.w, 1024)), max(1, min(t.h, 1024))
            out[k] = { name = t.name, w = w, h = h }
            if t.src then b.tscale[k] = { w / max(1, t.w), h / max(1, t.h) } end
        end
        byName[out[k].name] = byName[out[k].name] or out[k]
        if t.src then said[#said + 1] = t.src .. ' -> ' .. (found and (found.rgba and 'its own picture' or found.name) or 'a plain checker') end
    end
    debugPrint('original files: Source map ' .. b.name .. ': ' .. #said .. ' materials, ' .. real .. ' of them read from the VTF files, the others stand in from the .wad files: ' .. table.concat(said, '; ', 1, min(#said, 12)))
    return out, byName
end
local function textures(b)                                  -- texture number -> its table; the first one of a name
    if b.source then return sourceTextures(b) end
    local out, byName, want, left, gone = {}, {}, {}, 0, {}
    local list = b.textures
    for k = 0, b.n.textures - 1 do
        local t = list[k]
        if t.at then
            local ok, tex = pcall(header, t.name, b.path, t.at, b.d, t.at)
            out[k] = ok and tex or nil
        elseif not INVISIBLE[t.name] and t.name ~= 'sky' and t.name ~= '' and want[t.name] == nil then
            want[t.name] = false
            left = left + 1
        end
    end
    if left > 0 then                                        -- two .wad files can hold different pictures under one name: the last one the map names wins, as in the engine
        local wads, had = {}, {}
        for w in string.gmatch((b.entities[1] or {}).wad or '', '[^;]+') do
            w = lower(string.match(w, '([^\\/]*)%s*$'))
            if w ~= '' then table.insert(wads, 1, w) end
        end
        local other, there = {}, RAW.list('')               -- then the ones it does not name
        for name in pairs(there) do if sub(name, -4) == '.wad' then other[#other + 1] = name end end
        table.sort(other)
        for _, w in ipairs(other) do wads[#wads + 1] = w end
        for _, w in ipairs(wads) do
            if there[w] and not had[w] then
                had[w] = true
                pcall(fromWad, there[w], want)
                left = 0
                for _, t in pairs(want) do if not t then left = left + 1 end end
                if left == 0 then break end
            end
        end
    end
    for k = 0, b.n.textures - 1 do
        local t = list[k]
        out[k] = out[k] or want[t.name] or nil
        if not out[k] then
            out[k] = { name = t.name, w = max(1, min(t.w, 1024)), h = max(1, min(t.h, 1024)) }
            if not INVISIBLE[t.name] and t.name ~= 'sky' then gone[#gone + 1] = t.name end
        end
        if byte(t.name) == 123 and out[k].path and out[k].cut == nil then out[k].cut = find(pixels(out[k]), '\255', 1, true) ~= nil end
        byName[t.name] = byName[t.name] or out[k]
    end
    if gone[1] then debugPrint('a .wad file is missing: no picture for ' .. #gone .. ' textures (' .. table.concat(gone, ', ', 1, math.min(#gone, 8)) .. ')') end
    return out, byName
end

-- ===== pages ================================================================================================================
local function pack(sizes, side)                            -- shelf packer: { page, x, y } per size and the number of pages, nil if one is too big
    local order = {}
    for i, s in ipairs(sizes) do
        if s[1] > side or s[2] > side then return end
        order[i] = i
    end
    table.sort(order, function(i, j)
        local a, b = sizes[i], sizes[j]
        if a[2] ~= b[2] then return a[2] > b[2] end
        if a[1] ~= b[1] then return a[1] > b[1] end
        return i < j
    end)
    local out, page, x, y, shelf = {}, 0, 0, 0, 0
    for _, i in ipairs(order) do
        local w, h = sizes[i][1], sizes[i][2]
        if x + w > side then x, y, shelf = 0, y + shelf, 0 end
        if y + h > side then page, x, y, shelf = page + 1, 0, 0, 0 end
        out[i] = { page, x, y }
        x, shelf = x + w, max(shelf, h)
    end
    return out, page + 1
end
-- the page size that holds everything with the fewest pages and pixels: { side, places, pages, height of each page }
local function bestSide(sizes, choices, most)
    local best, cost
    for _, side in ipairs(choices) do
        local places, pages = pack(sizes, side)
        local c = places and pages * (side * side + 1000000)               -- a page is also a draw call
        if places and pages <= most and (not best or c < cost) then best, cost = { side, places, pages, {} }, c end
    end
    for p = 1, best and best[3] or 0 do
        local h = 0
        for i, at in ipairs(best[2]) do if at[1] == p - 1 then h = max(h, at[3] + sizes[i][2]) end end
        best[4][p] = min(best[1], ceil(h / 4) * 4)
    end
    return best
end
local SMALL = { 64, 128, 256, 512, 1024, 2048, 4096 }

-- one page: the commands for RAW.picture that draw it
local Page = {}
Page.__index = Page
local function newPage(w, h) return setmetatable({ w = w, h = h, c = {}, n = 0, slots = {} }, Page) end
function Page:slot(t)                                       -- the texture as a slot of this page
    if not self.slots[t] then
        self.n = self.n + 1
        self.slots[t] = 't' .. self.n
        self.c[#self.c + 1] = t.rgba and { 'pixelbytes', self.slots[t], t.w, t.h, 4, t.rgba } or t.path and { 'indexed', self.slots[t], t.path, t.at, t.w, t.h, t.cut and rgba(t) or t.pal } or { 'pixels', self.slots[t], t.w, t.h, 3, flat(t) }
    end
    return self.slots[t]
end
function Page:whole(t, x, y)
    local slot = self:slot(t)
    self.c[#self.c + 1] = { 'wrap', slot, x, y, PAD }
end
-- w x h pixels of the texture repeated without end, from its pixel sx, sy
function Page:tiled(t, x, y, w, h, sx, sy)
    local slot, at = self:slot(t), 0
    while at < h do
        local v = (sy + at) % t.h
        local ph, across = min(t.h - v, h - at), 0
        while across < w do
            local u = (sx + across) % t.w
            local pw = min(t.w - u, w - across)
            self.c[#self.c + 1] = { 'copy', slot, x + across, y + at, u, v, pw, ph }
            across = across + pw
        end
        at = at + ph
    end
end
function Page:pixels(t, x, y, w, h)                         -- t: r g b a of w x h pixels
    self.n = self.n + 1
    self.c[#self.c + 1] = { 'pixels', 't' .. self.n, w, h, 4, RAW.encode(t, w * h * 4) }
    self.c[#self.c + 1] = { 'copy', 't' .. self.n, x, y }
end

-- ===== faces ================================================================================================================
-- { tex, name, n corners, p = { { x, y, z, s, t }, ... }, s0, t0, s1, t1, lx, ly (its first lightmap texel), lw, lh, at (its lightmap in the file, or nil), cs, ct (cell) }
local function f32(x)                                       -- x as a 32 bit float (round to nearest, ties to even)
    if x == 0 or x ~= x then return x end
    local m, e = math.frexp(x)
    local r = m * 16777216
    local fl = floor(r)
    local d = r - fl
    if d > 0.5 or (d == 0.5 and fl % 2 == 1) then fl = fl + 1 end
    return math.ldexp(fl / 16777216, e)
end
local function newFace(b, f, texs)
    local ti = b.texinfo[f[5]]
    local tex = ti and texs[ti[9]]
    if not tex or f[4] < 3 or f[4] > 256 then error('a face of the map is broken', 0) end
    local face = { tex = tex, name = tex.name, vec = ti, cs = tex.w, ct = tex.h }
    local a1, a2, a3, a4, b1, b2, b3, b4 = unpack(ti, 1, 8)
    local sc = b.tscale and b.tscale[ti[9]]                 -- (Source: the picture is another size than the material's)
    if sc then a1, a2, a3, a4, b1, b2, b3, b4 = a1 * sc[1], a2 * sc[1], a3 * sc[1], a4 * sc[1], b1 * sc[2], b2 * sc[2], b3 * sc[2], b4 * sc[2] end
    local wet = isWater(face.name)                          -- (EmitWaterPolys knows no texture offset)
    local p, s0, t0, s1, t1 = {}, 1e30, 1e30, -1e30, -1e30
    local e0, f0, e1, f1 = 1e30, 1e30, -1e30, -1e30          -- the same as the engine and the compiler have them: floats (extents of the lightmap)
    local surf, edges, verts = b.surfedges, b.edges, b.verts
    for k = 1, f[4] do
        local e = surf[f[3] + k - 1]
        local v = verts[e >= 0 and edges[e][1] or edges[-e][2]]
        local x, y, z = v[1], v[2], v[3]
        local s, t = x * a1 + y * a2 + z * a3 + a4, x * b1 + y * b2 + z * b3 + b4
        if wet then s, t = s - a4, t - b4 end
        p[k] = { x, y, z, s, t }
        if s < s0 then s0 = s end
        if s > s1 then s1 = s end
        if t < t0 then t0 = t end
        if t > t1 then t1 = t end
        local fs, ft = f32(s), f32(t)
        if fs < e0 then e0 = fs end
        if fs > e1 then e1 = fs end
        if ft < f0 then f0 = ft end
        if ft > f1 then f1 = ft end
    end
    if not (s1 - s0 < 1e6 and t1 - t0 < 1e6 and s0 > -1e9 and t0 > -1e9) then error('a face of the map is broken', 0) end
    if wet then                                             -- the size of a cell in texels, and the step of the wave in quarter turns
        local u, v = math.sqrt(a1 * a1 + a2 * a2 + a3 * a3), math.sqrt(b1 * b1 + b2 * b2 + b3 * b3)
        face.cs, face.ct = 16 * min(16, max(4, even(4 * u))), 16 * min(16, max(4, even(4 * v)))
        face.ms, face.mt = even(16 * max(u, 1) / math.pi) % 4, even(16 * max(v, 1) / math.pi) % 4
        if face.ms == 0 then face.ms = 1 end
        if face.mt == 0 then face.mt = 1 end
    end
    face.p, face.s0, face.t0, face.s1, face.t1 = p, s0, t0, s1, t1
    -- (Mod_CalcSurfaceExtents: floor and ceil of the extents in floats. A face on the grid has an edge at 2.9999998 or 3.0000002 in doubles, and the lightmap
    -- has a texel more or fewer than there: the rows of every lightmap after it are then read wrong, as stripes of light. Checked against the sizes of the
    -- lightmaps in de_dust2: no face is off)
    face.lx, face.ly = floor(e0 / 16), floor(f0 / 16)
    face.lw, face.lh = ceil(e1 / 16) - face.lx + 1, ceil(f1 / 16) - face.ly + 1
    face.Ls, face.Lt = 16, 16                               -- (a luxel in texels)
    if f[13] then                                           -- Source: its lightmap was made on a grid of its own (engine/raw/vbsp.lua), in unscaled texels
        face.lx, face.ly, face.lw, face.lh = f[13], f[14], f[15], f[16]
        face.Ls, face.Lt = f[11] * (sc and sc[1] or 1), f[12] * (sc and sc[2] or 1)
    end
    if f[10] >= 0 and f[6] ~= 255 and f[10] + face.lw * face.lh * 3 <= b.lights then face.at = b.light + f[10] end        -- (some maps ship broken lightmaps)
    return face
end

local function clip(poly, col, value, high)                 -- Sutherland-Hodgman against one s (col 4) or t (5) line
    local out, n, sign = {}, #poly, high and 1 or -1
    for i = 1, n do
        local a, b = poly[i], poly[i % n + 1]
        local da, db = (a[col] - value) * sign, (b[col] - value) * sign
        if da >= 0 then out[#out + 1] = a end
        if (da >= 0) ~= (db >= 0) then
            local k = da / (da - db)
            out[#out + 1] = { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k, a[4] + (b[4] - a[4]) * k, a[5] + (b[5] - a[5]) * k }
        end
    end
    return out
end
-- the face cut along its texture's repeat lines: { kx, ky, polygon } each inside one repeat (of water: one cell)
local function cellsOf(face)
    local tw, th = face.cs, face.ct
    local kx0, ky0 = floor(face.s0 / tw + 1e-9), floor(face.t0 / th + 1e-9)
    local kx1, ky1 = max(kx0, ceil(face.s1 / tw - 1e-9) - 1), max(ky0, ceil(face.t1 / th - 1e-9) - 1)
    if kx0 == kx1 and ky0 == ky1 then return { { kx0, ky0, face.p } } end
    if (kx1 - kx0 + 1) * (ky1 - ky0 + 1) > 65536 then error('a face of the map is broken', 0) end
    local out = {}
    for kx = kx0, kx1 do
        local col = kx > kx0 and clip(face.p, 4, kx * tw, true) or face.p
        if kx < kx1 and #col > 2 then col = clip(col, 4, (kx + 1) * tw, false) end
        for ky = ky0, ky1 do
            if #col < 3 then break end
            local cell = ky > ky0 and clip(col, 5, ky * th, true) or col
            if ky < ky1 and #cell > 2 then cell = clip(cell, 5, (ky + 1) * th, false) end
            if #cell >= 3 then
                local s0, t0, s1, t1 = 1e30, 1e30, -1e30, -1e30
                for _, r in ipairs(cell) do s0, t0, s1, t1 = min(s0, r[4]), min(t0, r[5]), max(s1, r[4]), max(t1, r[5]) end
                if s1 - s0 + t1 - t0 > 1e-3 then out[#out + 1] = { kx, ky, cell } end
            end
        end
    end
    return out
end

-- ----- water brushes: only what can be seen of them
local function middle(poly)
    local x, y, z = 0, 0, 0
    for _, r in ipairs(poly) do x, y, z = x + r[1], y + r[2], z + r[3] end
    return x / #poly, y / #poly, z / #poly
end
-- is a point of a face of water brush `model` (n: the way it looks out of the brush) up against a wall, or the water of another brush?
local function covered(b, x, y, z, n, model, volumes)
    x, y, z = x + n[1] * 2, y + n[2] * 2, z + n[3] * 2
    if contents(b, 0, x, y, z) == -2 then return true end
    for _, m in ipairs(volumes) do if m ~= model and contents(b, m, x, y, z) ~= -1 then return true end end
    return false
end
local function coveredCount(b, poly, k, n, model, volumes)  -- of its middle and its first corners, pulled to the middle by k; and out of how many
    local x, y, z = middle(poly)
    local yes, all = covered(b, x, y, z, n, model, volumes) and 1 or 0, 1
    for i = 1, min(8, #poly) do
        local r = poly[i]
        all = all + 1
        if covered(b, x + (r[1] - x) * k, y + (r[2] - y) * k, z + (r[3] - z) * k, n, model, volumes) then yes = yes + 1 end
    end
    return yes, all
end
local function faceOut(b, f)
    local p, k = b.planes[f[1]], f[2] ~= 0 and -1 or 1
    return { p[1] * k, p[2] * k, p[3] * k }
end
local function cullWater(b, poly, n, model, volumes)        -- the pieces of the polygon that can be seen
    local x, y, z = middle(poly)
    if contents(b, model, x + n[1] * 2, y + n[2] * 2, z + n[3] * 2) ~= -1 then return {} end      -- (every face is there twice: only the one that looks out)
    local yes, all = coveredCount(b, poly, 0.9, n, model, volumes)
    if yes == all then return {} elseif yes == 0 then return { poly } end
    local s0, t0, s1, t1 = 1e30, 1e30, -1e30, -1e30
    for _, r in ipairs(poly) do s0, t0, s1, t1 = min(s0, r[4]), min(t0, r[5]), max(s1, r[4]), max(t1, r[5]) end
    local step, out = (s1 - s0) * (t1 - t0) < 4000 * 32 * 32 and 32 or 64, {}
    local i0, k0 = floor(s0 / step), floor(t0 / step)
    local i1, k1 = max(ceil(s1 / step), i0 + 1), max(ceil(t1 / step), k0 + 1)
    for i = i0, i1 - 1 do
        local col = i > i0 and clip(poly, 4, i * step, true) or poly
        if i < i1 - 1 and #col > 2 then col = clip(col, 4, (i + 1) * step, false) end
        for k = k0, k1 - 1 do
            if #col < 3 then break end
            local cell = k > k0 and clip(col, 5, k * step, true) or col
            if k < k1 - 1 and #cell > 2 then cell = clip(cell, 5, (k + 1) * step, false) end
            if #cell >= 3 then
                x, y, z = middle(cell)
                if not covered(b, x, y, z, n, model, volumes) then out[#out + 1] = cell end
            end
        end
    end
    return out
end

-- ----- a tile of one face, texture x light, its own pixels: only for brushes that turn, and light rays with holes
local function bakedSize(face, density) return ceil(max(face.s1 - face.s0, 1) * density) + 3, ceil(max(face.t1 - face.t0, 1) * density) + 3 end      -- a border of a pixel
local LIT = {}                                              -- GoldSrc overbrights and gamma-corrects its lightmaps
for i = 0, 2550 do LIT[i] = (i / 2550) ^ 0.8 * 1.75 end
local function bake(b, face, density)
    local w, h = bakedSize(face, density)
    local tex, d, out, n = face.tex, b.d, {}, 0
    local px, pal, tw, th, hole = nil, nil, tex.w, tex.h, byte(tex.name) == 123 and 255 or -1
    local full = tex.rgba
    if full then px, pal = '', '' elseif tex.path then px, pal = pixels(tex) else px, pal = string.rep('\0', tw * th), string.rep('\128', 768) end
    local at, lw, lh = face.at, face.lw, face.lh
    for j = 0, h - 1 do
        local t = face.t0 + (j - 0.5) / density
        local v = (t - 0.5) % th
        local v0 = floor(v) % th
        local fv, v1 = v % 1, (v0 + 1) % th
        for i = 0, w - 1 do
            local s = face.s0 + (i - 0.5) / density
            local u = (s - 0.5) % tw
            local u0 = floor(u) % tw
            local fu, u1 = u % 1, (u0 + 1) % tw
            local r, g, bl, a = 0, 0, 0, 0
            for k = 0, 3 do
                local o = (k < 2 and v0 or v1) * tw + (k % 2 == 0 and u0 or u1)
                if full then
                    local c1, c2, c3, c4 = byte(full, o * 4 + 1, o * 4 + 4)
                    if c4 > 0 then
                        local f = (k < 2 and 1 - fv or fv) * (k % 2 == 0 and 1 - fu or fu) * c4 / 255
                        r, g, bl, a = r + c1 * f, g + c2 * f, bl + c3 * f, a + 255 * f
                    end
                else
                local c = byte(px, o + 1)
                if c ~= hole then
                    local f = (k < 2 and 1 - fv or fv) * (k % 2 == 0 and 1 - fu or fu)
                    local c1, c2, c3 = byte(pal, c * 3 + 1, c * 3 + 3)
                    r, g, bl, a = r + c1 * f, g + c2 * f, bl + c3 * f, a + 255 * f
                end
                end
            end
            if at then
                local x, y = max(0, min(lw - 1, s / face.Ls - face.lx)), max(0, min(lh - 1, t / face.Lt - face.ly))
                local x0, y0 = floor(x), floor(y)
                local fx, fy, o00 = x - x0, y - y0, at + (y0 * lw + x0) * 3 + 1
                local o01, down = o00 + (x0 + 1 < lw and 3 or 0), y0 + 1 < lh and lw * 3 or 0
                local p1, p2, p3 = byte(d, o00, o00 + 2)
                local q1, q2, q3 = byte(d, o01, o01 + 2)
                local r1, r2, r3 = byte(d, o00 + down, o00 + down + 2)
                local s1, s2, s3 = byte(d, o01 + down, o01 + down + 2)
                local k1, k2, k3, k4 = (1 - fx) * (1 - fy) * 10, fx * (1 - fy) * 10, (1 - fx) * fy * 10, fx * fy * 10
                r = r * LIT[floor(p1 * k1 + q1 * k2 + r1 * k3 + s1 * k4 + 0.5)]
                g = g * LIT[floor(p2 * k1 + q2 * k2 + r2 * k3 + s2 * k4 + 0.5)]
                bl = bl * LIT[floor(p3 * k1 + q3 * k2 + r3 * k3 + s3 * k4 + 0.5)]
            end
            out[n + 1], out[n + 2], out[n + 3], out[n + 4] = min(255, floor(r)), min(255, floor(g)), min(255, floor(bl)), min(255, floor(a + 1e-9))
            n = n + 4
        end
    end
    return out, w, h
end

-- ===== textures that move ================================ ====================================================
local TILES = '0d42cf8ed7d820b43b0a374768163b2558325ec91f1362c86a88a48027b17c653f0f73c65c01794357098dd4987593e487302091b13d31674f0279c00427cb0786912f331d7832bb07e90f4884b18215d13bf4981877ba40c7ff8333de66b4129a795c0b212061053439d3d593e4100844c932f04c1819ba4828e74b82418f939f3615c97eb80602f9d34263ba19b16071e57b8ad6a480949a8f43e376c1ce81491f6376bc0d37847b472c6b05767071ac58332200736f1b579d61d4a88e98bd7712f30d83c79152163788b14da8dc5320c044d49b66231a3cd2b008743583170f4c816a9720f32823a79577fb43a5c99a25a661b4be25b0631ba6765fb3fc6f954a1eb27660961a98938c27267e11b23059b9ca1333186e810648028e38b0fe4f243b9a89bc77833d7e63e000d3022f32d65823bb6ed15044041023b1275700b261263881c6d33541b504e1d81f423b91561b53c2f63f51a13fd9734988887b09c562546e5098488ac77968e33d34d51b0c90088901d424b88b9b91961d51bf48525f6b80e873f47942a31816e5bf9d31e67378753b15c14bf0163cc84026d7803fb47203f66b8ea6cc9269c33262c69850050ff54320037353052448a57e3a395d36d87c26f7c857a9d31134d93370c575b99e84c6cd26d3332c38171418499c95776eb5565528f205c97b2379d11421d30755b75a708d1f57199bc3c20420a847194d2c89279642180e37ea33d37e19563e14097608864d4d16613007eb4403835983c414c9508912836cf96401329a85e55d20983930a65121d81c33d02a98591d11c85423d88d40a22799b5f51a71df9ab24e156249'
-- how a face's texture moves: { key, pictures, columns, frames, frames of the other series, rate }, or nil when it stands still
local function moving(face, byName, speed, button)
    local name = face.name
    if speed and sub(name, 1, 6) == 'scroll' then return { 'scroll ' .. name, { face.tex }, 1, 0, 0, speed / face.tex.w } end
    if isWater(name) then return { 'warp ' .. name, { face.tex }, 1, -1, 0, 0 } end
    if byte(name) == 43 and #name > 2 then
        local rest, digit = sub(name, 3), find(sub(name, 2, 2), '%d') ~= nil
        local function series(from)
            local t = {}
            for i = 0, 9 do t[#t + 1] = byName['+' .. char(from + i) .. rest] end
            return t
        end
        local frames, other = series(digit and 48 or 97), button and series(digit and 97 or 48) or {}
        local n = #frames
        for _, t in ipairs(other) do frames[#frames + 1] = t end
        if #frames < 2 then return end
        for _, t in ipairs(frames) do if t.w ~= face.tex.w or t.h ~= face.tex.h then return end end
        return { 'frames ' .. rest .. (digit and ' 0' or ' a') .. (#other > 0 and '+' or ''), frames, min(#frames, max(1, floor(2048 / (face.tex.w + 2 * PAD)))), n, #other, 10 }
    end
end
local function randomTile(face, byName)                     -- -0 .. -9: every face shows one of the pictures, by its place on the texture
    local n, rest = 0, sub(face.name, 3)
    while n < 10 and byName['-' .. n .. rest] do n = n + 1 end
    if n < 2 then return face.name end
    local x, y = floor((face.lx * 16 + face.tex.w * 65536) / face.tex.w) % 20, floor((face.ly * 16 + face.tex.h * 65536) / face.tex.h) % 20
    return '-' .. tonumber(sub(TILES, (x * 20 + y) * 3 + 1, (x * 20 + y) * 3 + 3), 16) % n .. rest
end

-- ===== the map ==============================================================================================================
local function build(map)
    local b = B.open(map)
    local texs, byName = textures(b)
    local models, texinfo, all_faces = b.models, b.texinfo, b.faces
    local ox, oy = 64 - models[0][1], models[0][5] + 64
    local doorOf, additive, trans, water, volumes = tags(b), seeThrough(b, 5), seeThrough(b, 2), waters(b)

    -- ---- the faces, model by model
    local drawn, buttons, conveyors, turning = { { 0, 0 } }, {}, {}, {}
    for _, e in ipairs(b.entities) do
        local m = brush(b, e)
        if m then
            local slides = conveyor(b, e)
            if DRAWN[e.classname] or slides then drawn[#drawn + 1] = { m, doorOf[m] or 0 } end
            if slides then conveyors[m] = tonumber(e.speed) end
            if e.classname == 'func_button' or e.classname == 'func_rot_button' then buttons[m] = true end
            if EXTRA[e.classname] and not slides then turning[#turning + 1] = { m, e } end
        end
    end
    local faces, sky = {}, {}
    local function facesOf(m, each)
        local first, num = models[m][15], models[m][16]
        for k = first, first + num - 1 do
            local f = all_faces[k]
            local ti = f and texinfo[f[5]]
            local tex = ti and texs[ti[9]]
            if not tex then error('a face of the map is broken', 0) end
            if not INVISIBLE[tex.name] then each(f, tex) end
        end
    end
    for _, one in ipairs(drawn) do
        local model, door = one[1], one[2]
        facesOf(model, function(f, tex)
            local out
            if water[model] then
                out = faceOut(b, f)
                local yes, of = coveredCount(b, B.points(b, f), 0.8, out, model, volumes)
                if yes == of then return end
            end
            if tex.name == 'sky' then
                if door == 0 then sky[#sky + 1] = B.points(b, f) end
                return
            end
            if additive[model] and black(tex) then return end                  -- adds nothing
            local face = newFace(b, f, texs)
            face.door, face.model, face.out = door, model, out
            if buttons[model] then face.button = { ox + models[model][1], oy - models[model][5], models[model][3] } end
            face.move = moving(face, byName, conveyors[model], face.button)
            face.alpha = additive[model] or trans[model] or water[model] or tex.glass and 140 or 255
            face.kind = additive[model] and 4 or (trans[model] or tex.glass) and 3 or 0
            face.baked = tex.cut and face.kind == 4
            face.lit = face.at and not face.baked and not (face.move and face.move[4] <= 0)
            faces[#faces + 1] = face
        end)
    end

    -- ---- the texture pages: every texture the map uses once (with a wrapped border)
    local list, where, sizes, baked = {}, {}, {}, {}
    for _, f in ipairs(faces) do
        local t = f.tex
        if not where[t] and not f.baked and not (f.move and f.move[4] == 0) then
            where[t] = true
            list[#list + 1] = t
            sizes[#sizes + 1] = { t.w + 2 * PAD, t.h + 2 * PAD }
        end
    end
    for _, f in ipairs(faces) do
        if f.baked then
            baked[#baked + 1] = f
            f.density = min(1, 1000 / max(f.s1 - f.s0, f.t1 - f.t0, 1))
            sizes[#sizes + 1] = { bakedSize(f, f.density) }
        end
    end
    local best = bestSide(sizes, { 1024, 2048, 4096 }, 3) or bestSide(sizes, { 2048, 4096 }, 16) or error('its textures do not fit the texture pages', 0)
    local side, pages = best[1], {}
    for p = 1, best[3] do pages[p] = newPage(side, best[4][p]) end
    for i, t in ipairs(list) do
        local at = best[2][i]
        pages[at[1] + 1]:whole(t, at[2], at[3])
        where[t] = { at[1], at[2] + PAD, at[3] + PAD }
    end
    for i, f in ipairs(baked) do
        local at = best[2][#list + i]
        local px, w, h = bake(b, f, f.density)
        pages[at[1] + 1]:pixels(px, at[2], at[3], w, h)
        f.place = at
    end

    -- ---- the lightmap page: the map's lightmaps, a texel each, with their gamma applied, and a border of a texel
    local lights, lightSizes, lside, lheight = {}, {}, 1, 1
    for _, f in ipairs(faces) do
        if f.lit then lights[#lights + 1] = f lightSizes[#lightSizes + 1] = { f.lw + 2, f.lh + 2 } end
    end
    best = #lights > 0 and bestSide(lightSizes, { 512, 1024, 2048, 4096 }, 1)           -- (too much of it: a map without shadows)
    local light
    if best then
        lside, lheight = best[1], best[4][1]
        local gamma, d = {}, b.d
        for i = 0, 255 do gamma[i] = min(255, floor((i / 255) ^ 0.8 * 255 + 0.5)) end
        local GT = {}                                       -- a byte -> the byte through the gamma: gsub turns a whole row with it, in C
        for i = 0, 255 do GT[char(i)] = char(gamma[i]) end
        local segments = {}                                 -- row of the page -> { x, the texels of a row of a lightmap }
        for i, f in ipairs(lights) do
            local at, lw, lh = best[2][i], f.lw, f.lh
            f.lmx, f.lmy = at[2], at[3]
            local rows = {}                                 -- a row of the lightmap with its border texels, made once however often it is used
            for y = 0, lh + 1 do
                local sy = max(0, min(lh - 1, y - 1))
                local r = rows[sy]
                if not r then
                    local from = f.at + sy * lw * 3
                    local texels = string.gsub(sub(d, from + 1, from + lw * 3), '.', GT)
                    r = sub(texels, 1, 3) .. texels .. sub(texels, -3)
                    rows[sy] = r
                end
                local list = segments[at[3] + y]
                if not list then list = {} segments[at[3] + y] = list end
                list[#list + 1] = { at[2], r }
            end
        end
        local page, black = {}, string.rep('\0', lside * 3)
        for y = 0, lheight - 1 do
            local list = segments[y]
            if not list then page[y + 1] = black
            else
                table.sort(list, function(p, q) return p[1] < q[1] end)
                local row, x = {}, 0
                for _, seg in ipairs(list) do
                    if seg[1] > x then row[#row + 1] = string.rep('\0', (seg[1] - x) * 3) end
                    row[#row + 1] = seg[2]
                    x = seg[1] + #seg[2] / 3
                end
                if x < lside then row[#row + 1] = string.rep('\0', (lside - x) * 3) end
                page[y + 1] = table.concat(row)
            end
        end
        light = newPage(lside, lheight)
        light.c = { { 'pixelbytes', 'a', lside, lheight, 3, table.concat(page) }, { 'copy', 'a', 0, 0 } }
    end

    -- ---- the textures that move, and the other pictures of the random tiles, on pages after all the others
    local strips, order, stripAt, stripPages = {}, {}, {}, {}   -- key -> { pictures, columns, water: the texels its picture must hold }
    local function strip(key, pictures, cols)
        if not strips[key] then strips[key] = { pictures, cols, 0, 0 } order[#order + 1] = key end
        return strips[key]
    end
    for _, f in ipairs(faces) do
        local move = f.move
        if move then
            local s = strip(move[1], move[2], move[3])
            if move[4] < 0 then
                for i, c in ipairs({ f.cs, f.ct }) do s[2 + i] = max(s[2 + i], c + max(c % 64, 2 * c % 64, 3 * c % 64)) end
            end
        elseif byte(f.name) == 45 and not f.baked then
            local other = byName[randomTile(f, byName)]
            if other ~= f.tex and other.w == f.tex.w and other.h == f.tex.h then f.other = strip('tile ' .. other.name, { other }, 1) f.key = 'tile ' .. other.name end
        end
    end
    for wet = 0, 1 do                                       -- (water apart)
        local keys = {}
        for _, k in ipairs(order) do if (sub(k, 1, 5) == 'warp ') == (wet == 1) then keys[#keys + 1] = k end end
        while #keys > 0 do
            sizes = {}
            local most, at = -1, nil
            for i, k in ipairs(keys) do
                local s = strips[k]
                local t = s[1][1]
                local w, h = t.w, t.h
                if wet == 1 then w, h = floor((s[3] + 8) * w / 64) + floor(w / 8), floor((s[4] + 8) * h / 64) + floor(h / 8) elseif sub(k, 1, 7) == 'scroll ' then w = 2 * w end
                s.w, s.h = w + 2 * PAD, h + 2 * PAD
                sizes[i] = { s.w * s[2], s.h * ceil(#s[1] / s[2]) }
                if sub(k, 1, 7) ~= 'scroll ' and sizes[i][1] * sizes[i][2] > most then most, at = sizes[i][1] * sizes[i][2], i end
            end
            best = bestSide(sizes, SMALL, 1)
            if best then
                local page = newPage(best[1], best[4][1])
                stripPages[#stripPages + 1] = page
                for i, k in ipairs(keys) do
                    local s, x, y = strips[k], best[2][i][2], best[2][i][3]
                    for n, t in ipairs(s[1]) do
                        local px, py = x + (n - 1) % s[2] * s.w, y + floor((n - 1) / s[2]) * s.h
                        if wet == 1 then page:tiled(t, px, py, s.w, s.h, -floor(t.w / 8) - PAD, -floor(t.h / 8) - PAD)
                        elseif s.w ~= t.w + 2 * PAD then page:tiled(t, px, py, s.w, s.h, -PAD, -PAD) else page:whole(t, px, py) end
                    end
                    stripAt[k] = { #pages + (#turning > 0 and 1 or 0) + #stripPages - 1, x + PAD, y + PAD, page.w, page.h, s.w, s.h }
                end
                break
            end
            if not at then error('its moving textures do not fit one texture page', 0) end
            table.remove(keys, at)                          -- the biggest one stands still
        end
    end

    -- ---- the meshes
    local buffers, sorted = {}, {}                          -- key -> { door, kind, page, alpha, move, chunks = { { v, lv, i, n }, ... } }
    local function chunk(kind, page, door, alpha, move, corners)
        local key = kind .. ' ' .. page .. ' ' .. door .. ' ' .. alpha .. (move and ' ' .. table.concat(move, ' ') or '')
        local s = buffers[key]
        if not s then
            s = { door, kind, page, alpha, move = move or {}, chunks = {} }
            buffers[key], sorted[#sorted + 1] = s, s
        end
        local c = s.chunks[#s.chunks]
        if not c or c.n + corners > 20000 then
            c = { v = {}, lv = (kind == 1 or kind == 5) and {} or nil, i = {}, n = 0, k = 0 }
            s.chunks[#s.chunks + 1] = c
        end
        local i, k, n = c.i, c.k, c.n                       -- a fan of triangles
        for j = 1, corners - 2 do i[k + 1], i[k + 2], i[k + 3] = n, n + j, n + j + 1 k = k + 3 end
        c.k, c.n = k, n + corners
        return c, n
    end
    -- a vertex as the renderer has it: x, up, z, normal, tangent (both unused), u, v, second u v
    local function vertex(v, n, x, y, z, s, t)
        local o = n * 13
        v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8], v[o + 9], v[o + 10], v[o + 11], v[o + 12], v[o + 13] = x, y, z, 0, 1, 0, 1, 0, 0, s, t, 0, 0
    end
    local seen = {}                                         -- a water surface comes twice (once from each side): only one is drawn
    for _, f in ipairs(faces) do
        local tex, tw, th = f.tex, f.tex.w, f.tex.h
        local sx, sy = ox, oy
        if f.door > 0 and f.door < BRK_BASE then sx, sy = 0, 0 end       -- a door's vertices are relative to its origin; a breakable's are not
        if f.baked then
            local at, d = f.place, f.density
            local page = pages[at[1] + 1]
            local c, n = chunk(4, at[1], f.door, f.alpha, nil, #f.p)
            for k, r in ipairs(f.p) do
                vertex(c.v, n + k - 1, r[1] + sx, r[3], r[2] - sy, (at[2] + 1 + (r[4] - f.s0) * d) / page.w, (at[3] + 1 + (r[5] - f.t0) * d) / page.h)
            end
        else
            local pg, x, y = 0, 0, 0
            if type(where[tex]) == 'table' then pg, x, y = unpack(where[tex]) end
            local W, H, moves = side, pages[pg + 1].h, nil
            local at, move = f.move and stripAt[f.move[1]], f.move
            if at then
                pg, x, y, W, H = unpack(at, 1, 5)
                moves = { move[3], move[4], move[5], floor(move[6] * 10000 + 0.5) / 10000, to6((move[4] ~= 0 and at[6] or tw) / W), to6(at[7] / H) }
                if move[5] > 0 then for k = 1, 3 do moves[6 + k] = floor(f.button[k] * 100 + 0.5) / 100 end end
            elseif f.key and stripAt[f.key] then
                pg, x, y, W, H = unpack(stripAt[f.key], 1, 5)
            end
            local ps, pt, warp = 1, 1, at and move[4] < 0
            if f.ms then                                    -- water (pixels per texel)
                ps, pt = tw / 64, th / 64
                if not warp then f.cs, f.ct = 64, 64 end
            end
            local cs, ct = f.cs, f.ct
            local cells = cellsOf(f)
            if f.out then
                local kept = {}
                for _, cell in ipairs(cells) do
                    for _, piece in ipairs(cullWater(b, cell[3], f.out, f.model, volumes)) do
                        local key, had = {}, {}
                        for _, r in ipairs(piece) do
                            local one = even(r[1] * 2) .. ' ' .. even(r[2] * 2) .. ' ' .. even(r[3] * 2)
                            if not had[one] then had[one] = true key[#key + 1] = one end
                        end
                        table.sort(key)
                        key = table.concat(key, ',')
                        if not seen[key] then
                            seen[key] = true
                            kept[#kept + 1] = { cell[1], cell[2], piece }
                            if f.alpha == 255 then              -- seen from under water too (the material of see-through water shows both sides by itself)
                                local back = {}
                                for k = #piece, 1, -1 do back[#back + 1] = piece[k] end
                                kept[#kept + 1] = { cell[1], cell[2], back }
                            end
                        end
                    end
                end
                cells = kept
            end
            -- kind 0: plain, 1: lit, 2: translucent water, 3: glass, 4: light rays (none of these lit), 5: lit, with holes
            local kind, alpha, lit = 0, 0, f.lmx ~= nil
            if tex.cut then kind = lit and 5 or 0
            elseif f.alpha < 255 or f.kind == 4 then kind, alpha, lit = f.kind > 0 and f.kind or 2, f.alpha, false
            elseif lit then kind = 1 end
            for _, cell in ipairs(cells) do
                local kx, ky, poly = cell[1], cell[2], cell[3]
                local x0, y0 = x, y
                if warp then                                -- its place on the page, and the quarter turn the wave is at on its four sides
                    x0, y0 = x + floor(tw / 8) + kx * cs % 64 * ps, y + floor(th / 8) + ky * ct % 64 * pt
                    moves = { 0, -1, 0, 0, to6(8 * ps / W), to6(8 * pt / H), to6(x0 / W), to6(y0 / H), to6(cs * ps / W), to6(ct * pt / H),
                              kx * f.ms % 4, (kx + 1) * f.ms % 4, ky * f.mt % 4, (ky + 1) * f.mt % 4 }
                end
                local c, n = chunk(kind, pg, f.door, alpha, moves, #poly)
                local v, lv = c.v, c.lv
                for k = 1, #poly do
                    local r = poly[k]
                    local px, py, pz, s, t = r[1] + sx, r[3], r[2] - sy, r[4], r[5]
                    vertex(v, n + k - 1, px, py, pz, (x0 + (s - kx * cs) * ps) / W, (y0 + (t - ky * ct) * pt) / H)
                    if lv then vertex(lv, n + k - 1, px, py, pz, (f.lmx + 1 + (s / f.Ls - f.lx) + 0.5) / lside, (f.lmy + 1 + (t / f.Lt - f.ly) + 0.5) / lheight) end
                end
            end
        end
    end

    -- ---- brushes that turn or fly, and a few small ones: a page with a baked tile per face (texture x light)
    local extra, area = {}, 0
    sizes = {}
    for _, one in ipairs(turning) do
        facesOf(one[1], function(f, tex)
            if tex.name == 'sky' then return end
            local face = newFace(b, f, texs)
            if additive[one[1]] then face.at = nil end       -- (light that is added has no lightmap)
            face.model, face.density = one[1], min(1, 500 / max(face.s1 - face.s0, face.t1 - face.t0, 1))
            local o = {}
            for v in string.gmatch(one[2].origin or '', '%S+') do o[#o + 1] = tonumber(v) end
            face.origin = #o == 3 and o or { 0, 0, 0 }
            extra[#extra + 1] = face
            area = area + (face.s1 - face.s0 + 3) * (face.t1 - face.t0 + 3) * face.density ^ 2
        end)
    end
    if #turning > 0 and #extra == 0 then pages[#pages + 1] = newPage(64, 4) end           -- (the pages after this one are already numbered)
    if #extra > 0 then
        for i, f in ipairs(extra) do
            if area > 1000000 then f.density = f.density * math.sqrt(1000000 / area) end    -- shortcut: these are made here pixel by pixel; coarser on a map with very many
            sizes[i] = { bakedSize(f, f.density) }
        end
        best = bestSide(sizes, SMALL, 1) or error('its moving brushes do not fit one texture page', 0)
        local page, pg = newPage(best[1], best[4][1]), #pages
        pages[pg + 1] = page
        for i, f in ipairs(extra) do
            local at, d, o, door, m = best[2][i], f.density, f.origin, doorOf[f.model] or 0, f.model
            local px, w, h = bake(b, f, d)
            page:pixels(px, at[2], at[3], w, h)
            local x, y, z = o[1] + ox, o[2] - oy, o[3]
            if door > 0 then x, y, z = 0, 0, 0 end           -- (the ones that move are placed by the game, like doors)
            local c, n = chunk(additive[m] and 4 or trans[m] and 3 or 0, pg, door, additive[m] or trans[m] or 0, nil, #f.p)
            for k, r in ipairs(f.p) do
                vertex(c.v, n + k - 1, r[1] + x, r[3] + z, r[2] + y, (at[2] + 1 + (r[4] - f.s0) * d) / page.w, (at[3] + 1 + (r[5] - f.t0) * d) / page.h)
            end
        end
    end
    for _, p in ipairs(stripPages) do pages[#pages + 1] = p end

    table.sort(sorted, function(a, c)
        for i = 1, 4 do if a[i] ~= c[i] then return a[i] < c[i] end end
        for i = 1, max(#a.move, #c.move) do
            if a.move[i] ~= c.move[i] then return (a.move[i] or -1e9) < (c.move[i] or -1e9) end
        end
        return false
    end)
    -- the lines of mesh.txt; those with the numbers as lists. (heads: the text without them, for W.findPressed)
    local lines, layer, heads, count = {}, {}, {}, 0
    local function mesh(head, v, i, lv)                     -- (one mesh holds 65535 corners at most)
        local at = count * 3
        count = count + 1
        lines[at + 2], lines[at + 3], lines[at + 4] = table.concat(head, ' '), v, i
        layer[count], heads[count + 1] = lv or '', lines[at + 2] .. '\n\n'
    end
    for _, s in ipairs(sorted) do
        for _, c in ipairs(s.chunks) do mesh({ s[3], c.n, #c.i, s[1], s[2], s[4], unpack(s.move) }, c.v, c.i, c.lv) end
    end
    if #sky > 0 then
        local v, idx, n = {}, {}, 0
        for _, p in ipairs(sky) do
            for k, r in ipairs(p) do vertex(v, n + k - 1, r[1] + ox, r[3], r[2] - oy, 0, 0) end
            for k = 1, #p - 2 do local j = #idx idx[j + 1], idx[j + 2], idx[j + 3] = n, n + k, n + k + 1 end
            n = n + #p
            if n > 20000 then
                mesh({ -1, n, #idx, 0, 0, 0 }, v, idx)
                v, idx, n = {}, {}, 0
            end
        end
        if n > 0 then mesh({ -1, n, #idx, 0, 0, 0 }, v, idx) end
    end
    for i, p in ipairs(pages) do RAW.picture('maps/' .. map .. '/atlas' .. i - 1, p.w, p.h, p.c) end
    if light then RAW.picture('maps/' .. map .. '/lightmap', lside, lheight, light.c) end
    lines[1] = table.concat({ SKY_COLOR, #pages, count, light and 1 or 0 }, ' ')
    heads[1] = lines[1]
    return { lines = lines, lights = layer, heads = table.concat(heads, '\n') .. '\n' }
end
RAW.text[#RAW.text + 1] = { '^maps/([^/]+)/mesh%.txt$', has = function(map) return RAW.find('maps/' .. map .. '.bsp') end, make = build }

-- ===== the sky: gfx/env/<skyname of the map><rt lf bk ft up dn>.tga, all six or the engine's own "desert" ==============
local SIDES = { 'rt', 'bk', 'lf', 'ft', 'up', 'dn' }
local function skyFile(name)                                -- skybox/<name>: "des" .. "rt" -> gfx/env/desrt.tga (or des_rt.tga)
    local sky, suffix = sub(name, 1, -3), sub(name, -2)
    return RAW.find('gfx/env/' .. name .. '.tga') or RAW.find('gfx/env/' .. sky .. '_' .. suffix .. '.tga')
end
local function sourceSky(name)                              -- a side of a Source sky box (materials/skybox/sky_<name>.vtf), if there is the hl2 folder
    if not RAW.on then return end
    local ok, tex = pcall(function() local S = RAW.module('source') return S.present() and S.sky(name) end)
    return ok and tex or nil
end
local function skyOf(map)
    local world = B.open(map).entities[1] or {}
    for _, sky in ipairs({ (string.gsub(lower(world.skyname or ''), '[^a-z0-9_%-]', '')), 'desert' }) do
        local ok = sky ~= ''
        for _, s in ipairs(SIDES) do ok = ok and (skyFile(sky .. s) or sourceSky(sky .. s)) end
        if ok then return sky end
    end
end
RAW.text[#RAW.text + 1] = { '^maps/([^/]+)/sky%.txt$', has = function(map) return RAW.find('maps/' .. map .. '.bsp') and skyOf(map) end, make = function(map)
    local m = B.open(map).models[0]                         -- half the edge of its cube: farther than anything on the map can be
    local across = math.sqrt((m[4] - m[1]) ^ 2 + (m[5] - m[2]) ^ 2 + (m[6] - m[3]) ^ 2)
    return skyOf(map) .. ' ' .. max(4096, ceil(across * 1.05 / 256) * 256) .. '\n'
end }
RAW.image[#RAW.image + 1] = { '^skybox/([^/]+)$', has = function(name) return skyFile(name) or sourceSky(name) end, make = function(name)
    if not skyFile(name) then
        local t = sourceSky(name)
        return RAW.picture('skybox/' .. name, t.w, t.h, { { 'pixelbytes', 'a', t.w, t.h, 4, t.rgba }, { 'copy', 'a', 0, 0 } })
    end
    local d = RAW.read(skyFile(name))
    local kind, w, h, size, flags = byte(d, 3), RAW.u16(d, 12), RAW.u16(d, 14), (byte(d, 17) or 0) / 8, byte(d, 18)
    if (kind ~= 2 and kind ~= 10) or (size ~= 3 and size ~= 4) or w < 1 or h < 1 or w > 2048 or h > 2048 then error('a .tga of a kind that is not read', 0) end
    local pair, out, down, o = RAW.pair, {}, floor(flags / 32) % 2 == 1, 19 + byte(d, 1)
    if kind == 2 and #d < o - 1 + w * h * size then error('it is cut off', 0) end
    if kind == 2 then                                       -- not run-length coded: a row at a time, b g r (a) into r g b by the pattern matcher (it runs in C)
        local rows, row = {}, w * size
        local turn = size == 3 and '(.)(.)(.)' or '(.)(.)(.).'
        for y = 0, h - 1 do
            rows[(down and y or h - 1 - y) + 1] = (string.gsub(sub(d, o + y * row, o + (y + 1) * row - 1), turn, '%3%2%1'))
        end
        return RAW.picture('skybox/' .. name, w, h, { { 'pixelbytes', 'a', w, h, 3, table.concat(rows) }, { 'copy', 'a', 0, 0 } })
    end
    for i = 1, w * h * 2 do out[i] = 'AA' end               -- (the rows come from the bottom up: this keeps the table an array)
    local left, same = kind == 2 and w * h or 0, false       -- (the 4th channel, if any, means nothing here)
    for i = 0, w * h - 1 do
        if left == 0 then                                   -- a run: the same pixel again, or as they come
            left = byte(d, o) or error('it is cut off', 0)
            o, same = o + 1, left >= 128
            left = left % 128 + 1
        end
        local bl, g, r = byte(d, o, o + 2)
        if not r then error('it is cut off', 0) end
        left = left - 1
        if not same or left == 0 then o = o + size end
        local y = floor(i / w)
        local to = ((down and y or h - 1 - y) * w + i % w) * 2
        out[to + 1], out[to + 2] = pair[r * 16 + floor(g / 16)], pair[g % 16 * 256 + bl]
    end
    return RAW.picture('skybox/' .. name, w, h, { { 'pixels', 'a', w, h, 3, table.concat(out) }, { 'copy', 'a', 0, 0 } })
end }
return {}
