-- room sound (env_sound): the echo of the place you are in and the dull sound under water, and the sounds that are read ahead.
-- Rooms come from the map's @rooms (dev-tools/bsp2port.py); most Counter-Strike maps have none and stay dry, like the original.
local floor, max, min, sqrt = floor, max, min, sqrt

RV = { type = 0, wet = false, range = 0, nextThink = 0, queue = {}, sent = '' }

cvar('room_off', 0, { min = 0, max = 1, own = true, help = 'no echo in rooms and no dull sound under water' })

-- GoldSrc's room types 1-28: size of the reverb loop (s), its feedback, the echo's delay (s), its feedback, 1 = highs are damped
local ROOMS = {
    { 0, 0, 0.065, 0.1, 1 }, { 0, 0, 0.02, 0.75, 1 }, { 0, 0, 0.03, 0.78, 1 }, { 0, 0, 0.06, 0.77, 1 },                       -- generic, metallic
    { 0.05, 0.85, 0.008, 0.96, 1 }, { 0.05, 0.88, 0.01, 0.98, 1 }, { 0.05, 0.92, 0.015, 0.995, 1 },                          -- tunnel
    { 0.05, 0.84, 0, 0, 1 }, { 0.05, 0.9, 0, 0, 1 }, { 0.05, 0.95, 0, 0, 1 },                                                -- chamber
    { 0.05, 0.7, 0, 0, 0 }, { 0.055, 0.78, 0, 0, 0 }, { 0.05, 0.86, 0, 0, 0 },                                               -- bright
    { 0, 0, 0, 0, 1 }, { 0, 0, 0.06, 0.85, 1 }, { 0, 0, 0.2, 0.6, 1 },                                                       -- water
    { 0.05, 0.8, 0.15, 0.48, 1 }, { 0.06, 0.9, 0.22, 0.52, 1 }, { 0.07, 0.94, 0.3, 0.6, 1 },                                 -- concrete
    { 0, 0, 0.3, 0.42, 1 }, { 0, 0, 0.35, 0.48, 1 }, { 0, 0, 0.38, 0.6, 1 },                                                 -- outside
    { 0.05, 0.9, 0.2, 0.28, 1 }, { 0.07, 0.9, 0.3, 0.4, 1 }, { 0.09, 0.9, 0.35, 0.5, 1 },                                    -- cavern
    { 0.01, 0.9, 0, 0, 0 }, { 0, 0, 0.009, 0.999, 1 }, { 0.001, 0.999, 0.2, 0.8, 0 },                                        -- weird
}

-- the same as numbers for the sound card's reverb: decay (s), highs, first echo (gain, delay), tail (gain, delay). A loop of d seconds
-- with feedback g has died out (-60 dB) after -3d / log10(g) seconds.
function RV.params(kind)
    local r = ROOMS[kind]
    if not r or (r[2] == 0 and r[4] == 0) then return nil end
    local loop, feed = r[1], r[2]
    if feed == 0 then loop, feed = r[3], r[4] end
    local decay = max(0.1, min(8, -3 * loop / math.log10(feed)))
    return decay, r[5] == 1 and 0.5 or 0.9, r[4] * 0.6, min(0.3, r[3]), r[2] > 0 and 0.5 or r[4] * 0.3, min(0.1, r[2] > 0 and r[1] or r[3])
end

