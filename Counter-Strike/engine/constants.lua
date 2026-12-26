-- ===== tuning ==============================================================================================================
VIEW_W, VIEW_H = 1280, 720
MAX_HP = 100
SEND_DT = 1 / 25                                   -- state packets per second: what the others see of you is this fresh
MAX_TRACERS = 60
PREFIX = 'CS5|'
-- pm_shared / server defaults
PHYS = { gravity = 800, jump = 268.33, hopCap = 1.2, friction = 4, stopSpeed = 75, accel = 5, airAccel = 10, airCap = 30,
    walkScale = 0.52, duckScale = 0.333 }
EYE_STAND, EYE_DUCK = 53, 30
-- hit zones measured from the GIGN hitboxes: { low, high, radius, damage multiplier, name }
ZONES_STAND = { { 50, 63, 6, 4.0, 'head' }, { 36, 50, 12, 1.0, 'chest' }, { 27, 36, 11, 1.25, 'stomach' }, { 0, 27, 10, 0.75, 'legs' } }
ZONES_DUCK = { { 36, 49, 6, 4.0, 'head' }, { 25, 36, 12, 1.0, 'chest' }, { 19, 25, 12, 1.25, 'stomach' }, { 0, 19, 12, 0.75, 'legs' } }
ZOOM = { [0] = 1.0, [1] = 0.36397, [2] = 0.08749 }      -- tan(fov / 2) for fov 90 / 40 / 10; a weapon's own steps: zooms = { ... }
function zoomTan(w, level) return level > 0 and (w and w.zooms or ZOOM)[level] or ZOOM[0] end
atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs = math.sqrt, math.cos, math.sin, math.tan, math.atan, math.floor,
    math.ceil, math.max, math.min, math.abs
PI = math.pi

MMS = 1                                            -- radar scale (set from the map's radar picture)
MM_X, MM_Y = 16, 16
-- the circular minimap (GTA III style): a window onto the big radar picture that follows you and turns with your view
-- (settings live in V.radarD, V.radarStill and V.radarMove, set where the radar is built: the script is out of local variables)
-- match phases: the engine keeps them in `game`, a gamemode decides how it moves between them
PH_WAIT, PH_FREEZE, PH_LIVE, PH_OVER, PH_MATCH = 0, 1, 2, 3, 4

-- Psych reads the empty "exclude" text of getRandomInt as the number 0, so getRandomInt(0, 3) never gives 0 (and a range that ends at 0 is
-- off too): bots always chose site B, recoil never changed sides. Shift the range so that 0 is not in it.
local psychRandomInt = getRandomInt
function getRandomInt(low, high)
    if low > 0 or high < 0 then return psychRandomInt(low, high) end
    return psychRandomInt(1, high - low + 1) + low - 1
end
