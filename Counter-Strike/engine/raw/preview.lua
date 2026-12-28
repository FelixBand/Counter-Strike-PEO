-- (engine/raw) The pictures of the player models for the model menu (lumod/SkinsState.lua): images/modelstill/<name>.png, the model in its idle pose seen
-- from the front, drawn here out of the .mdl itself: its triangles in the pose, each with its own texture, a z-buffer, no
-- graphics card. Nothing of it ships with the mod: the pictures are made on the spot, so a modded character is shown too.
-- RAW.bakePreviews(most): the models that have no picture yet, at most `most` of them; the pictures are written into the folder of this mod.
local Mdl = RAW.module('mdl')
local floor, min, max, sin, cos, sqrt, abs = math.floor, math.min, math.max, math.sin, math.cos, math.sqrt, math.abs
local byte, char, concat = string.byte, string.char, table.concat
local FW, FH, SS = 240, 360, 2
local W, H = FW * SS, FH * SS
local M = {}

runHaxeCode([[
    createCallback('csRawSaveBytes', function(folder, file, b64) {
        try {
            var FS = game.variables.get('csFS'); var FSFile = game.variables.get('csFile');
            if (!FS.exists(folder)) FS.createDirectory(folder);
            FSFile.saveBytes(folder + '/' + file, Base64.decode(b64));
        } catch (e:Dynamic) { return false; }
        return true;
    });
]])

local function idle(m)
    for _, name in ipairs({ 'idle1', 'idle' }) do
        local q = m.seqs[name]
        if q and q.frames > 0 then return q end
    end
    for _, q in ipairs(m.seqs) do if q.frames > 0 then return q end end
end

local function textureOf(m, t, cache)                       -- { w, h, pixels (a string), palette, masked }
    if cache[t] then return cache[t] end
    local size = t.w * t.h
    local s = RAW.read(m.path, t.at, size + 768)
    local pal = {}
    for i = 0, 255 do pal[i] = { byte(s, size + i * 3 + 1, size + i * 3 + 3) } end
    cache[t] = { w = t.w, h = t.h, px = s, pal = pal, mask = floor(t.flags / 64) % 2 == 1 }
    return cache[t]
end

