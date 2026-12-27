-- (engine/raw) The sounds, as they are in cstrike/sound and valve/sound: sounds/cstrike/<name>.ogg is sound/<name>.wav. The converted ones are the
-- same files, only re-encoded (dev-tools/bake_sounds.py). RAW.get('sound', 'cstrike/<name>') loads one; from then on Haxe has it: csRaw.sound(key).
local own = string.find(string.lower(RAW.find('sound') or ''), 'cstrike/sound$') ~= nil
local function converted(name) return RAW.exists('sounds/cstrike/' .. name .. '.ogg') end

RAW.sound[#RAW.sound + 1] = { '^cstrike/(.+)$',
    has = function(name)
        -- (with only the valve folder there, Half-Life's own steps and voices must not take the place of the ones of Counter-Strike)
        return RAW.find('sound/' .. name .. '.wav') and (own or not converted(name))
    end,
    make = function(name)
        local path, key = RAW.find('sound/' .. name .. '.wav'), 'cstrike/' .. name
        local from = RAW.host.sound(key, path, converted(name) and true or false)
        if from == 'stereo' then return false end           -- (a voice in stereo has no left and right: the converted one is mono)
        if type(from) ~= 'number' then error(tostring(from), 0) end
        if from >= 0 then RAW.loops[key] = from end
        return path
    end }
