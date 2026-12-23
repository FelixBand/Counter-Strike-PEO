-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

nades, smokes = {}, {}
bomb = { carrier = nil, dropped = nil, planted = false, defused = false, x = 0, y = 0, z = 0, plantMs = 0, nextBeep = 0, exploded = false, blasted = false }
plantProg, defuseProg = 0, 0
matchOverClock = 0
