-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- the ambient_generic sounds of the map (ambience/*.wav ...): those that loop play from the start of the map and fade with the distance.
-- Volume: health 0-10 -> 0-1. Reach (CAmbientGeneric::Spawn attenuation): small 2.0, medium 1.25, large 0.8 and none-chosen 1.25 end
-- at 1000 / attenuation units; "play everywhere" has none. A wav loops if it has loop points; bake_sounds.py lists those in
-- sounds/cstrike/loops.txt. Not looping ones (a doorbell...) and the "start silent" ones are left out (they wait for a trigger).
AMB = { started = false }
function AMB.start()
    if AMB.started or not (BSP and BSP.ambients) or #BSP.ambients == 0 then return end
    AMB.started = true
    local file = 'sounds/cstrike/loops.txt'
    if not checkFileExists(file) then return end
    local loops = {}
    for line in string.gmatch(getTextFromFile(file), '[^\r\n]+') do loops[line] = true end        -- (lower case)
    local n = 0
    for _, r in ipairs(BSP.ambients) do
        local x, y, z, health, pitch, flags, wav = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
        local path = 'cstrike/' .. wav
        if not checkFileExists('sounds/' .. path .. '.ogg') then path = 'cstrike/' .. string.lower(wav) end        -- (the map spells it "Guit1", the file is guit1)
        if loops[string.lower(wav)] and health > 0 and flags % 32 < 16 and checkFileExists('sounds/' .. path .. '.ogg') then
            local volume = math.min(1, health / 10)
            local reach
            if flags % 2 == 1 then reach = nil                                    -- play everywhere
            elseif flags % 4 >= 2 then reach = 1000 / 2.0                         -- small radius
            elseif flags % 8 >= 4 then reach = 1000 / 1.25                        -- medium
            elseif flags % 16 >= 8 then reach = 1000 / 0.8                        -- large
            else reach = 1000 / 1.25 end
            playLoop(path, x, y, reach, volume, (pitch > 0 and pitch or 100) / 100)
            n = n + 1
        end
    end
    debugPrint('ambient sounds: ' .. n .. ' of ' .. #BSP.ambients)
end

function loadMap()
    local name = _G.songPath
    if type(name) ~= 'string' or not checkFileExists('maps/' .. name .. '/world.txt') then return end
    local chunk, err = loadstring(getTextFromFile('maps/bsp_world.lua'), 'bsp_world')
    if not chunk then debugPrint(tostring(err)) return end
    BSP = chunk({ PHYS = PHYS, map = name })
    if BSP then
        BSP.sound = WTR.sound
        local have = {}
        BSP.playAt = function(path, x, y, dist, volume, pitch)         -- break debris sounds (dev-tools/bake_gibs.py imports them)
            if have[path] == nil then have[path] = checkFileExists('sounds/' .. path .. '.ogg') and true or false end
            if have[path] then playAt(path, x, y, dist, volume, pitch) end
        end
        BSP.onBreak = function(x, y, z) aiNoise(x, y, z, 1100, -1, 'break') end    -- EVENT_BREAK_*: every bot within 1100 units hears it
        BSP.onExplode = worldExplosion
        BSP.onTouchHurt = function(s, amount) hurt(s, amount, 1, 'chest', s.sid, 0) end
    end
    if BSP and not BSP.mapMode then BSP.mapMode = BSP.mode end   -- (what the map file says; a gamemode may change BSP.mode)
    game.mode = BSP and BSP.mode or 'bomb'
    GM.call('mapLoaded')                                    -- (a gamemode may take over the map's mode, spawns, ...)
end
