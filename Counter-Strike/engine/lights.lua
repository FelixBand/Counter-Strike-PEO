addHaxeLibrary("IntMap", "haxe.ds") addHaxeLibrary("StringMap", "haxe.ds")
-- the sprites the map places (env_glow, env_sprite): the glow round a lamp, grass, fire, snow. BSP.sprites (engine/raw/world.lua) says where,
-- models/fx/map_sprites.txt which pictures there are (engine/raw/sprites.lua). The rules are the engine's (Xash3D: ref/gl/gl_sprite.c):
--   a glow (rendermode 3) shines through everything while its middle is in sight. It fades with the distance and keeps its size on the
--   screen, unless its renderfx is 14 (kRenderFxNoDissipation)
--   rendermode 3 and 5 are added to what is behind them, the others are blended over it
-- The pictures of one with a framerate go on ten times a second and the last one is never shown (the game's CSprite::AnimateThink).
local cos, sin, sqrt, floor, max, min = math.cos, math.sin, math.sqrt, math.floor, math.max, math.min

local TRACES = 6                                            -- lines of sight a frame; each glow is looked at again after LOOK seconds
local LOOK, GLOW_AT = 0.1, 16                               -- a glow is drawn this near (and that much smaller): in front of walls, behind the gun
local list, on, ready = {}, {}, false                       -- sprites; the ones the renderer shows now
local last = 0                                              -- the glow that got the last line of sight: the next frame goes on after it
local out = {}

local function draw(ex, ey, ez, yaw, pitch, zoomTan)      -- called by BSP.camera, once a frame
    local cp, now = cos(pitch), clock
    local fx, fy, fz = cos(yaw) * cp, sin(yaw) * cp, sin(pitch)
    local wide = 1.15 * zoomTan                             -- tan of the angle to the corner of the screen
    local traces, from, n = TRACES, last, 0
    last = 0
    for i = 1, #list do
        local s = list[i]
        local dx, dy, dz = s.x - ex, s.y - ey, s.z - ez
        local ahead = dx * fx + dy * fy + dz * fz
        local show, near, scale, bright = false, 1, s.scale, 1
        if ahead > -s.r then
            local dd = dx * dx + dy * dy + dz * dz
            show = sqrt(max(0, dd - ahead * ahead)) < ahead * wide + s.r * 1.6
            if show and s.glow then
                local d = sqrt(dd)
                if traces > 0 and i > from and now >= s.look then
                    traces, s.look = traces - 1, now + LOOK
                    if traces == 0 then last = i end
                    local k = d > 8 and 1 - 8 / d or 0      -- (the last 8 units don't count: most lamps have their glow in the brush)
                    s.seen = BSP.glowSight(ex, ey, ez, ex + dx * k, ey + dy * k, ez + dz * k) and not smokeBlocks(ex, ey, ez, s.x, s.y, s.z)
                end
                show = s.seen and ahead > 1
                if s.fades then
                    bright = max(0.05, min(1, 19000 / dd))
                    scale = scale * d / 200
                end
                near = min(1, GLOW_AT / max(d, 1))
            end
        end
        if show then
            out[n + 1], out[n + 2], out[n + 3], out[n + 4] = i - 1, ex + dx * near, ez + dz * near, -(ey + dy * near)
            out[n + 5], out[n + 6], out[n + 7] = scale * near, bright, s.fps > 0 and floor(floor(now * 10) / 10 * s.fps) % s.frames or 0
            n = n + 7
            on[i] = true
        elseif on[i] then
            out[n + 1], out[n + 2], out[n + 3], out[n + 4], out[n + 5], out[n + 6], out[n + 7] = i - 1, 0, 0, 0, 0, 0, 0
            n = n + 7
            on[i] = false
        end
    end
    if n == 0 then return end
    for i = #out, n + 1, -1 do out[i] = nil end
    fxSprites(out, math.deg(yaw) + 90, -math.deg(pitch))
end

GM.on('createHud', function()
    if ready or not V.shader or not BSP or #BSP.sprites == 0 or not checkFileExists('models/fx/map_sprites.txt') then return end
    for _, name in ipairs({ 'Mesh:away3d.entities', 'Geometry:away3d.core.base', 'SubGeometry:away3d.core.base', 'ColorTransform:openfl.geom',
        'TextureMaterial:away3d.materials', 'RectangleBitmapTexture:away3d.textfield', 'FloatVector:openfl._Vector', 'IntVector:openfl._Vector',
        'BitmapData:openfl.display', 'NullBounds:away3d.bounds' }) do
        addHaxeLibrary(string.match(name, '^[^:]+'), string.match(name, '[^:]+$'))
    end
    runHaxeCode([==[
        var W3 = game.variables.get('w3');
        var MS = { geoms: new IntMap(), all: new IntMap() };
        // pictures: a line "u0 v0 u1 v1 half-width half-height roll" each; sprites: a line "first-picture upright additive red green blue alpha own-material" each
        createCallback('fxSpritesInit', function(pictures:String, sprites:String) {
            try {
                var bmp = game.variables.get('csRaw').bitmap('cstrike/generated/fx/map_sprites');
                if (bmp == null) return 'no picture';
                var tex = new RectangleBitmapTexture(bmp);
                var n = 0;
                for (line in pictures.split('\n')) {
                    var f = line.split(' ').map(Std.parseFloat);
                    var c = Math.cos(f[6]); var s = Math.sin(f[6]);
                    var wc = f[4] * c; var ws = f[4] * s; var hc = f[5] * c; var hs = f[5] * s;
                    var sub = new SubGeometry();
                    sub.updateVertexData(new FloatVector(0, false, [-wc - hs, hc - ws, 0.0, wc - hs, ws + hc, 0.0, wc + hs, ws - hc, 0.0, hs - wc, -ws - hc, 0.0], true));
                    sub.updateUVData(new FloatVector(0, false, [f[0], f[1], f[2], f[1], f[2], f[3], f[0], f[3]], true));
                    sub.updateIndexData(new IntVector(0, false, [0, 1, 2, 0, 2, 3], true));
                    var g = new Geometry();
                    g.addSubGeometry(sub);
                    MS.geoms.set(n, g);
                    n++;
                }
                var mats = new StringMap();
                n = 0;
                for (line in sprites.split('\n')) {
                    var f = line.split(' ').map(Std.parseFloat);
                    var key = f[7] > 0 ? line + ' ' + n : line;
                    var mat = mats.get(key);
                    if (mat == null) {
                        mat = new TextureMaterial(tex, true, false, false);
                        mat.bothSides = true;
                        if (f[2] > 0) mat.blendMode = 0;            // BlendMode.ADD
                        else if (f[6] >= 1) mat.alphaThreshold = 0.5;
                        else mat.alphaBlending = true;
                        mat.colorTransform = new ColorTransform(f[3], f[4], f[5], f[6]);
                        mats.set(key, mat);
                    }
                    var m = new Mesh(MS.geoms.get(Std.int(f[0])), mat);
                    m.bounds = new NullBounds(true);
                    m.visible = false;
                    W3.view.scene.addChild(m);
                    MS.all.set(n, { m: m, first: Std.int(f[0]), shown: 0, upright: f[1] > 0, own: f[7] > 0, alpha: f[6] });
                    n++;
                }
                return 'ok ' + n;
            } catch (e:Dynamic) { return 'error: ' + Std.string(e); }
        });
        // seven numbers a sprite: number, x, y, z, scale (0 = hide), brightness, picture
        createCallback('fxSprites', function(d, turn:Float, tilt:Float) {
            var it = d.iterator();                                  // (an iterator: d[i] of a long array is slow on the older script engines)
            for (q in 0...Std.int(d.length / 7)) {
                var s = MS.all.get(Std.int(it.next()));
                var m = s.m;
                var x = it.next(); var y = it.next(); var z = it.next();
                var scale = it.next(); var bright = it.next(); var pic = Std.int(it.next());
                m.visible = scale > 0;
                if (scale <= 0) continue;
                m.x = x; m.y = y; m.z = z;
                m.scaleX = scale; m.scaleY = scale;
                m.rotationY = turn;
                m.rotationX = s.upright ? 0 : tilt;
                if (s.own) m.material.alpha = s.alpha * bright;
                if (pic != s.shown) { s.shown = pic; m.geometry = MS.geoms.get(s.first + pic); }
            }
        });
    ]==])
    if type(fxSpritesInit) ~= 'function' then return end

    local pictures, kinds, size, kind = {}, {}, nil, nil
    for line in string.gmatch(getTextFromFile('models/fx/map_sprites.txt'), '[^\r\n]+') do
        local f = {}
        for w in string.gmatch(line, '%S+') do f[#f + 1] = tonumber(w) or w end
        if not size then size = f
        elseif #f == 6 then                                   -- (a sprite; a picture has four numbers. The name can be a number too: 1.spr)
            kind = { first = {}, frames = f[3], w = f[4], h = f[5], upright = f[6] == 0 or f[6] == 1 }
            kinds[string.match(line, '%S+')] = kind
        else
            kind[#kind + 1] = table.concat({ f[1] / size[1], f[2] / size[2], (f[1] + f[3]) / size[1], (f[2] + f[4]) / size[2], f[3] / 2, f[4] / 2 }, ' ')
        end
    end
    local function firstPicture(k, roll)                      -- (a sprite that is turned has pictures of its own)
        if k.upright then roll = 0 end
        if not k.first[roll] then
            k.first[roll] = #pictures
            for _, p in ipairs(k) do pictures[#pictures + 1] = p .. ' ' .. math.rad(roll) end
        end
        return k.first[roll]
    end
    local rows, missing = {}, {}
    for _, r in ipairs(BSP.sprites) do
        local x, y, z, name, mode, amt, red, green, blue, scale, fps, fx, roll = unpack(r)
        local k = kinds[name]
        if k then
            local fades = mode == 3 and fx ~= 14
            list[#list + 1] = { x = x, y = y, z = z, scale = scale, r = max(k.w, k.h) / 2 * scale, glow = mode == 3, fades = fades, look = 0,
                seen = false, fps = k.frames > 2 and fps or 0, frames = k.frames - 1 }
            rows[#rows + 1] = table.concat({ firstPicture(k, roll or 0), k.upright and 1 or 0, (mode == 3 or mode == 5) and 1 or 0, red / 255, green / 255, blue / 255,
                amt / 255, fades and 1 or 0 }, ' ')
        else missing[name] = true end
    end
    for name in pairs(missing) do debugPrint('map sprite ' .. name .. ' is missing') end
    if #rows == 0 then return end
    RAW.get('image', 'cstrike/generated/fx/map_sprites')
    local said = tostring((fxSpritesInit(table.concat(pictures, '\n'), table.concat(rows, '\n'))))
    ready = string.sub(said, 1, 2) == 'ok'
    if ready then BSP.drawSprites = draw else debugPrint('map sprites off: ' .. said) end
end, true)
