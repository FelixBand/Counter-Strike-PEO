-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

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