function RV.start()
    addHaxeLibrary('AL', 'lime.media.openal')
    runHaxeCode([==[
        try {
            var fx = AL.createEffect();                       // OpenAL's effects extension: one reverb, one lowpass, shared by every sound
            AL.effecti(fx, 0x8001, 1);
            var slot = AL.createAux();
            var low = AL.createFilter();
            AL.filteri(low, 0x8001, 1);
            AL.filterf(low, 1, 1.0);
            var room = false;
            var wet = false;
            var route = function(snd:Dynamic, all:Bool) {
                try {
                    var h = snd._channel.__audioSource.__backend.handle;
                    if (h == null) return;
                    if (room || all) AL.source3i(h, 0x20006, slot, 0, 0);
                    if (wet || all) AL.sourcei(h, 0x20005, low);
                } catch (e:Dynamic) {}
            };
            game.variables.set('csRoute', function(snd:Dynamic) { if (room || wet) route(snd, false); });
            createCallback('csRoom', function(on:Bool, water:Bool, decay:Float, highs:Float, early:Float, earlyDelay:Float, late:Float, lateDelay:Float) {
                room = on;
                wet = water;
                AL.effectf(fx, 3, on ? 0.6 : 0.0);
                if (on) {
                    AL.effectf(fx, 4, highs);
                    AL.effectf(fx, 5, decay);
                    AL.effectf(fx, 7, early);
                    AL.effectf(fx, 8, earlyDelay);
                    AL.effectf(fx, 9, late);
                    AL.effectf(fx, 10, lateDelay);
                }
                AL.auxi(slot, 1, fx);
                AL.filterf(low, 2, water ? 0.35 : 1.0);       // (the engine averages 3 samples: a third is left at 5 kHz)
                for (s in FlxG.sound.list.members) if (s != null) route(s, true);      // (forEachAlive finds no sounds here)
                return AL.getError();
            });
            createCallback('csRoomClose', function() {
                game.variables.remove('csRoute');
                for (s in FlxG.sound.list.members) if (s != null) {
                    try { var h = s._channel.__audioSource.__backend.handle; AL.removeSend(h, 0); AL.removeDirectFilter(h); } catch (e:Dynamic) {}
                }
                try { AL.deleteAux(slot); AL.deleteEffect(fx); AL.deleteFilter(low); } catch (e:Dynamic) {}
            });
        } catch (e:Dynamic) {}
        createCallback('csPreload', function(path:String) { try { Paths.sound(path); } catch (e:Dynamic) {} });
    ]==])
    RV.rooms = {}
    for _, line in ipairs(GM.section('rooms')) do
        local x, y, z, r, kind = string.match(line, '^(%S+) (%S+) (%S+) (%S+) (%S+)$')
        if tonumber(kind) then RV.rooms[#RV.rooms + 1] = { x = tonumber(x), y = tonumber(y), z = tonumber(z), r = tonumber(r), kind = tonumber(kind) } end
    end
    RV.type, RV.room, RV.wet, RV.sent = 0, nil, false, ''
    RV.fill()
end

-- CEnvSound::Think: the room you hear is the nearest env_sound that reaches and sees you; out of reach of all of them the last one stays
function RV.think(x, y, z)
    local best, bestD = nil, nil
    for i = 1, #RV.rooms do
        local r = RV.rooms[i]
        local dx, dy, dz = r.x - x, r.y - y, r.z - z
        local d = dx * dx + dy * dy + dz * dz
        if d <= r.r * r.r and (not bestD or d < bestD) and BSP.los(r.x, r.y, r.z, x, y, z) then best, bestD = r, d end
    end
    if best then RV.type = best.kind end
end

-- The sounds of a fight are decoded before the first one is needed (1 to 6 ms each, once): one a frame, from the moment the map is there.
-- Only the ones everybody hears all the time, about 100 files; the rest is decoded at its first use.
function RV.fill()
    local q, seen = {}, {}
    function RV.add(path)
        if path and not seen[path] and checkFileExists('sounds/' .. path .. '.ogg') then seen[path] = true q[#q + 1] = path end
    end
    local add = RV.add
    local function row(base, from, to) for i = from, to do add('cstrike/' .. base .. i) end end
    row('player/pl_step', 1, 4)
    for _, w in ipairs(weapons) do add(w.sound) end
    for _, name in ipairs({ 'moveout', 'letsgo', 'locknload', 'bombpl', 'bombdef', 'ctwin', 'terwin', 'com_go', 'ct_fireinhole' }) do add('cstrike/radio/' .. name) end
    for _, name in ipairs({ 'clipin1', 'clipout1', 'dryfire_pistol', 'dryfire_rifle', 'hegrenade-1', 'flashbang-1', 'sg_explode', 'he_bounce-1', 'pinpull', 'c4_explode1',
        'c4_plant', 'c4_disarm', 'c4_disarmed', 'headshot2', 'knife_hitwall1', 'zoom' }) do add('cstrike/weapons/' .. name) end
    row('weapons/c4_beep', 1, 5) row('weapons/knife_hit', 1, 4) row('weapons/ric', 1, 5)
    for _, name in ipairs({ 'bhit_helmet-1', 'bhit_kevlar-1', 'die1', 'die2', 'die3', 'death6' }) do add('cstrike/player/' .. name) end
    row('player/bhit_flesh-', 1, 3) row('player/headshot', 1, 3) row('player/pl_jump', 1, 2)
    if BSP and BSP.hasWater then row('player/pl_wade', 1, 4) row('player/pl_slosh', 1, 4) row('player/pl_swim', 1, 4) end
    row('player/pl_shell', 1, 3) row('weapons/sshell', 1, 3) row('debris/bustglass', 1, 2) row('weapons/usp', 1, 2) row('weapons/m4a1-', 1, 1)
    add('cstrike/items/flashlight1') add('cstrike/items/nvg_on') add('cstrike/items/nvg_off')
    add('cstrike/common/wpn_select') add('cstrike/items/9mmclip1') add('cstrike/items/kevlar')
    RV.queue, RV.at, RV.floors = q, 1, false
end

function RV.tick()
    if RV.queue[RV.at] and type(_G.csPreload) == 'function' then
        if not RAW.get('sound', RV.queue[RV.at]) then csPreload(RV.queue[RV.at]) end
        RV.at = RV.at + 1
    elseif not RV.floors and not MAT.rows and next(MAT.used) then
        RV.floors = true
        MAT.preload(RV.add)
    end
    if clock < RV.nextThink or type(_G.csRoom) ~= 'function' or not (BSP and me) then return end
    RV.nextThink = clock + 0.25
    local x, y, z = audioListener()
    if #RV.rooms > 0 then RV.think(x, y, z) end
    local off = CV.room_off == 1
    local wet = not off and BSP.hasWater and BSP.waterFog(x, y, z) ~= nil
    local kind = (off or wet) and 0 or RV.type                -- (under water the room is type 14: only dull)
    local key = kind .. (wet and 'w' or '')
    if key == RV.sent or (RV.sent == '' and key == '0') then return end
    RV.sent = key
    local decay, highs, early, earlyDelay, late, lateDelay = RV.params(kind)
    csRoom(decay ~= nil, wet, decay or 1, highs or 1, early or 0, earlyDelay or 0, late or 0, lateDelay or 0)
end
