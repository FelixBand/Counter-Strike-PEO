-- (engine/raw) The original game files, read as they are: put the `cstrike` and/or `valve` folder of Counter-Strike 1.6 in the folder of this mod.
-- RAW.text, RAW.image and RAW.sound make what the game asks for (maps/<map>/mesh.txt, images/skybox/..., sounds/...) out of them at that moment; none
-- of those files exist. When something is missing or broken the game goes on without it and says so.
-- Lua strings reach Haxe only up to their first zero byte, so binary data crosses as base64. Pictures never cross: Haxe takes the pixels out of the file.
RAW = { on = false, dir = 'mods/Counter-Strike/', games = { 'cstrike', 'valve' }, host = {}, loops = {} }
local mod = 'mods/' .. tostring(currentModDirectory) .. '/'   -- (the folder may have another name; a map pack makes this the current mod first)
if checkFileExists(mod .. 'scripts/counter-strike.lua', true) then RAW.dir = mod end
-- the "HD Models" setting of the mod (data/settings.json, "hd"): the folders cstrike_hd and valve_hd, the improved models, pictures and sounds of the games, are looked in before cstrike and valve
RAW.hd = false
if getModSetting then
    local ok, on = pcall(getModSetting, 'hd', tostring(currentModDirectory))
    RAW.hd = ok and on == true
