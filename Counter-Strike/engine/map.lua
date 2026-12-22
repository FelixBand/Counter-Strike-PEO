-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

function loadMap()
    local name = _G.songPath
    if type(name) ~= 'string' or not checkFileExists('maps/' .. name .. '/world.txt') then return end
    local chunk, err = loadstring(getTextFromFile('maps/bsp_world.lua'), 'bsp_world')
    if not chunk then debugPrint(tostring(err)) return end
    BSP = chunk({ PHYS = PHYS, map = name })
    if BSP then BSP.sound = WTR.sound end
    game.mode = BSP and BSP.mode or 'bomb'
end