local function triangles(m)                                 -- { x1 y1 z1 s1 t1 .. x3 y3 z3 s3 t3, texture } in the idle pose
    local q = idle(m)
    local pos, quat = m:pose(q, 0, 0)
    local world = m:world(pos, quat)
    local out, cache = {}, {}
    for part = 1, #m.bodyparts do
        local r = m:model(part, 0)
        local v = Mdl.skin(r, world)
        for _, mesh in ipairs(r.meshes) do
            local tex = textureOf(m, m:texture(mesh.skinref, 0), cache)
            for i = 1, #mesh, 12 do
                local t = { tex = tex }
                for c = 0, 2 do
                    local o = i + c * 4
                    local vi = mesh[o] * 3
                    t[c * 5 + 1], t[c * 5 + 2], t[c * 5 + 3], t[c * 5 + 4], t[c * 5 + 5] = v[vi], v[vi + 1], v[vi + 2], mesh[o + 2], mesh[o + 3]
                end
                local ax, ay, az, bx, by, bz, cx, cy, cz = t[1], t[2], t[3], t[6], t[7], t[8], t[11], t[12], t[13]
                local nx, ny, nz = (by - ay) * (cz - az) - (bz - az) * (cy - ay), (bz - az) * (cx - ax) - (bx - ax) * (cz - az), (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
                t.shade = 0.65 + 0.35 * abs(nz) / (sqrt(nx * nx + ny * ny + nz * nz) + 1e-9)
                out[#out + 1] = t
            end
        end
    end
    return out
end

local depth, red, green, blue = {}, {}, {}, {}
local function frame(tris, yaw, zlo, zhi)                   -- FH strings of FW * 4 bytes (r g b a)
    local c, s = cos(yaw), sin(yaw)
    local scale = H * 0.92 / (zhi - zlo)
    for i = 1, W * H do depth[i] = 1e9 red[i] = -1 end
    for _, t in ipairs(tris) do
        local sx, sy, sz = {}, {}, {}
        for k = 0, 2 do
            local x, y, z = t[k * 5 + 1], t[k * 5 + 2], t[k * 5 + 3]
            sx[k], sy[k], sz[k] = W / 2 - (s * x + c * y) * scale, H * 0.96 - (z - zlo) * scale, c * x - s * y
        end
        local den = (sy[1] - sy[2]) * (sx[0] - sx[2]) + (sx[2] - sx[1]) * (sy[0] - sy[2])
        if abs(den) > 1e-9 then
            local x0, x1 = max(floor(min(sx[0], sx[1], sx[2])), 0), min(floor(max(sx[0], sx[1], sx[2])), W - 1)
            local y0, y1 = max(floor(min(sy[0], sy[1], sy[2])), 0), min(floor(max(sy[0], sy[1], sy[2])), H - 1)
            local tex = t.tex
            local tw, th, px, pal, mask = tex.w, tex.h, tex.px, tex.pal, tex.mask
            local u0, v0, u1, v1, u2, v2 = t[4], t[5], t[9], t[10], t[14], t[15]
            local shade = t.shade
            local ax, ay, bx, by, cx, cy = sx[0], sy[0], sx[1], sy[1], sx[2], sy[2]
            for y = y0, y1 do
                local gy = y + 0.5
                for x = x0, x1 do
                    local gx = x + 0.5
                    local w0 = ((by - cy) * (gx - cx) + (cx - bx) * (gy - cy)) / den
                    local w1 = ((cy - ay) * (gx - cx) + (ax - cx) * (gy - cy)) / den
                    local w2 = 1 - w0 - w1
                    if w0 >= -1e-4 and w1 >= -1e-4 and w2 >= -1e-4 then
                        local z = w0 * sz[0] + w1 * sz[1] + w2 * sz[2]
                        local at = y * W + x + 1
                        if z < depth[at] then
                            local u = floor(w0 * u0 + w1 * u1 + w2 * u2) % tw
                            local v = floor(w0 * v0 + w1 * v1 + w2 * v2) % th
                            local i = byte(px, v * tw + u + 1)
                            if not (mask and i == 255) then
                                local p = pal[i]
                                depth[at] = z
                                red[at], green[at], blue[at] = p[1] * shade, p[2] * shade, p[3] * shade
                            end
                        end
                    end
                end
            end
        end
    end
    local rows = {}
    for y = 0, FH - 1 do
        local line = {}
        for x = 0, FW - 1 do
            local r, g, b, a = 0, 0, 0, 0
            for dy = 0, SS - 1 do
                for dx = 0, SS - 1 do
                    local at = (y * SS + dy) * W + x * SS + dx + 1
                    if red[at] >= 0 then r, g, b, a = r + red[at], g + green[at], b + blue[at], a + 1 end
                end
            end
            local o = x * 4
            if a > 0 then line[o + 1], line[o + 2], line[o + 3], line[o + 4] = floor(r / a), floor(g / a), floor(b / a), floor(255 * a / (SS * SS))
            else line[o + 1], line[o + 2], line[o + 3], line[o + 4] = 0, 0, 0, 0 end
        end
        rows[y + 1] = char(unpack(line))
    end
    return rows
end

function M.sheet(file)                                      -- 'models/player/leet/leet.mdl' -> the PNG (a string)
    local m = Mdl.open(file) or error('no ' .. file, 0)
    local tris = triangles(m)
    local lo, hi = 1e9, -1e9
    for _, t in ipairs(tris) do for k = 0, 2 do lo, hi = min(lo, t[k * 5 + 3]), max(hi, t[k * 5 + 3]) end end
    local mid = (lo + hi) / 2                               -- the same scale for every model: a tall one is taller
    local lines = frame(tris, math.rad(180), mid - 40, mid + 40)       -- (180: the model faces the viewer)
    return RAW.png(concat(lines), FW, FH, 6)
end

local function base64(str)
    local t, n = {}, #str
    for i = 1, n, 3000 do
        local part = { byte(str, i, min(n, i + 2999)) }
        t[#t + 1] = RAW.encode(part, #part)
    end
    return concat(t)
end

function RAW.bakePreviews(most, save)
    save = save or csRawSaveBytes
    local done, have = 0, {}
    local listed, text = pcall(RAW.host.list, RAW.dir .. 'images/modelstill')       -- (the folder of this mod itself, whichever mod is the current one)
    for name in string.gmatch(listed and type(text) == 'string' and text or '', '[^\r\n]+') do have[string.lower(name)] = true end
    local jobs = {}
    for _, e in ipairs(RAW.models()) do jobs[#jobs + 1] = { e.name, 'models/player/' .. e.name .. '/' .. e.name .. '.mdl' } end
    -- two pictures of a model that has an HD one: <name>.png (the plain models) and <name>_hd.png; the menu takes the one of the HD Models setting
    local plain, withHD = {}, {}
    for _, game in ipairs({ 'cstrike', 'valve' }) do
        plain[#plain + 1] = game
        withHD[#withHD + 1] = game .. '_hd'
        withHD[#withHD + 1] = game
    end
    local function make(name, file, games, hd)
        local picture = name .. (hd and '_hd' or '')
        if have[picture .. '.png'] or (RAW.exists and RAW.exists('images/modelstill/' .. picture .. '.png')) then return end
        local keep = RAW.games
        RAW.games = games
        Mdl.drop()
        local found = RAW.find(file)
        local ok, png = false, nil
        if found and (not hd or string.find(found, '_hd[/\\]')) then ok, png = pcall(M.sheet, file) else ok, png = false, 'skip' end
        RAW.games = keep
        Mdl.drop()
        if png == 'skip' then return end
        if ok and save and save(RAW.dir .. 'images/modelstill', picture .. '.png', base64(png)) then
            done = done + 1
            if debugPrint then debugPrint('model preview made: ' .. picture) end
        elseif debugPrint then debugPrint('model preview of ' .. picture .. ' failed: ' .. tostring(ok and 'not saved' or png)) end
    end
    for _, job in ipairs(jobs) do
        if done >= most then break end
        make(job[1], job[2], plain, false)
        make(job[1], job[2], withHD, true)
    end
    return done
end
M.drop = function() Mdl.drop() end
return M
