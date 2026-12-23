-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

nades, smokes = {}, {}
bomb = { carrier = nil, dropped = nil, planted = false, defused = false, x = 0, y = 0, z = 0, plantMs = 0, nextBeep = 0, exploded = false, blasted = false }
plantProg, defuseProg = 0, 0
C4 = { arming = false, placed = false, armedAt = 0, nextCheck = 0, nextAttack = 0 }     -- CC4: m_bStartedArming, m_fArmedTime ...
matchOverClock = 0
