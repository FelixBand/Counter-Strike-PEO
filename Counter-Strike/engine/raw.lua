-- (engine/raw) The original game files, read as they are: put the `cstrike` and/or `valve` folder of Counter-Strike 1.6 in the folder of this mod.
-- RAW.text, RAW.image and RAW.sound make what the game asks for (maps/<map>/mesh.txt, images/skybox/..., sounds/...) out of them at that moment; none
-- of those files exist. When something is missing or broken the game goes on without it and says so.
-- Lua strings reach Haxe only up to their first zero byte, so binary data crosses as base64. Pictures never cross: Haxe takes the pixels out of the file.
RAW = { on = false, dir = 'mods/Counter-Strike/', games = { 'cstrike', 'valve' }, host = {}, loops = {} }
local mod = 'mods/' .. tostring(currentModDirectory) .. '/'   -- (the folder may have another name; a map pack makes this the current mod first)
if checkFileExists(mod .. 'scripts/counter-strike.lua', true) then RAW.dir = mod end
if getVar and getVar('csPack') then RAW.pack = 'mods/' .. getVar('csPack') .. '/' end      -- the map comes from a pack: its cstrike and valve count too
local floor, byte, char, sub, lower, concat = math.floor, string.byte, string.char, string.sub, string.lower, table.concat

-- ===== base64 ===============================================================================================================
local ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local VALUE, PAIR = {}, {}                                  -- character -> its 6 bits; 12 bits -> two characters
for i = 1, 64 do VALUE[byte(ALPHABET, i)] = i - 1 end
VALUE[61] = 0
for i = 0, 4095 do
    local a, b = floor(i / 64) + 1, i % 64 + 1
    PAIR[i] = sub(ALPHABET, a, a) .. sub(ALPHABET, b, b)
end
RAW.pair = PAIR
function RAW.decode(s)
    local out, n, t, k = {}, 0, {}, 0
    for i = 1, #s, 4 do
        local a, b, c, d = byte(s, i, i + 3)
        local v = VALUE[a] * 262144 + VALUE[b] * 4096 + VALUE[c] * 64 + VALUE[d]
        local x, y = floor(v / 65536), floor(v / 256) % 256
        t[k + 1], t[k + 2], t[k + 3] = x, y, v % 256
        k = k + 3
        if k == 3072 then n = n + 1 out[n] = char(unpack(t, 1, k)) k = 0 end
    end
    if k > 0 then out[n + 1] = char(unpack(t, 1, k)) end
    local all = concat(out)
    if sub(s, -2) == '==' then return sub(all, 1, -3) elseif sub(s, -1) == '=' then return sub(all, 1, -2) end
    return all
end
function RAW.encode(t, n)                                   -- t: bytes as numbers, t[1] .. t[n]
    local out, k = {}, 0
    n = n or #t
    for i = 1, n, 3 do
        local a, b, c = t[i], t[i + 1] or 0, t[i + 2] or 0
        if i + 1 > n then b = 0 end
        if i + 2 > n then c = 0 end
        out[k + 1], out[k + 2] = PAIR[a * 16 + floor(b / 16)], PAIR[b % 16 * 256 + c]
        k = k + 2
    end
    local s, rest = concat(out), n % 3
    if rest == 1 then return sub(s, 1, -3) .. '==' elseif rest == 2 then return sub(s, 1, -2) .. '=' end
    return s
end

