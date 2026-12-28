-- (engine/raw) The sounds: sounds/cstrike/<name>.ogg is sound/<name>.wav of cstrike or valve. RAW.get('sound', 'cstrike/<name>') loads one; from then on
-- Haxe has it: csRaw.sound(key). The .ogg of that name is only used when there is no such .wav: a copy of the game without its sound folders.
local own = string.find(string.lower(RAW.find('sound') or ''), 'cstrike/sound$') ~= nil or string.find(string.lower(RAW.find('sound') or ''), 'cstrike_hd/sound$') ~= nil
local function wav(name) return RAW.find('sound/' .. name .. '.wav') end

RAW.sound[#RAW.sound + 1] = { '^cstrike/(.+)$',
    has = function(name)
        -- (with only the valve folder there, Half-Life's own steps and voices must not take the place of the ones of Counter-Strike)
        return wav(name) and (own or not RAW.exists('sounds/cstrike/' .. name .. '.ogg'))
    end,
    make = function(name)
        local path = wav(name)
        local from = RAW.host.sound('cstrike/' .. name, path)
        if type(from) ~= 'number' then error(tostring(from), 0) end
        if from >= 0 then RAW.loops['cstrike/' .. name] = from end
        return path
    end }

-- how long the sound of a key takes (s), out of the header of its .wav, or the last page of its .ogg
function RAW.seconds(key)
    local path = wav(string.match(key, '^cstrike/(.+)$'))
    local s = RAW.read(path or RAW.dir .. 'sounds/' .. key .. '.ogg')
    if RAW.host.close then RAW.host.close() end             -- (asked for while playing: nothing else is being read)
    if not path then
        local last
        for at in string.gmatch(s, '()OggS') do last = at - 1 end
        return RAW.i32(s, last + 6) / RAW.i32(s, 40)
    end
    local at, rate = 12, nil
    while at + 8 <= #s do
        local tag, size = string.sub(s, at + 1, at + 4), RAW.i32(s, at + 4)
        if tag == 'fmt ' then rate = RAW.i32(s, at + 16) elseif tag == 'data' then return math.min(size, #s - at - 8) / rate end
        if size < 0 then break end
        at = at + 8 + size + size % 2
    end
end
