-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== replays ==============================================================================================================
-- Psych Online replays are input based, which a shooter cannot use: the game is not a function of the keys (bots, physics, the
-- network). So the replay is a recording of the WORLD instead: every CS3 message this client sent or received (positions, shots with
-- their seeds, kills, nades, the round state, the bots...) with its time. That is exactly what a spectator in the room sees, so
-- watching it back means feeding the same messages through the same handlers (handleNet) and following the recorded player.
--   recording : net() and onMessageCharPlay() hand every message to RP.tap(). Alone (no room) the sends are switched on anyway
--               (sends()), because the bots and the round state are simulated here and never go anywhere otherwise.
--   saving    : the log is packed as it grows (RPZ: LZW + base64, plain Lua); at the end of the match it is put into the replay file that Psych
--               writes and uploads, as "inputs" entries "CSRP:i/n:data" that are far in the future, so Psych's own replay player
--               never plays them (it ignores ids it does not know anyway). Psych's own fields are not touched.
--   watching  : RP.load() unpacks them again, the local player becomes an invisible spectator (not in `order`), and RP.step()
--               feeds the messages whose time has come. The time runs at the replay speed Psych shows (arrow keys).
-- All of it is global: the script is out of local variables.
RPZ = {}
RPZ_B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
RPZ_IDX = {}
for i = 1, 64 do RPZ_IDX[string.sub(RPZ_B64, i, i)] = i - 1 end

-- Packed while the match goes on, line by line as it is recorded: all of it at the end was one frame of up to 3 seconds.
-- The dictionary goes from "code * 256 + next byte" to a code: numbers only, so packing makes no garbage.
function RPZ.open()
    local z = { parts = {}, out = {}, n = 0, acc = 0, bits = 0, dict = {}, nextCode = 258, width = 9, w = nil }
    RPZ.put(z, 256)
    return z
end