-- the CRC-32 of a chunk of a PNG that comes in base64, for csRawPic (GZip gives it too, five times as slow)
local crcs
function csRawCrc(s)
    if not bit then return '' end
    local bxor, band, rshift = bit.bxor, bit.band, bit.rshift
    if not crcs then
        crcs = {}
        for i = 0, 255 do
            local c = i
            for _ = 1, 8 do c = band(c, 1) == 1 and bxor(rshift(c, 1), 0xEDB88320) or rshift(c, 1) end
            crcs[i] = c
        end
    end
    local crc, n = -1, #s
    for i = 1, n, 4 do
        local a, b, c, d = byte(s, i, i + 3)
        local v = VALUE[a] * 262144 + VALUE[b] * 4096 + VALUE[c] * 64 + VALUE[d]
        crc = bxor(rshift(crc, 8), crcs[band(bxor(crc, rshift(v, 16)), 255)])
        if c ~= 61 then crc = bxor(rshift(crc, 8), crcs[band(bxor(crc, rshift(v, 8)), 255)]) end
        if d ~= 61 then crc = bxor(rshift(crc, 8), crcs[band(bxor(crc, v), 255)]) end
    end
    return bit.tohex(bit.bnot(crc))
end

-- ===== the game's own side ==================================================================================================
-- RAW.host: list(dir) -> names, one a line; read(path, offset, length) -> base64; pic(key, width, height, commands) -> '' or the error;
-- sound(key, path) -> where it loops from (ms), -1 when it does not, or the error. (The tests put their own in its place.)
function RAW.haxe()
    for _, l in ipairs({ 'BitmapData:openfl.display', 'ByteArrayData:openfl.utils', 'Rectangle:openfl.geom', 'Point:openfl.geom', 'Matrix:openfl.geom', 'BytesOutput:haxe.io',
                         'GZip:lime._internal.format', 'FlxAtlasFrames:flixel.graphics.frames', 'Base64:haxe.crypto', 'StringMap:haxe.ds', 'Sound:openfl.media' }) do
        addHaxeLibrary(string.match(l, '^[^:]+'), string.match(l, '[^:]+$'))
    end
    runHaxeCode([==[
        var RAWH = { pics: new StringMap(), files: new StringMap(), sounds: new StringMap() };
        game.variables.set('csRaw', RAWH);                  // (other scripts: game.variables.get('csRaw').pics.get(key))
        createCallback('csRawList', function(dir:String) {
            try { return sys.FileSystem.readDirectory(dir).join('\n'); } catch (e:Dynamic) { return ''; }
        });
        function rawPart(path, at, length) {                // length < 0: up to the end
            var f = RAWH.files.get(path);
            if (f == null) { f = sys.io.File.read(path, true); RAWH.files.set(path, f); }
            var size = sys.FileSystem.stat(path).size;
            if (length < 0) length = size - at;
            if (at < 0 || length < 0 || length > size - at) throw 'the file is too short';
            f.seek(at, sys.io.FileSeek.SeekBegin);
            return f.read(length);
        }
        createCallback('csRawRead', function(path:String, at:Int, length:Int) {
            try { return Base64.encode(rawPart(path, at, length)); } catch (e:Dynamic) { return '!' + Std.string(e); }
        });
        // in place of BitmapData.fromFile(Paths.modsImages(key)): the picture made by RAW.get('image', key) when there is one. (Lua has to ask for it first)
        RAWH.bitmap = function(key) {
            var p = RAWH.pics.get(key);
            return p != null ? p : BitmapData.fromFile(Paths.modsImages(key));
        };
        // for sprites: from here on Paths.image(key), and with it makeLuaSprite, takes this picture
        // (xml: the names of the pictures in it, for makeAnimatedLuaSprite)
        createCallback('csRawShare', function(key:String, xml:String) {
            var g = Paths.bitmapToGraphic(Paths.modsImages(key), RAWH.pics.get(key));
            Paths.currentTrackedAssets.set(Paths.modsImages(key), g);
            if (xml != '') FlxAtlasFrames.fromSparrow(g, xml);
        });
        // in place of Paths.sound(key): the sound loaded by RAW.get('sound', key) when there is one (null: its file is broken and there is no other)
        RAWH.sound = function(key) { return RAWH.sounds.exists(key) ? RAWH.sounds.get(key) : Paths.sound(key); };
        // Reads the chunks of a .wav (8 or 16 bit PCM, like the engine) and gives the game only the ones it needs, with sizes that are true.
        createCallback('csRawSound', function(key:String, path:String) {
            try {
                var d = sys.io.File.getBytes(path);
                if (d.length < 44 || d.getInt32(0) != 0x46464952 || d.getInt32(8) != 0x45564157) throw 'no .wav';
                var at = 12; var format = -1; var data = -1; var size = 0; var loop = -1; var chunks = 0;
                while (at + 8 <= d.length && chunks++ < 64) {
                    var tag = d.getInt32(at); var n = d.getInt32(at + 4);
                    at += 8;
                    if (n < 0 || n > d.length - at) n = d.length - at;
                    if (tag == 0x20746d66 && n >= 16) format = at;                                  // 'fmt '
                    else if (tag == 0x61746164 && data < 0) { data = at; size = n; }                // 'data'
                    else if (tag == 0x20657563 && n >= 28 && d.getInt32(at) > 0) loop = d.getInt32(at + 24);        // 'cue ': the loop starts at its first point
                    at += n + (n & 1);
                }
                if (format < 0 || size < 4) throw 'no sound in it';
                var channels = d.getUInt16(format + 2); var rate = d.getInt32(format + 4); var bits = d.getUInt16(format + 14);
                if (d.getUInt16(format) != 1 || (bits != 8 && bits != 16) || channels < 1 || channels > 2 || rate < 4000 || rate > 96000) throw 'not 8 or 16 bit PCM';
                var frame = Std.int(channels * bits / 8);
                size -= size % frame;
                if (channels == 2) {                                                        // a voice in stereo has no left and right in the world: one channel of it
                    var half = Std.int(frame / 2); var n = Std.int(size / frame);
                    for (i in 0...n) d.blit(data + i * half, d, data + i * frame, half);
                    size = n * half; frame = half; channels = 1;
                }
                var out = new BytesOutput();
                out.writeInt32(0x46464952); out.writeInt32(36 + size); out.writeInt32(0x45564157);
                out.writeInt32(0x20746d66); out.writeInt32(16); out.writeUInt16(1); out.writeUInt16(1);
                out.writeInt32(rate); out.writeInt32(rate * frame); out.writeUInt16(frame); out.writeUInt16(bits);
                out.writeInt32(0x61746164); out.writeInt32(size); out.writeFullBytes(d, data, size);
                var bytes = out.getBytes();
                var made = new Sound();
                made.loadCompressedDataFromByteArray(ByteArrayData.fromBytes(bytes), bytes.length);
                if (!(made.length > 0)) throw 'no sound';
                RAWH.sounds.set(key, made);
                return loop >= 0 && loop < size / frame ? loop * 1000 / rate : -1;
            } catch (e:Dynamic) {
                RAWH.sounds.set(key, null);
                return Std.string(e);
            }
        });
        createCallback('csRawClose', function() {
            var it = RAWH.files.iterator();
            while (it.hasNext()) try { it.next().close(); } catch (e:Dynamic) {}
            RAWH.files = new StringMap();
            RAWH.pics = new StringMap();
        });
        // (a size out of a broken file could ask for all the memory there is)
        function rawFits(w, h) { if (!(w > 0 && h > 0 && w <= 16384 && h <= 16384 && w * 1.0 * h <= 67108864)) throw 'a picture of ' + w + ' x ' + h; }
        // A picture out of raw pixels: the bytes of a PNG around them, so that the game's own (native) reader does the work.
        // kind 3: a byte per pixel into the palette (r g b a of 256 colours); 2: r g b; 6: r g b a
        function rawPng(pixels, at, w, h, kind, palette) {
            rawFits(w, h);
            var row = kind == 3 ? w : kind == 2 ? w * 3 : w * 4;
            var lines = haxe.io.Bytes.alloc((row + 1) * h);
            for (y in 0...h) lines.blit(y * (row + 1) + 1, pixels, at + y * row, row);
            var out = new BytesOutput();
            out.bigEndian = true;
            out.write(haxe.io.Bytes.ofHex('89504e470d0a1a0a'));
            var head = haxe.io.Bytes.alloc(13);
            head.set(2, w >> 8); head.set(3, w & 255); head.set(6, h >> 8); head.set(7, h & 255); head.set(8, 8); head.set(9, kind);
            var names = ['IHDR'];
            var parts = [head];
            if (kind == 3) {
                var rgb = haxe.io.Bytes.alloc(768);
                if (palette.length == 768) { names.push('PLTE'); parts.push(palette); }
                else {
                    var solid = haxe.io.Bytes.alloc(256);
                    for (i in 0...256) { rgb.blit(i * 3, palette, i * 4, 3); solid.set(i, palette.get(i * 4 + 3)); }
                    names.push('PLTE'); parts.push(rgb);
                    names.push('tRNS'); parts.push(solid);
                }
            }
            // the pixels as they are, in blocks that are not compressed. (The checksum at their end is left out: in an IDAT of its own it is only a warning)
            var blocks = Std.int((lines.length + 65534) / 65535);
            var data = haxe.io.Bytes.alloc(2 + lines.length + 5 * blocks);
            data.set(0, 0x78); data.set(1, 1);
            var p = 2;
            for (i in 0...blocks) {
                var from = i * 65535;
                var l = lines.length - from;
                if (l > 65535) l = 65535;
                data.set(p + 1, l & 255); data.set(p + 2, l >> 8); data.set(p + 3, 255 - (l & 255)); data.set(p + 4, 255 - (l >> 8));
                data.blit(p + 5, lines, from, l);
                p += 5 + l;
            }
            names.push('IDAT'); parts.push(data);
            names.push('IDAT'); parts.push(haxe.io.Bytes.ofHex('010000ffff00000000'));
            names.push('IEND'); parts.push(haxe.io.Bytes.alloc(0));
            for (i in 0...names.length) {
                var part = parts[i];
                var c = haxe.io.Bytes.alloc(part.length + 4);
                c.blit(0, haxe.io.Bytes.ofString(names[i]), 0, 4);
                c.blit(4, part, 0, part.length);
                out.writeInt32(part.length); out.write(c);
                var crc = part.length > 4096 ? Std.string(parentLua.call('csRawCrc', [Base64.encode(c)])) : '';
                if (crc.length == 8) out.write(haxe.io.Bytes.ofHex(crc));
                else {                                      // a .gz ends with the very CRC-32 that a PNG wants, and this one is native
                    var zipped = GZip.compress(c);
                    out.writeInt32(zipped.getInt32(zipped.length - 8));
                }
            }
            var made = BitmapData.fromBytes(ByteArrayData.fromBytes(out.getBytes()));
            if (made == null || made.width != w) throw 'no picture out of ' + w + ' x ' + h;
            return made;
        }
        // 0xaarrggbb in two halves: parseInt stops at 0x7fffffff
        function rawColour(s) { return (Std.parseInt('0x' + s.substr(2, 4)) << 16) | Std.parseInt('0x' + s.substr(6)); }
        // commands, one a line, their words apart by tabs (see RAW.picture)
        createCallback('csRawPic', function(key:String, w:Int, h:Int, commands:String) {
            var line = '';
            try {
                rawFits(w, h);
                var page = new BitmapData(w, h, true, 0);
                var slots = new StringMap();
                for (one in commands.split('\n')) {
                    line = one;
                    var c = line.split('\t');
                    var op = c[0];
                    if (op == 'copy' || op == 'wrap') {
                        var from = slots.get(c[1]);
                        var x = Std.parseInt(c[2]); var y = Std.parseInt(c[3]);
                        if (op == 'copy') {
                            page.copyPixels(from, c.length > 4 ? new Rectangle(Std.parseInt(c[4]), Std.parseInt(c[5]), Std.parseInt(c[6]), Std.parseInt(c[7])) : from.rect, new Point(x, y));
                        } else {                            // with a border of p pixels that repeats the other side
                            var p = Std.parseInt(c[4]);
                            var tw = from.width; var th = from.height;
                            var tile = new BitmapData(tw + 2 * p, th + 2 * p, true, 0);     // (a copy within the page itself would first clone all of it)
                            tile.copyPixels(from, from.rect, new Point(p, p));
                            tile.copyPixels(from, new Rectangle(tw - p, 0, p, th), new Point(0, p));
                            tile.copyPixels(from, new Rectangle(0, 0, p, th), new Point(p + tw, p));
                            tile.copyPixels(tile, new Rectangle(0, th, tw + 2 * p, p), new Point(0, 0));
                            tile.copyPixels(tile, new Rectangle(0, p, tw + 2 * p, p), new Point(0, p + th));
                            page.copyPixels(tile, tile.rect, new Point(x, y));
                        }
                    } else if (op == 'indexed') {           // slot path offset w h palette (an offset in the file, or base64 of 256 x r g b a)
                        var iw = Std.parseInt(c[4]); var ih = Std.parseInt(c[5]);
                        var pal = c[6].length > 12 ? Base64.decode(c[6]) : rawPart(c[2], Std.parseInt(c[6]), 768);
                        slots.set(c[1], rawPng(rawPart(c[2], Std.parseInt(c[3]), iw * ih), 0, iw, ih, 3, pal));
                    } else if (op == 'pixels') {            // slot w h channels(3, 4) base64
                        slots.set(c[1], rawPng(Base64.decode(c[5]), 0, Std.parseInt(c[2]), Std.parseInt(c[3]), c[4] == '4' ? 6 : 2, null));
                    } else if (op == 'raw') {               // slot path offset w h: b g r a. (Red and blue stay swapped: it is for the scope, which is black)
                        slots.set(c[1], rawPng(rawPart(c[2], Std.parseInt(c[3]), Std.parseInt(c[4]) * Std.parseInt(c[5]) * 4), 0, Std.parseInt(c[4]), Std.parseInt(c[5]), 6, null));
                    } else if (op == 'file') {              // slot image: a picture of the mod itself
                        slots.set(c[1], BitmapData.fromFile(Paths.modsImages(c[2])));
                    } else if (op == 'draw') {              // slot, and where it goes: the matrix a b c d x y
                        page.draw(slots.get(c[1]), new Matrix(Std.parseFloat(c[2]), Std.parseFloat(c[3]), Std.parseFloat(c[4]), Std.parseFloat(c[5]), Std.parseFloat(c[6]), Std.parseFloat(c[7])), null, null, null, true);
                    } else if (op == 'clear') {             // colour of the page (0xaarrggbb)
                        page.fillRect(page.rect, rawColour(c[1]));
                    } else if (op == 'rect') {              // x y w h colour (0xaarrggbb)
                        page.fillRect(new Rectangle(Std.parseInt(c[1]), Std.parseInt(c[2]), Std.parseInt(c[3]), Std.parseInt(c[4])), rawColour(c[5]));
                    }
                }
                RAWH.pics.set(key, page);
                return '';
            } catch (e:Dynamic) { return line.substr(0, 80) + ': ' + Std.string(e); }
        });
    ]==])
    local H = RAW.host
    H.list, H.read, H.pic, H.share, H.sound, H.close = csRawList, csRawRead, csRawPic, csRawShare, csRawSound, csRawClose