end
if RAW.hd then RAW.games = { 'cstrike_hd', 'cstrike', 'valve_hd', 'valve' } end      -- (each HD folder is looked in just before its own: cstrike_hd, cstrike, valve_hd, valve)
if getVar and getVar('csPack') then RAW.pack = 'mods/' .. getVar('csPack') .. '/' end      -- the map comes from a pack: its cstrike and valve count too
local floor, byte, char, sub, lower, concat = math.floor, string.byte, string.char, string.sub, string.lower, table.concat
local clock = os.clock
local function say(text) if type(RAW.host.say) == 'function' then RAW.host.say(text) end end       -- a line in the terminal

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
    for _, l in ipairs({ 'BitmapData:openfl.display', 'ByteArrayData:openfl.utils', 'Rectangle:openfl.geom', 'Point:openfl.geom', 'Matrix:openfl.geom', 'BytesOutput:haxe.io', 'Bytes:haxe.io',
                         'GZip:lime._internal.format', 'FlxAtlasFrames:flixel.graphics.frames', 'Base64:haxe.crypto', 'StringMap:haxe.ds', 'Sound:openfl.media' }) do
        addHaxeLibrary(string.match(l, '^[^:]+'), string.match(l, '[^:]+$'))
    end
    -- the file system, as a script may reach it: by its full name (0.14.9), else imported (0.14.8, whose scripts know no packages by name)
    runHaxeCode([==[
        try {
            game.variables.set('csFS', sys.FileSystem);
            game.variables.set('csFile', sys.io.File);
            game.variables.set('csSeek', sys.io.FileSeek);
        } catch (e:Dynamic) {}
    ]==])
    if not getVar('csFS') then
        pcall(runHaxeCode, [==[
            import sys.FileSystem;
            import sys.io.File;
            import sys.io.FileSeek;
            game.variables.set('csFS', FileSystem);
            game.variables.set('csFile', File);
            game.variables.set('csSeek', FileSeek);
        ]==])
    end
    runHaxeCode([==[
        var FS = game.variables.get('csFS'); var FSFile = game.variables.get('csFile'); var FSSeek = game.variables.get('csSeek');
        var RAWH = { pics: new StringMap(), files: new StringMap(), sounds: new StringMap() };
        game.variables.set('csRaw', RAWH);                  // (other scripts: game.variables.get('csRaw').pics.get(key))
        createCallback('csRawRoot', function() {            // folders that may hold mods/ (on a Mac the working folder is not the one of mods/), one a line
            var out = [];
            try { out.push(FS.absolutePath('.')); } catch (e:Dynamic) {}
            try { out.push(FS.absolutePath('mods')); } catch (e:Dynamic) {}
            return out.join('\n');
        });
        createCallback('csRawError', function() { return RAWH.listError == null ? '' : RAWH.listError; });
        createCallback('csRawList', function(dir:String) {
            try { return FS.readDirectory(dir).join('\n'); } catch (e:Dynamic) { RAWH.listError = dir + ': ' + Std.string(e); return ''; }
        });
        function rawPart(path, at, length) {                // length < 0: up to the end
            var f = RAWH.files.get(path);
            if (f == null) { f = FSFile.read(path, true); RAWH.files.set(path, f); }
            var size = FS.stat(path).size;
            if (length < 0) length = size - at;
            if (at < 0 || length < 0 || length > size - at) throw 'the file is too short';
            f.seek(at, FSSeek.SeekBegin);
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
        // for sprites: the same Paths.image(key), and with it makeLuaSprite, takes this picture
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
                var d = FSFile.getBytes(path);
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
        createCallback('csRawSay', function(text:String) { trace(text); });         // progress lines: they reach the terminal the game was started from
        createCallback('csRawClose', function() {
            var it = RAWH.files.iterator();
            while (it.hasNext()) try { it.next().close(); } catch (e:Dynamic) {}
            RAWH.files = new StringMap();
            RAWH.pics = new StringMap();
        });
        // (a size out of a broken file could ask for all the memory there is)
        function rawFits(w, h) { if (!(w > 0 && h > 0 && w <= 16384 && h <= 16384 && w * 1.0 * h <= 67108864)) throw 'a picture of ' + w + ' x ' + h; }
        // A picture out of the bytes of a finished PNG (base64). Lua makes the PNG: the scripts of PEO 0.14.8 cannot call half of what Bytes has.
        // The game's own reader decodes it; when that call is not there, the bytes go through a file (BitmapData.fromFile is known to work).
        function rawDecode(b64, tmp) {
            RAWH.step = 'png-decode';
            var bytes = Base64.decode(b64);
            var made = null;
            try { made = BitmapData.fromBytes(ByteArrayData.fromBytes(bytes)); } catch (e:Dynamic) { RAWH.step = 'fromBytes: ' + Std.string(e); made = null; }
            if (made == null) {
                RAWH.step = 'png-file';
                FSFile.saveBytes(tmp, bytes);
                made = BitmapData.fromFile(tmp);
            }
            if (made == null) throw 'the picture would not decode';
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
                        var srcBmp = slots.get(c[1]);
                        var x = Std.parseInt(c[2]); var y = Std.parseInt(c[3]);
                        if (op == 'copy') {
                            page.copyPixels(srcBmp, c.length > 4 ? new Rectangle(Std.parseInt(c[4]), Std.parseInt(c[5]), Std.parseInt(c[6]), Std.parseInt(c[7])) : srcBmp.rect, new Point(x, y));
                        } else {                            // with a border of p pixels that repeats the other side
                            var p = Std.parseInt(c[4]);
                            var tw = srcBmp.width; var th = srcBmp.height;
                            var tile = new BitmapData(tw + 2 * p, th + 2 * p, true, 0);     // (a copy within the page itself would first clone all of it)
                            tile.copyPixels(srcBmp, srcBmp.rect, new Point(p, p));
                            tile.copyPixels(srcBmp, new Rectangle(tw - p, 0, p, th), new Point(0, p));
                            tile.copyPixels(srcBmp, new Rectangle(0, 0, p, th), new Point(p + tw, p));
                            tile.copyPixels(tile, new Rectangle(0, th, tw + 2 * p, p), new Point(0, 0));
                            tile.copyPixels(tile, new Rectangle(0, p, tw + 2 * p, p), new Point(0, p + th));
                            page.copyPixels(tile, tile.rect, new Point(x, y));
                        }
                    } else if (op == 'png') {               // slot base64 file: a finished PNG (see RAW.picture), the file only for the fallback
                        slots.set(c[1], rawDecode(c[2], c[3]));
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
            } catch (e:Dynamic) { return line.substr(0, 80) + ': ' + Std.string(e) + ' @' + RAWH.step; }
        });
    ]==])
    local H = RAW.host
    H.root, H.err, H.say = csRawRoot, csRawError, csRawSay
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
RAW.names = names                                          -- (engine/raw/source.lua lists folders too)
-- the file in cstrike, else in valve, whatever its capitals: "maps/de_dust2.bsp" -> its path, or nil. Never leaves those folders.
-- Other mods with a cstrike or valve folder (an addon pack with its own player models) count for models/player/ only: their files come after the
-- originals, and a map pack keeps its whole say through RAW.pack
local addons
local function addonFolders()
    if addons then return addons end
    addons = {}
    local base = string.match(RAW.dir, '^(.*/)[^/]+/?$')
    if not base then return addons end
    local mine = string.match(RAW.dir, '([^/]+)/?$')
    for low, name in pairs(names(base)) do
        if name ~= mine and not (RAW.pack and RAW.pack == base .. name .. '/') then
            local inside = names(base .. name)
            for _, game in ipairs(RAW.games) do
                if inside[game] then addons[#addons + 1] = base .. name .. '/' .. inside[game] end
            end
        end
    end
    table.sort(addons)
    return addons
end
local function places(file)                                 -- the folders to look in, the first wins
    local out = {}
    for _, game in ipairs(RAW.games) do
        for _, dir in ipairs({ RAW.dir, RAW.pack }) do
            local name = names(dir)[game]
            out[#out + 1] = name and dir .. name
        end
    end
    if file and sub(lower(string.gsub(file, '\\', '/')), 1, 13) == 'models/player' then
        for _, dir in ipairs(addonFolders()) do out[#out + 1] = dir end
    end
    return out
end
function RAW.find(file)
    file = string.gsub(file, '\\', '/')
    for _, dir in ipairs(places(file)) do
        local ok = true
        for part in string.gmatch(file, '[^/]+') do
            local name = part ~= '..' and part ~= '.' and names(dir)[lower(part)]
            if not name then ok = false break end
            dir = dir .. '/' .. name
        end
        if ok then return dir end
    end
    -- a map of Counter-Strike: Source or HL2 (Counter-Strike/hl2/cstrike/maps/de_dust2.bsp) is the song de_dust2_source: engine/raw/source.lua
    local map, ext = string.match(lower(file), '^maps/([%w_%-]+)_source%.(%a+)$')
    if map and (ext == 'bsp' or ext == 'nav') and (names(RAW.dir).hl2 or (RAW.pack and names(RAW.pack).hl2)) then
        local ok, found = pcall(function() return RAW.module('source').map(map, ext) end)
        if ok then return found end
    end
end
function RAW.list(dir)                                      -- { name (lower case) = path } of a folder, of both games; cstrike goes first
    local out, from = {}, places(dir)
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
local reads, readBytes = {}, 0                             -- parts of files that were read: the small ones are kept until RAW.finish
-- Lua can read a file's bytes itself, when the game leaves `io` to scripts: no base64 (Haxe encodes, Lua decodes: some 25 steps for every 3 bytes, and
-- the BSP, the .wad files and every texture come this way). nil: it cannot (then Haxe reads, as before). A file it cannot open is left to Haxe too.
local fileIo = nil
-- (Only a Mac gets this: Lua reading files itself and RAW.speed's changes to the Lua state were made for PEO 0.14.8 on macOS. Windows and Linux use the
-- game's own reading, as before 1b7aa5a, which broke them: "Null Object Reference" / file_open errors for every model. Unknown systems: the game's own.)
local function onMac(path)
    if type(jit) == 'table' and type(jit.os) == 'string' then return jit.os == 'OSX' end
    path = path or RAW.dir or ''
    return sub(path, 1, 7) == '/Users/' or sub(path, 1, 9) == '/Volumes/' or sub(path, 1, 14) == '/Applications/'
end
local function viaIo(path, at, length)
    if fileIo == false or not onMac(path) then return nil end
    if fileIo == nil then fileIo = (type(io) == 'table' and type(io.open) == 'function') and io.open or false end
    if not fileIo then return nil end
    local ok, f = pcall(fileIo, path, 'rb')
    if not ok or not f then return nil end
    local data
    if f.seek and f.read and pcall(f.seek, f, 'set', at) then
        local good, got = pcall(f.read, f, length < 0 and '*a' or length)
        data = good and got or nil
    end
    pcall(f.close, f)
    if data and (length < 0 or #data == length) then return data end
    return nil
end
function RAW.read(path, at, length)
    local key = path .. '\0' .. (at or 0) .. '\0' .. (length or -1)
    if reads[key] then return reads[key] end
    local bytes = viaIo(path, at or 0, length or -1)
    if not bytes then
        local s = RAW.host.read(path, at or 0, length or -1)
        if not s or sub(s, 1, 1) == '!' then error(path .. ': ' .. tostring(s), 0) end
        bytes = RAW.decode(s)
    end
    if #bytes <= 400000 and readBytes + #bytes <= 48000000 then reads[key], readBytes = bytes, readBytes + #bytes end
    return bytes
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
    local t0 = clock()
    say('[raw] making ' .. kind .. ' ' .. path)
    local ok, r = pcall(p.make, unpack(c))
    if ok and r then
        say(string.format('[raw]   made %s %s in %.2f s', kind, path, clock() - t0))
        made[kind .. path] = r                              -- (until RAW.finish: some are asked for more than once)
        return r
    end
    failed[kind .. path] = true
    say(string.format('[raw]   %s %s in %.2f s: %s', ok and r == false and 'none for' or 'FAILED', path, clock() - t0, ok and '' or tostring(r)))
    if ok and r == false then return end
    debugPrint('original files: no ' .. path .. ' (' .. tostring(r) .. ')')
end
-- The bytes of a PNG around raw pixels, made here in Lua. kind 3: a byte per pixel into the palette (768 bytes r g b, or 1024 r g b a); 2: r g b; 6: r g b a.
-- The pixels are stored, not compressed (zlib blocks of at most 65535 bytes); every checksum is real.
local crcTable
local function crc32(str)
    local bxor, band, rshift = bit.bxor, bit.band, bit.rshift
    if not crcTable then
        crcTable = {}
        for i = 0, 255 do
            local c = i
            for _ = 1, 8 do c = band(c, 1) == 1 and bxor(rshift(c, 1), 0xEDB88320) or rshift(c, 1) end
            crcTable[i] = c
        end
    end
    local t, c, n = crcTable, -1, #str
    local i = 1
    while i + 7 <= n do                                     -- eight bytes at a time: one byte() call, no loop test in between
        local a, b, d, e, f, g, h, k = byte(str, i, i + 7)
        c = bxor(rshift(c, 8), t[band(bxor(c, a), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, b), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, d), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, e), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, f), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, g), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, h), 255)])
        c = bxor(rshift(c, 8), t[band(bxor(c, k), 255)])
        i = i + 8
    end
    for j = i, n do c = bxor(rshift(c, 8), t[band(bxor(c, byte(str, j)), 255)]) end
    return bit.bnot(c) % 4294967296
