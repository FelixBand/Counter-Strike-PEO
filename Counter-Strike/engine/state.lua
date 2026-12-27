-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== state ================================================================================================================
online = false
aiNoise = function() end                  -- set by the bot AI: lets bots hear gunfire, footsteps, grenades and the bomb
BSP = nil                              -- set when the song is a map (cstrike/maps/<song>.bsp), see engine/bsp_world.lua
CHEATS = { botStop = false, on = false, typing = false, chatReady = false }
meSid = 'me'
me = nil
ships, order = {}, {}
tracers = {}
clock = 0
timers = { send = 0, hb = 0, seen = 0, spot = 0, hud = 0, bots = 0, team = 0 }
shipCount = 0
feed = {}
endedSong = false
V = {
    pitch = 0, punchUp = 0, punchSide = 0, punchRoll = 0, stairZ = 0, punchDir = 1, zoom = 0, resumeZoom = 0, dmg = 0, lastSlots = 12,
    lookOK = true, shader = false, anim = { action = 'draw', elapsed = 0, weapon = 2, sound = 1 },
    nextAttack = 0, flashUntil = 0, lastWeapon = 1, bobTime = 0, trigger = false,
    crossDist = 4, beepUntil = 0, text = {}, hintUntil = 12, shotCount = 0,
    specSid = nil, specTarget = nil, suppressPauseUntil = 0,
    started = false,
}
ammo = {}
NPL = 20
game = { phase = PH_WAIT, round = 0, phaseMs = 0, scoreT = 0, scoreCT = 0, winner = -1, reason = '', t0 = 0, mode = 'bomb',
    streak = { [0] = 0, [1] = 0 }, loserBonus = 1400 }