end

-- ===== files ================================================================================================================
local listed, warnedNoList = {}, false                      -- folder -> { lower case name = its name }
local function names(dir)
    local t = listed[dir]
    if not t then
        t = {}
        local list = RAW.host and RAW.host.list
        if type(list) ~= 'function' then
            if not warnedNoList then debugPrint('original files: folder listing is unavailable') warnedNoList = true end
            return t
        end
        for name in string.gmatch(list(dir) or '', '[^\r\n]+') do t[lower(name)] = name end
        listed[dir] = t
    end
    return t
end
-- the file in cstrike, else in valve, whatever its capitals: "maps/de_dust2.bsp" -> its path, or nil. Never leaves those folders.
local function places()                                     -- the folders to look in, the first wins
    local out = {}
    for _, game in ipairs(RAW.games) do
        for _, dir in ipairs({ RAW.dir, RAW.pack }) do
            local name = names(dir)[game]
            out[#out + 1] = name and dir .. name
        end
    end
    return out
end
function RAW.find(file)
    file = string.gsub(file, '\\', '/')
    for _, dir in ipairs(places()) do
        local ok = true
        for part in string.gmatch(file, '[^/]+') do
            local name = part ~= '..' and part ~= '.' and names(dir)[lower(part)]
            if not name then ok = false break end
            dir = dir .. '/' .. name
        end
        if ok then return dir end
    end
end
function RAW.list(dir)                                      -- { name (lower case) = path } of a folder, of both games; cstrike goes first
    local out, from = {}, places()
    for i = #from, 1, -1 do
        local at = from[i]
        for part in string.gmatch(dir, '[^/]+') do
            local name = names(at)[lower(part)]
            if not name then at = nil break end
            at = at .. '/' .. name
        end
        for low, name in pairs(at and names(at) or {}) do out[low] = at .. '/' .. name end
    end
    return out
end
-- the bytes of a file (its path as RAW.find gives it), or a part of them
function RAW.read(path, at, length)
    local s = RAW.host.read(path, at or 0, length or -1)
    if not s or sub(s, 1, 1) == '!' then error(path .. ': ' .. tostring(s), 0) end
    return RAW.decode(s)
end

-- ===== numbers in a string of bytes (offsets count from 0, as in the headers of the formats) =====================================
function RAW.u8(s, o) return byte(s, o + 1) end
function RAW.u16(s, o) local a, b = byte(s, o + 1, o + 2) return a + b * 256 end
function RAW.i16(s, o) local a, b = byte(s, o + 1, o + 2) a = a + b * 256 return a < 32768 and a or a - 65536 end
function RAW.i32(s, o)
    local a, b, c, d = byte(s, o + 1, o + 4)
    a = a + b * 256 + c * 65536 + d * 16777216
    return a < 2147483648 and a or a - 4294967296
end
function RAW.f32(s, o)
    local a, b, c, d = byte(s, o + 1, o + 4)
    local e, m = d % 128 * 2 + floor(c / 128), (c % 128) * 65536 + b * 256 + a
    if e == 0 and m == 0 then return 0 end
    local v = e == 0 and math.ldexp(m, -149) or math.ldexp(m + 8388608, e - 150)
    return d < 128 and v or -v
end
function RAW.str(s, o, n)                                   -- a name of at most n characters
    s = sub(s, o + 1, o + n)
    local zero = string.find(s, '\0', 1, true)
    return zero and sub(s, 1, zero - 1) or s
end

-- ===== what the mod asks for ================================================================================================
-- RAW.text / RAW.image / RAW.sound hold { pattern, has, make }: `has(captures of the pattern)` says, quickly, whether the originals can give it;
-- `make(captures)` gives the text (text), makes the picture with RAW.picture (image: true), or loads the .wav and gives its path (sound);
-- false: there is none. RAW.loops[key]: a loaded sound that loops, and from where (ms).
RAW.text, RAW.image, RAW.sound = {}, {}, {}
local made, failed = {}, {}
local function provider(kind, path)
    if not RAW.on or failed[kind .. path] then return end
    for _, p in ipairs(RAW[kind]) do
        local c = { string.match(path, p[1]) }
        if c[1] then
            local ok, has = pcall(p.has, unpack(c))
            if ok and has then return p, c end
        end
    end
end
function RAW.has(kind, path) return provider(kind, path) ~= nil end
function RAW.get(kind, path)                                -- nil: there is none
    if made[kind .. path] then return made[kind .. path] end
    local p, c = provider(kind, path)
    if not p then return end
    local ok, r = pcall(p.make, unpack(c))
    if ok and r then
        made[kind .. path] = r                              -- (until RAW.finish: some are asked for more than once)
        return r
    end
    failed[kind .. path] = true
    if ok and r == false then return end
    debugPrint('original files: no ' .. path .. ' (' .. tostring(r) .. ')')
end
-- A picture for the image `key` (as Paths.modsImages takes it), out of commands for the game: { 'indexed', slot, path, offset, w, h, palette }, ...
-- see csRawPic. Haxe finds it in game.variables.get('csRaw').pics.
function RAW.picture(key, w, h, commands)
    local lines = {}
    for i, c in ipairs(commands) do lines[i] = concat(c, '\t') end
    local err = RAW.host.pic(key, w, h, concat(lines, '\n'))
    if err ~= '' then error(tostring(err), 0) end
    return true
end
local shared = {}
function RAW.share(key)                                     -- before makeLuaSprite & co: the picture `key` out of the originals, when they have it
    if not shared[key] and RAW.get('image', key) then RAW.host.share(key, RAW.get('text', 'images/' .. key .. '.xml') or '') end
    shared[key] = true
end
function RAW.module(name)                                   -- a part of engine/raw/, loaded when it is first needed
    RAW.modules = RAW.modules or {}
    if not RAW.modules[name] then
        local path = 'engine/raw/' .. name .. '.lua'
        RAW.modules[name] = assert(loadstring(RAW.file(path), '@' .. path))() or true
    end
    return RAW.modules[name]
end

function RAW.finish()                                      -- the map stands: close the files, let the big tables go
    if RAW.host.close then RAW.host.close() end
    for key in pairs(made) do if string.sub(key, 1, 5) ~= 'sound' then made[key] = nil end end      -- (the pictures are gone too)
    for _, m in pairs(RAW.modules or {}) do if type(m) == 'table' and m.drop then m.drop() end end
end

function RAW.world() end                                    -- (map) -> what is in it, section by section (see raw/world.lua)
function RAW.start()
    RAW.file, RAW.exists = getTextFromFile, checkFileExists -- the files of the mod itself
    local file, exists = getTextFromFile, checkFileExists
    if not RAW.host.read then RAW.haxe() end
    if type(RAW.host.list) ~= 'function' then return end
    for _, game in ipairs(RAW.games) do RAW.on = RAW.on or names(RAW.dir)[game] ~= nil end
    if not RAW.on then
        if exists('weeks/cstrike-maps.json') then pcall(RAW.module, 'custom') end       -- (the folders are gone: so are their maps in Freeplay)
        return
    end
    getTextFromFile = function(path, ...) return RAW.get('text', path) or file(path, ...) end
    checkFileExists = function(path, ...)
        local image, sound = string.match(path, '^images/(.*)%.png$'), string.match(path, '^sounds/(.*)%.ogg$')
        if RAW.has('text', path) or image and RAW.has('image', image) or sound and RAW.has('sound', sound) then return true end
        return exists(path, ...)
    end
    for _, part in ipairs({ 'mesh', 'world', 'players', 'viewmodels', 'sprites', 'sounds', 'custom' }) do
        if exists('engine/raw/' .. part .. '.lua') then     -- (a part that does not start: the game goes on without it)
            local ok, err = pcall(RAW.module, part)
            if not ok then debugPrint('original files: ' .. part .. ' is off: ' .. tostring(err)) RAW.failed = (RAW.failed or '') .. part .. ': ' .. tostring(err) .. '\n' end
        end
    end
end
RAW.start()