end
local function adler32(str)
    local a, b, n = 1, 0, #str
    for i = 1, n, 5000 do                                   -- (b stays below 2^53 for 5000 bytes between the remainders)
        local last, k = math.min(n, i + 4999), i
        while k + 7 <= last do                              -- eight bytes at a time: b grows by 8 * a plus the bytes weighted 8 .. 1
            local x1, x2, x3, x4, x5, x6, x7, x8 = byte(str, k, k + 7)
            b = b + 8 * a + 8 * x1 + 7 * x2 + 6 * x3 + 5 * x4 + 4 * x5 + 3 * x6 + 2 * x7 + x8
            a = a + x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8
            k = k + 8
        end
        for j = k, last do a = a + byte(str, j) b = b + a end
        a, b = a % 65521, b % 65521
    end
    return b * 65536 + a
end
local function be32(v) return char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256) end
local function pngChunk(name, data) return be32(#data) .. name .. data .. be32(crc32(name .. data)) end
local function pngOf(pixels, w, h, kind, palette)
    local row = kind == 3 and w or kind == 2 and w * 3 or w * 4
    if #pixels < row * h then error('a picture of ' .. w .. ' x ' .. h .. ' with only ' .. #pixels .. ' bytes', 0) end
    local rows = {}
    for y = 0, h - 1 do rows[y + 1] = '\0' .. sub(pixels, y * row + 1, (y + 1) * row) end
    local raw = concat(rows)
    local z, n = { '\120\1' }, #raw
    for at = 1, n, 65535 do
        local l = math.min(65535, n - at + 1)
        z[#z + 1] = char(at + l > n and 1 or 0, l % 256, floor(l / 256), 255 - l % 256, 255 - floor(l / 256)) .. sub(raw, at, at + l - 1)
    end
    z[#z + 1] = be32(adler32(raw))
    local out = { '\137PNG\r\n\26\n', pngChunk('IHDR', be32(w) .. be32(h) .. char(8, kind, 0, 0, 0)) }
    if kind == 3 then
        if #palette >= 1024 then
            local rgb, alpha = {}, {}
            for i = 0, 255 do rgb[i + 1], alpha[i + 1] = sub(palette, i * 4 + 1, i * 4 + 3), sub(palette, i * 4 + 4, i * 4 + 4) end
            out[#out + 1] = pngChunk('PLTE', concat(rgb))
            out[#out + 1] = pngChunk('tRNS', concat(alpha))
        else
            out[#out + 1] = pngChunk('PLTE', sub(palette, 1, 768))
        end
    end
    out[#out + 1] = pngChunk('IDAT', concat(z))
    out[#out + 1] = pngChunk('IEND', '')
    return concat(out)
end
RAW.png = pngOf
local HI, LO = {}, {}                                         -- b / 16, and b % 16 * 256
for v = 0, 255 do HI[v], LO[v] = floor(v / 16), v % 16 * 256 end
local function base64Of(str)
    local t, n = {}, #str
    local whole = n - n % 3
    for i = 1, whole, 3000 do                               -- (3000 is a multiple of 3: no padding in the middle)
        local out, k = {}, 0
        for j = i, math.min(whole, i + 2999), 3 do
            local a, b, c = byte(str, j, j + 2)
            out[k + 1], out[k + 2] = PAIR[a * 16 + HI[b]], PAIR[LO[b] + c]
            k = k + 2
        end
        t[#t + 1] = concat(out)
    end
    if whole < n then t[#t + 1] = RAW.encode({ byte(str, whole + 1, n) }, n - whole) end
    return concat(t)
end
-- the commands that carry pixels become one 'png' command, made here; Haxe only decodes it
local function toPng(c)
    local op = c[1]
    if op == 'indexed' then                                 -- slot path offset w h palette (an offset in the file, or base64 of 256 x r g b a)
        local path, at, w, h, pal = c[3], tonumber(c[4]), tonumber(c[5]), tonumber(c[6]), c[7]
        local colours = (type(pal) == 'number' or #tostring(pal) <= 12) and RAW.read(path, tonumber(pal), 768) or RAW.decode(pal)
        return pngOf(RAW.read(path, at, w * h), w, h, 3, colours)
    elseif op == 'pixelbytes' then                          -- slot w h channels(3, 4) the bytes themselves
        local w, h = tonumber(c[3]), tonumber(c[4])
        return pngOf(c[6], w, h, tonumber(c[5]) == 4 and 6 or 2)
    elseif op == 'pixels' then                              -- slot w h channels(3, 4) base64
        local w, h = tonumber(c[3]), tonumber(c[4])
        return pngOf(RAW.decode(c[6]), w, h, tonumber(c[5]) == 4 and 6 or 2)
    elseif op == 'raw' then                                 -- slot path offset w h: b g r a. (Red and blue stay swapped: it is for the scope, which is black)
        local w, h = tonumber(c[5]), tonumber(c[6])
        return pngOf(RAW.read(c[3], tonumber(c[4]), w * h * 4), w, h, 6)
    end
end
-- A picture for the image `key` (as Paths.modsImages takes it), out of commands for the game: { 'indexed', slot, path, offset, w, h, palette }, ...
-- see csRawPic. Haxe finds it in game.variables.get('csRaw').pics.
function RAW.picture(key, w, h, commands)
    local lines, tmp, tEncode = {}, RAW.dir .. 'csraw_tmp.png', clock()
    for i, c in ipairs(commands) do
        local png = toPng(c)
        lines[i] = png and concat({ 'png', c[2], base64Of(png), tmp }, '\t') or concat(c, '\t')
    end
    local text, t0 = concat(lines, '\n'), clock()
    say(string.format('[raw]   picture %s %dx%d: %d commands, %d kB sent to the game (PNG bytes made in %.2f s)', key, w, h, #lines, floor(#text / 1024), clock() - tEncode))
    local err = RAW.host.pic(key, w, h, text)
    say(string.format('[raw]   picture %s: the game took %.2f s%s', key, clock() - t0, err ~= '' and (' and said: ' .. tostring(err)) or ''))
    if err ~= '' then error(tostring(err), 0) end
    return true
end
local shared = {}
-- The player models there are: models/player/<name>/<name>.mdl in cstrike, valve (Half-Life's own: Gordon, the scientist...) and the cstrike/valve folders of the other mods (an addon pack puts its
-- own there, the way the game itself does). A model may have <name>.txt next to it with `team T` (or `CT`, or `any`, the default) and `title Some Name`.
-- -> { { name = 'leet', side = 'any', title = 'Leet' }, ... } sorted by name; engine/models.lua adds what it knows of the eight of the game
local foundModels
function RAW.models()
    if foundModels then return foundModels end
    foundModels = {}
    if not RAW.on then return foundModels end
    local out = {}
    for low in pairs(RAW.list('models/player')) do
        local file = low ~= 'vip' and low ~= 'player' and string.find(low, '^[%w_%-]+$') and RAW.find('models/player/' .. low .. '/' .. low .. '.mdl')
        if file then
            local entry = { name = low, side = 'any', title = string.upper(sub(low, 1, 1)) .. sub(low, 2) }
            local info = RAW.find('models/player/' .. low .. '/' .. low .. '.txt')
            local ok, text = pcall(function() return info and RAW.str(RAW.read(info), 0, 4000) end)
            for line in string.gmatch(ok and text or '', '[^\r\n]+') do
                local key, value = string.match(line, '^%s*(%a+)%s+(.-)%s*$')
                key = key and lower(key)
                if key == 'team' then
                    value = lower(value)
                    entry.side = (value == 't' or value == 'terrorist' or value == 'terrorists') and 't'
                        or (value == 'ct' or value == 'counter-terrorist' or value == 'counterterrorist') and 'ct' or 'any'
                elseif key == 'title' and value ~= '' then entry.title = value end
            end
            out[#out + 1] = entry
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    foundModels = out
    return out
end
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
    reads, readBytes = {}, 0
    if RAW.host.close then RAW.host.close() end
    for key in pairs(made) do if string.sub(key, 1, 5) ~= 'sound' then made[key] = nil end end      -- (the pictures are gone too)
    for _, m in pairs(RAW.modules or {}) do if type(m) == 'table' and m.drop then m.drop() end end
end

-- How fast Lua runs here, said in the terminal. In PEO 0.14.8 on a Mac it ran some fifty times slower than a plain interpreter would: a debug hook
-- (a watchdog that counts instructions) or a switched off JIT does that. When it is slow, a hook is taken away and the JIT is asked to come on.
local function loopTime()
    local t0, x = clock(), 0
    for i = 1, 1000000 do x = x + i % 7 end
    return clock() - t0
end
function RAW.speed()
    local t = loopTime()
    local info = {}
    local hasDebug = type(debug) == 'table'
    local hook = hasDebug and type(debug.gethook) == 'function' and select(1, debug.gethook()) or nil
    info[#info + 1] = tostring(_VERSION) .. (type(jit) == 'table' and (' / ' .. tostring(jit.version) .. ', jit ' .. tostring(jit.status and (jit.status()) or '?')) or '')
    info[#info + 1] = 'debug hook: ' .. (hook and tostring(hook) or hasDebug and 'none' or 'no debug library')
    info[#info + 1] = 'io: ' .. ((type(io) == 'table' and type(io.open) == 'function') and 'yes' or 'no')
    info[#info + 1] = 'mac: ' .. tostring(onMac())
    say(string.format('[raw] lua: %s; 1M loop steps in %.3f s', concat(info, '; '), t))
    if t > 0.25 and onMac() then                        -- slow (a plain interpreter does this in 0.01 to 0.05 s)
        local did = {}
        if hook and pcall(debug.sethook) then did[#did + 1] = 'took the debug hook away' end
        if type(jit) == 'table' and type(jit.on) == 'function' and pcall(jit.on) then did[#did + 1] = 'asked the JIT to come on' end
        if #did > 0 then say(string.format('[raw] lua was slow: %s; now 1M loop steps take %.3f s', concat(did, ', '), loopTime())) end
    end
end
function RAW.world() end                                    -- (map) -> what is in it, section by section (see raw/world.lua)
function RAW.start()
    RAW.file, RAW.exists = getTextFromFile, checkFileExists -- the files of the mod itself
    local file, exists = getTextFromFile, checkFileExists
    if not RAW.host.read then RAW.haxe() end
    RAW.speed()
    if type(RAW.host.list) ~= 'function' then return end
    if next(names(RAW.dir)) == nil and type(RAW.host.root) == 'function' then       -- mods/ is not under the working folder: look next to the game
        local ok, found = pcall(RAW.host.root)
        local bases, seen, tried = {}, {}, {}
        local function add(base)
            base = string.gsub(base, '\\', '/')
            base = string.gsub(base, '/*$', '/')
            if not seen[base] then seen[base] = true bases[#bases + 1] = base end
        end
        for line in string.gmatch(ok and type(found) == 'string' and found or '', '[^\r\n]+') do
            local at = string.gsub(line, '/*$', '')
            for _ = 1, 6 do                                 -- the folder and the ones above it (and the Resources of a Mac app next to each)
                if at == '' then break end
                add(at)
                add(at .. '/Resources')
                at = string.match(at, '^(.*)/[^/]+$') or ''
            end
        end
        add('/Applications/PsychOnline.app/Contents/Resources')
        for _, base in ipairs(bases) do
            tried[#tried + 1] = base
            if next(names(base .. RAW.dir)) ~= nil then
                RAW.dir = base .. RAW.dir
                if RAW.pack then RAW.pack = base .. RAW.pack end
                break
            end
        end
        if next(names(RAW.dir)) == nil then debugPrint('original files: last listing error: ' .. tostring(RAW.host.err and RAW.host.err())) debugPrint('original files: nothing in ' .. RAW.dir .. ' or under ' .. concat(tried, ' | ')) end
    end
    for _, game in ipairs(RAW.games) do RAW.on = RAW.on or names(RAW.dir)[game] ~= nil end
    say('[raw] original files: ' .. (RAW.on and ('found in ' .. RAW.dir) or ('none in ' .. RAW.dir)))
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
    for _, part in ipairs({ 'mesh', 'world', 'players', 'viewmodels', 'sprites', 'sounds', 'custom', 'preview' }) do
        if exists('engine/raw/' .. part .. '.lua') then     -- (a part that does not start: the game goes on without it)
            local ok, err = pcall(RAW.module, part)
            if not ok then debugPrint('original files: ' .. part .. ' is off: ' .. tostring(err)) RAW.failed = (RAW.failed or '') .. part .. ': ' .. tostring(err) .. '\n' end
        end
    end
end
RAW.start()
