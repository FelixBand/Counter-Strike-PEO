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

-- ===== the animations of the bodies =======================================================================================
-- The bodies of the players (engine/raw/players.lua) are made of poses, and an animation is a row of poses sampled from the real sequence of the model:
-- a fixed number of them, whatever the model, so that posesFor (engine/frame.lua) can pick one by the time that has passed. After the 66 poses of
-- the walk, run, aim and so on come: reload (4 weapon classes x standing / crouching), the knife swing and the grenade throw, all of them upper bodies
-- with the weapon in the hand; then four ways to die. `sec`: how long the real sequence lasts (it is played at that speed), [0] terrorists, [1] counter-terrorists
-- exts: the ways to hold a weapon, the m_szAnimExtention of the game (ref_aim_<ext> in player.mdl): 0 onehanded 1 ak47 2 shotgun 3 rifle 4 carbine 5 mp5 6 m249
-- 7 dualpistols 8 c4 (EXT_NAMES in engine/raw/players.lua, ANIM_EXT below says which weapon holds which). base: the poses before the animations
CLIP = { reload = 36, melee = 12, die = 16, exts = 9 }
CLIP.base = 38 + CLIP.exts * 7
CLIP.crouch = 24 + CLIP.exts * 5                            -- the first crouching aim pose
CLIP.flat = CLIP.reload * CLIP.exts * 2 + CLIP.melee * 2                -- the poses of the upper bodies of all of them
CLIP.dieAt = CLIP.base + CLIP.flat                          -- the first pose of the first way to die; the others follow, `die` each
CLIP.keys = CLIP.dieAt + CLIP.die * 4                       -- the number of poses before the ones in between (the chains) start
CLIP.sec = {
    [0] = { reload = { 1.0, 1.667, 1.667, 1.667, 1.667, 1.667, 1.667, 1.0, 1.667 }, melee = 0.5, nade = 0.833, die = { 0.818, 0.923, 1.125, 1.423 } },
    [1] = { reload = { 2.0, 3.0, 2.5, 3.0, 3.0, 3.0, 3.0, 3.5, 2.0 }, melee = 1.0, nade = 0.667, die = { 1.167, 1.333, 1.833, 1.767 } },
}
-- how a soldier holds each weapon of the game (CBasePlayerWeapon::DefaultDeploy in the game's code): the number of its ext above
ANIM_EXT = { usp = 0, glock18 = 0, deagle = 0, p228 = 0, fiveseven = 0, mac10 = 0, tmp = 0, elite = 7, ak47 = 1, galil = 1, m3 = 2, awp = 3, scout = 3, m4a1 = 3, sg550 = 3,
    aug = 4, famas = 4, p90 = 4, ump45 = 4, mp5 = 5, g3sg1 = 5, sg552 = 5, m249 = 6, xm1014 = 6, c4 = 8 }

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