function RPZ.put(z, code, bits)
    local acc, have, n = z.acc + code * 2 ^ z.bits, z.bits + (bits or z.width), z.n
    while have >= 6 do
        local v = acc % 64
        acc = (acc - v) / 64
        have = have - 6
        n = n + 1
        z.out[n] = string.sub(RPZ_B64, v + 1, v + 1)
    end
    if n > 2000 then z.parts[#z.parts + 1] = table.concat(z.out, '', 1, n) n = 0 end
    z.acc, z.bits, z.n = acc, have, n
end

function RPZ.feed(z, str)
    local w, byte = z.w, string.byte
    for i = 1, #str do
        local c = byte(str, i)
        local known = w == nil and c or z.dict[(w or 0) * 256 + c]
        if known then
            w = known
        else
            RPZ.put(z, w)
            z.dict[w * 256 + c] = z.nextCode
            z.nextCode = z.nextCode + 1
            if z.nextCode > 2 ^ z.width and z.width < 16 then z.width = z.width + 1 end
            if z.nextCode >= 65535 then
                RPZ.put(z, 256)
                z.dict, z.nextCode, z.width = {}, 258, 9
            end
            w = c
        end
    end
    z.w = w
end

function RPZ.close(z)
    if z.w then RPZ.put(z, z.w) end
    RPZ.put(z, 257)
    if z.bits > 0 then RPZ.put(z, 0, 6 - z.bits) end
    return table.concat(z.parts) .. table.concat(z.out, '', 1, z.n)
end

function RPZ.pack(str)
    local z = RPZ.open()
    RPZ.feed(z, str)
    return RPZ.close(z)
end

function RPZ.unpack(s)
    local pos, acc, bits = 1, 0, 0
    local function get(width)
        while bits < width do
            local v = RPZ_IDX[string.sub(s, pos, pos)]
            pos = pos + 1
            if v == nil then return nil end
            acc = acc + v * 2 ^ bits
            bits = bits + 6
        end
        local code = acc % 2 ^ width
        acc = (acc - code) / 2 ^ width
        bits = bits - width
        return code
    end
    local out, n = {}, 0
    local dict, nextCode, width, prev = {}, 258, 9, nil
    while true do
        local code = get(width)
        if code == nil or code == 257 then break end
        if code == 256 then
            dict, nextCode, width, prev = {}, 258, 9, nil
        else
            local entry = code < 256 and string.char(code) or dict[code]
            if not entry then
                if code == nextCode and prev then entry = prev .. string.sub(prev, 1, 1) else return nil end
            end
            n = n + 1
            out[n] = entry
            if prev then
                dict[nextCode] = prev .. string.sub(entry, 1, 1)
                nextCode = nextCode + 1
                if nextCode + 1 > 2 ^ width and width < 16 then width = width + 1 end
            end
            prev = entry
        end
    end
    return table.concat(out)
end

RP = { VER = 1, rec = false, replay = false, stopped = false, saved = false, z = nil, n = 0, bytes = 0, lastT = 0,
    sids = {}, nsid = 0, lastS = {}, botRec = {}, botSig = '', botFullAt = -99999, names = {},
    KINDS = { S = true, F = true, N = true, K = true, X = true, Q = true, Y = true, B = true, P = true, D = true, I = true,
        O = true, H = true, G = true, M = true, W = true, R = true },              -- (two letter messages always)
    MAXBYTES = 9000000, SDT = 100,
    -- playback
    cur = nil, evT = {}, evI = {}, evB = {}, cnt = 0, i = 1, t = 0, endT = 0, sidAt = {}, bm = {}, bo = {}, focus = nil, player = '',
    errors = 0 }

function sends() return online or RP.rec end           -- do the messages have to be produced at all? (a room, or a replay being recorded)

function RP.add(t, idx, body)
    local dt = t - RP.lastT
    if dt < 0 then dt = 0 end
    RP.lastT = RP.lastT + dt
    local line = dt .. ',' .. idx .. ',' .. body
    RP.n = RP.n + 1
    RP.z = RP.z or RPZ.open()
    RPZ.feed(RP.z, line .. '\n')
    RP.bytes = RP.bytes + #line + 1
    if RP.bytes > RP.MAXBYTES then
        RP.stopped = true
        pushFeed('REPLAY RECORDING IS FULL - the rest of the match will not be in the replay')
    end
end

-- bots: only the records that changed since the last message, a complete list ('B', like the real message) now and then
function RP.packBots(body, t)
    local stopped, recs = body:match('^B|(%d:?%d*)|(.*)$')
    if not stopped then return nil end
    local list, sig = {}, {}
    for rec in string.gmatch(recs, '[^;]+') do
        local bsid = rec:match('^([^,]+)')
        if bsid then list[#list + 1] = { bsid, rec } sig[#sig + 1] = bsid end
    end
    local signature = table.concat(sig, ',')
    local full = signature ~= RP.botSig or t - RP.botFullAt > 5000
    local out = {}
    for _, e in ipairs(list) do
        if full or RP.botRec[e[1]] ~= e[2] then out[#out + 1] = e[2] end
        RP.botRec[e[1]] = e[2]
    end
    if full then RP.botSig, RP.botFullAt = signature, t end
    if not full and #out == 0 then return nil end
    return (full and 'B|' or 'b|') .. stopped .. '|' .. table.concat(out, ';')
end

function RP.who(sid)
    local s = ships[sid]
    local n = (s and s.name) or shipName(sid)
    return (tostring(n):gsub('[%c|,]', ''))
end

-- one message that this client sent (sid = me) or received (sid = the sender)
function RP.tap(sid, body)
    if not RP.rec or RP.stopped or RP.saved or type(body) ~= 'string' then return end
    local kind = string.match(body, '^%u%u|') or string.sub(body, 1, 1)       -- (two letters: a message of one module, see onNet)
    if kind == 'GM|' or not (RP.KINDS[kind] or #kind == 3) then return end
    local t = floor(clock * 1000)
    if kind == 'S' then                                    -- states come 25 times a second: 10 are plenty to watch
        local alive, weapon = body:match('^S|[^|]*|[^|]*|[^|]*|[^|]*|(%d)|(%d+)')
        local last = RP.lastS[sid]
        if last and t - last[1] < RP.SDT and last[2] == alive and last[3] == weapon then return end
        RP.lastS[sid] = { t, alive, weapon }
    elseif kind == 'B' then
        body = RP.packBots(body, t)
        if not body then return end
    end
    local idx = RP.sids[sid]
    if not idx then
        RP.nsid = RP.nsid + 1
        idx = RP.nsid
        RP.sids[sid] = idx
        RP.add(t, idx, 'R|' .. sid .. '|' .. RP.who(sid))
    end
    RP.add(t, idx, body)
end

-- the match is over: put the log into the replay file Psych is recording (it saves and uploads it itself right after)
function RP.save()
    if not RP.rec or RP.saved or RP.n < 20 then return end
    RP.saved = true
    local head = string.format('H|%d|%s|%d|%s|%d', RP.VER, meSid, me and me.team or 1, tostring(_G.songPath or ''), RP.lastT)
    RPZ.feed(RP.z, head)                                    -- (last: RP.load finds the head on any line)
    local packed = RPZ.close(RP.z)
    RP.z = nil
    setVar('csRPdata', packed)
    runHaxeCode([[
        var stored = 0;
        try {
            var rec = game.replayRecorder;
            var s:String = game.variables.get('csRPdata');
            if (rec != null && rec.data != null && s != null) {
                var size = 50000;
                var n = Math.ceil(s.length / size);
                for (i in 0...n) {
                    rec.data.inputs.push([3000000000.0 + i, 'CSRP:' + i + '/' + n + ':' + s.substr(i * size, size), 0]);
                }
                stored = n;
            }
        } catch (e:Dynamic) { stored = -1; }
        game.variables.set('csRPstored', stored);
        game.variables.remove('csRPdata');
    ]])
    local stored = getVar('csRPstored')
    if not (stored and stored > 0) then debugPrint('replay: Psych is not recording a replay, so the match was not stored in one') end
end

-- is this a replay being watched (or a match being recorded)? Called first thing in onCreate.
function RP.init()
    runHaxeCode([[
        var blob = '';
        var who = '';
        var off = false;
        try {
            var d = PlayState.replayData;
            if (d != null) {
                who = '' + d.player;
                for (e in d.inputs) {
                    var k = '' + e[1];
                    if (StringTools.startsWith(k, 'CSRP:')) blob += k + '\n';
                }
            }
            off = ClientPrefs.data.disableReplays == true;
        } catch (e:Dynamic) {}
        game.variables.set('csRPblob', blob);
        game.variables.set('csRPplayer', who);
        game.variables.set('csRPoff', off);
    ]])
    local blob = getVar('csRPblob')
    if type(blob) == 'string' and blob ~= '' then
        local ok, err = pcall(RP.load, blob, tostring(getVar('csRPplayer') or ''))
        if not ok or not RP.replay then debugPrint('replay: could not read this replay: ' .. tostring(err)) end
        if RP.replay then return end
    end
    RP.rec = getVar('csRPoff') ~= true
end

function RP.load(blob, player)
    local parts, count = {}, 0
    for line in string.gmatch(blob, '[^\n]+') do
        local i, n, data = line:match('^CSRP:(%d+)/(%d+):(.*)$')
        if i then parts[tonumber(i) + 1] = data count = tonumber(n) end
    end
    if count == 0 then return end
    for i = 1, count do if not parts[i] then error('part ' .. i .. ' of ' .. count .. ' is missing') end end
    local raw = RPZ.unpack(table.concat(parts))
    if not raw then error('the data is damaged') end
    local t, n = 0, 0
    for line in string.gmatch(raw, '[^\n]+') do
        if string.sub(line, 1, 2) == 'H|' then
            local ver, sid, team = line:match('^H|(%d+)|([^|]*)|(%d+)')
            if tonumber(ver) ~= RP.VER then error('this replay was recorded by a newer version') end
            RP.focus, RP.team = sid, tonumber(team) or 1
        else
            local dt, idx, body = line:match('^(%d+),(%d+),(.*)$')
            if dt then
                t = t + tonumber(dt)
                idx = tonumber(idx)
                if string.sub(body, 1, 2) == 'R|' then
                    local sid, name = body:match('^R|([^|]*)|(.*)$')
                    if sid then RP.sidAt[idx] = sid RP.names[sid] = name end
                else
                    n = n + 1
                    RP.evT[n], RP.evI[n], RP.evB[n] = t, idx, body
                end
            end
        end
    end
    if not RP.focus or n == 0 then error('nothing in it') end
    RP.cnt, RP.endT = n, t
    RP.player = player
    if player ~= '' then RP.names[RP.focus] = player end
    RP.replay = true
end

function RP.rate()
    local r = getProperty('playbackRate')
    if type(r) ~= 'number' or r <= 0 then return 1 end
    return r
end

-- the invisible spectator (the local player while watching): not a ship, never alive, looks wherever the camera looks
function RP.begin()
    removeShip(me)
    me.alive, me.hp, me.deadAt, me.x, me.y, me.team = false, 0, -100000, -1000, -1000, RP.team or 1
    V.specSid = RP.focus
    RP.hintText = 'REPLAY' .. (RP.player ~= '' and (' of ' .. RP.player) or '') ..
        '     LEFT / RIGHT CLICK: other player     SPACE: camera     ARROW KEYS: speed     ESC: pause / leave'
end
