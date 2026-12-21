-- This is a Counter-Strike clone made in Psych Online as a cool experiment as to what Psych Online can do.
-- Silent 4 minute "song" = lobby + shared clock; everything FNF is hidden. The world (BSP map, soldiers, weapons) is drawn by the
-- Away3D view of maps/bsp_world.lua; the models are baked from the GoldSrc ones (dev-tools/README.md).
--   BF side = Counter-Terrorists (blue), Opponent side = Terrorists (orange). Alone in a room you get bots.
--
-- Units: 1 tile = 40 px = 40 GoldSrc units, so speeds, ranges and heights below are the real CS numbers.
--
-- Networking (no server code): every player simulates their own character and broadcasts through the built-in "charPlay"
-- message (relayed to everyone WITH the sender's id; swallowed with Function_Stop). Messages (prefix CS5|):
--   S|x|y|yaw|hp|alive|weapon|team|kills|deaths|jumpZ|duck|reloading   own state, 15x/s
--   F|weapon|x|y|yaw|songMs|seed|pitch|spread|eyeZ                     a shot (everybody traces the same hitscan)
--   K|killerSid|weapon|headshot                                        "I died" (the victim decides about hits)
--   P|x|y|songMs   bomb planted          D|   bomb defused
--   G|phase|round|phaseMs|scoreT|scoreCT|winner|reason|planted|plantMs|bx|by|defused   round state from the "authority"
-- The authority is the player with the lowest session id; it decides when rounds start/end and repeats G every 2 s.

-- ===== tuning ==============================================================================================================
local VIEW_W, VIEW_H = 1280, 720
local MAX_HP = 100
-- match rules. 0 = no limit: the "song" is only a place to run the script in, so a match goes on until a limit is hit or everyone
-- leaves. The host can change them with /mp_maxrounds /mp_winlimit /mp_timelimit /mp_roundtime /mp_freezetime /mp_startmoney.
local CFG = { freeze = 5, round = 300, maxRounds = 0, winLimit = 5, timeLimit = 0, startMoney = 800, buyTime = 20 }
local OVER_MS = 4500
MAX_MONEY = 16000
local BOMB_MS = 35000
local PLANT_TIME, DEFUSE_TIME = 3.0, 5.0
local SEND_DT = 1 / 25                                   -- state packets per second: what the others see of you is this fresh
local MAX_TRACERS = 60
local BOTS_PER_TEAM = 3
local MAX_BOTS = 16
local BOT_SYNC_DT = 0.15
local PREFIX = 'CS5|'
local COLOR_T, COLOR_CT = 'FFA640', '5AA9FF'
local HUD_COLOR = 'FFA000'            -- the classic CS HUD orange
local BUY = { x = 28, y = 150, w = 380, rowH = 26, rows = 11, on = 'FFB000', off = '7A7A7A' }   -- buy menu layout (one table: Lua caps locals)
BUY.bgH = 42 + BUY.rows * BUY.rowH + 14
-- pm_shared / server defaults
local PHYS = { gravity = 800, jump = 268.33, friction = 4, stopSpeed = 75, accel = 5, airAccel = 10, airCap = 30,
    walkScale = 0.52, duckScale = 0.333 }
local EYE_STAND, EYE_DUCK = 53, 30
-- hit zones measured from the GIGN hitboxes: { low, high, radius, damage multiplier, name }
local ZONES_STAND = { { 50, 63, 6, 4.0, 'head' }, { 36, 50, 12, 1.0, 'chest' }, { 27, 36, 11, 1.25, 'stomach' }, { 0, 27, 10, 0.75, 'legs' } }
local ZONES_DUCK = { { 36, 49, 6, 4.0, 'head' }, { 25, 36, 12, 1.0, 'chest' }, { 19, 25, 12, 1.25, 'stomach' }, { 0, 19, 12, 0.75, 'legs' } }

-- numbers from the CS 1.6 game code (cs16-client / ReGameDLL). Weapon ids are fixed: they are sent over the network and index the
-- view model data below.  slot: 1 primary, 2 pistol, 3 knife, 4 grenades.  cls: third-person pose class (0 pistol, 1 rifle,
-- 2 shotgun, 3 sniper, 4 knife, 5 grenade).  sp: how the spread is worked out ('pistol' 'rifle' 'shotgun' 'sniper' 'none').
W_USP, W_AK, W_M3, W_AWP, W_GLOCK, W_DEAGLE, W_MP5, W_M4, W_KNIFE, W_HE, W_FLASH, W_SMOKE, W_P228, W_FIVESEVEN, W_ELITE, W_XM1014, W_TMP, W_MAC10, W_UMP45, W_P90, W_GALIL, W_FAMAS, W_SG552, W_AUG, W_SCOUT, W_SG550, W_G3SG1, W_M249, W_STAB = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29

-- BEGIN CS16 EXPANSION WEAPONS (port_cs16_weapons_3d_v2.py)
local SMG_KICKS = {
    move = { 0.6, 0.25, 0.15, 0.035, 3.8, 1.5, 7 },
    air  = { 1.2, 0.6, 0.3, 0.18, 6.0, 3.5, 5 },
    duck = { 0.45, 0.18, 0.1, 0.015, 2.8, 1.0, 9 },
    stand= { 0.55, 0.22, 0.11, 0.025, 3.4, 1.2, 8 },
}
local NEW_RIFLE_KICKS = {
    move = { 1.0, 0.4, 0.2, 0.04, 5.5, 2.5, 7 },
    air  = { 1.4, 0.7, 0.35, 0.2, 7.0, 5.0, 5 },
    duck = { 0.6, 0.25, 0.13, 0.02, 4.0, 1.5, 9 },
    stand= { 0.8, 0.35, 0.16, 0.035, 5.0, 2.0, 8 },
}
-- END CS16 EXPANSION WEAPONS SUPPORT

local weapons = {
    { name = 'USP', key = 'usp', sound = 'cstrike/weapons/usp_unsil-1', cycle = 0.15, damage = 34, rangeMod = 0.79, range = 4096,
      speed = 250, armorMod = 1.0, deploy = 0.75, reload = 2.7, auto = false, mag = 12, reserve = 100, pellets = 1,
      accuracy = 0.92, cross = { 8, 3 }, flash = 130, slot = 2, cls = 0, price = 500, team = 1, sp = 'pistol', kick = 2, dry = 'dryfire_pistol' },
    { name = 'AK-47', key = 'ak47', sound = 'cstrike/weapons/ak47-1', cycle = 0.0955, damage = 36, rangeMod = 0.98, range = 8192,
      speed = 221, armorMod = 1.55, deploy = 0.75, reload = 2.45, auto = true, mag = 30, reserve = 90, pellets = 1,
      accuracy = 0.2, cross = { 4, 4 }, flash = 210, slot = 1, cls = 1, price = 2500, team = 0, sp = 'rifle',
      rf = { 0.04, 0.4, 0.04, 0.07, 0, 0.0275 }, acc = { 3, 200, 0.35, 1.25 },
      kicks = { move = { 1.5, 0.45, 0.225, 0.05, 6.5, 2.5, 7 }, air = { 2.0, 1.0, 0.5, 0.35, 9.0, 6.0, 5 },
                duck = { 0.9, 0.35, 0.15, 0.025, 5.5, 1.5, 9 }, stand = { 1.0, 0.375, 0.175, 0.0375, 5.75, 1.75, 8 } }, dry = 'dryfire_rifle' },
    { name = 'M3', key = 'm3', sound = 'cstrike/weapons/m3-1', cycle = 0.875, damage = 20, rangeMod = 1.0, range = 3000,
      speed = 230, armorMod = 1.0, deploy = 0.75, reload = 0.55, auto = true, mag = 8, reserve = 32, pellets = 9,
      accuracy = 0, cross = { 8, 6 }, flash = 240, slot = 1, cls = 2, price = 1700, sp = 'shotgun', shells = true, dry = 'dryfire_rifle' },
    { name = 'AWP', key = 'awp', sound = 'cstrike/weapons/awp1', cycle = 1.45, damage = 115, rangeMod = 0.99, range = 8192,
      speed = 210, armorMod = 1.95, deploy = 1.45, reload = 2.5, auto = false, mag = 10, reserve = 30, pellets = 1,
      accuracy = 0, cross = { 8, 3 }, flash = 220, slot = 1, cls = 3, price = 4750, sp = 'sniper', scope = true, boltAction = true, dry = 'dryfire_rifle' },
    { name = 'Glock 18', key = 'glock18', sound = 'cstrike/weapons/glock18-1', cycle = 0.2, damage = 25, rangeMod = 0.75, range = 4096,
      speed = 250, armorMod = 0.75, deploy = 0.75, reload = 2.2, auto = false, mag = 20, reserve = 120, pellets = 1,
      accuracy = 0.9, cross = { 8, 3 }, flash = 120, slot = 2, cls = 0, price = 400, team = 0, sp = 'pistol', kick = 2, burst = true, burstAnims = { 'shoot', 'shoot2', 'shoot3' }, burstGap = 0.08, burstCooldown = 0.55, dry = 'dryfire_pistol',
      pf = { 1.0, 0.165, 0.095, 0.1 } },
    { name = 'Desert Eagle', key = 'deagle', sound = 'cstrike/weapons/deagle-1', cycle = 0.225, damage = 54, rangeMod = 0.81, range = 4096,
      speed = 245, armorMod = 1.5, deploy = 0.75, reload = 2.2, auto = false, mag = 7, reserve = 35, pellets = 1,
      accuracy = 0.9, cross = { 8, 3 }, flash = 150, slot = 2, cls = 0, price = 650, sp = 'pistol', kick = 4, dry = 'dryfire_pistol',
      pf = { 1.5, 0.25, 0.115, 0.13 } },
    { name = 'MP5', key = 'mp5', sound = 'cstrike/weapons/mp5-1', cycle = 0.075, damage = 26, rangeMod = 0.84, range = 4096,
      speed = 250, armorMod = 0.63, deploy = 0.75, reload = 2.63, auto = true, mag = 30, reserve = 120, pellets = 1,
      accuracy = 0.45, cross = { 4, 4 }, flash = 150, slot = 1, cls = 1, price = 1500, sp = 'rifle',
      rf = { 0, 0.2, 0, 0.07, 0, 0.02 }, acc = { 2, 220.1, 0.45, 0.75 },
      kicks = { move = { 0.9, 0.3, 0.2, 0.04, 4.0, 2.0, 7 }, air = { 1.4, 0.7, 0.3, 0.2, 6.0, 4.0, 5 },
                duck = { 0.6, 0.2, 0.12, 0.02, 3.5, 1.2, 9 }, stand = { 0.9, 0.475, 0.35, 0.0425, 5.0, 3.0, 6 } }, dry = 'dryfire_rifle' },
    { name = 'M4A1', key = 'm4a1', sound = 'cstrike/weapons/m4a1-1', cycle = 0.09, damage = 33, rangeMod = 0.97, range = 8192,
      speed = 230, armorMod = 1.4, deploy = 0.75, reload = 3.05, auto = true, mag = 30, reserve = 90, pellets = 1,
      accuracy = 0.2, cross = { 4, 4 }, flash = 120, slot = 1, cls = 1, price = 3100, team = 1, sp = 'rifle',
      rf = { 0.035, 0.4, 0.035, 0.07, 0, 0.02 }, acc = { 3, 220, 0.3, 1.0 },
      kicks = { move = { 1.0, 0.45, 0.28, 0.045, 5.5, 3.5, 7 }, air = { 1.2, 0.5, 0.23, 0.15, 6.5, 5.5, 6 },
                duck = { 0.6, 0.3, 0.13, 0.02, 4.5, 1.5, 9 }, stand = { 0.8, 0.4, 0.15, 0.0375, 5.0, 2.0, 8 } }, dry = 'dryfire_rifle' },
    { name = 'Knife', key = 'knife', sound = 'cstrike/weapons/knife_slash1', cycle = 0.42, damage = 15, rangeMod = 1.0, range = 48,
      speed = 250, armorMod = 1.7, deploy = 0.75, reload = 0, auto = true, mag = 1, reserve = 0, pellets = 1,
      accuracy = 0, cross = { 0, 0 }, flash = 0, slot = 3, cls = 4, price = 0, sp = 'none', kind = 'knife', fat = 8 },
    { name = 'HE Grenade', key = 'hegrenade', cycle = 0.5, speed = 250, deploy = 0.8, reload = 0, auto = false, mag = 1, reserve = 0,
      pellets = 0, accuracy = 0, cross = { 0, 0 }, flash = 0, slot = 4, cls = 5, price = 300, sp = 'none', kind = 'nade', max = 1, damage = 0,
      range = 0, rangeMod = 1, armorMod = 1 },
    { name = 'Flashbang', key = 'flashbang', cycle = 0.5, speed = 250, deploy = 0.8, reload = 0, auto = false, mag = 1, reserve = 0,
      pellets = 0, accuracy = 0, cross = { 0, 0 }, flash = 0, slot = 4, cls = 5, price = 200, sp = 'none', kind = 'nade', max = 2, damage = 0,
      range = 0, rangeMod = 1, armorMod = 1 },
    { name = 'Smoke Grenade', key = 'smokegrenade', cycle = 0.5, speed = 250, deploy = 0.8, reload = 0, auto = false, mag = 1, reserve = 0,
      pellets = 0, accuracy = 0, cross = { 0, 0 }, flash = 0, slot = 4, cls = 5, price = 300, sp = 'none', kind = 'nade', max = 1, damage = 0,
      range = 0, rangeMod = 1, armorMod = 1 },
    -- not in any slot: the knife's right click stab, so every client can replay it as a hit
    { name = 'P228', key = 'p228', sound = 'cstrike/weapons/p228-1', cycle = 0.15, damage = 32, rangeMod = 0.80, range = 4096,
      speed = 250, armorMod = 1.0, deploy = 0.75, reload = 2.7, auto = false, mag = 13, reserve = 52, pellets = 1,
      accuracy = 0.9, cross = { 8, 3 }, flash = 130, slot = 2, cls = 0, price = 600, sp = 'pistol', kick = 2,
      pf = { 1.5, 0.255, 0.075, 0.15 }, dry = 'dryfire_pistol' },
    { name = 'Five-SeveN', key = 'fiveseven', sound = 'cstrike/weapons/fiveseven-1', cycle = 0.15, damage = 20, rangeMod = 0.885, range = 4096,
      speed = 250, armorMod = 1.0, deploy = 0.75, reload = 2.7, auto = false, mag = 20, reserve = 100, pellets = 1,
      accuracy = 0.92, cross = { 8, 3 }, flash = 125, slot = 2, cls = 0, price = 750, team = 1, sp = 'pistol', kick = 2,
      pf = { 1.5, 0.255, 0.075, 0.15 }, dry = 'dryfire_pistol' },
    { name = 'Dual Berettas', key = 'elite', sound = 'cstrike/weapons/elite_fire', cycle = 0.0985, cycleLeft = 0.122, cycleRight = 0.075,
      damage = 36, rangeMod = 0.75, range = 4096, speed = 250, armorMod = 0.75, deploy = 0.9, reload = 4.5,
      auto = false, mag = 30, reserve = 120, pellets = 1, accuracy = 0.88, cross = { 8, 3 }, flash = 115,
      slot = 2, cls = 0, price = 800, team = 0, sp = 'pistol', kick = 2, dual = true,
      pf = { 1.3, 0.175, 0.08, 0.1 }, dry = 'dryfire_pistol' },
    { name = 'XM1014', key = 'xm1014', sound = 'cstrike/weapons/xm1014-1', cycle = 0.25, damage = 20, rangeMod = 1.0, range = 3048,
      speed = 240, armorMod = 1.0, deploy = 0.9, reload = 0.55, auto = true, mag = 7, reserve = 32, pellets = 6,
      accuracy = 0, cross = { 8, 6 }, flash = 240, slot = 1, cls = 2, price = 3000, sp = 'shotgun', shells = true,
      dry = 'dryfire_rifle' },
    { name = 'TMP', key = 'tmp', sound = 'cstrike/weapons/tmp-1', cycle = 0.07, damage = 20, rangeMod = 0.85, range = 4096,
      speed = 250, armorMod = 0.63, deploy = 0.75, reload = 2.12, auto = true, mag = 30, reserve = 120, pellets = 1,
      accuracy = 0.2, cross = { 5, 4 }, flash = 105, slot = 1, cls = 1, price = 1250, team = 1, sp = 'rifle',
      rf = { 0.0, 0.25, 0.0, 0.15, 0.0, 0.01 }, acc = { 3, 200, 0.55, 1.4 }, kicks = SMG_KICKS, dry = 'dryfire_rifle' },
    { name = 'MAC-10', key = 'mac10', sound = 'cstrike/weapons/mac10-1', cycle = 0.07, damage = 29, rangeMod = 0.82, range = 4096,
      speed = 250, armorMod = 0.63, deploy = 0.75, reload = 3.15, auto = true, mag = 30, reserve = 100, pellets = 1,
      accuracy = 0.15, cross = { 6, 4 }, flash = 115, slot = 1, cls = 1, price = 1400, team = 0, sp = 'rifle',
      rf = { 0.0, 0.375, 0.0, 0.25, 0.0, 0.03 }, acc = { 3, 200, 0.6, 1.65 }, kicks = SMG_KICKS, dry = 'dryfire_rifle' },
    { name = 'UMP-45', key = 'ump45', sound = 'cstrike/weapons/ump45-1', cycle = 0.1, damage = 30, rangeMod = 0.82, range = 4096,
      speed = 250, armorMod = 0.9, deploy = 0.75, reload = 3.5, auto = true, mag = 25, reserve = 100, pellets = 1,
      accuracy = 0.0, cross = { 6, 4 }, flash = 115, slot = 1, cls = 1, price = 1700, sp = 'rifle',
      rf = { 0.0, 0.24, 0.0, 0.15, 0.0, 0.04 }, acc = { 2, 210, 0.5, 1.0 }, kicks = SMG_KICKS, dry = 'dryfire_rifle' },
    { name = 'P90', key = 'p90', sound = 'cstrike/weapons/p90-1', cycle = 0.066, damage = 21, rangeMod = 0.885, range = 4096,
      speed = 245, armorMod = 0.85, deploy = 0.75, reload = 3.4, auto = true, mag = 50, reserve = 100, pellets = 1,
      accuracy = 0.2, cross = { 5, 4 }, flash = 110, slot = 1, cls = 1, price = 2350, sp = 'rifle',
      rf = { 0.0, 0.3, 0.0, 0.115, 0.0, 0.045 }, acc = { 2, 175, 0.45, 1.0 }, kicks = SMG_KICKS, dry = 'dryfire_rifle' },
    { name = 'Galil', key = 'galil', sound = 'cstrike/weapons/galil-1', cycle = 0.0875, damage = 30, rangeMod = 0.98, range = 8192,
      speed = 240, armorMod = 1.4, deploy = 0.9, reload = 2.45, auto = true, mag = 35, reserve = 90, pellets = 1,
      accuracy = 0.2, cross = { 5, 4 }, flash = 185, slot = 1, cls = 1, price = 2000, team = 0, sp = 'rifle',
      rf = { 0.04, 0.3, 0.04, 0.07, 0.0375, 0.0 }, acc = { 3, 200, 0.35, 1.25 }, kicks = NEW_RIFLE_KICKS, dry = 'dryfire_rifle' },
    { name = 'FAMAS', key = 'famas', sound = 'cstrike/weapons/famas-1', cycle = 0.0825, damage = 30, rangeMod = 0.96, range = 8192,
      speed = 240, armorMod = 1.35, deploy = 0.9, reload = 3.3, auto = true, mag = 25, reserve = 90, pellets = 1,
      accuracy = 0.2, cross = { 5, 4 }, flash = 180, slot = 1, cls = 1, price = 2250, team = 1, sp = 'rifle', burst = true, burstDamage = 34,
      burstAnims = { 'shoot', 'shoot2', 'shoot3' }, burstGap = 0.08, burstCooldown = 0.55, rf = { 0.03, 0.3, 0.03, 0.07, 0.02, 0.0 },
      acc = { 3, 215, 0.3, 1.0 }, kicks = NEW_RIFLE_KICKS, dry = 'dryfire_rifle' },
    { name = 'SG 552', key = 'sg552', sound = 'cstrike/weapons/sg552-1', cycle = 0.0825, scopedCycle = 0.135,
      damage = 33, rangeMod = 0.955, range = 8192, speed = 235, armorMod = 1.4, deploy = 1.0, reload = 3.0,
      auto = true, mag = 30, reserve = 90, pellets = 1, accuracy = 0.2, cross = { 5, 4 }, flash = 185,
      slot = 1, cls = 1, price = 3500, team = 0, sp = 'rifle', scope = true, scopedSpeed = 200,
      rf = { 0.035, 0.45, 0.035, 0.075, 0.02, 0.0 }, acc = { 3, 220, 0.3, 1.0 }, kicks = NEW_RIFLE_KICKS, dry = 'dryfire_rifle' },
    { name = 'AUG', key = 'aug', sound = 'cstrike/weapons/aug-1', cycle = 0.0825, scopedCycle = 0.135,
      damage = 32, rangeMod = 0.96, range = 8192, speed = 240, armorMod = 1.4, deploy = 1.0, reload = 3.3,
      auto = true, mag = 30, reserve = 90, pellets = 1, accuracy = 0.2, cross = { 5, 4 }, flash = 185,
      slot = 1, cls = 1, price = 3500, team = 1, sp = 'rifle', scope = true, scopedSpeed = 200,
      rf = { 0.035, 0.4, 0.035, 0.07, 0.02, 0.0 }, acc = { 3, 215, 0.3, 1.0 }, kicks = NEW_RIFLE_KICKS, dry = 'dryfire_rifle' },
    { name = 'Scout', key = 'scout', sound = 'cstrike/weapons/scout_fire-1', cycle = 1.25, damage = 75, rangeMod = 0.98, range = 8192,
      speed = 260, armorMod = 1.8, deploy = 1.0, reload = 2.0, auto = false, mag = 10, reserve = 90, pellets = 1,
      accuracy = 0, cross = { 8, 3 }, flash = 190, slot = 1, cls = 3, price = 2750, sp = 'sniper', scope = true, scopedSpeed = 220, boltAction = true,
      kick = 5, dry = 'dryfire_rifle' },
    { name = 'SG 550', key = 'sg550', sound = 'cstrike/weapons/sg550-1', cycle = 0.25, damage = 70, rangeMod = 0.98, range = 8192,
      speed = 210, armorMod = 1.8, deploy = 1.0, reload = 3.35, auto = false, mag = 30, reserve = 90, pellets = 1,
      accuracy = 0.9, cross = { 8, 3 }, flash = 190, slot = 1, cls = 3, price = 4200, team = 1, sp = 'sniper',
      scope = true, scopedSpeed = 150, kick = 5, dry = 'dryfire_rifle' },
    { name = 'G3SG1', key = 'g3sg1', sound = 'cstrike/weapons/g3sg1-1', cycle = 0.25, damage = 80, rangeMod = 0.98, range = 8192,
      speed = 210, armorMod = 1.8, deploy = 1.0, reload = 3.5, auto = false, mag = 20, reserve = 90, pellets = 1,
      accuracy = 0.2, cross = { 8, 3 }, flash = 190, slot = 1, cls = 3, price = 5000, team = 0, sp = 'sniper',
      scope = true, scopedSpeed = 150, kick = 5, dry = 'dryfire_rifle' },
    { name = 'M249', key = 'm249', sound = 'cstrike/weapons/m249-1', cycle = 0.1, damage = 32, rangeMod = 0.97, range = 8192,
      speed = 220, armorMod = 1.35, deploy = 1.0, reload = 4.7, auto = true, mag = 100, reserve = 200, pellets = 1,
      accuracy = 0.2, cross = { 5, 5 }, flash = 200, slot = 1, cls = 1, price = 5750, sp = 'rifle',
      rf = { 0.045, 0.5, 0.045, 0.095, 0.03, 0.0 }, acc = { 3, 175, 0.4, 0.9 }, kicks = NEW_RIFLE_KICKS, dry = 'dryfire_rifle' },
    { name = 'Knife', key = 'knife', sound = 'cstrike/weapons/knife_stab', cycle = 1.1, damage = 65, rangeMod = 1.0, range = 32,
      speed = 250, armorMod = 1.7, deploy = 0.75, reload = 0, auto = false, mag = 1, reserve = 0, pellets = 1,
      accuracy = 0, cross = { 0, 0 }, flash = 0, slot = 0, cls = 4, price = 0, sp = 'none', kind = 'knife', fat = 8, hidden = true },
}
local ZOOM = { [0] = 1.0, [1] = 0.36397, [2] = 0.08749 }      -- tan(fov / 2) for fov 90 / 40 / 10

-- BEGIN GENERATED (dev-tools/bake_assets.py)
local VIEW_DATA = { { clips = { idle = { first = 0, count = 1, dur = 1.875, events = {  }, muzzle = nil }, shoot = { first = 1, count = 31, dur = 1.0, events = {  }, muzzle = { 782, 471 } }, shootlast = { first = 32, count = 23, dur = 0.938, events = {  }, muzzle = { 782, 471 } }, reload = { first = 55, count = 60, dur = 2.703, events = { { 0.459, 'usp_clipout' }, { 1.081, 'usp_clipin' }, { 2.216, 'usp_sliderelease' } }, muzzle = nil }, draw = { first = 115, count = 25, dur = 1.0, events = { { 0.021, 'de_deploy' }, { 0.542, 'usp_slideback' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.533, events = {  }, muzzle = nil }, shoot = { first = 1, count = 25, dur = 0.8, events = {  }, muzzle = { 801, 477 } }, reload = { first = 26, count = 55, dur = 2.432, events = { { 0.351, 'ak47_clipout' }, { 1.541, 'ak47_clipin' } }, muzzle = nil }, draw = { first = 81, count = 25, dur = 1.0, events = { { 0.367, 'ak47_boltpull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.833, events = {  }, muzzle = nil }, shoot = { first = 1, count = 29, dur = 1.156, events = {  }, muzzle = { 796, 476 } }, draw = { first = 30, count = 25, dur = 1.0, events = { { 0.367, 'm3_pump' } }, muzzle = nil }, reloadStart = { first = 55, count = 13, dur = 0.5, events = {  }, muzzle = nil }, reloadInsert = { first = 68, count = 11, dur = 0.415, events = { { 0.0, 'm3_insertshell' } }, muzzle = nil }, reloadEnd = { first = 79, count = 20, dur = 0.868, events = { { 0.0, 'm3_pump' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.5, events = {  }, muzzle = nil }, shoot = { first = 1, count = 29, dur = 1.171, events = { { 0.429, 'boltup' }, { 0.543, 'boltpull1' }, { 0.914, 'boltdown' } }, muzzle = { 778, 441 } }, reload = { first = 30, count = 59, dur = 2.9, events = { { 0.867, 'awp_clipout' }, { 1.767, 'awp_clipin' } }, muzzle = nil }, draw = { first = 89, count = 25, dur = 1.0, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.625, events = {  }, muzzle = nil }, shoot = { first = 1, count = 23, dur = 0.75, events = {  }, muzzle = { 809, 501 } }, shoot2 = { first = 24, count = 23, dur = 0.75, events = {  }, muzzle = { 809, 501 } }, shoot3 = { first = 47, count = 16, dur = 0.5, events = {  }, muzzle = { 807, 502 } }, shootlast = { first = 63, count = 15, dur = 0.571, events = {  }, muzzle = { 807, 502 } }, reload = { first = 78, count = 48, dur = 2.143, events = { { 0.457, 'clipout1' }, { 1.371, 'clipin1' }, { 1.771, 'sliderelease1' } }, muzzle = nil }, draw = { first = 126, count = 27, dur = 1.089, events = { { 0.378, 'slideback1' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.062, events = {  }, muzzle = nil }, shoot = { first = 1, count = 18, dur = 0.575, events = {  }, muzzle = { 843, 495 } }, shootlast = { first = 19, count = 15, dur = 0.575, events = {  }, muzzle = { 843, 495 } }, reload = { first = 34, count = 49, dur = 2.167, events = { { 0.467, 'de_clipout' }, { 1.133, 'de_clipin' } }, muzzle = nil }, draw = { first = 83, count = 25, dur = 1.0, events = { { 0.033, 'de_deploy' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.667, events = {  }, muzzle = nil }, shoot = { first = 1, count = 21, dur = 0.667, events = {  }, muzzle = { 814, 504 } }, reload = { first = 22, count = 59, dur = 2.632, events = { { 0.395, 'mp5_clipout' }, { 1.211, 'mp5_clipin' }, { 2.026, 'mp5_slideback' } }, muzzle = nil }, draw = { first = 81, count = 22, dur = 0.857, events = { { 0.371, 'mp5_slideback' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.5, events = {  }, muzzle = nil }, shoot = { first = 1, count = 37, dur = 1.5, events = {  }, muzzle = { 776, 464 } }, reload = { first = 38, count = 68, dur = 3.054, events = { { 0.676, 'm4a1_clipout' }, { 1.432, 'm4a1_clipin' }, { 2.378, 'm4a1_boltpull' } }, muzzle = nil }, draw = { first = 106, count = 25, dur = 1.0, events = { { 0.025, 'm4a1_deploy' }, { 0.425, 'm4a1_boltpull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 12.5, events = {  }, muzzle = nil }, draw = { first = 1, count = 25, dur = 1.0, events = {  }, muzzle = nil }, shoot = { first = 26, count = 29, dur = 1.182, events = {  }, muzzle = nil }, shoot2 = { first = 55, count = 29, dur = 1.182, events = {  }, muzzle = nil }, stab = { first = 84, count = 33, dur = 1.314, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.333, events = {  }, muzzle = nil }, draw = { first = 1, count = 17, dur = 0.667, events = {  }, muzzle = nil }, pullpin = { first = 18, count = 24, dur = 0.976, events = { { 0.659, 'pinpull' } }, muzzle = nil }, throw = { first = 42, count = 19, dur = 0.767, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.333, events = {  }, muzzle = nil }, draw = { first = 1, count = 17, dur = 0.667, events = {  }, muzzle = nil }, pullpin = { first = 18, count = 24, dur = 0.976, events = { { 0.659, 'pinpull' } }, muzzle = nil }, throw = { first = 42, count = 19, dur = 0.767, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.333, events = {  }, muzzle = nil }, draw = { first = 1, count = 17, dur = 0.667, events = {  }, muzzle = nil }, pullpin = { first = 18, count = 24, dur = 0.976, events = { { 0.659, 'pinpull' } }, muzzle = nil }, throw = { first = 42, count = 19, dur = 0.767, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.625, events = {  }, muzzle = nil }, shoot = { first = 1, count = 23, dur = 0.735, events = {  }, muzzle = { 856, 513 } }, shootlast = { first = 24, count = 19, dur = 0.735, events = {  }, muzzle = { 856, 513 } }, reload = { first = 43, count = 61, dur = 2.714, events = { { 0.686, 'p228_clipout' }, { 1.4, 'p228_clipin' }, { 2.314, 'p228_sliderelease' } }, muzzle = nil }, draw = { first = 104, count = 25, dur = 1.0, events = { { 0.033, 'de_deploy' }, { 0.5, 'p228_slidepull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.125, events = {  }, muzzle = nil }, shoot = { first = 1, count = 20, dur = 0.639, events = {  }, muzzle = { 842, 523 } }, shootlast = { first = 21, count = 16, dur = 0.639, events = {  }, muzzle = { 842, 523 } }, reload = { first = 37, count = 71, dur = 3.2, events = { { 0.5, 'fiveseven_clipout' }, { 1.367, 'fiveseven_clipin' }, { 2.5, 'fiveseven_sliderelease' } }, muzzle = nil }, draw = { first = 108, count = 25, dur = 1.0, events = { { 0.433, 'fiveseven_slidepull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.5, events = {  }, muzzle = nil }, shoot = { first = 1, count = 25, dur = 1.0, events = {  }, muzzle = { 809, 474 } }, shoot2 = { first = 26, count = 25, dur = 1.0, events = {  }, muzzle = { 880, 381 } }, shootlast = { first = 51, count = 25, dur = 1.0, events = {  }, muzzle = { 809, 474 } }, shootlast2 = { first = 76, count = 25, dur = 1.0, events = {  }, muzzle = { 836, 487 } }, reload = { first = 101, count = 101, dur = 4.567, events = { { 0.2, 'elite_reloadstart' }, { 1.467, 'elite_leftclipin' }, { 2.433, 'elite_clipout' }, { 2.733, 'elite_sliderelease' }, { 3.733, 'elite_rightclipin' }, { 4.167, 'elite_sliderelease' } }, muzzle = nil }, draw = { first = 202, count = 27, dur = 1.067, events = { { 0.033, 'elite_deploy' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.667, events = {  }, muzzle = nil }, shoot = { first = 1, count = 13, dur = 0.5, events = {  }, muzzle = { 794, 453 } }, shoot2 = { first = 14, count = 13, dur = 0.5, events = {  }, muzzle = { 794, 453 } }, draw = { first = 27, count = 25, dur = 1.0, events = { { 0.033, 'de_deploy' } }, muzzle = nil }, reloadStart = { first = 52, count = 17, dur = 0.667, events = { { 0.667, 'cliprelease1' } }, muzzle = nil }, reloadInsert = { first = 69, count = 10, dur = 0.389, events = {  }, muzzle = nil }, reloadEnd = { first = 79, count = 10, dur = 0.4, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.667, events = {  }, muzzle = nil }, shoot = { first = 1, count = 20, dur = 0.8, events = {  }, muzzle = { 810, 489 } }, reload = { first = 21, count = 48, dur = 2.12, events = { { 0.48, 'clipout1' }, { 1.28, 'clipin1' } }, muzzle = nil }, draw = { first = 69, count = 22, dur = 0.889, events = { { 0.889, 'cliprelease1' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.667, events = {  }, muzzle = nil }, shoot = { first = 1, count = 23, dur = 0.926, events = {  }, muzzle = { 832, 519 } }, reload = { first = 24, count = 70, dur = 3.143, events = { { 0.629, 'mac10_clipout' }, { 1.571, 'mac10_clipin' }, { 2.486, 'mac10_boltpull' } }, muzzle = nil }, draw = { first = 94, count = 23, dur = 0.909, events = { { 0.667, 'cliprelease1' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.167, events = {  }, muzzle = nil }, shoot = { first = 1, count = 11, dur = 0.438, events = {  }, muzzle = { 834, 496 } }, reload = { first = 12, count = 78, dur = 3.485, events = { { 0.697, 'ump45_clipout' }, { 1.788, 'ump45_clipin' }, { 2.606, 'ump45_boltslap' } }, muzzle = nil }, draw = { first = 90, count = 25, dur = 1.0, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.267, events = {  }, muzzle = nil }, shoot = { first = 1, count = 11, dur = 0.4, events = {  }, muzzle = { 827, 547 } }, reload = { first = 12, count = 75, dur = 3.375, events = { { 0.425, 'p90_cliprelease' }, { 0.875, 'p90_clipout' }, { 1.875, 'p90_clipin' }, { 2.7, 'p90_boltpull' } }, muzzle = nil }, draw = { first = 87, count = 25, dur = 1.0, events = { { 0.3, 'p90_boltpull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.033, events = {  }, muzzle = nil }, shoot = { first = 1, count = 22, dur = 0.857, events = {  }, muzzle = { 749, 451 } }, reload = { first = 23, count = 58, dur = 2.571, events = { { 0.429, 'galil_clipout' }, { 1.343, 'galil_clipin' }, { 1.857, 'galil_boltpull' } }, muzzle = nil }, draw = { first = 81, count = 25, dur = 1.0, events = { { 0.286, 'galil_boltpull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.033, events = {  }, muzzle = nil }, shoot = { first = 1, count = 22, dur = 0.857, events = {  }, muzzle = { 781, 482 } }, shoot2 = { first = 23, count = 22, dur = 0.857, events = {  }, muzzle = { 781, 482 } }, shoot3 = { first = 45, count = 22, dur = 0.857, events = {  }, muzzle = { 781, 482 } }, reload = { first = 67, count = 67, dur = 3.0, events = { { 0.5, 'famas_clipout' }, { 1.567, 'famas_clipin' }, { 2.167, 'famas_forearm' } }, muzzle = nil }, draw = { first = 134, count = 22, dur = 0.857, events = { { 0.286, 'famas_forearm' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.267, events = {  }, muzzle = nil }, shoot = { first = 1, count = 22, dur = 0.857, events = {  }, muzzle = { 794, 483 } }, reload = { first = 23, count = 71, dur = 3.189, events = { { 0.432, 'sg552_clipout' }, { 1.649, 'sg552_clipin' }, { 2.432, 'sg552_boltpull' } }, muzzle = nil }, draw = { first = 94, count = 25, dur = 1.0, events = { { 0.324, 'sg552_boltpull' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.267, events = {  }, muzzle = nil }, shoot = { first = 1, count = 22, dur = 0.857, events = {  }, muzzle = { 806, 464 } }, reload = { first = 23, count = 74, dur = 3.3, events = { { 0.25, 'aug_boltpull' }, { 1.25, 'aug_clipout' }, { 2.2, 'aug_clipin' }, { 2.8, 'aug_boltslap' } }, muzzle = nil }, draw = { first = 97, count = 22, dur = 0.857, events = { { 0.257, 'aug_forearm' } }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.625, events = {  }, muzzle = nil }, shoot = { first = 1, count = 32, dur = 1.286, events = { { 0.371, 'scout_bolt' } }, muzzle = { 763, 451 } }, reload = { first = 33, count = 45, dur = 2.0, events = { { 0.433, 'scout_clipout' }, { 1.233, 'scout_clipin' } }, muzzle = nil }, draw = { first = 78, count = 25, dur = 1.0, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.125, events = {  }, muzzle = nil }, shoot = { first = 1, count = 25, dur = 1.0, events = {  }, muzzle = { 763, 453 } }, reload = { first = 26, count = 84, dur = 3.786, events = { { 0.786, 'sg550_clipout' }, { 1.643, 'sg550_clipin' }, { 2.929, 'sg550_boltpull' } }, muzzle = nil }, draw = { first = 110, count = 25, dur = 1.0, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.625, events = {  }, muzzle = nil }, shoot = { first = 1, count = 13, dur = 0.5, events = {  }, muzzle = { 778, 456 } }, reload = { first = 14, count = 104, dur = 4.667, events = { { 0.533, 'g3sg1_slide' }, { 1.8, 'g3sg1_clipout' }, { 2.833, 'g3sg1_clipin' }, { 3.867, 'g3sg1_slide' } }, muzzle = nil }, draw = { first = 118, count = 25, dur = 1.0, events = {  }, muzzle = nil } } }, { clips = { idle = { first = 0, count = 1, dur = 0.625, events = {  }, muzzle = nil }, shoot = { first = 1, count = 13, dur = 0.5, events = {  }, muzzle = { 810, 466 } }, reload = { first = 14, count = 104, dur = 4.667, events = { { 0.833, 'm249_coverup' }, { 1.533, 'm249_boxout' }, { 2.233, 'm249_boxin' }, { 2.9, 'm249_chain' }, { 3.567, 'm249_coverdown' } }, muzzle = nil }, draw = { first = 118, count = 25, dur = 1.0, events = { { 0.7, 'slideback1' } }, muzzle = nil } } } }
local LEG_DZ = { [0] = { 0.0, 0.0, 31.2, -0.6, 3.4, 11.3, 14.0, 11.9, 3.6, 11.3, 14.5, 12.5, 4.8, 9.2, 9.9, 5.5, 7.3, 9.0, -3.6, 2.5, 1.8, -3.4, 2.0, 2.6 }, [1] = { 0.0, 0.0, -4.5, -3.0, -2.3, -0.9, -0.4, -1.4, -2.3, -0.6, -0.6, -1.6, 3.9, 5.3, 4.9, 4.3, 4.8, 4.5, -2.2, -0.9, -1.4, -1.5, -0.9, -1.4 } }
-- END GENERATED

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs = math.sqrt, math.cos, math.sin, math.tan, math.atan, math.floor,
    math.ceil, math.max, math.min, math.abs
local PI = math.pi

local MMS = 1                                            -- radar scale (set from the map's radar picture)
local MM_X, MM_Y = 16, 16
-- the circular minimap (GTA III style): a window onto the big radar picture that follows you and turns with your view
-- (settings live in V.radarD, V.radarStill and V.radarMove, set where the radar is built: the script is out of local variables)
-- phases
local PH_WAIT, PH_FREEZE, PH_LIVE, PH_OVER, PH_MATCH = 0, 1, 2, 3, 4

-- ===== state ================================================================================================================
local online = false
aiNoise = function() end                  -- set by the bot AI: lets bots hear gunfire, footsteps, grenades and the bomb
local BSP = nil                              -- set when the song is a converted map (maps/<song>/), see maps/bsp_world.lua
local CHEATS = { botStop = false, on = false, typing = false, chatReady = false }
local meSid = 'me'
local me = nil
local ships, order = {}, {}
local tracers = {}
local nades, smokes = {}, {}
local hurt, die, markDead                -- defined further down; grenades need them
local clock = 0
local timers = { send = 0, hb = 0, seen = 0, spot = 0, hud = 0, bots = 0, team = 0 }
local shipCount = 0
local feed = {}
local endedSong = false
local V = {
    pitch = 0, punchUp = 0, punchSide = 0, punchDir = 1, zoom = 0, resumeZoom = 0, dmg = 0, lastSlots = 12,
    lookOK = true, shader = false, anim = { action = 'draw', elapsed = 0, weapon = 2, sound = 1 },
    nextAttack = 0, flashUntil = 0, lastWeapon = 1, bobTime = 0, trigger = false,
    crossDist = 4, beepUntil = 0, text = {}, hintUntil = 12, shotCount = 0,
    specSid = nil, specTarget = nil, suppressPauseUntil = 0,
    started = false,
}
local ammo = {}
local NPL = 12

local game = { phase = PH_WAIT, round = 0, phaseMs = 0, scoreT = 0, scoreCT = 0, winner = -1, reason = '', t0 = 0, mode = 'bomb' }
local bomb = { carrier = nil, dropped = nil, planted = false, defused = false, x = 0, y = 0, z = 0, plantMs = 0, nextBeep = 0, exploded = false, blasted = false }
local plantProg, defuseProg = 0, 0
local matchOverClock = 0

-- ===== helpers ==============================================================================================================
local function inRoom()
    return type(_G.isRoomConnected) == 'function' and type(_G.getPlayerSelfSID) == 'function' and isRoomConnected()
end

local function net(payload)
    if RP.rec then RP.tap(meSid, payload) end
    if online and type(_G.sendArena) == 'function' then sendArena(PREFIX .. payload) end
end

-- The shared clock. It does not come from the music: the music is only 4 minutes long and loops/ends, which used to end the match.
-- Every client counts real time and the authority's heartbeat (G, "sentAt") tells everybody else how far off they are.
local CLK = { ms = nil, skew = 0 }
local function nowMs() return floor((CLK.ms or 0) + CLK.skew) end

local function playCsSound(path, volume)
    if type(_G.playSound) == 'function' then playSound(path, volume or 1) end
end

-- Directional audio: the sound is panned left/right by where it is relative to where we look, quieter with distance and a bit duller
-- behind us. The CS sounds are mono, which is what lets the engine pan them. csSound is set up in onCreate (falls back to playSound).
local function playAt(path, x, y, maxDist)
    if not me then return end
    local lx, ly = me.x, me.y
    local d = sqrt((lx - x) ^ 2 + (ly - y) ^ 2)
    if d >= maxDist then return end
    local volume = max(0.08, 1 - d / maxDist)
    local pan = 0
    if d > 24 then
        local ux, uy = (x - lx) / d, (y - ly) / d
        local a = (camTargetAng and camTargetAng() or me.ang)
        pan = max(-1, min(1, (-sin(a) * ux + cos(a) * uy) * 0.95))       -- "right" of the view direction, y points down
        local ahead = cos(a) * ux + sin(a) * uy
        if ahead < 0 then volume = volume * (1 + ahead * 0.28) end
    end
    if type(_G.csSound) == 'function' then csSound(path, volume, pan) else playCsSound(path, volume) end
end

local function setText(tag, text)                      -- text rendering is costly: only touch it when it changes
    if V.text[tag] ~= text then
        V.text[tag] = text
        setTextString(tag, text)
    end
end

local function mkRect(tag, x, y, w, h, color, alpha, cam)
    makeLuaSprite(tag, '', x, y)
    makeGraphic(tag, w, h, color)
    setObjectCamera(tag, cam or 'other')
    if alpha then setProperty(tag .. '.alpha', alpha) end
    addLuaSprite(tag, true)
end

local function mkCircle(tag, r)
    makeLuaSprite(tag, '', -500, -500)
    makeGraphic(tag, r * 2, r * 2, 'FFFFFF')
    if type(_G.arenaCircle) == 'function' then arenaCircle(tag, r) end
    setObjectCamera(tag, 'other')
    addLuaSprite(tag, true)
end

local function mkText(tag, text, x, y, w, size, color, align)
    makeLuaText(tag, text, w, x, y)
    setTextSize(tag, size)
    setTextColor(tag, color or 'FFFFFF')
    setTextAlignment(tag, align or 'left')
    setTextBorder(tag, 1.5, '000000')
    setObjectCamera(tag, 'other')
    addLuaText(tag)
end

local function tint(tag, hex) setProperty(tag .. '.color', getColorFromHex(hex)) end
local function teamColor(team) return team == 1 and COLOR_CT or COLOR_T end
local function teamName(team) return team == 1 and 'COUNTER-TERRORISTS' or 'TERRORISTS' end

local function shipName(sid)
    if RP.replay and RP.names[sid] then return RP.names[sid] end
    if type(_G.arenaName) == 'function' then
        local ok, n = pcall(arenaName, sid)
        if ok and n then return tostring(n) end
    end
    return tostring(sid)
end

function knownSide(sid)                   -- the side the room says this player picked (nil while we do not know yet)
    if type(_G.arenaSide) == 'function' then
        local ok, bf = pcall(arenaSide, sid)
        if ok and bf ~= nil then return bf and 1 or 0 end
    end
    return nil
end

local function sideTeam(sid)             -- BF side = CT (1), opponent side = T (0)
    return knownSide(sid) or 1
end

-- can soldier a see soldier b?
function smokeBlocks(x1, y1, x2, y2)             -- a smoke cloud (radius ~120) on the line between the two
    for _, sm in ipairs(smokes) do
        if clock < sm.untilT then
            local dx, dy = x2 - x1, y2 - y1
            local l2 = dx * dx + dy * dy
            local t = l2 > 0 and max(0, min(1, ((sm.x - x1) * dx + (sm.y - y1) * dy) / l2)) or 0
            local px, py = x1 + dx * t, y1 + dy * t
            if (sm.x - px) ^ 2 + (sm.y - py) ^ 2 < 115 * 115 then return true end
        end
    end
    return false
end

local function sees(a, b)
    if a.blind and a.blind > clock then return false end
    if #smokes > 0 and smokeBlocks(a.x, a.y, b.x, b.y) then return false end
    return BSP.los(a.x, a.y, a.jumpZ + (a.duck and 30 or 53), b.x, b.y, b.jumpZ + (b.duck and 24 or 45))
end

local function angDiff(a, b)
    local d = (b - a) % (2 * PI)
    if d > PI then d = d - 2 * PI end
    return d
end

local function sortedSids()
    local list = {}
    if online then
        local ok, l = pcall(listPlayers)
        if ok and type(l) == 'table' then for _, sid in ipairs(l) do table.insert(list, sid) end end
    end
    table.sort(list)
    return list
end

-- Park-Miller: small enough to be exact in doubles, so every client rolls the same spread from a seed
local function seededRand(seed, i)
    local v = (seed * 7919 + i * 104729 + 12345) % 2147483647
    if v <= 0 then v = v + 2147483646 end
    v = (v * 16807) % 2147483647
    v = (v * 16807) % 2147483647
    return v / 1073741823 - 1       -- -1 .. 1
end

local function siteAt(s) return BSP.inSite(s.x, s.y, s.jumpZ) end

-- ===== soldiers ==============================================================================================================
local function resetBody(s)
    s.hp, s.alive = MAX_HP, true
    s.vx, s.vy, s.jumpZ, s.jumpVZ, s.onGround, s.duck, s.eye = 0, 0, 0, 0, true, false, EYE_STAND
    s.cycle, s.stepDistance, s.speed, s.moveYaw = 0, 0, 0, s.ang
    s.shotAt, s.reloadUntil, s.deadAt, s.headshot, s.walking = -10, 0, 0, false, false
    s.botPlant, s.botDefuse, s.thinkT, s.seenFor, s.burst, s.fireT, s.spotUntil = 0, 0, 0, 0, 0, 0, 0
    s.hullDuck, s.nav = false, nil
    s.ladder, s.ladderWant, s.ladderCool = nil, 0, 0
    s.pitch, s.targetPitch, s.eye, s.targetEye, s.zoom = 0, 0, EYE_STAND, EYE_STAND, 0
    s.specAnim = nil
end

local function createShip(sid, name, isLocal, isBot, team)
    shipCount = shipCount + 1
    local n = shipCount
    local s = {
        sid = sid, name = name, n = n, team = team, isLocal = isLocal, isBot = isBot,
        x = -500, y = -500, tx = -500, ty = -500, ang = 0, tAng = 0, kills = 0, deaths = 0, targetZ = 0,
        weapon = team == 1 and W_USP or W_GLOCK, armor = 0, helmet = false, money = CFG.startMoney, inv = {}, blind = 0,
        pitch = 0, targetPitch = 0, eye = EYE_STAND, targetEye = EYE_STAND, zoom = 0,
        lastSeen = clock, strafe = 1, aimErr = 0, goalSite = 'A', px = -500, py = -500, gotAng = false,
        dot = 'blD' .. n,
    }
    resetBody(s)
    s.alive = false
    s.inv = { [W_KNIFE] = true, [s.weapon] = true }
    s.clip = weapons[s.weapon].mag
    s.reserve = weapons[s.weapon].reserve or 0
    mkCircle(s.dot, 3)
    tint(s.dot, teamColor(team))
    setProperty(s.dot .. '.visible', false)
    ships[sid] = s
    table.insert(order, s)
    return s
end

local function removeShip(s)
    setProperty(s.dot .. '.visible', false)
    ships[s.sid] = nil
    for i, o in ipairs(order) do if o == s then table.remove(order, i) break end end
end

local function isSpotted(s)               -- the radar: any teammate has line of sight
    if not me or s.team == me.team then return true end
    return s.spotUntil > clock
end

local function ensureRemote(sid, team)
    local s = ships[sid]
    if s then return s end
    return createShip(sid, shipName(sid), false, false, team or sideTeam(sid))
end

local function spawnTracer(x, y, z, endX, endY, endZ)
    for _, b in ipairs(tracers) do
        if not b.active then
            b.active, b.x, b.y, b.z, b.endX, b.endY, b.endZ, b.life = true, x, y, z, endX, endY, endZ, 0.05
            return
        end
    end
end

local function pushFeed(text)
    table.insert(feed, { text = text, untilT = clock + 6 })
    while #feed > 5 do table.remove(feed, 1) end
end

local function resetLocalAmmo(keepOwned)              -- keepOwned: a surviving player keeps the weapons and tops up the ammo
    for i, w in ipairs(weapons) do
        local a = ammo[i]
        if keepOwned and a and w.kind ~= 'nade' then
            a.clip, a.reserve = w.mag, w.reserve
            a.accuracy, a.shots, a.lastFire, a.decayAt = w.accuracy, 0, 0, 0
            a.burstMode, a.burstLeft, a.dualSide = w.defaultBurst or false, 0, false
        elseif not (keepOwned and a) then
            ammo[i] = { clip = (w.kind == 'nade') and 0 or w.mag, reserve = w.reserve, accuracy = w.accuracy, shots = 0, lastFire = 0, decayAt = 0, burstMode = w.defaultBurst or false, burstLeft = 0, burstNext = 0, dualSide = false }
        end
    end
end

-- ===== inventory, money and the buy menu =====================================================================================
function bestWeapon(s)                           -- primary, then pistol, then knife
    for _, slot in ipairs({ 1, 2, 3 }) do
        local pick
        for id, w in ipairs(weapons) do if s.inv[id] and w.slot == slot and not pick then pick = id end end
        if pick then return pick end
    end
    return W_KNIFE
end

local function ownsWeapon(s, id)
    local w = weapons[id]
    if not (s.inv[id] and w) then return false end
    if w.kind == 'nade' then return s == me and ammo[id] and ammo[id].clip > 0 or s ~= me end
    return true
end

function ownedList(s)                            -- in slot order, for the mouse wheel and the number keys
    local list = {}
    for slot = 1, 4 do
        for id, w in ipairs(weapons) do
            if w.slot == slot and ownsWeapon(s, id) then list[#list + 1] = id end
        end
    end
    return list
end

function giveWeapon(s, id)                       -- returns false when it does not fit
    local w = weapons[id]
    if w.kind == 'nade' then
        if s == me then
            local a = ammo[id]
            if a.clip >= (w.max or 1) then return false end
            a.clip = a.clip + 1
        end
        s.inv[id] = true
        return true
    end
    if w.slot == 1 or w.slot == 2 then                 -- a new primary / pistol replaces the old one
        for oid, ow in ipairs(weapons) do if ow.slot == w.slot then s.inv[oid] = nil end end
    end
    s.inv[id] = true
    if s == me then
        local a = ammo[id]
        a.clip, a.reserve, a.accuracy, a.shots = w.mag, w.reserve, w.accuracy, 0
        a.burstMode, a.burstLeft, a.dualSide = w.defaultBurst or false, 0, false
    end
    return true
end

function giveKit(s)                              -- what you have at the start of a match or after dying
    s.inv = { [W_KNIFE] = true }
    s.inv[s.team == 1 and W_USP or W_GLOCK] = true
    s.armor, s.helmet = 0, false
    if s == me then
        for id, w in ipairs(weapons) do if w.kind == 'nade' then ammo[id].clip = 0 end end
        resetLocalAmmo(true)
    end
    s.weapon = bestWeapon(s)
end

local BUY_TREE = {
    { label = 'Handguns', items = { W_USP, W_GLOCK, W_DEAGLE, W_P228, W_FIVESEVEN, W_ELITE } },
    { label = 'Shotguns', items = { W_M3, W_XM1014 } },
    { label = 'Sub-Machine Guns', items = { W_MP5, W_TMP, W_MAC10, W_UMP45, W_P90 } },
    { label = 'Rifles', items = { W_AK, W_M4, W_GALIL, W_FAMAS, W_SG552, W_AUG } },
    { label = 'Sniper Rifles', items = { W_AWP, W_SCOUT, W_SG550, W_G3SG1 } },
    { label = 'Machine Guns', items = { W_M249 } },
    { label = 'Equipment', items = { 'kevlar', 'helmet', W_HE, W_FLASH, W_SMOKE } },
}
local EQUIP = { kevlar = { name = 'Kevlar Vest', price = 650 }, helmet = { name = 'Kevlar + Helmet', price = 1000 } }

function buyOptions(s, page)                    -- the entries shown for a menu page, for this player's team
    local out = {}
    for _, it in ipairs(BUY_TREE[page].items) do
        local w, e = weapons[it], EQUIP[it]
        if e then out[#out + 1] = { id = it, name = e.name, price = e.price }
        elseif w and (w.team == nil or w.team == s.team) then out[#out + 1] = { id = it, name = w.name, price = w.price } end
    end
    return out
end

-- returns true on success, or false and the reason
function buyItem(s, id)
    local price
    if EQUIP[id] then price = EQUIP[id].price else price = weapons[id].price end
    if s.money < price then return false, 'Not enough money' end
    if EQUIP[id] then
        local wantHelmet = id == 'helmet'
        if s.armor >= 100 and (s.helmet or not wantHelmet) then return false, 'You already have that' end
        if s.armor >= 100 and wantHelmet then price = 350 end                 -- the helmet alone
        if s.money < price then return false, 'Not enough money' end
        s.armor, s.helmet = 100, s.helmet or wantHelmet
    else
        local w = weapons[id]
        if w.team ~= nil and w.team ~= s.team then return false, 'Not for your team' end
        if s.inv[id] and w.kind ~= 'nade' then return false, 'You already have that' end
        if not giveWeapon(s, id) then return false, 'You cannot carry more' end
    end
    s.money = s.money - price
    return true
end

-- BEGIN CS SOURCE-STYLE BOT AI (port_cs16_bot_ai.py)
-- Weapon pools and preference flags are adapted from ReGameDLL_CS's CS bot BuyState.
-- Team 0 = Terrorists; team 1 = Counter-Terrorists.
local BOT_PRIMARY_BUY = {
    [0] = { -- Terrorists
        { W_M3,       'shotgun', false }, { W_XM1014, 'shotgun', false },
        { W_MAC10,    'smg',     false }, { W_MP5,    'smg',     false },
        { W_UMP45,    'smg',     false }, { W_P90,    'smg',     false },
        { W_GALIL,    'rifle',   true  }, { W_AK,     'rifle',   true  },
        { W_SCOUT,    'sniper',  false }, { W_SG552,  'rifle',   true  },
        { W_AWP,      'sniper',  true  }, { W_G3SG1,  'sniper',  true  },
        { W_M249,     'machine', false },
    },
    [1] = { -- Counter-Terrorists
        { W_M3,       'shotgun', false }, { W_XM1014, 'shotgun', false },
        { W_TMP,      'smg',     false }, { W_MP5,    'smg',     false },
        { W_UMP45,    'smg',     false }, { W_P90,    'smg',     false },
        { W_FAMAS,    'rifle',   true  }, { W_SCOUT,  'sniper',  false },
        { W_M4,       'rifle',   true  }, { W_AUG,    'rifle',   false },
        { W_SG550,    'sniper',  true  }, { W_AWP,    'sniper',  true  },
        { W_M249,     'machine', false },
    },
}
local BOT_PISTOL_BUY = {
    [0] = { W_P228, W_DEAGLE, W_ELITE },
    [1] = { W_P228, W_DEAGLE, W_FIVESEVEN },
}

local function botHasSlot(s, slot)
    for id, w in ipairs(weapons) do
        if w.slot == slot and s.inv and s.inv[id] then return id end
    end
    return nil
end

local function botBuyPreferences(b)
    -- Keep one preference profile for the life of the bot, as in CS botprofile weapon preferences.
    if b.botBuyPrefs then return b.botBuyPrefs end
    local style
    if b.aggr > 0.72 then style = 'aggressive'
    elseif b.skill > 0.70 and b.aggr < 0.38 then style = 'marksman'
    elseif b.teamwork > 0.78 then style = 'team'
    else style = 'balanced' end
    b.botBuyStyle = style

    local scored = {}
    for _, row in ipairs(BOT_PRIMARY_BUY[b.team] or BOT_PRIMARY_BUY[0]) do
        local id, class, preferred = row[1], row[2], row[3]
        local score = getRandomFloat(0, 2.0)
        if b.skill >= 0.68 and preferred then score = score + 5.0 end
        if style == 'aggressive' then
            if class == 'smg' then score = score + 5.0
            elseif class == 'shotgun' then score = score + 3.5
            elseif class == 'rifle' then score = score + 1.5
            elseif class == 'sniper' then score = score - 2.0
            else score = score - 1.0 end
        elseif style == 'marksman' then
            if class == 'sniper' then score = score + 5.0
            elseif class == 'rifle' then score = score + 2.5
            elseif class == 'smg' then score = score - 1.5 end
        elseif style == 'team' then
            if class == 'rifle' then score = score + 3.0
            elseif class == 'smg' then score = score + 1.5 end
        else -- balanced
            if class == 'rifle' then score = score + 2.0
            elseif class == 'smg' then score = score + 1.0 end
        end
        -- Do not let an expensive sniper/machine gun dominate every profile's affordable buys.
        local w = weapons[id]
        score = score - ((w and w.price or 0) / 5000) * (style == 'marksman' and 0.5 or 1.2)
        scored[#scored + 1] = { id = id, score = score }
    end
    table.sort(scored, function(a, c)
        if a.score == c.score then return a.id < c.id end
        return a.score > c.score
    end)
    b.botBuyPrefs = {}
    for _, item in ipairs(scored) do b.botBuyPrefs[#b.botBuyPrefs + 1] = item.id end
    return b.botBuyPrefs
end

local function botAffordableCandidates(b, ids, reserve)
    local out = {}
    for _, id in ipairs(ids) do
        local w = weapons[id]
        if w and (w.team == nil or w.team == b.team) and w.price <= b.money - reserve then
            out[#out + 1] = id
        end
    end
    return out
end

local function botPickPistol(b)
    local pool = BOT_PISTOL_BUY[b.team] or BOT_PISTOL_BUY[0]
    local affordable = botAffordableCandidates(b, pool, 0)
    if #affordable == 0 then return nil end
    -- Deagles are more attractive to accurate bots; aggressive bots are more likely to use Elite.
    if b.skill > 0.75 and getRandomInt(1, 100) <= 45 then
        for _, id in ipairs(affordable) do if id == W_DEAGLE then return id end end
    end
    if b.botBuyStyle == 'aggressive' then
        for _, id in ipairs(affordable) do if id == W_ELITE then return id end end
    end
    return affordable[getRandomInt(1, #affordable)]
end

local function botReloadDuration(w, clip)
    if not w then return 2.0 end
    if w.shells then
        return min(3.0, max(0.8, (w.mag - (clip or 0)) * (w.reload or 0.55) + 0.45))
    end
    return w.reload or 2.0
end
-- END CS SOURCE-STYLE BOT AI

function botBuy(b) -- CS-style: preferences first for harder bots, otherwise choose from the team's legal buy pool
    if AI then AI.init(b) end
    local startingMoney = b.money
    local prefs = botBuyPreferences(b)
    local function try(id) return id and buyItem(b, id) or false end

    -- ReGameDLL's BuyState refuses purchases outside a buy zone.
    if BSP and BSP.inBuyZone and not BSP.inBuyZone(b.x, b.y, b.jumpZ, b.team) then
        b.weapon = bestWeapon(b)
        b.clip = weapons[b.weapon].mag
        b.reserve = weapons[b.weapon].reserve or 0
        return
    end

    -- As in BuyState, try the bot's ranked weapon preferences before random fallback.
    -- A surviving primary is kept when it is already the first preference; otherwise
    -- the bot may replace it with its preferred affordable weapon this round.
    local currentPrimary = botHasSlot(b, 1)
    if currentPrimary then
        if prefs[1] ~= currentPrimary then
            for _, preferred in ipairs(prefs) do
                if preferred ~= currentPrimary and #botAffordableCandidates(b, { preferred }, 0) > 0 then
                    try(preferred)
                    break
                end
            end
        end
    else
        local candidates = botAffordableCandidates(b, prefs, 0)
        if #candidates > 0 then
            local pick
            if b.skill >= 0.70 then
                -- Harder bots bias toward their strongest preferences, with some variety.
                pick = candidates[getRandomInt(1, min(3, #candidates))]
            else
                pick = candidates[getRandomInt(1, #candidates)]
            end
            try(pick)
        end
    end

    -- Buy armor after the primary, matching the CS bot buy sequence.
    if (b.armor or 0) < 100 then
        if b.money >= 1000 then try('helmet')
        elseif b.money >= 650 then try('kevlar') end
    elseif not b.helmet and b.money >= 1000 then
        try('helmet')
    end

    -- Replace only the team-default pistol; do not keep spending on a pistol we already upgraded.
    local pistol = botHasSlot(b, 2)
    local defaultPistol = b.team == 1 and W_USP or W_GLOCK
    local pistolChance = not pistol and 100 or (pistol == defaultPistol and ((startingMoney < 1000) and 75 or 33) or 0)
    if pistolChance > 0 and getRandomInt(1, 100) <= pistolChance then
        try(botPickPistol(b))
    end

    -- ReGameDLL buys one grenade with a 33.3% chance; avoid flashes beside humans.
    local allBots, hasGrenade = true, false
    for _, mate in ipairs(order) do
        if mate.team == b.team and not mate.isBot then allBots = false end
    end
    hasGrenade = b.inv and (b.inv[W_HE] or b.inv[W_FLASH] or b.inv[W_SMOKE]) or false
    if not hasGrenade and getRandomInt(1, 100) <= 33 then
        local roll = getRandomInt(1, 100)
        local grenade
        if allBots then
            grenade = roll <= 10 and W_SMOKE or (roll <= 35 and W_FLASH or W_HE)
        else
            grenade = roll <= 10 and W_SMOKE or W_HE
        end
        try(grenade)
    end

    b.weapon = bestWeapon(b)
    b.clip = weapons[b.weapon].mag
    b.reserve = weapons[b.weapon].reserve or 0
end


-- round results, applied to everybody on every client (each client only trusts its own money)
function awardRound(winner, reason)
    game.streak = game.streak or { [0] = 0, [1] = 0 }
    if AI then AI.hist.tLost = (winner ~= 0) end
    for team = 0, 1 do
        if team == winner then
            game.streak[team] = 0
        else
            game.streak[team] = min(4, game.streak[team] + 1)
        end
    end
    for _, s in ipairs(order) do
        local gain
        if s.team == winner then
            gain = (winner == 0 and reason == 'The bomb detonated') and 3500 or 3250
            if game.mode == 'hostage' and winner == 1 then gain = 3600 end
        else
            gain = 1400 + 500 * (game.streak[s.team] - 1)
            if s.team == 0 and bomb.planted then gain = gain + 800 end
        end
        s.money = min(MAX_MONEY, s.money + gain)
    end
end

-- ===== grenades ==============================================================================================================
-- Every client simulates every thrown grenade (same physics, same BSP) and applies the effects to the players it is responsible
-- for: itself and, offline, the bots. A throw is one N message.

function throwNade(kind, owner, team, x, y, z, vx, vy, vz)
    nades[#nades + 1] = { kind = kind, owner = owner, team = team, x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, fuse = 1.5,
        rest = false, bounced = 0, dead = false }
end

-- CBaseCSGrenade::ThrowGrenade: the throw angle is tilted 10 degrees upward, the speed is (90 - angle) * 6 capped at 750, and the
-- thrower's own velocity (jumping included) is added. Returns the velocity and the (tilted) throw direction.
function nadeVelocity(yaw, pitch, ownerVx, ownerVy, ownerVz)
    local csPitch = -math.deg(pitch)                       -- Source pitch: negative is up
    local ang = csPitch < 0 and (-10 + csPitch * (80 / 90)) or (-10 + csPitch * (100 / 90))
    local speed = max(0, min(750, (90 - ang) * 6))
    local p = math.rad(-ang)
    local fx, fy, fz = cos(yaw) * cos(p), sin(yaw) * cos(p), sin(p)
    return fx * speed + ownerVx, fy * speed + ownerVy, fz * speed + (ownerVz or 0), fx, fy, fz
end

function blindFrom(x, y, z, s, eyeZ)                     -- seconds a flash at (x, y, z) blinds soldier s
    local d = sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2 + (s.jumpZ + eyeZ - z) ^ 2)
    if d > 1800 then return 0 end
    if BSP and not BSP.los(x, y, z, s.x, s.y, s.jumpZ + eyeZ) then return 0 end
    local facing = 0.5
    if d > 1 then facing = ((cos(s.ang) * (x - s.x) + sin(s.ang) * (y - s.y)) / max(d, 1) + 1) / 2 end
    return 5.5 * (1 - d / 1800) * (0.3 + 0.7 * facing)
end

function explodeNade(n)
    n.dead = true
    local x, y, z = n.x, n.y, n.z
    if n.kind == W_HE then aiNoise(x, y, z, 1500, n.team, 'nade') end
    if n.kind == W_HE then
        playAt('cstrike/weapons/hegrenade-1', x, y, 6000)
        n.boomUntil = clock + 0.35
        if BSP and BSP.explode then BSP.explode(x, y, z + 6, 350, 110) end      -- grates, glass and crates in reach break
        for _, t in ipairs(order) do
            if t.alive and t.team ~= n.team and (t.isLocal or (t.isBot and isBotAuthority())) and t.x > -400 then
                local d = sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2 + (t.jumpZ + 30 - z) ^ 2)
                if d < 350 and (not BSP or BSP.los(x, y, z + 6, t.x, t.y, t.jumpZ + 36)) then
                    hurt(t, max(1, 110 * (1 - d / 350)), 1.0, 'chest', n.owner, W_HE)
                end
            end
        end
        if me and me.alive and sqrt((me.x - x) ^ 2 + (me.y - y) ^ 2) < 500 then V.punchUp = V.punchUp + 4 V.dmg = max(V.dmg, 0.3) end
    elseif n.kind == W_FLASH then
        playAt('cstrike/weapons/flashbang-1', x, y, 4000)
        n.boomUntil = clock + 0.2
        for _, t in ipairs(order) do
            if t.alive and (t.isLocal or t.isBot) and t.x > -400 then
                local secs = blindFrom(x, y, z, t, t.isLocal and t.eye or 53)
                if secs > 0.2 then
                    if t.isLocal then V.blindUntil, V.blindTotal = max(V.blindUntil or 0, clock + secs), secs
                    else t.blind = clock + secs end
                end
            end
        end
    else
        playAt('cstrike/weapons/sg_explode', x, y, 3500)
        smokes[#smokes + 1] = { x = x, y = y, z = z, untilT = clock + 18, born = clock }
        while #smokes > 4 do table.remove(smokes, 1) end
    end
end

-- CBaseCSGrenadeProjectile: MOVETYPE_FLYGRAVITY with gravity 0.4 (so 0.4 * sv_gravity), a 4x4x4 box, and ResolveFlyCollisionCustom:
-- every impact reflects the velocity about the surface (backoff 2.0) and scales the WHOLE vector by the elasticity (0.45); a floor
-- hit that leaves it slower than 30 u/s makes it rest.
local NADE_GRAVITY, NADE_ELASTICITY, NADE_STOP = 0.4, 0.45, 30

local function nadeMove(n, dt)
    local g = NADE_GRAVITY * PHYS.gravity
    local vz0 = n.vz
    n.vz = n.vz - g * dt
    local nx, ny, nz = n.x + n.vx * dt, n.y + n.vy * dt, n.z + (vz0 + n.vz) * 0.5 * dt      -- the average of the speeds over the tick
    local hit, hx, hy, hz, nxn, nyn, nzn = false, nx, ny, nz, 0, 0, 1
    local t = BSP.trace(0, n.x, n.y, n.z, nx, ny, nz)
    if t.fraction < 1 or t.startsolid then
        hit, hx, hy, hz, nxn, nyn, nzn = true, t.x, t.y, t.z, t.nx, t.ny, t.nz
        if t.startsolid then hx, hy, hz, nxn, nyn, nzn = n.x, n.y, n.z, 0, 0, 1 end
    end
    if not hit then n.x, n.y, n.z = nx, ny, nz return end
    n.x, n.y, n.z = hx + nxn * 2, hy + nyn * 2, hz + nzn * 2      -- half the 4 unit box off the surface
    local dot = n.vx * nxn + n.vy * nyn + n.vz * nzn
    local vx, vy, vz = n.vx - 2 * dot * nxn, n.vy - 2 * dot * nyn, n.vz - 2 * dot * nzn
    vx, vy, vz = vx * NADE_ELASTICITY, vy * NADE_ELASTICITY, vz * NADE_ELASTICITY
    n.bounced = n.bounced + 1
    if sqrt(vx * vx + vy * vy + vz * vz) < NADE_STOP then
        vx, vy, vz = 0, 0, 0
        if nzn > 0.7 then n.rest = true end
    elseif sqrt(n.vx ^ 2 + n.vy ^ 2 + n.vz ^ 2) > 60 then
        playAt('cstrike/weapons/he_bounce-1', n.x, n.y, 1200)
    end
    n.vx, n.vy, n.vz = vx, vy, vz
end

function nadeStep(n, dt)
    if n.dead then return end
    n.fuse = n.fuse - dt
    if n.fuse <= 0 then explodeNade(n) return end
    if n.rest then return end
    local steps = max(1, math.ceil(dt / (1 / 66)))           -- the server ticks at 66 Hz; small steps keep fast grenades from tunnelling
    for _ = 1, steps do
        nadeMove(n, dt / steps)
        if n.rest or n.dead then break end
    end
end

function updateNades(dt)
    for i = #nades, 1, -1 do
        local n = nades[i]
        nadeStep(n, dt)
        if n.dead and (not n.boomUntil or clock > n.boomUntil) then table.remove(nades, i) end
    end
    for i = #smokes, 1, -1 do if clock > smokes[i].untilT then table.remove(smokes, i) end end
end

-- ===== first-person view model ===============================================================================================
local function setAnimation(action)
    V.anim = { action = action, elapsed = 0, weapon = me.weapon, sound = 1 }
end

local function deploy(slot)
    if ammo[me.weapon] then ammo[me.weapon].burstLeft = 0 end
    if slot ~= me.weapon then V.lastWeapon = me.weapon end
    me.weapon = slot
    V.nade, V.nadeSpawned = nil, false
    V.zoom, V.resumeZoom = 0, 0
    V.nextAttack = clock + weapons[slot].deploy
    ammo[slot].shots = 0
    ammo[slot].accuracy = weapons[slot].accuracy
    me.reloadUntil = 0
    setAnimation('draw')
end

local function isReloading()
    local a = V.anim.action
    return a == 'reload' or a == 'reloadStart' or a == 'reloadInsert' or a == 'reloadEnd'
end

local function beginReload()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if w.kind or a.clip >= w.mag or a.reserve <= 0 or isReloading() or clock < V.nextAttack then return end
    V.zoom, V.resumeZoom = 0, 0
    a.accuracy, a.shots = w.accuracy, 0
    setAnimation(w.shells and 'reloadStart' or 'reload')
end

local function transferAmmo(amount)
    local w, a = weapons[me.weapon], ammo[me.weapon]
    local loaded = min(w.mag - a.clip, a.reserve, amount or w.mag)
    a.clip, a.reserve = a.clip + loaded, a.reserve - loaded
end

function spawnMyNade()                          -- the moment the grenade leaves the hand
    V.nadeSpawned = true
    local id = me.weapon
    local yaw = me.ang + math.rad(V.punchSide)
    local pitch = V.pitch
    local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, pitch, me.vx, me.vy, me.jumpVZ)
    local ex, ey, ez = me.x, me.y, me.jumpZ + me.eye                  -- from the eye, 16 units along the throw (stopping short of a wall)
    local x, y, z = ex + fx * 16, ey + fy * 16, ez + fz * 16
    if BSP then
        local t = BSP.trace(0, ex, ey, ez, x, y, z)
        if t.fraction < 1 then
            local d = max(0, t.fraction * 16 - 2)
            x, y, z = ex + fx * d, ey + fy * d, ez + fz * d
        end
    end
    throwNade(id, me.sid, me.team, x, y, z, vx, vy, vz)
    net(string.format('N|%d|%d|%d|%d|%d|%d|%d', id, floor(x), floor(y), floor(z), floor(vx), floor(vy), floor(vz)))
end

function finishThrow()
    local id = me.weapon
    local a = ammo[id]
    a.clip = a.clip - 1
    V.nade, V.nadeSpawned = nil, false
    if a.clip <= 0 then
        me.inv[id] = nil
        deploy(bestWeapon(me))
    else
        V.nextAttack = clock + 0.5
        setAnimation('draw')
    end
end

local function updateWeaponAnimation(dt)
    local anim = V.anim
    local clip = VIEW_DATA[me.weapon].clips[anim.action]
    local w = weapons[me.weapon]
    anim.elapsed = anim.elapsed + dt
    local events = clip.events                              -- sounds at the exact frames the MDL specifies
    while events[anim.sound] and anim.elapsed >= events[anim.sound][1] do
        if me.alive then playCsSound('cstrike/weapons/' .. events[anim.sound][2]) end
        anim.sound = anim.sound + 1
    end
    me.reloadUntil = isReloading() and clock + 0.1 or 0
    if anim.action == 'idle' then return end
    if anim.action == 'pullpin' then
        if anim.elapsed >= clip.dur then anim.elapsed = clip.dur V.nade = V.nade == 'pin' and 'ready' or V.nade end
    elseif anim.action == 'throw' then
        if V.nade == 'throwing' and not V.nadeSpawned and anim.elapsed >= 0.28 then spawnMyNade() end
        if anim.elapsed >= clip.dur then
            if V.nade == 'throwing' and not V.nadeSpawned then spawnMyNade() end
            finishThrow()
        end
    elseif anim.action == 'reload' then
        if anim.elapsed >= w.reload then transferAmmo(); setAnimation('idle') end
    elseif anim.action == 'reloadStart' then
        if anim.elapsed >= 0.55 then setAnimation('reloadInsert') end
    elseif anim.action == 'reloadInsert' then
        if anim.elapsed >= 0.45 then
            transferAmmo(1)
            local a = ammo[me.weapon]
            setAnimation((a.clip < w.mag and a.reserve > 0) and 'reloadInsert' or 'reloadEnd')
        end
    elseif anim.elapsed >= clip.dur then
        setAnimation('idle')
    end
end

local function createMuzzleFlash()              -- the first-person weapon is a 3D model (BSP.vm); only the muzzle flash is a sprite
    makeLuaSprite('csFlash', 'cstrike/generated/fx/muzzle', 0, 0)
    setObjectCamera('csFlash', 'other')
    setBlendMode('csFlash', 'add')
    setProperty('csFlash.visible', false)
    addLuaSprite('csFlash', true)
end

local function updateViewModel(dt)
    local spec = (not me.alive and clock - me.deadAt >= 2.0 and V.specTarget and V.specTarget.alive) and V.specTarget or nil
    local slot = spec and spec.weapon or me.weapon
    if slot == W_STAB then slot = W_KNIFE end
    local zoom = spec and (spec.zoom or 0) or V.zoom
    local show = (me.alive or spec ~= nil) and zoom == 0 and V.shader and not V.buyOpenHide
    -- the 3D view model (models/weapons3d, dev-tools/bake_weapons.py)
    if not (show and BSP.vmLoad(slot)) then
        BSP.vmHide()
        setProperty('csFlash.visible', false)
        return
    end

    local data = VIEW_DATA[slot] or VIEW_DATA[W_KNIFE]
    local action, elapsed
    if spec then
        local anim = spec.specAnim
        if anim and anim.weapon == spec.weapon then
            action = anim.action
            elapsed = anim.elapsed + max(0, clock - anim.receivedAt)
        else
            action = (spec.reloadUntil > clock and data.clips.reload and 'reload') or
                (clock - (spec.shotAt or -10) < 0.22 and data.clips.shoot and 'shoot') or 'idle'
            elapsed = action == 'shoot' and max(0, clock - (spec.shotAt or clock)) or 0
        end
    else
        action, elapsed = V.anim.action, V.anim.elapsed
    end
    local clip = data.clips[action]
    if not clip then action, elapsed, clip = 'idle', 0, data.clips.idle end
    -- CS_FIRSTPERSON_VM_INTERPOLATION_V1: keep sub-frame progress instead of snapping to the nearest baked sample;
    -- w3VM blends the adjacent vertex poses in the Away3D geometry.
    local frameOffset = 0
    if clip.count > 1 then frameOffset = min(clip.count - 1, max(0, elapsed / clip.dur * (clip.count - 1))) end
    local frame = clip.first + frameOffset

    -- V_CalcBob: in-eye spectators inherit the target's movement bob as well.
    local speed = spec and (spec.speed or 0) or (me.onGround and sqrt(me.vx * me.vx + me.vy * me.vy) or 0)
    V.bobTime = V.bobTime + dt
    local bob = speed * 0.01 * (0.3 + 0.7 * sin(V.bobTime / 0.8 * 2 * PI))
    bob = max(0, min(4, bob))
    local s = 1.035 - bob * 0.012
    local ox, oy = VIEW_W / 2 * (1 - s), VIEW_H / 2 * (1 - s) + 13 + bob * 3
    BSP.vm(slot, frame, s, 13 + bob * 3)

    local weapon = weapons[slot] or weapons[W_KNIFE]
    local flash = spec and (clock - (spec.shotAt or -10) < 0.06 and weapon.flash > 0) or
        (not spec and clock < V.flashUntil and weapon.flash > 0)
    setProperty('csFlash.visible', flash)
    local shoot = data.clips[action] or data.clips.shoot or data.clips.shootlast
    if flash and shoot and shoot.muzzle then
        local size = weapon.flash
        setGraphicSize('csFlash', size, size)
        updateHitbox('csFlash')
        setProperty('csFlash.x', ox + shoot.muzzle[1] * s - size / 2)
        setProperty('csFlash.y', oy + shoot.muzzle[2] * s - size / 2)
        setProperty('csFlash.angle', (V.shotCount * 67) % 360)
    end
end

-- ===== round logic ==========================================================================================================
local function teamMembers(team)
    local list = {}
    for _, s in ipairs(order) do if s.team == team then table.insert(list, s) end end
    table.sort(list, function(a, b) return a.sid < b.sid end)
    return list
end

local function sendState()
    if not (sends() and me) then return end
    local a = ammo[me.weapon] or { clip = 0, reserve = 0 }
    local anim = V.anim or { action = 'idle', elapsed = 0 }
    -- Keep the original S fields first; the extra fields extend the packet for in-eye spectators.
    net(string.format('S|%d|%d|%.2f|%d|%d|%d|%d|%d|%d|%d|%d|%d|%.4f|%.1f|%d|%d|%d|%s|%.3f',
        floor(me.x), floor(me.y), me.ang, floor(max(0, me.hp)), me.alive and 1 or 0, me.weapon, me.team,
        me.kills, me.deaths, floor(me.jumpZ), me.duck and 1 or 0, me.reloadUntil > clock and 1 or 0,
        V.pitch or 0, me.eye or EYE_STAND, V.zoom or 0, a.clip or 0, a.reserve or 0,
        anim.action or 'idle', anim.elapsed or 0))
end

function spawnShip(s, index)                      -- put one ship on its team's spawn number `index`
    resetBody(s)
    s.x, s.y, s.jumpZ, s.ang = BSP.spawn(s.team, index)
    s.tx, s.ty, s.px, s.py, s.tAng, s.targetZ = s.x, s.y, s.x, s.y, s.ang, s.jumpZ
    s.clip = weapons[s.weapon].mag
    s.goalSite = (getRandomInt(0, 1) == 0) and 'A' or 'B'
end

local function startRound()               -- everyone back to their spawn, full health
    for _, b in ipairs(tracers) do b.active = false end
    nades, smokes = {}, {}
    resetHostages()
    if BSP and BSP.doorReset then BSP.doorReset() end
    V.blindUntil, V.nade, V.nadeSpawned, V.buy = 0, nil, false, nil
    -- weapons: everybody starts a match with a pistol and the starting money; the dead lose their gear, survivors keep it
    for _, s in ipairs(order) do
        if game.round <= 1 or game.scoreT + game.scoreCT == 0 then
            s.money = CFG.startMoney
            giveKit(s)
        elseif not s.alive then
            giveKit(s)
        end
        s.blind = 0
    end
    if game.round <= 1 or game.scoreT + game.scoreCT == 0 then game.streak = { [0] = 0, [1] = 0 } end
    if RP.replay then V.specSid = RP.focus end             -- every round starts on the recorded player again
    if me.alive then resetLocalAmmo(true) end
    V.pitch, V.punchUp, V.punchSide, V.zoom, V.resumeZoom = 0, 0, 0, 0, 0
    me.weapon = ownsWeapon(me, me.weapon) and me.weapon or bestWeapon(me)
    V.nextAttack = clock + weapons[me.weapon].deploy
    setAnimation('draw')
    CHEATS.noclip = false
    bomb.planted, bomb.defused, bomb.exploded = false, false, false
    plantProg, defuseProg = 0, 0
    for team = 0, 1 do
        for i, s in ipairs(teamMembers(team)) do
            spawnShip(s, i)
            if s.isBot then botBuy(s) s.clip = weapons[s.weapon].mag end
        end
    end
    if not RP.replay then assignBombCarrier() end         -- (a replay hears who carries it from the recording)
    AI.newRound()                                         -- plans, roles and routes for this round (changes every round)
    sendState()
end

local function explodeBomb()
    if bomb.exploded then return end
    bomb.exploded = true
    playAt('cstrike/weapons/c4_explode1', bomb.x, bomb.y, 6000)
end

local function applyG(phase, round, phaseMs, scoreT, scoreCT, winner, reason, planted, plantMs, bx, by, defused, bz)
    if not V.started and phase ~= PH_WAIT then return end
    local newRound = round ~= game.round
    game.scoreT, game.scoreCT, game.winner, game.reason = scoreT, scoreCT, winner, reason
    if planted and not bomb.planted then
        bomb.planted, bomb.plantMs, bomb.x, bomb.y, bomb.z = true, plantMs, bx, by, bz or 0
    end
    if defused then bomb.defused = true end
    if phase ~= game.phase or newRound then
        game.phase, game.round, game.phaseMs = phase, round, phaseMs
        if phase == PH_FREEZE and round == 1 then game.t0 = phaseMs end
        if phase == PH_FREEZE and newRound then startRound() end
        if phase == PH_OVER then
            awardRound(winner, reason)
            ST.round(round, winner)
            setText('csBanner', game.mode == 'sandbox' and reason or ((winner == 1 and 'COUNTER-TERRORISTS WIN' or 'TERRORISTS WIN') .. '\n' .. reason))
            setTextColor('csBanner', teamColor(winner))
            if reason == 'The bomb detonated' then explodeBomb() end
        elseif phase == PH_MATCH then
            setText('csBanner', 'MATCH OVER\n' .. teamName(winner) .. ' WIN THE MATCH')
            setTextColor('csBanner', teamColor(winner))
            matchOverClock = clock
        elseif phase == PH_WAIT then
            setText('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(BF side = Counter-Terrorists, Opponent side = Terrorists)')
            setTextColor('csBanner', 'FFFFFF')
        else
            setText('csBanner', '')
        end
    end
end

local function authoritySid()
    if RP.replay then return RP.cur or '' end           -- watching a replay: whoever sent the message at hand
    if not online then return meSid end
    if type(_G.arenaHostSid) == 'function' then            -- the room's owner, as every client sees it in the room state
        local ok, host = pcall(arenaHostSid)
        if ok and type(host) == 'string' and host ~= '' then return host end
    end
    if type(_G.arenaIsHost) == 'function' then
        local ok, isHost = pcall(arenaIsHost)
        if ok and isHost then return meSid end
    end
    local l = sortedSids()                                 -- no host information at all: everybody falls back to the same pick
    return l[1] or meSid
end

function isBotAuthority()                         -- the host simulates the bots; everybody else only watches them
    return (not RP.replay) and ((not online) or authoritySid() == meSid)
end

function broadcastBots()
    if not sends() or not isBotAuthority() then return end
    local records = {}
    for _, s in ipairs(order) do
        if s.isBot then
            records[#records + 1] = string.format('%s,%d,%d,%d,%.3f,%d,%d,%d,%d,%d,%d,%d,%d,%d',
                s.sid, s.team, floor(s.x), floor(s.y), s.ang, floor(max(0, s.hp)), s.alive and 1 or 0, s.weapon,
                s.kills, s.deaths, floor(s.jumpZ), s.duck and 1 or 0, floor(max(0, s.armor)), floor(s.zoom or 0))
        end
    end
    net('B|' .. (CHEATS.botStop and '1' or '0') .. '|' .. table.concat(records, ';'))
end

function botName(sid, team)
    return (team == 1 and 'CT BOT ' or 'T BOT ') .. (sid:match('(%d+)$') or sid)
end

function createBot(team)
    if not BSP.hasNav then return nil end                -- bots walk the nav mesh: no nav, no bots
    repeat timers.botSeq = (timers.botSeq or 0) + 1 until not ships["csbot" .. timers.botSeq]
    local sid = "csbot" .. timers.botSeq
    local bot = createShip(sid, botName(sid, team), false, true, team)
    bot.lateJoin = true
    for i, member in ipairs(teamMembers(team)) do
        if member == bot then spawnShip(bot, i) break end
    end
    return bot
end

function botCount()
    local count = 0
    for _, s in ipairs(order) do if s.isBot then count = count + 1 end end
    return count
end

function autoBotTeam()
    local t, ct = #teamMembers(0), #teamMembers(1)
    if t < ct then return 0 end
    if ct < t then return 1 end
    return getRandomInt(0, 1)
end

function kickBots(team)
    local removed = 0
    for i = #order, 1, -1 do
        local s = order[i]
        if s.isBot and (team == nil or s.team == team) then
            if bomb.carrier == s.sid then bomb.carrier = nil end
            removeShip(s)
            removed = removed + 1
        end
    end
    return removed
end

local function broadcastG()
    local g = game
    local reason = (g.reason or ''):gsub('|', '/')
    if reason == '' then reason = '-' end                 -- empty fields would shift the others when splitting
    local msg = string.format('%d|%d|%d|%d|%d|%d|%s|%d|%d|%d|%d|%d|%d', g.phase, g.round, floor(g.phaseMs), g.scoreT, g.scoreCT, g.winner,
        reason, bomb.planted and 1 or 0, floor(bomb.plantMs), floor(bomb.x), floor(bomb.y), bomb.defused and 1 or 0,
        floor(bomb.z or 0)) .. '|' .. nowMs() .. '|' .. game.t0
    net('G|' .. msg)
    local d = bomb.dropped
    net('I|C|' .. (bomb.carrier or '-') .. (d and string.format('|%d|%d|%d', floor(d.x), floor(d.y), floor(d.z)) or ''))
    net(string.format('M|%d|%d|%d|%d|%d|%d', CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney))
end

local function setPhase(phase, round, winner, reason)    -- authority only
    if not V.started and phase ~= PH_WAIT then return end
    local p = game
    local scoreT, scoreCT = p.scoreT, p.scoreCT
    if phase == PH_OVER then
        if winner == 1 then
            scoreCT = scoreCT + 1
        elseif winner == 0 then
            scoreT = scoreT + 1
        end
    end
    applyG(phase, round, nowMs(), scoreT, scoreCT, winner or -1, reason or '', bomb.planted, bomb.plantMs, bomb.x, bomb.y, bomb.defused)
    broadcastG()
end

-- A map without a nav mesh has no bots, so a lone player (or a sandbox map, one that is not a CS map at all) has nobody to play a round
-- against: nobody has to be on the other side, and a round does not end by elimination or by the clock, only when everyone is dead.
function isPractice(nT, nCT)
    return BSP ~= nil and not BSP.hasNav and (BSP.mode == 'sandbox' or nT == 0 or nCT == 0)
end

local function authorityTick()
    if not V.started then return end
    local g = game
    local t = nowMs()
    local nT, nCT = #teamMembers(0), #teamMembers(1)
    local practice = isPractice(nT, nCT)
    if g.phase == PH_WAIT then
        if (nT > 0 and nCT > 0) or (practice and nT + nCT > 0) then setPhase(PH_FREEZE, 1) end
    elseif g.phase == PH_FREEZE then
        if t >= g.phaseMs + (CFG.freeze * 1000) then setPhase(PH_LIVE, g.round) end
    elseif g.phase == PH_LIVE then
        local aliveT, aliveCT = 0, 0
        for _, s in ipairs(order) do
            if s.alive then if s.team == 0 then aliveT = aliveT + 1 else aliveCT = aliveCT + 1 end end
        end
        local mode = g.mode
        if practice then
            local alive = aliveT + aliveCT
            if mode == 'hostage' and #hosts > 0 and rescuedCount() == #hosts then
                setPhase(PH_OVER, g.round, 1, 'All hostages have been rescued')
            elseif bomb.defused then
                setPhase(PH_OVER, g.round, 1, 'Bomb has been defused')
            elseif bomb.planted and t >= bomb.plantMs + BOMB_MS then
                setPhase(PH_OVER, g.round, 0, 'The bomb detonated')
            elseif alive == 0 or (nT + nCT >= 2 and alive <= 1 and mode == 'sandbox') then
                setPhase(PH_OVER, g.round, aliveCT > 0 and 1 or 0, 'Round over')
            end
        elseif mode == 'hostage' and #hosts > 0 and rescuedCount() == #hosts then
            setPhase(PH_OVER, g.round, 1, 'All hostages have been rescued')
        elseif mode ~= 'bomb' and aliveT == 0 then
            setPhase(PH_OVER, g.round, 1, 'All Terrorists eliminated')
        elseif mode ~= 'bomb' and aliveCT == 0 then
            setPhase(PH_OVER, g.round, 0, 'All Counter-Terrorists eliminated')
        elseif mode ~= 'bomb' and t >= g.phaseMs + (CFG.round * 1000) then
            setPhase(PH_OVER, g.round, (mode == 'hostage' or mode == 'vip') and 0 or 1,
                mode == 'hostage' and 'The hostages were not rescued' or 'Time ran out')
        elseif bomb.defused then
            setPhase(PH_OVER, g.round, 1, 'Bomb has been defused')
        elseif bomb.planted and t >= bomb.plantMs + BOMB_MS then
            setPhase(PH_OVER, g.round, 0, 'The bomb detonated')
        elseif aliveCT == 0 then
            setPhase(PH_OVER, g.round, 0, 'All Counter-Terrorists eliminated')
        elseif aliveT == 0 and not bomb.planted then
            setPhase(PH_OVER, g.round, 1, 'All Terrorists eliminated')
        elseif not bomb.planted and t >= g.phaseMs + (CFG.round * 1000) then
            setPhase(PH_OVER, g.round, 1, 'Time ran out')
        end
    elseif g.phase == PH_OVER then
        if t >= g.phaseMs + OVER_MS then
            local played = g.scoreT + g.scoreCT
            local over = (CFG.winLimit > 0 and (g.scoreT >= CFG.winLimit or g.scoreCT >= CFG.winLimit))
                or (CFG.maxRounds > 0 and played >= CFG.maxRounds)
                or (CFG.timeLimit > 0 and t >= game.t0 + CFG.timeLimit * 60000)
            if over then
                setPhase(PH_MATCH, g.round, g.scoreT > g.scoreCT and 0 or 1, '')
            else
                setPhase(PH_FREEZE, g.round + 1)
            end
        end
    end
end

-- ===== combat ===============================================================================================================
local function feedLine(killer, victim, wIdx, headshot)
    pushFeed((killer and killer.name or '?') .. '  [' .. (weapons[wIdx] and weapons[wIdx].name or 'C4') ..
        (headshot and ' HS' or '') .. ']  ' .. victim.name)
end

function markDead(s, headshot)
    s.alive, s.hp = false, 0
    s.deadAt, s.headshot = clock, headshot
    s.jumpZ = BSP.floorUnder(s.x, s.y, s.jumpZ + 4)
    s.jumpVZ, s.onGround, s.vx, s.vy = 0, true, 0, 0
    if bomb.carrier == s.sid then dropBomb(s) end
end

-- the bomb is an item: one Terrorist starts with it, it drops where he dies (or when he presses G) and any Terrorist can pick it up
function dropBomb(s, silent)
    if bomb.planted or bomb.carrier ~= s.sid then return end
    bomb.carrier = nil
    bomb.dropped = { x = s.x, y = s.y, z = s.jumpZ }
    if me and me.team == 0 and not silent then pushFeed('THE BOMB HAS BEEN DROPPED') end
end

function pickupBomb(s)
    bomb.carrier, bomb.dropped = s.sid, nil
    if me and me.team == 0 then pushFeed(s == me and 'YOU HAVE THE BOMB' or ('THE BOMB IS CARRIED BY ' .. string.upper(s.name or '?'))) end
    if s.isLocal then playCsSound('cstrike/weapons/clipin1') end
end

function assignBombCarrier()                      -- the same pick on every client: round number and the sorted Terrorists
    bomb.carrier, bomb.dropped = nil, nil
    if game.mode ~= 'bomb' and BSP then return end
    local list = teamMembers(0)
    if #list == 0 then return end
    bomb.carrier = list[((game.round * 7919 + 13) % #list) + 1].sid
end

function updateBombItem()                         -- pickup by walking over it (everyone's own client decides for itself and its bots)
    local d = bomb.dropped
    if not d or bomb.planted or game.phase ~= PH_LIVE then return end
    for _, s in ipairs(order) do
        if s.alive and s.team == 0 and (s.isLocal or (s.isBot and isBotAuthority())) and ((s.x - d.x) ^ 2 + (s.y - d.y) ^ 2) < 52 ^ 2 and abs(s.jumpZ - d.z) < 60 then
            pickupBomb(s)
            net('I|1|' .. s.sid)
            return
        end
    end
end

function die(victim, killerSid, wIdx, headshot)
    markDead(victim, headshot)
    victim.deaths = victim.deaths + 1
    local killer = ships[killerSid]
    feedLine(killer, victim, wIdx, headshot)
    if sends() and victim.isBot and isBotAuthority() then
        net(string.format('X|%s|%s|%d|%d', victim.sid, tostring(killerSid), wIdx or 0, headshot and 1 or 0))
    end
    if killer and killer ~= victim and (killer.isLocal or (killer.isBot and isBotAuthority()) or not online) then
        killer.kills = killer.kills + 1
        killer.money = min(MAX_MONEY, killer.money + ((weapons[wIdx] and weapons[wIdx].kind == 'knife') and 1500 or 300))
    end
    if victim == me then
        V.zoom = 0
        if headshot then playCsSound('cstrike/weapons/headshot2') end
        net('K|' .. tostring(killerSid) .. '|' .. wIdx .. '|' .. (headshot and 1 or 0))
        sendState()
    elseif headshot and killer == me then
        playCsSound('cstrike/weapons/headshot2')
    end
end

-- ===== results screen ======================================================================================================
-- Psych Online's results screen shows score, misses, accuracy, max combo and the judgements, so we feed it with the match:
--   score        = rounds your side has won
--   judgements   = where your bullets landed:  Sick = head, Good = chest, Bad = stomach, Shit = legs
--   misses       = bullets that hit nothing (knives and grenades do not count; every shotgun pellet is a bullet)
--   accuracy     = worked out by Psych from those (head 100%, chest 67%, stomach 34%, legs and misses 0%, like Sick/Good/Bad/Shit)
--   max combo    = most bullets in a row that hit somebody
-- It is done the way the game itself does it for a note: the same fields, plus the same messages ("addHitJudge", "addMiss",
-- "addScore") that tell the other players in the room. (A global table, not a local: the script is out of local variables.)
ST = { hits = 0, shots = 0, wins = 0, counted = -1, dirty = false, nextSync = 0, prints = 0, combo = 0, maxCombo = 0,
    pend = { 0, 0, 0, 0 }, pendMiss = 0, pendScore = 0,
    zone = { head = 0, chest = 0, stomach = 0, legs = 0 }, index = { head = 1, chest = 2, stomach = 3, legs = 4 } }

-- one of my bullets was fired; zoneName is where it hit a player (nil = it hit nothing)
function ST.bullet(zoneName)
    if RP.replay then return end
    ST.shots = ST.shots + 1
    local i = zoneName and ST.index[zoneName]
    if i then
        ST.hits = ST.hits + 1
        ST.zone[zoneName] = ST.zone[zoneName] + 1
        ST.pend[i] = ST.pend[i] + 1
        ST.combo = ST.combo + 1
        if ST.combo > ST.maxCombo then ST.maxCombo = ST.combo end
    else
        ST.pendMiss = ST.pendMiss + 1
        ST.combo = 0
    end
    ST.dirty = true
end

-- a round ended (every client sees this exactly once per round)
function ST.round(round, winner)
    if RP.replay then return end
    if ST.counted == round then return end
    ST.counted = round
    if me and winner == me.team then
        ST.wins = ST.wins + 1
        ST.pendScore = ST.pendScore + 1
        ST.dirty = true
    end
    ST.flush(true)
end

-- hand what happened since the last time to PlayState and to the room
function ST.flush(force)
    if RP.replay then return end
    if not ST.dirty then return end
    if not force and clock < ST.nextSync then return end
    local p = ST.pend
    local code = string.format([[
        var ps = PlayState.instance;
        var errs = [];
        var GC = Type.resolveClass('online.GameClient');
        var send = function(kind:String, msg:Dynamic) {
            if (GC != null) Reflect.callMethod(GC, Reflect.field(GC, 'send'), [kind, msg]);
        };
        var add = function(field:String, v:Float) {
            try { Reflect.setProperty(ps, field, Reflect.getProperty(ps, field) + v); } catch (e:Dynamic) { errs.push(field); }
        };
        try {
            var names = ['sick', 'good', 'bad', 'shit'];
            var fields = ['songSicks', 'songGoods', 'songBads', 'songShits'];
            var n = [%d, %d, %d, %d];
            for (i in 0...4) {
                var c = n[i];
                if (c <= 0) continue;
                var r = ps.ratingsData[i];
                r.hits += c;
                add('totalNotesHit', c * r.ratingMod);
                add('totalPlayed', c);
                add('songHits', c);
                add(fields[i], c);
                for (k in 0...c) send('addHitJudge', names[i]);
            }
            var miss = %d;
            if (miss > 0) {
                add('songMisses', miss);
                add('totalPlayed', miss);
                for (k in 0...miss) send('addMiss', null);
            }
            var dScore = %d;
            if (dScore != 0) {
                add('songScore', dScore);
                send('addScore', dScore);
            }
            try { ps.combo = %d; ps.combo = %d; } catch (e:Dynamic) { errs.push('combo'); }   // the first one raises the max combo
            ps.updateScoreSelf(miss > 0);
        } catch (e:Dynamic) { errs.push('' + e); }
        return errs.length == 0 ? 'ok' : 'failed: ' + errs.join(', ');
    ]], p[1], p[2], p[3], p[4], ST.pendMiss, ST.pendScore, ST.maxCombo, ST.combo)
    local r = runHaxeCode(code)
    if r ~= 'ok' and ST.prints < 4 then ST.prints = ST.prints + 1 debugPrint('results stats: ' .. tostring(r)) end
    ST.pend, ST.pendMiss, ST.pendScore = { 0, 0, 0, 0 }, 0, 0
    ST.dirty, ST.nextSync = false, clock + 1
end

-- the song is about to end for real. Psych only saves the high score and the points when finishSong() ended it, and a script that
-- calls endSong() skips that (this is why scores were not saved), so mark it as finished.
function ST.finish()
    if RP.replay then return end
    local ok, err = pcall(RP.save)                           -- the replay goes into Psych's replay file before it is written
    if not ok then debugPrint('replay: could not save: ' .. tostring(err)) end
    ST.dirty = true
    ST.flush(true)
    local r = runHaxeCode([[
        try { Reflect.setProperty(PlayState.instance, 'finishingSong', true); return 'ok'; } catch (e:Dynamic) { return 'failed: ' + e; }
    ]])
    if r ~= 'ok' then debugPrint('results stats: could not mark the song as finished: ' .. tostring(r)) end
end

-- ===== replays ==============================================================================================================
-- Psych Online replays are input based, which a shooter cannot use: the game is not a function of the keys (bots, physics, the
-- network). So the replay is a recording of the WORLD instead: every CS3 message this client sent or received (positions, shots with
-- their seeds, kills, nades, the round state, the bots...) with its time. That is exactly what a spectator in the room sees, so
-- watching it back means feeding the same messages through the same handlers (handleNet) and following the recorded player.
--   recording : net() and onMessageCharPlay() hand every message to RP.tap(). Alone (no room) the sends are switched on anyway
--               (sends()), because the bots and the round state are simulated here and never go anywhere otherwise.
--   saving    : at the end of the match the log is packed (RPZ: LZW + base64, plain Lua) and put into the replay file that Psych
--               writes and uploads, as "inputs" entries "CSRP:i/n:data" that are far in the future, so Psych's own replay player
--               never plays them (it ignores ids it does not know anyway). Psych's own fields are not touched.
--   watching  : RP.load() unpacks them again, the local player becomes an invisible spectator (not in `order`), and RP.step()
--               feeds the messages whose time has come. The time runs at the replay speed Psych shows (arrow keys).
-- All of it is global: the script is out of local variables.
RPZ = {}
RPZ_B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
RPZ_IDX = {}
for i = 1, 64 do RPZ_IDX[string.sub(RPZ_B64, i, i)] = i - 1 end

function RPZ.pack(str)
    local out, n, acc, bits = {}, 0, 0, 0
    local dict, nextCode, width = {}, 258, 9
    local function put(code, w)
        acc = acc + code * 2 ^ bits
        bits = bits + w
        while bits >= 6 do
            local v = acc % 64
            acc = (acc - v) / 64
            bits = bits - 6
            n = n + 1
            out[n] = string.sub(RPZ_B64, v + 1, v + 1)
        end
    end
    put(256, width)
    local w = ''
    for i = 1, #str do
        local c = string.sub(str, i, i)
        local wc = w .. c
        if #wc == 1 or dict[wc] then
            w = wc
        else
            put(#w == 1 and string.byte(w) or dict[w], width)
            dict[wc] = nextCode
            nextCode = nextCode + 1
            if nextCode > 2 ^ width and width < 16 then width = width + 1 end
            if nextCode >= 65535 then
                put(256, width)
                dict, nextCode, width = {}, 258, 9
            end
            w = c
        end
    end
    if w ~= '' then put(#w == 1 and string.byte(w) or dict[w], width) end
    put(257, width)
    if bits > 0 then put(0, 6 - bits) end
    return table.concat(out)
end

function RPZ.unpack(s)
    local pos, acc, bits = 1, 0, 0
    local function get(width)
        while bits < width do
            local v = RPZ_IDX[string.sub(s, pos, pos)]
            pos = pos + 1
            if v == nil then return nil end
            acc = acc + v * 2 ^ bits
            bits = bits + 6
        end
        local code = acc % 2 ^ width
        acc = (acc - code) / 2 ^ width
        bits = bits - width
        return code
    end
    local out, n = {}, 0
    local dict, nextCode, width, prev = {}, 258, 9, nil
    while true do
        local code = get(width)
        if code == nil or code == 257 then break end
        if code == 256 then
            dict, nextCode, width, prev = {}, 258, 9, nil
        else
            local entry = code < 256 and string.char(code) or dict[code]
            if not entry then
                if code == nextCode and prev then entry = prev .. string.sub(prev, 1, 1) else return nil end
            end
            n = n + 1
            out[n] = entry
            if prev then
                dict[nextCode] = prev .. string.sub(entry, 1, 1)
                nextCode = nextCode + 1
                if nextCode + 1 > 2 ^ width and width < 16 then width = width + 1 end
            end
            prev = entry
        end
    end
    return table.concat(out)
end

RP = { VER = 1, rec = false, replay = false, stopped = false, saved = false, log = {}, n = 0, bytes = 0, lastT = 0,
    sids = {}, nsid = 0, lastS = {}, botRec = {}, botSig = '', botFullAt = -99999, names = {},
    KINDS = { S = true, F = true, N = true, K = true, X = true, Q = true, Y = true, B = true, P = true, D = true, I = true,
        O = true, H = true, G = true, M = true },
    MAXBYTES = 9000000, SDT = 100,
    -- playback
    cur = nil, evT = {}, evI = {}, evB = {}, cnt = 0, i = 1, t = 0, endT = 0, sidAt = {}, bm = {}, bo = {}, focus = nil, player = '',
    errors = 0 }

function sends() return online or RP.rec end           -- do the messages have to be produced at all? (a room, or a replay being recorded)

function RP.add(t, idx, body)
    local dt = t - RP.lastT
    if dt < 0 then dt = 0 end
    RP.lastT = RP.lastT + dt
    local line = dt .. ',' .. idx .. ',' .. body
    RP.n = RP.n + 1
    RP.log[RP.n] = line
    RP.bytes = RP.bytes + #line + 1
    if RP.bytes > RP.MAXBYTES then
        RP.stopped = true
        pushFeed('REPLAY RECORDING IS FULL - the rest of the match will not be in the replay')
    end
end

-- bots: only the records that changed since the last message, a complete list ('B', like the real message) now and then
function RP.packBots(body, t)
    local stopped, recs = body:match('^B|(%d)|(.*)$')
    if not stopped then return nil end
    local list, sig = {}, {}
    for rec in string.gmatch(recs, '[^;]+') do
        local bsid = rec:match('^([^,]+)')
        if bsid then list[#list + 1] = { bsid, rec } sig[#sig + 1] = bsid end
    end
    local signature = table.concat(sig, ',')
    local full = signature ~= RP.botSig or t - RP.botFullAt > 5000
    local out = {}
    for _, e in ipairs(list) do
        if full or RP.botRec[e[1]] ~= e[2] then out[#out + 1] = e[2] end
        RP.botRec[e[1]] = e[2]
    end
    if full then RP.botSig, RP.botFullAt = signature, t end
    if not full and #out == 0 then return nil end
    return (full and 'B|' or 'b|') .. stopped .. '|' .. table.concat(out, ';')
end

function RP.who(sid)
    local s = ships[sid]
    local n = (s and s.name) or shipName(sid)
    return (tostring(n):gsub('[%c|,]', ''))
end

-- one message that this client sent (sid = me) or received (sid = the sender)
function RP.tap(sid, body)
    if not RP.rec or RP.stopped or type(body) ~= 'string' then return end
    local kind = string.sub(body, 1, 1)
    if not RP.KINDS[kind] then return end
    local t = floor(clock * 1000)
    if kind == 'S' then                                    -- states come 25 times a second: 10 are plenty to watch
        local alive, weapon = body:match('^S|[^|]*|[^|]*|[^|]*|[^|]*|(%d)|(%d+)')
        local last = RP.lastS[sid]
        if last and t - last[1] < RP.SDT and last[2] == alive and last[3] == weapon then return end
        RP.lastS[sid] = { t, alive, weapon }
    elseif kind == 'B' then
        body = RP.packBots(body, t)
        if not body then return end
    end
    local idx = RP.sids[sid]
    if not idx then
        RP.nsid = RP.nsid + 1
        idx = RP.nsid
        RP.sids[sid] = idx
        RP.add(t, idx, 'R|' .. sid .. '|' .. RP.who(sid))
    end
    RP.add(t, idx, body)
end

-- the match is over: put the log into the replay file Psych is recording (it saves and uploads it itself right after)
function RP.save()
    if not RP.rec or RP.saved or RP.n < 20 then return end
    RP.saved = true
    local head = string.format('H|%d|%s|%d|%s|%d', RP.VER, meSid, me and me.team or 1, tostring(_G.songPath or ''), RP.lastT)
    local packed = RPZ.pack(head .. '\n' .. table.concat(RP.log, '\n'))
    setVar('csRPdata', packed)
    runHaxeCode([[
        var stored = 0;
        try {
            var rec = game.replayRecorder;
            var s:String = game.variables.get('csRPdata');
            if (rec != null && rec.data != null && s != null) {
                var size = 50000;
                var n = Math.ceil(s.length / size);
                for (i in 0...n) {
                    rec.data.inputs.push([3000000000.0 + i, 'CSRP:' + i + '/' + n + ':' + s.substr(i * size, size), 0]);
                }
                stored = n;
            }
        } catch (e:Dynamic) { stored = -1; }
        game.variables.set('csRPstored', stored);
        game.variables.remove('csRPdata');
    ]])
    local stored = getVar('csRPstored')
    if not (stored and stored > 0) then debugPrint('replay: Psych is not recording a replay, so the match was not stored in one') end
end

-- is this a replay being watched (or a match being recorded)? Called first thing in onCreate.
function RP.init()
    runHaxeCode([[
        var blob = '';
        var who = '';
        var off = false;
        try {
            var d = PlayState.replayData;
            if (d != null) {
                who = '' + d.player;
                for (e in d.inputs) {
                    var k = '' + e[1];
                    if (StringTools.startsWith(k, 'CSRP:')) blob += k + '\n';
                }
            }
            off = ClientPrefs.data.disableReplays == true;
        } catch (e:Dynamic) {}
        game.variables.set('csRPblob', blob);
        game.variables.set('csRPplayer', who);
        game.variables.set('csRPoff', off);
    ]])
    local blob = getVar('csRPblob')
    if type(blob) == 'string' and blob ~= '' then
        local ok, err = pcall(RP.load, blob, tostring(getVar('csRPplayer') or ''))
        if not ok or not RP.replay then debugPrint('replay: could not read this replay: ' .. tostring(err)) end
        if RP.replay then return end
    end
    RP.rec = getVar('csRPoff') ~= true
end

function RP.load(blob, player)
    local parts, count = {}, 0
    for line in string.gmatch(blob, '[^\n]+') do
        local i, n, data = line:match('^CSRP:(%d+)/(%d+):(.*)$')
        if i then parts[tonumber(i) + 1] = data count = tonumber(n) end
    end
    if count == 0 then return end
    for i = 1, count do if not parts[i] then error('part ' .. i .. ' of ' .. count .. ' is missing') end end
    local raw = RPZ.unpack(table.concat(parts))
    if not raw then error('the data is damaged') end
    local t, n = 0, 0
    for line in string.gmatch(raw, '[^\n]+') do
        if string.sub(line, 1, 2) == 'H|' then
            local ver, sid, team = line:match('^H|(%d+)|([^|]*)|(%d+)')
            if tonumber(ver) ~= RP.VER then error('this replay was recorded by a newer version') end
            RP.focus, RP.team = sid, tonumber(team) or 1
        else
            local dt, idx, body = line:match('^(%d+),(%d+),(.*)$')
            if dt then
                t = t + tonumber(dt)
                idx = tonumber(idx)
                if string.sub(body, 1, 2) == 'R|' then
                    local sid, name = body:match('^R|([^|]*)|(.*)$')
                    if sid then RP.sidAt[idx] = sid RP.names[sid] = name end
                else
                    n = n + 1
                    RP.evT[n], RP.evI[n], RP.evB[n] = t, idx, body
                end
            end
        end
    end
    if not RP.focus or n == 0 then error('nothing in it') end
    RP.cnt, RP.endT = n, t
    RP.player = player
    if player ~= '' then RP.names[RP.focus] = player end
    RP.replay = true
end

function RP.rate()
    local r = getProperty('playbackRate')
    if type(r) ~= 'number' or r <= 0 then return 1 end
    return r
end

-- the invisible spectator (the local player while watching): not a ship, never alive, looks wherever the camera looks
function RP.begin()
    removeShip(me)
    me.alive, me.hp, me.deadAt, me.x, me.y, me.team = false, 0, -100000, -1000, -1000, RP.team or 1
    V.specSid = RP.focus
    RP.hintText = 'REPLAY' .. (RP.player ~= '' and (' of ' .. RP.player) or '') ..
        '     LEFT / RIGHT CLICK: other player     ARROW KEYS: speed     ESC: pause / leave'
end

function hurt(s, amount, armorMod, zone, killerSid, wIdx)
    if s == me and CHEATS.god then return end
    local headshot = zone == 'head'
    if s.armor > 0 and zone ~= 'legs' then              -- CBasePlayer::TakeDamage with kevlar + helmet
        local through = amount * 0.5 * armorMod
        local cost = (amount - through) * 0.5
        if cost > s.armor then through, s.armor = amount - s.armor * 2, 0
        else s.armor = s.armor - floor(cost) end
        amount = through
    end
    s.hp = s.hp - max(1, floor(amount))
    s.vx, s.vy = s.vx * 0.5, s.vy * 0.5                  -- getting hit slows you down
    if s == me then V.dmg = 1 end
    if s.hp <= 0 then die(s, killerSid, wIdx, headshot) elseif s == me then sendState() end
end

-- one bullet from (x, y, eyeZ). Returns nothing; damages a target this client is responsible for.
local function fireBullet(owner, team, wIdx, x, y, eyeZ, ang, pitch, canDamage, damageOverride)
    local w = weapons[wIdx]
    local damage = damageOverride or w.damage
    local dx, dy, slope = cos(ang), sin(ang), tan(pitch)
    local flat = w.range * max(cos(pitch), 0.01)
    local wallDistance = flat
    -- a breakable (grate, glass, crate) in the way takes the bullet's damage, and the bullet goes on once it breaks
    wallDistance = BSP.shoot and BSP.shoot(x, y, eyeZ, dx, dy, slope, flat, canDamage and damage or 0)
        or BSP.bulletDistance(x, y, eyeZ, dx, dy, slope, flat)

    local hit, hitDistance, hitZone = nil, wallDistance, nil
    for _, target in ipairs(order) do
        if target.alive and target.team ~= team and target.sid ~= owner then
            local toX, toY = target.x - x, target.y - y
            local along = toX * dx + toY * dy
            local lateral2 = toX * toX + toY * toY - along * along
            if along > 0 and along < hitDistance then
                local z = eyeZ + along * slope - target.jumpZ
                for _, zone in ipairs(target.duck and ZONES_DUCK or ZONES_STAND) do
                    local reach = zone[3] + (w.fat or 0)
                    if z >= zone[1] - (w.fat or 0) and z < zone[2] + (w.fat or 0) and lateral2 < reach * reach then
                        hit, hitDistance, hitZone = target, along, zone
                        break
                    end
                end
            end
        end
    end

    if canDamage and w.kind ~= 'knife' and me and owner == me.sid then ST.bullet(hit and hitZone[5] or nil) end
    if w.kind == 'knife' then
        if hit then playAt('cstrike/weapons/knife_hit' .. getRandomInt(1, 4), x, y, 1500)
        elseif wallDistance < w.range then playAt('cstrike/weapons/knife_hitwall1', x, y, 1500) end
    else
        spawnTracer(x + dx * 24, y + dy * 24, eyeZ + 24 * slope - 5, x + dx * hitDistance, y + dy * hitDistance, eyeZ + hitDistance * slope)
    end
    -- Who decides a hit? In an online match the SHOOTER does, against the players as his own screen shows them (what you see is what
    -- you hit, whatever the ping). He tells the victim's client, which applies the damage. Everybody else only draws the shot.
    -- Bots shoot from the host's simulation, so there the victim's client decides as before.
    local shooter = ships[owner]
    local claim = online and canDamage and shooter and not shooter.isBot
    local mine = me and owner == me.sid
    if hit and canDamage and (claim and mine or not claim and (hit.isLocal or (hit.isBot and isBotAuthority()))) then
        local amount
        if w.sp == 'shotgun' then amount = damage * max(0, 1 - hitDistance / w.range)
        else amount = damage * w.rangeMod ^ (hitDistance / 500) end
        if w.kind == 'knife' then
            amount = w.damage                                           -- no falloff
            if abs(angDiff(ang, hit.ang)) < 1.1 then amount = amount * 3 end   -- from behind
            hitZone = { 0, 0, 0, 1.0, 'chest' }
        end
        amount = amount * hitZone[4]
        if claim and not (hit.isLocal or (hit.isBot and isBotAuthority())) then
            net(string.format('T|%s|%d|%.2f|%s', hit.sid, wIdx, amount, hitZone[5]))   -- T: "I hit you" (the target applies it)
        else
            hurt(hit, amount, w.armorMod, hitZone[5], owner, wIdx)
        end
    end
end

-- every pellet of one shot; the seed makes all clients agree where they went
local function fireShot(sid, team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damageOverride)
    if sends() and isBotAuthority() and ships[sid] and ships[sid].isBot then
        net(string.format('Q|%s|%d|%d|%d|%d|%.4f|%d|%.4f|%.4f|%d|%d', sid, team, wIdx, floor(x), floor(y), ang, seed, pitch, spread, floor(eyeZ), damageOverride or 0))
    end
    aiNoise(x, y, eyeZ - EYE_STAND, wIdx == W_USP and 1100 or 2000, team, 'shot')
    for i = 1, weapons[wIdx].pellets do
        local sx = (seededRand(seed, i * 4) + seededRand(seed, i * 4 + 1)) * 0.5 * spread
        local sy = (seededRand(seed, i * 4 + 2) + seededRand(seed, i * 4 + 3)) * 0.5 * spread
        fireBullet(sid, team, wIdx, x, y, eyeZ, ang + atan(sx), pitch + atan(sy), game.phase == PH_LIVE, damageOverride)
    end
end

-- CBasePlayerWeapon::KickBack (degrees; up is positive here)
local function kickBack(a, upBase, latBase, upMod, latMod, upMax, latMax, change)
    local up, lat = upBase, latBase
    if a.shots > 1 then up, lat = a.shots * upMod + upBase, a.shots * latMod + latBase end
    V.punchUp = min(upMax, V.punchUp + up)
    V.punchSide = max(-latMax, min(latMax, V.punchSide + lat * V.punchDir))
    if getRandomInt(0, change) == 0 then V.punchDir = -V.punchDir end
end

local function currentSpread()
    local w, a, air = weapons[me.weapon], ammo[me.weapon], not me.onGround
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if w.sp == 'pistol' then
        local f = w.pf or { 1.2, 0.225, 0.08, 0.1 }
        local base = air and f[1] or speed > 5 and f[2] or me.duck and f[3] or f[4]
        return base * (1 - a.accuracy)
    elseif w.sp == 'rifle' then
        local r = w.rf
        if air then return r[1] + r[2] * a.accuracy end
        if speed > 140 then return r[3] + r[4] * a.accuracy end
        return r[5] + r[6] * a.accuracy
    elseif w.sp == 'shotgun' then
        return 0.0675
    elseif w.sp == 'none' then
        return 0
    end
    local spread = air and 0.85 or speed > 140 and 0.25 or speed > 10 and 0.1 or me.duck and 0 or 0.001
    if V.zoom == 0 then spread = spread + 0.08 end       -- no-scope penalty
    return spread
end

local function firePrimaryRound(w, a, burstContinuation)
    if a.clip <= 0 then return false end
    V.shotCount = V.shotCount + 1
    local seed = (floor(clock * 1000) + me.n * 131 + V.shotCount * 37) % 100000
    local spread = currentSpread()
    local yaw = me.ang + math.rad(V.punchSide)
    local pitch = max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp)))
    local eyeZ = me.jumpZ + me.eye

    a.clip = a.clip - 1
    a.shots = a.shots + 1
    if w.sp == 'pistol' then
        if a.lastFire > 0 then a.accuracy = max(0.6, min(w.accuracy, a.accuracy - (0.3 - (clock - a.lastFire)) * 0.275)) end
    elseif w.sp == 'rifle' then
        a.accuracy = min(w.acc[4], a.shots ^ w.acc[1] / w.acc[2] + w.acc[3])
    end
    a.lastFire = clock
    if not burstContinuation then
        local action = (a.clip == 0 and VIEW_DATA[me.weapon].clips.shootlast) and 'shootlast' or 'shoot'
        if w.burst and a.burstMode and a.clip > 0 and w.burstAnims then
            a.burstIndex = 1
            action = w.burstAnims[1] or action
        elseif w.dual then
            a.dualSide = not a.dualSide
            if a.clip == 0 then action = a.dualSide and 'shootlast' or 'shootlast2'
            else action = a.dualSide and 'shoot' or 'shoot2' end
        end
        setAnimation(action)
        V.nextAttack = clock + ((w.scopedCycle and V.zoom > 0) and w.scopedCycle or
            (w.dual and (a.dualSide and w.cycleLeft or w.cycleRight) or w.cycle))
    elseif w.burst and w.burstAnims then
        local action = (a.clip == 0 and VIEW_DATA[me.weapon].clips.shootlast) and 'shootlast' or w.burstAnims[a.burstIndex or 1]
        if action then setAnimation(action) end
    end
    V.flashUntil = clock + 0.05
    me.shotAt = clock

    local shotDamage = (w.burst and a.burstMode and w.burstDamage) or w.damage
    fireShot(me.sid, me.team, me.weapon, me.x, me.y, eyeZ, yaw, pitch, spread, seed, shotDamage)
    playCsSound(w.sound)
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', me.weapon, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed,
        pitch, spread, floor(eyeZ), shotDamage))

    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if w.sp == 'rifle' then
        local k = w.kicks[speed > 5 and 'move' or not me.onGround and 'air' or me.duck and 'duck' or 'stand']
        if not me.onGround then k = w.kicks.air elseif speed > 5 then k = w.kicks.move end
        kickBack(a, k[1], k[2], k[3], k[4], k[5], k[6], k[7])
    elseif w.sp == 'shotgun' then
        V.punchUp = V.punchUp + (me.onGround and getRandomInt(4, 6) or getRandomInt(8, 11))
    else
        V.punchUp = V.punchUp + (w.kick or 2)
    end
    if w.boltAction and V.zoom > 0 then                     -- bolt-action rifles drop out of the scope to work the bolt
        V.resumeZoom, V.zoom = V.zoom, 0
    end
    return true
end

local function primaryAttack()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if w.kind then return end
    if clock < V.nextAttack then return end
    if isReloading() then
        if w.shells and a.clip > 0 then setAnimation('idle') else return end
    end
    if a.clip <= 0 then
        playCsSound('cstrike/weapons/' .. (w.dry or 'dryfire_rifle'))
        V.nextAttack = clock + 0.2
        beginReload()
        return
    end
    local burst = w.burst and a.burstMode
    if not firePrimaryRound(w, a, false) then return end
    if burst then
        a.burstLeft = min(2, a.clip)
        a.burstIndex = 1
        a.burstNext = clock + (w.burstGap or 0.08)
        V.nextAttack = clock + (w.burstCooldown or 0.55)
    end
end

local function updateBurstFire()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if not (w and w.burst and a and (a.burstLeft or 0) > 0 and clock >= (a.burstNext or math.huge)) then return end
    if a.clip <= 0 then a.burstLeft = 0 return end
    a.burstIndex = (a.burstIndex or 1) + 1
    firePrimaryRound(w, a, true)
    a.burstLeft = a.burstLeft - 1
    if a.burstLeft > 0 then a.burstNext = clock + (w.burstGap or 0.08) end
end

-- knife: left click slashes, right click stabs
function meleeAttack(stab)
    if clock < V.nextAttack then return end
    local id = stab and W_STAB or W_KNIFE
    local w = weapons[id]
    V.shotCount = V.shotCount + 1
    local yaw = me.ang
    local pitch = V.pitch
    local eyeZ = me.jumpZ + me.eye
    V.nextAttack = clock + w.cycle
    me.shotAt = clock
    V.slashAlt = not V.slashAlt
    setAnimation(stab and 'stab' or (V.slashAlt and 'shoot2' or 'shoot'))
    local seed = (floor(clock * 1000) + V.shotCount * 37) % 100000
    fireShot(me.sid, me.team, id, me.x, me.y, eyeZ, yaw, pitch, 0, seed)
    playCsSound(w.sound)
    net(string.format('F|%d|%d|%d|%.4f|%d|%d|%.4f|%.4f|%d|%d', id, floor(me.x), floor(me.y), yaw, floor(nowMs()), seed, pitch, 0, floor(eyeZ), w.damage))
end

-- grenade: press = pull the pin, release = throw
function nadeInput(click, held)
    local id = me.weapon
    local a = ammo[id]
    if V.nade == nil then
        if click and a.clip > 0 and clock >= V.nextAttack and V.anim.action ~= 'throw' then
            V.nade, V.nadeSpawned = 'pin', false
            setAnimation('pullpin')
            playCsSound('cstrike/weapons/pinpull')
        end
    elseif (V.nade == 'ready' or V.nade == 'pin') and not held then
        if V.nade == 'ready' then
            V.nade = 'throwing'
            setAnimation('throw')
        end
    end
end

local function plantBomb(x, y, z)
    if bomb.planted then return end
    bomb.z = z or 0
    bomb.carrier, bomb.dropped = nil, nil
    bomb.planted, bomb.defused, bomb.x, bomb.y, bomb.plantMs, bomb.nextBeep = true, false, x, y, nowMs(), 0
    pushFeed('THE BOMB HAS BEEN PLANTED')
    aiNoise(x, y, z or 0, 1800, 0, 'plant')
    playCsSound('cstrike/weapons/c4_plant')
end

local function defuseBomb()
    if not bomb.planted or bomb.defused then return end
    bomb.defused = true
    pushFeed('THE BOMB HAS BEEN DEFUSED')
    playCsSound('cstrike/weapons/c4_disarmed')
end

function botPlant(b)
    if bomb.planted then return end
    plantBomb(b.x, b.y, b.jumpZ)
    net(string.format('P|%d|%d|%d|%d', floor(bomb.x), floor(bomb.y), floor(bomb.plantMs), floor(bomb.z)))
end

function botDefuse()
    if not bomb.planted or bomb.defused then return end
    defuseBomb()
    net('D|1')
end

-- ===== bots =================================================================================================================
local function enemyInSight(b, range)
    local target, best = nil, range
    for _, e in ipairs(order) do
        if e.alive and e.team ~= b.team then
            local d = sqrt((e.x - b.x) ^ 2 + (e.y - b.y) ^ 2)
            if d < best and sees(b, e) then target, best = e, d end
        end
    end
    return target, best
end

-- ===== hostages (cs_ maps) ====================================================================================================
-- The authority simulates the hostages and broadcasts them (H); a Counter-Terrorist presses E next to one to make it follow (U).
hosts = {}
function resetHostages()
    hosts = {}
    if game.mode ~= 'hostage' or not BSP then return end
    for i, r in ipairs(BSP.hostageSpawns) do
        if i > 4 then break end
        local z = BSP.floorAt(r[1], r[2], r[3] + 40)
        hosts[i] = { id = i, x = r[1], y = r[2], jumpZ = z, sx = r[1], sy = r[2], sz = z, ang = r[4] or 0, tx = r[1], ty = r[2], tz = z,
            vx = 0, vy = 0, jumpVZ = 0, onGround = true, state = 0, leader = '', team = 1, alive = true, weapon = W_KNIFE, speed = 0,
            cycle = 0, moveYaw = 0, shotAt = -9, reloadUntil = 0, duck = false, sid = 'h' .. i, kills = 0, deaths = 0 }
    end
end

function useHostage(h, sid)                              -- authority: toggle following
    if h.state == 2 then return end
    if h.state == 0 then h.state, h.leader = 1, sid
    elseif h.leader == sid then h.state, h.leader = 0, '' end
end

local function sendHostages()
    for _, h in ipairs(hosts) do
        net(string.format('H|%d|%d|%d|%d|%.3f|%d|%s', h.id, floor(h.x), floor(h.y), floor(h.jumpZ), h.ang, h.state, h.leader ~= '' and h.leader or '-'))
    end
end

function rescuedCount()
    local n = 0
    for _, h in ipairs(hosts) do if h.state == 2 then n = n + 1 end end
    return n
end

local function updateHostages(dt)
    if #hosts == 0 then return end
    local authority = (not RP.replay) and ((not online) or authoritySid() == meSid)
    local k = min(1, dt * 10)
    for _, h in ipairs(hosts) do
        if authority then
            if h.state == 1 and game.phase == PH_LIVE then
                local l = ships[h.leader]
                if not (l and l.alive) then h.state, h.leader = 0, ''
                else
                    local d = sqrt((l.x - h.x) ^ 2 + (l.y - h.y) ^ 2)
                    local wx, wy, speed = 0, 0, 0
                    if d > 100 then
                        local dx, dy = BSP.steer(h, l.x, l.y, l.jumpZ, clock)
                        wx, wy, speed = dx, dy, 190
                        if dx ~= 0 or dy ~= 0 then
                            h.moveYaw = atan2(dy, dx)
                            h.ang = h.ang + max(-6 * dt, min(6 * dt, angDiff(h.ang, h.moveYaw)))
                        end
                    end
                    BSP.move(h, dt, wx, wy, speed, false, false)
                    h.speed = sqrt(h.vx * h.vx + h.vy * h.vy)
                    h.cycle = h.cycle + h.speed * dt
                    if BSP.inRescue(h.x, h.y, h.jumpZ, 110) then h.state, h.leader = 2, '' sendHostages() end
                end
            else
                h.vx, h.vy, h.speed = 0, 0, 0
                if game.phase == PH_LIVE then BSP.move(h, dt, 0, 0, 0, false, false) end
            end
        else
            h.x, h.y, h.jumpZ = h.x + (h.tx - h.x) * k, h.y + (h.ty - h.y) * k, h.jumpZ + (h.tz - h.jumpZ) * k
            local moved = sqrt((h.tx - h.x) ^ 2 + (h.ty - h.y) ^ 2)
            h.speed = moved > 6 and 180 or 0
            h.cycle = h.cycle + h.speed * dt
            h.onGround = true
        end
    end
    if authority then
        timers.host = (timers.host or 0) + dt
        if timers.host > 0.12 then timers.host = 0 sendHostages() end
    end
end

function nearestHostage(x, y, z, maxD)
    local best, bd = nil, maxD or 100
    for _, h in ipairs(hosts) do
        local d = sqrt((h.x - x) ^ 2 + (h.y - y) ^ 2)
        if h.state ~= 2 and d < bd and abs(h.jumpZ - z) < 70 then best, bd = h, d end
    end
    return best
end

local function botFire(b, target, dist)
    local w = weapons[b.weapon]
    if b.reloadUntil > clock then return end
    if b.clip <= 0 then
        b.reloadUntil, b.clip = clock + (w.shells and 3 or w.reload), w.mag
        return
    end
    b.clip = b.clip - 1
    b.shotAt = clock
    local eyeZ = b.jumpZ + EYE_STAND
    local aimZ = target.jumpZ + (target.duck and 30 or 42) + getRandomFloat(-8, 12)
    local pitch = atan((aimZ - eyeZ) / max(dist, 1))
    b.pitch = pitch
    local seed = getRandomInt(1, 99999)
    local spread = ({ pistol = 0.035, rifle = 0.06, shotgun = 0.0675, sniper = 0.02 })[w.sp] or 0.04
    fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, pitch, spread, seed)
    playAt(w.sound, b.x, b.y, 2400)
    -- short bursts, then a pause to settle
    b.burst = b.burst - 1
    if b.burst > 0 and w.auto and w.sp == 'rifle' then b.fireT = w.cycle
    else
        b.burst = getRandomInt(2, 4)
        b.fireT = w.cycle + getRandomFloat(0.25, 0.55)
    end
end

-- ===== bot AI ================================================================================================================
-- Modelled on the way the CS: Source bots play: every round each team rolls a plan (rush, execute, split, default, ...), hands out
-- roles (bomb carrier, escorts, lurker, rotators, hostage rescuer ...) and routes, and the bots then act on their own senses:
-- they see in a field of view, hear footsteps and gunfire, share what they see over "radio", investigate noises, camp angles,
-- rotate between sites, retake a planted bomb together, use grenades and fight with a skill that decides reaction time, aim and
-- burst control.
AI = { team = {}, difficulty = 2, hist = {}, version = 2 }
local SKILL = { [0] = 0.22, 0.48, 0.72, 0.92 }

function AI.d2(ax, ay, bx, by) return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end
function AI.turn(cur, want, step) return cur + max(-step, min(step, angDiff(cur, want))) end
function AI.rnd(a, b) return a + (b - a) * getRandomFloat(0, 1) end
function AI.chance(p) return getRandomFloat(0, 1) < p end
function AI.timeLeft() return (game.phaseMs + CFG.round * 1000 - nowMs()) / 1000 end
function AI.bombLeft() return bomb.planted and (bomb.plantMs + BOMB_MS - nowMs()) / 1000 or 99 end
function AI.alive(team) local n = 0 for _, s in ipairs(order) do if s.alive and s.team == team then n = n + 1 end end return n end
function AI.botsAlive(team) local l = {} for _, s in ipairs(order) do if s.isBot and s.alive and s.team == team then l[#l + 1] = s end end return l end

function AI.shuffle(list)
    for i = #list, 2, -1 do
        local j = getRandomInt(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

function AI.init(b)
    if b.skill then return end
    b.skill = max(0.05, min(1, (SKILL[AI.difficulty] or 0.72) + getRandomFloat(-0.12, 0.08)))
    b.aggr = getRandomFloat(0, 1)
    b.teamwork = getRandomFloat(0.35, 1)
    b.ai = {}
end

-- ---------- senses ---------------------------------------------------------------------------------------------------------
-- something made noise at (x, y, z): the enemies within `radius` may hear it
function AI.noise(x, y, z, radius, team, kind)
    if not (isBotAuthority() and BSP) then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team ~= team and b.skill then
            local d = AI.d2(b.x, b.y, x, y)
            if d < radius and abs(b.jumpZ - z) < 450 then
                if kind ~= 'step' or AI.chance(0.3 + 0.6 * b.skill) then
                    local h = b.hear
                    if not h or clock - h.t > 1.5 or d < h.d then b.hear = { x = x, y = y, z = z, t = clock, d = d, kind = kind } end
                end
            end
        end
    end
    local tm = AI.team[1 - team]
    if tm and kind ~= 'step' then tm.contact = { x = x, y = y, z = z, t = clock } end
end
aiNoise = AI.noise

function AI.scan(b)                                         -- the closest enemy in the field of view that we can see
    local best, bd = nil, 2900
    local fx, fy = cos(b.ang), sin(b.ang)
    local alert = (b.ai.alertUntil or 0) > clock
    for _, e in ipairs(order) do
        if e.alive and e.team ~= b.team and e.x > -400 then
            local d = AI.d2(e.x, e.y, b.x, b.y)
            if d < bd then
                local dot = (fx * (e.x - b.x) + fy * (e.y - b.y)) / max(d, 1)
                if (dot > (alert and -0.35 or -0.05) or d < 300) and sees(b, e) then best, bd = e, d end
            end
        end
    end
    return best, bd
end

function AI.radio(b, e)                                     -- "enemy spotted": teammates learn where
    local tm = AI.team[b.team]
    if tm then tm.contact = { x = e.x, y = e.y, z = e.jumpZ, t = clock } end
    for _, t in ipairs(order) do
        if t ~= b and t.isBot and t.alive and t.team == b.team and t.skill and AI.chance(0.4 + 0.6 * t.teamwork) then
            local d = AI.d2(t.x, t.y, e.x, e.y)
            if d < 2600 then t.hear = { x = e.x, y = e.y, z = e.jumpZ, t = clock, d = d, kind = 'radio' } end
        end
    end
end

-- ---------- movement -------------------------------------------------------------------------------------------------------
function AI.moveTo(b, x, y, z, frac, dt, arrive)
    local a = b.ai
    if AI.d2(b.x, b.y, x, y) < (arrive or 40) and abs(b.jumpZ - z) < 64 then return true end
    a.moveReq = true
    local dx, dy, jump, duck = BSP.steer(b, x, y, z, clock)
    if dx ~= 0 or dy ~= 0 then
        b.wx, b.wy, b.wspeed, b.wjump, b.wduck = dx, dy, weapons[b.weapon].speed * frac, jump, duck
        a.moveYaw = atan2(dy, dx)
    end
    return false
end

function AI.scanLook(b, t)                                  -- campers sweep their angles instead of staring at one spot
    local a = b.ai
    if not t.lookT or clock > t.lookT then
        t.lookT = clock + AI.rnd(1.1, 3.4)
        local base = t.face or a.moveYaw or b.ang
        t.lookYaw = base + AI.rnd(-0.75, 0.75)
        if t.alt and AI.chance(0.2) then t.lookYaw = t.alt end
    end
    a.look = t.lookYaw
end

function AI.applyLook(b, dt)
    local a = b.ai
    local want = a.look or a.moveYaw or b.ang
    local rate = a.lookRate or (3.5 + 4 * b.skill)
    b.ang = AI.turn(b.ang, want, rate * dt)
    a.lookRate = nil
    if not b.pitch then b.pitch = 0 end
    if not a.aimPitch then b.pitch = b.pitch * (1 - min(1, dt * 6)) end
    a.aimPitch = nil
end

-- ---------- grenades -------------------------------------------------------------------------------------------------------
-- Looks for a throw (pitch) that lands near the target and whose flight is not blocked. Same physics as the real thing.
function AI.throw(b, id, tx, ty, tz)
    if not b.inv[id] then return false end
    local yaw = atan2(ty - b.y, tx - b.x)
    local d = AI.d2(b.x, b.y, tx, ty)
    local ez = b.jumpZ + EYE_STAND
    local best, bestErr
    for k = 0, 24 do
        local pitch = math.rad(-12 + k * 3.5)
        local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, pitch, 0, 0, 0)
        -- simulate until the grenade comes back down to the target height (bounces are ignored)
        local px, py, pz = b.x + fx * 16, b.y + fy * 16, ez + fz * 16
        local ok, t = true, 0
        local lx, ly, lz = px, py, pz
        while t < 3 do
            t = t + 0.07
            local nx, ny = b.x + vx * t + fx * 16, b.y + vy * t + fy * 16
            local nz = ez + fz * 16 + vz * t - 400 * t * t
            if not BSP.los(lx, ly, lz, nx, ny, nz) then ok = false break end
            lx, ly, lz = nx, ny, nz
            if nz < tz + 10 and t > 0.2 and vz - 800 * t < 0 then break end
        end
        if ok then
            local err = AI.d2(lx, ly, tx, ty)
            if not bestErr or err < bestErr then best, bestErr = pitch, err end
        end
    end
    if not best or bestErr > max(90, d * 0.18) then return false end
    local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, best, 0, 0, 0)
    throwNade(id, b.sid, b.team, b.x + fx * 16, b.y + fy * 16, ez + fz * 16, vx, vy, vz)
    if sends() then
        net(string.format('Y|%s|%d|%d|%d|%d|%d|%d|%d', b.sid, id, floor(b.x + fx * 16), floor(b.y + fy * 16), floor(ez + fz * 16), floor(vx), floor(vy), floor(vz)))
    end
    b.inv[id] = nil
    b.ai.nadeCool = clock + AI.rnd(2.5, 5)
    b.ai.look, b.pitch, b.ai.aimPitch = yaw, best, true
    b.ang = yaw
    return true
end

function AI.hasNade(b, id) return b.inv and b.inv[id] and clock > (b.ai.nadeCool or 0) end

-- ---------- hold spots -----------------------------------------------------------------------------------------------------
-- distinct places with a view of (x, y, z); `used` is the list of places already taken
function AI.pickSpot(x, y, z, rmin, rmax, used, spacing)
    local list = BSP.holdSpots(x, y, z, rmin, rmax)
    if #list == 0 and rmax < 1400 then list = BSP.holdSpots(x, y, z, rmin, rmax + 500) end
    if #list == 0 then return { x = x, y = y, z = z, face = 0, dist = 0 } end
    for _ = 1, 30 do
        local s = list[getRandomInt(1, #list)]
        local fine = true
        for _, u in ipairs(used or {}) do if AI.d2(u.x, u.y, s.x, s.y) < (spacing or 130) then fine = false break end end
        if fine then return s end
    end
    return list[getRandomInt(1, #list)]
end

function AI.holdTask(spot, dur, home, extra)
    local t = { kind = 'hold', x = spot.x, y = spot.y, z = spot.z, face = spot.face, dur = dur or AI.rnd(14, 40),
        crouch = AI.chance(0.4), home = home, alt = spot.alt }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end

function AI.setTask(b, t) b.ai.task = t if t then t.born = clock end end

function AI.finish(b)                                       -- the current task is done: the next one, or settle somewhere new
    local a = b.ai
    local t = a.task
    if t and t.nxt then AI.setTask(b, t.nxt) return end
    if t and t.home then
        local h = t.home
        local s = AI.pickSpot(h.x, h.y, h.z, h.rmin, h.rmax, h.used, 120)
        AI.setTask(b, AI.holdTask(s, h.dur, h))
        return
    end
    a.task = nil
end

-- a route as tasks: follow the waypoints (optionally walking quietly once close to the end), then continue with `nxt`
function AI.routeTask(route, nxt, opts)
    local t = { kind = 'route', pts = route.pts, i = 1, nxt = nxt }
    for k, v in pairs(opts or {}) do t[k] = v end
    return t
end

function AI.routeFor(b, x, y, z, n)                         -- alternative routes from where this bot stands
    return BSP.routes(b.x, b.y, b.jumpZ, x, y, z, n or 3)
end

-- the waypoint where `remaining` units are left to walk (the staging point of a route)
function AI.stagePoint(route, remaining)
    local pts = route.pts
    for i, p in ipairs(pts) do if p[4] <= remaining then return i, p end end
    return #pts, pts[#pts]
end

-- ---------- tasks ----------------------------------------------------------------------------------------------------------
function AI.safeToDefuse(b)
    local a = b.ai
    if AI.bombLeft() < DEFUSE_TIME + 2.5 then return true end
    if a.vis then return false end
    if b.hear and clock - b.hear.t < 2.2 and b.hear.d < 700 and b.hear.kind ~= 'radio' then return false end
    return clock - (a.lostAt or -99) > 2.5
end

function AI.runTask(b, dt)
    local a = b.ai
    local t = a.task
    if not t then return AI.idle(b, dt) end
    local k = t.kind
    if k == 'route' then
        local p = t.pts[t.i]
        if not p then AI.finish(b) return end
        local sneak = t.sneakRem and p[4] < t.sneakRem
        if sneak and not t.sneaking then t.sneaking = true end
        if AI.moveTo(b, p[1], p[2], p[3], sneak and 0.5 or 1, dt, t.i == #t.pts and 50 or 110) then t.i = t.i + 1 end
    elseif k == 'goto' then
        if AI.moveTo(b, t.x, t.y, t.z, t.frac or 1, dt, t.arrive or 50) then AI.finish(b) end
    elseif k == 'hold' or k == 'wait' then
        local d = AI.d2(b.x, b.y, t.x, t.y)
        if d > 45 or abs(b.jumpZ - t.z) > 64 then
            AI.moveTo(b, t.x, t.y, t.z, d < 420 and 0.55 or 1, dt, 40)
        else
            t.arrived = t.arrived or clock
            b.wduck = t.crouch and true or false
            AI.scanLook(b, t)
            if k == 'hold' and t.dur and clock - t.arrived > t.dur then AI.finish(b)
            elseif k == 'wait' and (t.cond() or clock - t.arrived > t.max) then AI.finish(b) end
        end
    elseif k == 'plant' then
        if bomb.planted or bomb.carrier ~= b.sid then AI.finish(b) return end
        if AI.moveTo(b, t.x, t.y, t.z, 0.8, dt, 36) then
            b.botPlant = b.botPlant + dt
            a.look = t.face or a.moveYaw
            if b.botPlant >= PLANT_TIME then botPlant(b) b.botPlant = 0 end
        else b.botPlant = 0 end
    elseif k == 'defuse' then
        if bomb.defused or not bomb.planted then AI.finish(b) return end
        local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
        if d > 44 or abs(b.jumpZ - bomb.z) > 64 then
            b.botDefuse = 0
            AI.moveTo(b, bomb.x, bomb.y, bomb.z, 1, dt, 30)
        elseif AI.safeToDefuse(b) then
            b.botDefuse = b.botDefuse + dt
            if b.botDefuse >= DEFUSE_TIME then botDefuse() end
            AI.noise(bomb.x, bomb.y, bomb.z, 700, 1, 'defuse')
        else
            b.botDefuse = 0
            a.look = a.moveYaw
        end
    elseif k == 'hostage' then
        local h = hosts[t.i]
        if not h or h.state == 2 then AI.finish(b) return end
        if h.state == 1 then
            if h.leader == b.sid then AI.setTask(b, { kind = 'lead', i = t.i, nxt = t.nxt }) else AI.finish(b) end
            return
        end
        local d = AI.d2(b.x, b.y, h.x, h.y)
        if d < 80 and abs(b.jumpZ - h.jumpZ) < 70 then
            if not t.ready then t.ready = clock + AI.rnd(0.3, 0.9) end                  -- a moment to look around first
            if clock >= t.ready then useHostage(h, b.sid) end
        else
            AI.moveTo(b, h.x, h.y, h.jumpZ, d < 400 and 0.7 or 1, dt, 60)
        end
    elseif k == 'lead' then
        local h = hosts[t.i]
        if not h or h.state ~= 1 or h.leader ~= b.sid then AI.finish(b) return end
        local gx, gy, gz = BSP.rescueGoal()
        local dh = AI.d2(b.x, b.y, h.x, h.y)
        if dh > 230 then
            a.look = atan2(h.y - b.y, h.x - b.x)                                      -- wait for the hostage to catch up
        else
            AI.moveTo(b, gx, gy, gz, 0.78, dt, 40)
        end
    elseif k == 'escort' then
        local f = t.follow()
        if not f then AI.finish(b) return end
        local d = AI.d2(b.x, b.y, f.x, f.y)
        if d > 280 then AI.moveTo(b, f.x, f.y, f.jumpZ, 1, dt, 120)
        else
            t.face = (f.moveYaw or f.ang) + (t.side or 0)
            AI.scanLook(b, t)
        end
    elseif k == 'roam' then
        if not t.x then
            local x, y, z = BSP.randomSpot(t.cx, t.cy, t.cz, t.rmin, t.rmax)
            if not x then x, y, z = t.cx, t.cy, t.cz end
            t.x, t.y, t.z = x, y, z
        end
        if t.at then
            AI.scanLook(b, t)
            if clock - t.at > t.dwell then AI.finish(b) end
        elseif AI.moveTo(b, t.x, t.y, t.z, t.frac or 0.85, dt, 70) then
            t.at, t.dwell, t.face = clock, AI.rnd(4, 12), a.moveYaw
        end
    else
        AI.finish(b)
    end
end

function AI.idle(b, dt)                                     -- nothing assigned: stand and watch
    local a = b.ai
    if not a.idleT or clock > a.idleT then
        a.idleT = clock + AI.rnd(1.5, 3.5)
        a.idleYaw = (a.moveYaw or b.ang) + AI.rnd(-1, 1)
    end
    a.look = a.idleYaw
end

-- ---------- reacting to what was heard -------------------------------------------------------------------------------------
function AI.consider(b)
    local a, h = b.ai, b.hear
    if not h or h.t <= (a.hearSeen or 0) then return end
    a.hearSeen = h.t
    local t = a.task
    local critical = t and (t.kind == 'plant' or t.kind == 'defuse' or t.kind == 'lead' or t.kind == 'hostage')
    local holding = t and (t.kind == 'hold' or t.kind == 'wait')
    if h.kind ~= 'radio' then a.alertUntil = clock + 3 end
    if h.kind == 'defuse' and b.team == 0 and not critical then                          -- someone is defusing: stop them
        if b.hp > 40 and AI.chance(0.5 + 0.4 * b.aggr) then a.inv = { x = bomb.x, y = bomb.y, z = bomb.z, t = clock, dur = 12 } end
        return
    end
    if critical and h.d > 450 then return end
    if holding then
        if h.kind ~= 'radio' and h.d < 520 and b.aggr > 0.55 and AI.chance(0.4) then a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 6 } end
        if h.kind ~= 'radio' then a.look = atan2(h.y - b.y, h.x - b.x) end
        return
    end
    if h.d < 900 + b.aggr * 700 and AI.chance(0.3 + b.aggr * 0.5) then
        a.inv = { x = h.x, y = h.y, z = h.z, t = clock, dur = 7 }
    end
end

-- ---------- combat ---------------------------------------------------------------------------------------------------------
function AI.swapPistol(b)
    b.ai.botBurstLeft, b.ai.botBurstNext = 0, nil
    b.zoom, b.ai.scoped = 0, false
    for id, w in ipairs(weapons) do
        if w.slot == 2 and b.inv[id] and id ~= b.weapon then
            b.prim = b.weapon
            b.weapon, b.clip, b.reloadUntil = id, w.mag, clock + 0.35
            return true
        end
    end
end

function AI.fight(b, e, dist, dt)
    local a = b.ai
    local w = weapons[b.weapon]
    local sk = b.skill
    if a.accuracyWeapon ~= b.weapon then
        a.accuracyWeapon, a.weaponShots, a.lastFire, a.decayAt = b.weapon, 0, 0, 0
        a.accuracy = w.accuracy or 0.2
    end
    if w.sp == 'rifle' and (a.weaponShots or 0) > 0 and clock > (a.decayAt or 0) then
        a.weaponShots = max(0, a.weaponShots - 1)
        a.decayAt = clock + 0.0225
        if a.weaponShots == 0 then a.accuracy = w.accuracy or 0.2 end
    end
    if not a.engaged then
        a.engaged = clock
        a.react = clock + (0.5 - 0.36 * sk + AI.rnd(0, 0.14)) * ((a.alertUntil or 0) > clock and 0.55 or 1)
        a.fmT, a.fmMode = 0, 'shoot'
        AI.radio(b, e)
    end
    a.lastSeen = { x = e.x, y = e.y, z = e.jumpZ, t = clock }
    a.lostAt = nil
    a.alertUntil = clock + 4
    local want = atan2(e.y - b.y, e.x - b.x)
    a.aimT = (a.aimT or 0) - dt
    if a.aimT <= 0 then
        a.aimT = AI.rnd(0.22, 0.55)
        local cone = 0.085 * (1 - sk) + 0.012
        a.aimErr = getRandomFloat(-1, 1) * cone * (1 + dist / 1400)
        a.headAim = AI.chance(0.12 + 0.38 * sk)
    end
    local eyeZ = b.jumpZ + (b.duck and EYE_DUCK or EYE_STAND)
    local aimZ = e.jumpZ + (e.duck and 30 or 42) + (a.headAim and 8 or -3)
    b.pitch = atan((aimZ - eyeZ) / max(dist, 1))
    a.aimPitch = true
    a.look = want + (a.aimErr or 0)
    a.lookRate = 3.5 + 8.5 * sk + (clock < (a.react or 0) and 0 or 1)

    -- A burst is three separate rounds with the weapon's actual inter-shot delay.
    if (a.botBurstLeft or 0) > 0 then
        if clock >= (a.botBurstNext or math.huge) and b.clip > 0 and b.reloadUntil <= clock then
            b.clip = b.clip - 1
            b.shotAt, a.lastFire = clock, clock
            if w.sp == 'rifle' and w.acc then
                a.weaponShots = (a.weaponShots or 0) + 1
                a.accuracy = min(w.acc[4], a.weaponShots ^ w.acc[1] / w.acc[2] + w.acc[3])
                a.decayAt = clock + 0.4
            end
            fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, b.pitch or 0,
                a.botBurstSpread or 0.04, getRandomInt(1, 99999), a.botBurstDamage)
            playAt(w.sound, b.x, b.y, 2400)
            a.botBurstLeft = a.botBurstLeft - 1
            if a.botBurstLeft > 0 then
                a.botBurstNext = clock + (w.burstGap or 0.08)
                b.fireT = w.burstGap or 0.08
            else
                a.botBurstNext, a.botBurstDamage, a.botBurstSpread = nil, nil, nil
                b.fireT = max(0.08, (w.burstCooldown or 0.55) - 2 * (w.burstGap or 0.08))
            end
        end
        return
    end

    -- hurt and outgunned: fall back to cover
    if b.hp < 32 and not a.noRetreat and dist > 160 and (a.retreatT or -99) < clock - 6 and AI.chance(0.5 + 0.4 * (1 - b.aggr)) then
        local cx, cy, cz = BSP.coverSpot(b.x, b.y, b.jumpZ, e.x, e.y, e.jumpZ, 650)
        if cx then a.retreat = { x = cx, y = cy, z = cz, t = clock, dur = AI.rnd(4, 8) } end
        a.retreatT = clock
    end

    local t = a.task
    local holder = t and (t.kind == 'hold' or t.kind == 'wait' or t.kind == 'plant') and b.aggr < 0.85
    local still = false
    a.scoped, b.zoom = false, 0
    a.fmT = (a.fmT or 0) - dt
    local moving = false
    if w.kind == 'knife' or w.sp == 'shotgun' then
        if dist > (w.kind == 'knife' and 42 or 260) then
            local dx, dy, jump, duck = BSP.steer(b, e.x, e.y, e.jumpZ, clock)
            if dx ~= 0 or dy ~= 0 then b.wx, b.wy, b.wspeed, b.wjump, b.wduck = dx, dy, w.speed, jump, false moving = true end
        end
    elseif a.retreat and clock - a.retreat.t < a.retreat.dur then
        AI.moveTo(b, a.retreat.x, a.retreat.y, a.retreat.z, 1, dt, 40)
        moving = true
    elseif w.sp == 'sniper' then
        still = true
        a.scoped = w.scope and dist > 300 and sk > 0.40 or false
        b.zoom = a.scoped and (dist > 1500 and 2 or 1) or 0
        b.wduck = dist > 900 and AI.chance(0.002) or false
    elseif w.scope and dist > 850 and sk > 0.55 then
        -- Scoped AUG/SG552 users settle at range instead of strafing through their shots.
        still, a.scoped = true, true
        b.zoom = dist > 1500 and 2 or 1
        b.wduck = dist > 1100 and AI.chance(0.004) or false
    else
        if a.fmT <= 0 then
            if a.fmMode == 'shoot' then
                a.fmMode, a.fmT, a.strafe = 'strafe', AI.rnd(0.25, 0.7) * (1.15 - 0.5 * sk), (getRandomInt(0, 1) * 2 - 1)
            else
                a.fmMode, a.fmT = 'shoot', AI.rnd(0.35, 0.9) * (0.7 + 0.8 * sk)
                if holder and dist > 600 and AI.chance(0.4) then b.wduck = true end
            end
        end
        if a.fmMode == 'strafe' then
            local px, py = cos(want + 1.5708) * a.strafe, sin(want + 1.5708) * a.strafe
            local fwd = 0
            if not holder and dist > 500 and (b.aggr > 0.55 or b.hp > 70) then fwd = 0.5 elseif dist < 160 then fwd = -0.5 end
            local mx, my = px + cos(want) * fwd, py + sin(want) * fwd
            local len = sqrt(mx * mx + my * my)
            b.wx, b.wy, b.wspeed, b.wjump, b.wduck = mx / len, my / len, w.speed * 0.9, false, false
            moving = true
        else
            still = true
            if dist > 750 and holder then b.wduck = true end
        end
    end
    -- the pistol when the magazine runs dry up close
    if b.clip <= 0 and weapons[b.weapon].slot == 1 and b.reloadUntil <= clock and sk > 0.5 then
        if AI.swapPistol(b) then return end
    end

    -- fire
    if clock < (a.react or 0) or b.fireT > 0 or b.reloadUntil > clock then return end
    if moving and sk > 0.5 and w.sp ~= 'pistol' and a.fmMode == 'strafe' and w.kind ~= 'knife' then return end      -- counter-strafe first
    local tol = atan((w.sp == 'sniper' and 13 or 26) / max(dist, 1)) + 0.03 + (1 - sk) * 0.03
    if abs(angDiff(b.ang, want)) > tol then return end
    if w.kind == 'knife' then
        if dist <= w.range then
            local backstab = abs(angDiff(e.ang, want)) < 1.1
            local stab = dist <= weapons[W_STAB].range and (backstab or getRandomFloat(0, 1) < 0.333)
            local knifeId = stab and W_STAB or W_KNIFE
            local knife = weapons[knifeId]
            b.shotAt = clock
            b.fireT = knife.cycle
            a.slashAlt = not a.slashAlt
            local sound = knife.sound
            if knifeId == W_KNIFE then sound = a.slashAlt and 'cstrike/weapons/knife_slash1' or 'cstrike/weapons/knife_slash2' end
            fireShot(b.sid, b.team, knifeId, b.x, b.y, eyeZ, b.ang, b.pitch or 0, 0, getRandomInt(1, 99999))
            playAt(sound, b.x, b.y, 1500)
        end
        return
    end
    if b.clip <= 0 then
        b.reloadUntil, b.clip = clock + botReloadDuration(w, b.clip) * (1.15 - 0.3 * sk), w.mag
        b.reloadStarted = clock
        return
    end

    -- Use each weapon's own accuracy profile rather than one generic spread per category.
    local speed = sqrt((b.vx or 0) * (b.vx or 0) + (b.vy or 0) * (b.vy or 0))
    if w.sp == 'pistol' and a.lastFire > 0 then
        a.accuracy = max(0.6, min(w.accuracy or 0.9, (a.accuracy or w.accuracy or 0.9) - (0.3 - (clock - a.lastFire)) * 0.275))
    elseif w.sp == 'rifle' and w.acc then
        a.weaponShots = (a.weaponShots or 0) + 1
        a.accuracy = min(w.acc[4], a.weaponShots ^ w.acc[1] / w.acc[2] + w.acc[3])
        a.decayAt = clock + 0.4
    end
    a.lastFire = clock
    local accuracy = a.accuracy or w.accuracy or 0.2
    local spread
    if w.sp == 'pistol' and w.pf then
        local f = w.pf
        local base = (not b.onGround) and f[1] or (speed > 5 and f[2] or (b.duck and f[3] or f[4]))
        spread = base * (1 - accuracy)
    elseif w.sp == 'rifle' and w.rf then
        local r = w.rf
        if not b.onGround then spread = r[1] + r[2] * accuracy
        elseif speed > 140 then spread = r[3] + r[4] * accuracy
        else spread = r[5] + r[6] * accuracy end
    else
        spread = ({ pistol = 0.035, rifle = 0.06, shotgun = 0.0675, sniper = 0.02 })[w.sp] or 0.04
    end
    spread = spread * (1.75 - 0.95 * sk)
    if moving then spread = spread * (1.6 + 0.9 * (1 - sk)) end
    if b.wduck then spread = spread * 0.65 end
    if a.scoped then spread = spread * 0.55 end
    if a.shotsInBurst == 0 or a.shotsInBurst == nil then spread = spread * 0.7 end

    local useBurst = w.burst and sk >= 0.58 and dist > (w.sp == 'pistol' and 420 or 650) and b.clip >= 2
    local shotDamage = useBurst and w.burstDamage or nil
    b.clip = b.clip - 1
    b.shotAt = clock
    fireShot(b.sid, b.team, b.weapon, b.x, b.y, eyeZ, b.ang, b.pitch, spread, getRandomInt(1, 99999), shotDamage)
    playAt(w.sound, b.x, b.y, 2400)
    a.shotsInBurst = (a.shotsInBurst or 0) + 1

    if useBurst then
        a.botBurstLeft = min(2, b.clip)
        a.botBurstNext = clock + (w.burstGap or 0.08)
        a.botBurstSpread, a.botBurstDamage = spread, shotDamage
        b.fireT = w.burstGap or 0.08
    elseif w.dual then
        a.dualSide = not a.dualSide
        b.fireT = a.dualSide and (w.cycleLeft or w.cycle) or (w.cycleRight or w.cycle)
    elseif w.sp == 'sniper' then
        b.fireT = (a.scoped and (w.scopedCycle or w.cycle) or w.cycle) + 0.25
        a.shotsInBurst = 0
    elseif w.sp == 'pistol' then
        b.fireT = (a.scoped and (w.scopedCycle or w.cycle) or w.cycle) +
            (sk > 0.75 and 0 or AI.rnd(0.15, 0.4))
    elseif w.sp == 'shotgun' or not w.auto then
        b.fireT = w.cycle + AI.rnd(0.06, 0.28) * (1.25 - sk)
    else
        if not a.burstLeft or a.burstLeft <= 0 then
            a.burstLeft = dist < 260 and getRandomInt(9, 18) or (dist < 650 and getRandomInt(3, 7) or getRandomInt(1, 3))
            a.shotsInBurst = 0
        end
        a.burstLeft = a.burstLeft - 1
        local cycle = a.scoped and (w.scopedCycle or w.cycle) or w.cycle
        if a.burstLeft > 0 then
            b.fireT = cycle
        elseif sk < 0.5 or dist < 400 or w.key == 'm249' then
            b.fireT = cycle
        elseif dist > 800 then
            b.fireT = cycle + AI.rnd(0.3, 0.7)
        else
            b.fireT = cycle + AI.rnd(0.15, 0.5)
        end
    end
end

-- ---------- no enemy in sight ----------------------------------------------------------------------------------------------
function AI.noEnemy(b, dt)
    local a = b.ai
    a.botBurstLeft, a.botBurstNext, a.botBurstDamage, a.botBurstSpread = 0, nil, nil, nil
    a.scoped, b.zoom = false, 0
    local w = weapons[b.weapon]
    if w.sp == 'rifle' and (a.weaponShots or 0) > 0 and clock > (a.decayAt or 0) then
        a.weaponShots = max(0, a.weaponShots - 1)
        a.decayAt = clock + 0.0225
        if a.weaponShots == 0 then a.accuracy = w.accuracy or 0.2 end
    end
    if a.engaged then                                            -- just lost sight of an enemy
        a.engaged, a.shotsInBurst, a.burstLeft = nil, 0, 0
        a.lostAt = clock
    end
    if b.prim and clock - (a.lostAt or clock) > 2 and b.inv[b.prim] then b.weapon, b.clip, b.prim = b.prim, weapons[b.prim].mag, nil end
    if b.clip < w.mag * 0.6 and w.kind ~= 'knife' and b.reloadUntil <= clock and clock - (a.lostAt or -99) > 3.0 and not a.vis
        and not (w.key == 'awp' and b.clip > 0) then
        b.reloadUntil, b.clip = clock + botReloadDuration(w, b.clip), w.mag            -- tactical reload behind cover
        b.reloadStarted = clock
    end
    -- retreat to cover
    local r = a.retreat
    if r then
        if clock - r.t < r.dur then
            if AI.moveTo(b, r.x, r.y, r.z, 1, dt, 40) then
                b.wduck = true
                a.look = (a.lastSeen and atan2(a.lastSeen.y - b.y, a.lastSeen.x - b.x)) or b.ang
            end
            return
        end
        a.retreat = nil
    end
    -- the enemy just ducked out of sight: campers hold the angle, the aggressive ones follow
    local lost = a.lastSeen
    if lost and clock - lost.t < 3.2 and not a.inv then
        local t = a.task
        if t and (t.kind == 'hold' or t.kind == 'wait') and b.aggr < 0.7 then
            a.look = atan2(lost.y - b.y, lost.x - b.x)
            return
        end
        if b.aggr > 0.45 and b.hp > 45 and not (t and (t.kind == 'plant' or t.kind == 'lead')) then
            a.inv = { x = lost.x, y = lost.y, z = lost.z, t = clock, dur = 6 }
        end
        a.lastSeen = nil
    end
    -- investigating a noise or a last known position
    local inv = a.inv
    if inv then
        if clock - inv.t > inv.dur then a.inv = nil
        elseif AI.moveTo(b, inv.x, inv.y, inv.z, (b.hear and clock - b.hear.t < 4) and 0.55 or 0.8, dt, 90) then
            inv.arrived = inv.arrived or clock
            a.look = (a.moveYaw or b.ang) + math.sin(clock * 1.7) * 1.1
            if clock - inv.arrived > 1.8 then a.inv = nil end
        end
        if a.inv then return end
    end
    AI.runTask(b, dt)
end

-- ---------- the per-bot update -----------------------------------------------------------------------------------------------
function AI.update(b, dt)
    if not b.alive or game.phase ~= PH_LIVE then return end
    AI.init(b)
    b.ai = b.ai or {}
    local a = b.ai
    if b.lateJoin then                                          -- added with /bot_add while the round runs: no plan, so go and look for the enemy
        b.lateJoin = nil
        local ex, ey, ez = BSP.spawn(1 - b.team, 1)
        AI.setTask(b, { kind = 'roam', cx = ex, cy = ey, cz = ez, rmin = 0, rmax = 2200 })
    end
    a.look = nil
    a.scanT = (a.scanT or 0) - dt
    if a.scanT <= 0 then a.scanT = AI.rnd(0.09, 0.16) a.vis, a.visD = AI.scan(b) end
    if a.vis and not a.vis.alive then a.vis = nil end
    b.fireT = b.fireT - dt
    if b.hear then AI.consider(b) end
    if a.pend and clock >= a.pend.at then
        local p = a.pend
        a.pend = nil
        if AI.hasNade(b, p.id) then
            for _, f in ipairs({ 1, 0.75, 0.55, 0.4 }) do               -- the target itself, or short of it when walls are in the way
                if AI.throw(b, p.id, b.x + (p.x - b.x) * f, b.y + (p.y - b.y) * f, p.z) then break end
            end
        end
    end
    if b.blind and b.blind > clock then                         -- flashed: crouch, hold position, spray at the last known spot
        b.wduck = true
        if a.lastSeen and clock - a.lastSeen.t < 2.5 and b.fireT <= 0 and b.clip > 0 and b.reloadUntil <= clock and weapons[b.weapon].kind ~= 'knife' then
            a.look = atan2(a.lastSeen.y - b.y, a.lastSeen.x - b.x)
            b.clip = b.clip - 1
            b.fireT = weapons[b.weapon].cycle + 0.3
            fireShot(b.sid, b.team, b.weapon, b.x, b.y, b.jumpZ + EYE_DUCK, b.ang, 0, 0.12, getRandomInt(1, 99999))
        end
        AI.applyLook(b, dt)
        return
    end
    a.uT = (a.uT or 0) + dt                                     -- walking but going nowhere: press E on a button / use-only door
    if BSP and BSP.use and a.uT >= 0.6 then
        a.uT = 0
        if (b.wx ~= 0 or b.wy ~= 0) and a.ux and AI.d2(b.x, b.y, a.ux, a.uy) < 36 then
            local kind, id = BSP.use(b.x, b.y, b.jumpZ + EYE_STAND, atan2(b.wy, b.wx), b)
            if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. b.sid) end
        end
        a.ux, a.uy = b.x, b.y
    end
    a.sT = (a.sT or 0) + dt                                     -- stuck? first avoid the area, then give the step up
    if a.sT >= 2.5 then
        a.sT = 0
        if a.moveReq and a.sx and AI.d2(b.x, b.y, a.sx, a.sy) < 30 and not a.vis then a.stuck = (a.stuck or 0) + 1 else a.stuck = 0 end
        a.sx, a.sy, a.moveReq = b.x, b.y, false
        if a.stuck == 2 then BSP.markBad(b)
        elseif a.stuck >= 4 then
            a.stuck = 0
            BSP.markBad(b)
            local t = a.task
            if t and t.kind == 'route' then t.i = t.i + 1 elseif t then AI.finish(b) end
            a.inv = nil
        end
    end
    local e = a.vis
    local keepDefusing = a.task and a.task.kind == 'defuse' and AI.bombLeft() < DEFUSE_TIME + 1.5 and AI.d2(b.x, b.y, bomb.x, bomb.y) < 60
    if e and not keepDefusing then
        b.botPlant, b.botDefuse = 0, 0
        AI.fight(b, e, a.visD, dt)
        AI.nadeAtEnemy(b, e, a.visD)
    else
        AI.noEnemy(b, dt)
        AI.nadeAtMemory(b)
    end
    AI.applyLook(b, dt)
end

-- HE grenades on known positions: an enemy that ducked out of sight, a defuser we can not see
function AI.nadeAtMemory(b)
    local a = b.ai
    if not AI.hasNade(b, W_HE) or a.vis then return end
    local l = a.lastSeen or a.lost
    local target
    if l and clock - l.t < 4 and clock - l.t > 0.5 then target = l end
    if bomb.planted and not bomb.defused and b.team == 0 and b.hear and b.hear.kind == 'defuse' and clock - b.hear.t < 3 then target = bomb end
    if not target then return end
    local d = AI.d2(b.x, b.y, target.x, target.y)
    if d < 280 or d > 950 or not AI.chance(0.02 + 0.03 * b.skill) then return end
    AI.throw(b, W_HE, target.x, target.y, target.z or 0)
end

function AI.nadeAtEnemy(b, e, dist)                          -- a far, standing enemy: sometimes a grenade first
    if dist < 450 or dist > 900 or not AI.hasNade(b, W_HE) or not AI.chance(0.004 + 0.004 * b.skill) then return end
    AI.throw(b, W_HE, e.x, e.y, e.jumpZ)
end

-- ---------- team plans -------------------------------------------------------------------------------------------------------
function AI.avgMoney(team)
    local n, m = 0, 0
    for _, s in ipairs(order) do if s.team == team then n, m = n + 1, m + (s.money or 0) end end
    return n > 0 and m / n or 0
end

function AI.newRound()
    if not (isBotAuthority() and BSP) then return end
    if game.round <= 1 or game.scoreT + game.scoreCT == 0 then AI.hist = {} end
    AI.team = {}
    for team = 0, 1 do
        local list = {}
        for _, s in ipairs(order) do
            if s.isBot and s.team == team then
                AI.init(s)
                s.ai, s.hear, s.prim, s.lateJoin = {}, nil, nil, nil
                list[#list + 1] = s
            end
        end
        AI.shuffle(list)
        AI.team[team] = { bots = list, born = clock, flags = {}, plan = 'none' }
    end
    if game.mode == 'bomb' then AI.planBombT(AI.team[0]) AI.planBombCT(AI.team[1])
    elseif game.mode == 'hostage' then AI.planHostageT(AI.team[0]) AI.planHostageCT(AI.team[1])
    else AI.planElim(AI.team[0], 0) AI.planElim(AI.team[1], 1) end
end

function AI.assign(bots, x, y, z, rmin, rmax, spacing)       -- one distinct hold task per bot around a point
    local used, out = {}, {}
    for i, b in ipairs(bots) do
        local s = AI.pickSpot(x, y, z, rmin, rmax, used, spacing)
        used[#used + 1] = s
        out[i] = s
    end
    return out, used
end

-- ----- Terrorists, bomb maps
function AI.planBombT(tm)
    local bots = tm.bots
    if #bots == 0 then return end
    local h = AI.hist
    local site = getRandomInt(0, 1) == 0 and 'A' or 'B'
    if h.tSite and h.tLost and AI.chance(0.6) then site = h.tSite == 'A' and 'B' or 'A' end
    local other = site == 'A' and 'B' or 'A'
    local poor = AI.avgMoney(0) < 2000
    local kinds = poor and { 'rush', 'rush', 'default', 'split' } or { 'rush', 'execute', 'execute', 'execute', 'split', 'default', 'default' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan, tm.site, tm.other = kind, site, other
    h.tSite, h.tLost = site, false
    tm.carrier = ships[bomb.carrier or '']
    if tm.carrier and not tm.carrier.isBot then tm.carrier = nil end
    local spots = BSP.siteSpots(site)
    tm.plant = spots[getRandomInt(1, #spots)]
    local ref = bots[1]
    tm.routes = BSP.routes(ref.x, ref.y, ref.jumpZ, tm.plant.x, tm.plant.y, tm.plant.z, 3)
    local otherGoal = { BSP.siteGoal(other) }
    tm.routesOther = BSP.routes(ref.x, ref.y, ref.jumpZ, otherGoal[1], otherGoal[2], otherGoal[3], 2)
    if #tm.routes == 0 then
        for _, b in ipairs(bots) do AI.setTask(b, { kind = 'goto', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z }) end
        return
    end
    local free = {}                                             -- everybody except the bomb carrier can lurk or split off
    for _, b in ipairs(bots) do if b ~= tm.carrier then free[#free + 1] = b end end
    local lurker
    if #bots >= 4 and (kind == 'execute' or kind == 'default') and AI.chance(0.45) then lurker = free[#free] tm.lurker = lurker end
    local splitters = {}
    if kind == 'split' and #bots >= 3 then
        for i = #free, max(1, #free - 1), -1 do splitters[free[i]] = true end
    end
    tm.execAt = AI.rnd(28, 52)                                  -- 'default': seconds of map control before going
    local escorts = {}
    for i, b in ipairs(bots) do
        local route = tm.routes[((i - 1) % #tm.routes) + 1]
        if b == lurker or splitters[b] then
            local r = (tm.routesOther[((i - 1) % max(1, #tm.routesOther)) + 1]) or route
            local gx, gy, gz = otherGoal[1], otherGoal[2], otherGoal[3]
            if b == lurker then
                local si, sp = AI.stagePoint(r, AI.rnd(700, 1100))
                local wait = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(20, 40), cond = function() return tm.planted end, crouch = true }
                wait.nxt = { kind = 'goto', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, frac = 0.6 }
                AI.setTask(b, AI.routeTask(r, wait, { sneakRem = 900 }))
            else                                                -- the other site: rush it, plant there if the carrier did not
                local sp = AI.pickSpot(gx, gy, gz, 100, 650, {}, 100)
                AI.setTask(b, AI.routeTask(r, AI.holdTask(sp, 9999, nil, {}), {}))
            end
        elseif b == tm.carrier then
            local plant = { kind = 'plant', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, face = AI.rnd(-3, 3) }
            if kind == 'rush' then AI.setTask(b, AI.routeTask(route, plant, {}))
            else
                local si, sp = AI.stagePoint(route, AI.rnd(650, 950))
                local wait = { kind = 'wait', tag = 'stage', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(12, 24), nxt = plant,
                    cond = function() return tm.released end }
                AI.setTask(b, AI.routeTask(route, wait, { sneakRem = 1200 }))
            end
        else
            escorts[#escorts + 1] = { b = b, route = route }
        end
    end
    -- escorts: take positions around the plant spot (they will cover the planter), after the execute or immediately
    local list = {}
    for _, e in ipairs(escorts) do list[#list + 1] = e.b end
    local spotsFor = AI.assign(list, tm.plant.x, tm.plant.y, tm.plant.z, 140, 800, 150)
    tm.escortSpots = {}
    for i, e in ipairs(escorts) do
        local spot = spotsFor[i]
        local home = { x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, rmin = 140, rmax = 800, dur = AI.rnd(20, 50) }
        local hold = AI.holdTask(spot, 9999, nil, { crouch = AI.chance(0.35) })
        if kind == 'rush' then
            AI.setTask(e.b, AI.routeTask(e.route, hold, {}))
        elseif kind == 'default' then
            -- map control first: hold on the way for a while, then everybody goes
            local si, sp = AI.stagePoint(e.route, AI.rnd(1300, 2200))
            local ctl = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = 80, crouch = AI.chance(0.4),
                cond = function() return AI.timeLeft() < CFG.round - tm.execAt or tm.released end, tag = 'control', nxt = hold }
            AI.setTask(e.b, AI.routeTask(e.route, ctl, { sneakRem = 1700 }))
        else
            local si, sp = AI.stagePoint(e.route, AI.rnd(650, 950))
            local wait = { kind = 'wait', tag = 'stage', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(12, 24), nxt = hold,
                cond = function() return tm.released end }
            AI.setTask(e.b, AI.routeTask(e.route, wait, { sneakRem = 1200 }))
        end
    end
end

-- ----- Counter-Terrorists, bomb maps
function AI.planBombCT(tm)
    local bots = tm.bots
    if #bots == 0 then return end
    local patterns = { { 2, 2, 1 }, { 3, 1, 1 }, { 1, 3, 1 }, { 2, 2, 1 }, { 2, 1, 2 }, { 1, 2, 2 }, { 3, 2, 0 }, { 2, 3, 0 } }
    local pat = patterns[getRandomInt(1, #patterns)]
    tm.plan = string.format('%dA %dB %dmid', pat[1], pat[2], pat[3])
    local regions = {}
    for r, n in ipairs(pat) do for _ = 1, n do regions[#regions + 1] = r end end
    AI.shuffle(regions)
    while #regions < #bots do regions[#regions + 1] = getRandomInt(1, 2) end
    local ref = bots[1]
    local tx, ty, tz = BSP.spawn(0, 1)
    local mid = BSP.routes(ref.x, ref.y, ref.jumpZ, tx, ty, tz, 1)[1]
    local used = { A = {}, B = {}, M = {} }
    tm.region = {}
    for i, b in ipairs(bots) do
        local r = regions[i]
        local home
        if r == 3 and mid then
            local _, wp = AI.stagePoint(mid, mid.len * AI.rnd(0.42, 0.6))
            home = { x = wp[1], y = wp[2], z = wp[3], rmin = 200, rmax = 750, used = used.M, dur = AI.rnd(12, 30) }
            tm.region[b] = 'M'
        else
            local letter = r == 1 and 'A' or 'B'
            local gx, gy, gz = BSP.siteGoal(letter)
            local far = b.aggr > 0.7
            home = { x = gx, y = gy, z = gz, rmin = far and 600 or 180, rmax = far and 1250 or 800, used = used[letter], dur = AI.rnd(15, 45) }
            tm.region[b] = letter
        end
        local s = AI.pickSpot(home.x, home.y, home.z, home.rmin, home.rmax, home.used, 150)
        home.used[#home.used + 1] = s
        AI.setTask(b, AI.holdTask(s, home.dur, home))
    end
end

-- ----- hostage maps
function AI.planHostageT(tm)
    local bots = tm.bots
    if #bots == 0 or #hosts == 0 then return end
    local kinds = { 'guard', 'guard', 'ambush', 'ambush', 'zone', 'hunt' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan = kind
    local gx, gy, gz = BSP.rescueGoal()
    if not gx then kind, tm.plan = 'guard', 'guard' end        -- a map without a rescue zone (cs_assault): there is nowhere to hold
    local used = {}
    for i, b in ipairs(bots) do
        local h = hosts[((i - 1) % #hosts) + 1]
        local role = 'guard'
        if kind == 'ambush' and i > ceil(#bots / 2) then role = 'zone'
        elseif kind == 'zone' and i > 1 then role = 'zone'
        elseif kind == 'hunt' and i == #bots then role = 'hunt' end
        if role == 'guard' then
            local s = AI.pickSpot(h.sx, h.sy, h.sz, 80, 650, used, 120)
            used[#used + 1] = s
            AI.setTask(b, AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.5) }))
        elseif role == 'zone' then
            local s = AI.pickSpot(gx, gy, gz, 300, 1000, used, 150)
            used[#used + 1] = s
            local route = AI.routeFor(b, s.x, s.y, s.z, 2)
            local t = AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.4) })
            AI.setTask(b, route[1] and AI.routeTask(route[getRandomInt(1, #route)], t, {}) or t)
        else
            AI.setTask(b, { kind = 'roam', cx = gx, cy = gy, cz = gz, rmin = 0, rmax = 2500, frac = 0.8 })
        end
    end
end

function AI.planHostageCT(tm)
    local bots = tm.bots
    if #bots == 0 or #hosts == 0 then return end
    local kinds = { 'rush', 'slow', 'slow', 'split' }
    local kind = kinds[getRandomInt(1, #kinds)]
    tm.plan = kind
    tm.rescuer = {}
    local used = {}
    for i, b in ipairs(bots) do
        local hi = ((i - 1) % #hosts) + 1
        local h = hosts[hi]
        local routes = AI.routeFor(b, h.x, h.y, h.jumpZ, 3)
        local route = routes[getRandomInt(1, max(1, #routes))]
        local isRescuer = i <= #hosts
        local task
        if isRescuer then
            tm.rescuer[hi] = b
            task = { kind = 'hostage', i = hi }
        else
            local s = AI.pickSpot(h.x, h.y, h.jumpZ, 120, 600, used, 130)
            used[#used + 1] = s
            task = AI.holdTask(s, 25, nil, { crouch = AI.chance(0.4), nxt = { kind = 'escort', follow = function() return tm.rescuer[hi] and tm.rescuer[hi].alive and tm.rescuer[hi] or (hosts[hi] and hosts[hi].state == 1 and hosts[hi]) end, side = AI.rnd(-1, 1) } })
        end
        if route then
            local opts = { sneakRem = (kind == 'rush') and 0 or 900 }
            if kind ~= 'rush' and isRescuer then                -- the rescuer waits for the others to clear the room
                local si, sp = AI.stagePoint(route, AI.rnd(500, 800))
                local wait = { kind = 'wait', x = sp[1], y = sp[2], z = sp[3], face = 0, max = AI.rnd(6, 14), crouch = true, nxt = task, cond = function() return tm.released end, tag = 'stage' }
                AI.setTask(b, AI.routeTask(route, wait, opts))
            else
                AI.setTask(b, AI.routeTask(route, task, opts))
            end
        else
            AI.setTask(b, task)
        end
    end
end

-- ----- every other mode (assassination, ...): hold, hunt, roam
function AI.planElim(tm, team)
    local bots = tm.bots
    if #bots == 0 then return end
    tm.plan = team == 0 and 'hunt' or 'hold'
    local ex, ey, ez = BSP.spawn(1 - team, 1)
    local mx, my, mz = BSP.spawn(team, 1)
    for i, b in ipairs(bots) do
        local hunter = (team == 0 and b.aggr > 0.25) or b.aggr > 0.8
        if hunter then
            local routes = AI.routeFor(b, ex, ey, ez, 3)
            local roam = { kind = 'roam', cx = ex, cy = ey, cz = ez, rmin = 0, rmax = 2200 }
            AI.setTask(b, routes[1] and AI.routeTask(routes[getRandomInt(1, #routes)], roam, {}) or roam)
        else
            local s = AI.pickSpot(mx, my, mz, 300, 1100, {}, 100)
            AI.setTask(b, AI.holdTask(s, AI.rnd(15, 35), { x = mx, y = my, z = mz, rmin = 300, rmax = 1100, used = {}, dur = AI.rnd(15, 35) }))
        end
    end
end

-- ---------- the team brain: runs a few times a second ----------------------------------------------------------------------
function AI.tick(dt)
    if not (isBotAuthority() and BSP) or game.phase ~= PH_LIVE then return end
    AI.clockT = (AI.clockT or 0) - dt
    if AI.clockT > 0 then return end
    AI.clockT = 0.25
    for team = 0, 1 do
        local tm = AI.team[team]
        if tm then
            if game.mode == 'bomb' then (team == 0 and AI.tickBombT or AI.tickBombCT)(tm)
            elseif game.mode == 'hostage' then (team == 0 and AI.tickHostageT or AI.tickHostageCT)(tm) end
        end
    end
end

function AI.stagedCount(tm, tag)
    local n, total = 0, 0
    for _, b in ipairs(tm.bots) do
        if b.alive then
            local t = b.ai.task
            if t and t.tag == tag then
                total = total + 1
                if t.arrived then n = n + 1 tm.firstStaged = tm.firstStaged or clock end
            end
        end
    end
    return n, total
end

function AI.releaseNades(tm, id, tx, ty, tz)                  -- flashes (or smokes) thrown just as the push starts
    for _, b in ipairs(tm.bots) do
        if b.alive and b.inv[id] and AI.chance(0.75) then b.ai.pend = { id = id, x = tx + AI.rnd(-60, 60), y = ty + AI.rnd(-60, 60), z = tz, at = clock + AI.rnd(0.2, 1.4) } end
    end
end

function AI.tickBombT(tm)
    -- the carrier died before planting: the closest living Terrorist takes over
    if not bomb.planted and tm.plant then
        local plantTask = function() return { kind = 'plant', x = tm.plant.x, y = tm.plant.y, z = tm.plant.z, face = AI.rnd(-3, 3) } end
        local holder = ships[bomb.carrier or '']
        if holder and holder.isBot and holder.alive then
            if holder ~= tm.carrier or not (holder.ai.task and holder.ai.task.kind == 'plant') then   -- picked it up: go and plant it
                tm.carrier, tm.pickBot = holder, nil
                local t = holder.ai.task
                if not (t and (t.kind == 'plant' or t.kind == 'route' or t.kind == 'wait')) or holder ~= tm.carrier then AI.setTask(holder, plantTask()) end
            end
        elseif bomb.dropped then
            -- the bomb is on the floor: the closest Terrorist goes and picks it up, then plants it
            if not (tm.pickBot and tm.pickBot.alive) then
                local best, bd = nil, 1e9
                for _, b in ipairs(tm.bots) do
                    if b.alive then
                        local d = AI.d2(b.x, b.y, bomb.dropped.x, bomb.dropped.y)
                        if d < bd then best, bd = b, d end
                    end
                end
                tm.pickBot = best
                if best then AI.setTask(best, { kind = 'goto', x = bomb.dropped.x, y = bomb.dropped.y, z = bomb.dropped.z, arrive = 28, nxt = plantTask() }) end
            end
        end
        -- everybody hurries when the round is running out
        if not tm.hurry and AI.timeLeft() < 30 then
            tm.hurry, tm.released = true, true
            for _, b in ipairs(tm.bots) do
                local t = b.ai.task
                if b.alive and t and (t.kind == 'wait') then AI.finish(b) end
            end
        end
        if not tm.released and tm.plan == 'default' then
            if AI.timeLeft() < CFG.round - tm.execAt then
                tm.released = true
                AI.releaseNades(tm, W_FLASH, tm.plant.x, tm.plant.y, tm.plant.z)
            end
        elseif not tm.released and tm.plan ~= 'rush' then
            local n, total = AI.stagedCount(tm, 'stage')
            local first = tm.firstStaged
            if total > 0 and ((n >= total) or (first and clock - first > 14)) then
                tm.released = true
                if tm.plant then AI.releaseNades(tm, W_FLASH, tm.plant.x, tm.plant.y, tm.plant.z) end
            end
        end
    end
    -- the bomb went down: hold angles on it
    if bomb.planted and not tm.planted then
        tm.planted = true
        local live = AI.botsAlive(0)
        local spots = AI.assign(live, bomb.x, bomb.y, bomb.z, 140, 900, 150)
        for i, b in ipairs(live) do
            local far = b.aggr < 0.35 and AI.chance(0.5)
            local s = spots[i]
            if far then s = AI.pickSpot(bomb.x, bomb.y, bomb.z, 700, 1300, {}, 100) end
            AI.setTask(b, AI.holdTask(s, 9999, nil, { crouch = AI.chance(0.4) }))
            b.ai.inv = nil
        end
    end
end

function AI.tickBombCT(tm)
    -- who is where: rotate when the enemy shows up at one site
    local c = tm.contact
    if not bomb.planted and c and clock - c.t < 5 and c.t ~= tm.lastContact then
        tm.lastContact = c.t
        local best, bd = nil, 1500
        for _, letter in ipairs({ 'A', 'B' }) do
            local gx, gy = BSP.siteGoal(letter)
            local d = AI.d2(gx, gy, c.x, c.y)
            if d < bd then best, bd = letter, d end
        end
        if best then
            local there = 0
            for _, b in ipairs(tm.bots) do if b.alive and tm.region[b] == best then there = there + 1 end end
            local moved = 0
            for _, b in ipairs(tm.bots) do
                if b.alive and tm.region[b] ~= best and not b.ai.vis and moved < 2 and (tm.region[b] == 'M' or AI.chance(b.teamwork * 0.55)) then
                    local gx, gy, gz = BSP.siteGoal(best)
                    local home = { x = gx, y = gy, z = gz, rmin = 200, rmax = 850, used = {}, dur = AI.rnd(15, 40) }
                    local s = AI.pickSpot(gx, gy, gz, 200, 850, {}, 100)
                    local hold = AI.holdTask(s, home.dur, home)
                    local t = b.ai.task
                    if not (t and (t.kind == 'plant' or t.kind == 'defuse')) then
                        local routes = AI.routeFor(b, s.x, s.y, s.z, 1)
                        AI.setTask(b, routes[1] and AI.routeTask(routes[1], hold, {}) or hold)
                        tm.region[b] = best
                        moved = moved + 1
                    end
                end
            end
        end
    end
    -- the bomb is down: gather, then retake together
    if bomb.planted and not bomb.defused then
        if not tm.retake then
            tm.retake = clock
            for _, b in ipairs(tm.bots) do
                if b.alive then
                    local routes = AI.routeFor(b, bomb.x, bomb.y, bomb.z, 2)
                    local r = routes[getRandomInt(1, max(1, #routes))]
                    local after = { kind = 'hold', x = bomb.x, y = bomb.y, z = bomb.z, dur = 9999 }
                    local stage = nil
                    if r then
                        local si, sp = AI.stagePoint(r, AI.rnd(800, 1100))
                        stage = { kind = 'wait', tag = 'retake', x = sp[1], y = sp[2], z = sp[3], face = 0, max = 18, crouch = AI.chance(0.5), cond = function() return tm.released end,
                            nxt = { kind = 'defuse' } }
                        AI.setTask(b, AI.routeTask(r, stage, { sneakRem = 1300 }))
                    else
                        AI.setTask(b, { kind = 'defuse' })
                    end
                    b.ai.inv = nil
                end
            end
        end
        if not tm.released then
            local n, total = AI.stagedCount(tm, 'retake')
            local aliveCT, aliveT = AI.alive(1), AI.alive(0)
            local pressure = AI.bombLeft() < 24
            if total > 0 and (n >= min(total, 3) and (n >= total or clock - (tm.firstStaged or clock) > 4) or pressure or aliveT == 0 or clock - tm.retake > 22) then
                tm.released = true
                local defuser, bd = nil, 1e9
                for _, b in ipairs(tm.bots) do
                    if b.alive then
                        local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
                        if d < bd then defuser, bd = b, d end
                    end
                end
                tm.defuser = defuser
                local covers = {}
                for _, b in ipairs(tm.bots) do if b.alive and b ~= defuser then covers[#covers + 1] = b end end
                local spots = AI.assign(covers, bomb.x, bomb.y, bomb.z, 150, 700, 120)
                for i, b in ipairs(covers) do
                    AI.setTask(b, AI.holdTask(spots[i], 9999, nil, { crouch = false }))
                end
                if defuser then AI.setTask(defuser, { kind = 'defuse' }) end
                AI.releaseNades(tm, W_FLASH, bomb.x, bomb.y, bomb.z)
                for _, b in ipairs(tm.bots) do
                    if b.alive and b.inv[W_SMOKE] and AI.chance(0.5) then b.ai.pend = { id = W_SMOKE, x = bomb.x, y = bomb.y, z = bomb.z, at = clock + AI.rnd(0.3, 1.2) } end
                end
            end
        elseif tm.defuser and not tm.defuser.alive then       -- the defuser died: the next one steps up
            local best, bd = nil, 1e9
            for _, b in ipairs(tm.bots) do
                if b.alive then
                    local d = AI.d2(b.x, b.y, bomb.x, bomb.y)
                    if d < bd then best, bd = b, d end
                end
            end
            tm.defuser = best
            if best then AI.setTask(best, { kind = 'defuse' }) end
        end
    end
end

function AI.tickHostageT(tm)
    -- a hostage was taken: the nearest Terrorists go after it, the rest cover the rescue zone
    for i, h in ipairs(hosts) do
        if h.state == 1 and not tm['taken' .. i] then
            tm['taken' .. i] = clock
            local live = AI.botsAlive(0)
            table.sort(live, function(p, q) return AI.d2(p.x, p.y, h.x, h.y) < AI.d2(q.x, q.y, h.x, h.y) end)
            for k, b in ipairs(live) do
                if k <= 2 then
                    b.ai.inv = { x = h.x, y = h.y, z = h.jumpZ, t = clock, dur = 10 }
                    AI.setTask(b, { kind = 'goto', x = h.x, y = h.y, z = h.jumpZ, arrive = 120, nxt = { kind = 'roam', cx = h.x, cy = h.y, cz = h.jumpZ, rmin = 0, rmax = 1500 } })
                end
            end
        elseif h.state == 1 then
            tm.chase = tm.chase or {}
            local lead = ships[h.leader]
            if lead then                                          -- keep the hunters pointed at where the leader is now
                for _, b in ipairs(tm.bots) do
                    local t = b.alive and b.ai.task
                    if t and t.kind == 'goto' and t.arrive == 120 then t.x, t.y, t.z = lead.x, lead.y, lead.jumpZ end
                end
            end
        elseif h.state == 0 then
            tm['taken' .. i] = nil
        end
    end
end

function AI.tickHostageCT(tm)
    if not tm.released then
        local n, total = AI.stagedCount(tm, 'stage')
        local first = tm.firstStaged
        local escortsDone = true
        for _, b in ipairs(tm.bots) do
            local t = b.alive and b.ai.task
            if t and t.kind == 'hold' and not t.arrived and b ~= (tm.rescuer and tm.rescuer[1]) then escortsDone = false end
        end
        if total > 0 and (n >= total and escortsDone or (first and clock - first > 12)) then tm.released = true
        elseif total == 0 then tm.released = true end
    end
    -- a hostage with nobody on the way: the closest free Counter-Terrorist takes it
    for i, h in ipairs(hosts) do
        if h.state == 0 and not (tm.rescuer and tm.rescuer[i] and tm.rescuer[i].alive) then
            local best, bd = nil, 1e9
            for _, b in ipairs(tm.bots) do
                local t = b.alive and b.ai.task
                if b.alive and not (t and (t.kind == 'lead' or (t.kind == 'hostage'))) then
                    local d = AI.d2(b.x, b.y, h.x, h.y)
                    if d < bd then best, bd = b, d end
                end
            end
            if best then
                tm.rescuer = tm.rescuer or {}
                tm.rescuer[i] = best
                AI.setTask(best, { kind = 'hostage', i = i })
            end
        end
    end
end

-- /bot_info: what is each bot up to
function AI.describe()
    local lines = {}
    for team = 1, 0, -1 do
        local tm = AI.team[team]
        if tm then
            lines[#lines + 1] = (team == 1 and 'CT' or 'T') .. ' plan: ' .. tostring(tm.plan) .. (tm.site and (' site ' .. tm.site) or '')
            for _, b in ipairs(tm.bots) do
                local t = b.ai and b.ai.task
                lines[#lines + 1] = string.format('  %s skill %.2f aggr %.2f %s %s', b.name, b.skill or 0, b.aggr or 0, b.alive and 'alive' or 'dead',
                    t and t.kind or 'idle')
            end
        end
    end
    return lines
end


local function updateBot(b, dt)
    AI.update(b, dt)
end

-- ===== networking ===========================================================================================================
function applyBotSnapshot(sid, rest)
    if sid ~= authoritySid() then return end
    local stopped, records = rest:match('^(%d)|(.*)$')
    if not stopped then return end
    CHEATS.botStop = stopped == '1'
    local present = {}
    for record in string.gmatch(records, '[^;]+') do
        local f = {}
        for value in string.gmatch(record, '[^,]+') do f[#f + 1] = value end
        if #f == 14 and f[1]:match('^csbot%d+$') then
            local team, x, y, ang, hp, alive, weapon, kills, deaths, z, duck, armor, zoom =
                tonumber(f[2]), tonumber(f[3]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7]),
                tonumber(f[8]), tonumber(f[9]), tonumber(f[10]), tonumber(f[11]), tonumber(f[12]), tonumber(f[13]), tonumber(f[14])
            if (team == 0 or team == 1) and x and y and ang and hp and (alive == 0 or alive == 1) and weapons[weapon]
                and kills and deaths and z and (duck == 0 or duck == 1) and armor and (zoom == 0 or zoom == 1 or zoom == 2) then
                local bot = ships[f[1]]
                if bot and not bot.isBot then
                    bot = nil
                elseif not bot then
                    bot = createShip(f[1], botName(f[1], team), false, true, team)
                end
                if bot then
                    present[f[1]] = true
                    local isAlive = alive == 1
                    if bot.x < -400 or (isAlive and not bot.alive) then
                        bot.x, bot.y, bot.px, bot.py, bot.jumpZ = x, y, x, y, z
                    end
                    if bot.alive and not isAlive then markDead(bot, false)
                    elseif isAlive and not bot.alive then bot.deadAt = 0 end
                    bot.team, bot.tx, bot.ty, bot.tAng, bot.targetZ = team, x, y, ang, z
                    if not bot.gotAng then bot.ang, bot.gotAng = ang, true end
                    bot.hp, bot.alive, bot.weapon = hp, isAlive, weapon
                    bot.kills, bot.deaths, bot.duck, bot.armor, bot.zoom = kills, deaths, duck == 1, armor, zoom
                    bot.lastSeen = clock
                end
            end
        end
    end
    for i = #order, 1, -1 do
        local bot = order[i]
        if bot.isBot and not present[bot.sid] then
            if bomb.carrier == bot.sid then bomb.carrier = nil end
            removeShip(bot)
        end
    end
end

local function handleNet(sid, body)
    local kind = string.sub(body, 1, 1)
    local rest = string.sub(body, 3)
    if kind == 'B' then                                   -- the host's bots
        applyBotSnapshot(sid, rest)
        return
    end
    local v = {}
    for part in string.gmatch(rest, '[^|]+') do table.insert(v, part) end
    if kind == 'Q' then                                   -- a shot of one of the host's bots
        local team, wIdx, x, y, ang, seed, pitch, spread, eyeZ, damage = tonumber(v[2]), tonumber(v[3]), tonumber(v[4]),
            tonumber(v[5]), tonumber(v[6]), tonumber(v[7]), tonumber(v[8]), tonumber(v[9]), tonumber(v[10]), tonumber(v[11])
        local bot = ships[v[1]]
        if sid == authoritySid() and bot and bot.isBot and team == bot.team and weapons[wIdx]
            and x and y and ang and seed and pitch and spread and eyeZ then
            playAt(weapons[wIdx].sound, x, y, 2400)
            fireShot(bot.sid, team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damage and damage > 0 and damage or nil)
        end
    elseif kind == 'Y' then                               -- a grenade of one of the host's bots
        local bot = ships[v[1]]
        local id, x, y, z, vx, vy, vz = tonumber(v[2]), tonumber(v[3]), tonumber(v[4]), tonumber(v[5]), tonumber(v[6]),
            tonumber(v[7]), tonumber(v[8])
        if sid == authoritySid() and bot and bot.isBot and id and weapons[id] and weapons[id].kind == 'nade' and vz then
            throwNade(id, bot.sid, bot.team, x, y, z, vx, vy, vz)
        end
    elseif kind == 'X' then                               -- a bot died (the host decided)
        local victim, killerSid, wIdx, headshot = ships[v[1]], v[2], tonumber(v[3]) or 0, v[4] == '1'
        if sid == authoritySid() and victim and victim.isBot then
            if victim.alive then markDead(victim, headshot) end
            feedLine(ships[killerSid], victim, wIdx, headshot)
            if killerSid == meSid and me then
                me.kills = me.kills + 1
                me.money = min(MAX_MONEY, me.money + ((weapons[wIdx] and weapons[wIdx].kind == 'knife') and 1500 or 300))
                if headshot then playCsSound('cstrike/weapons/headshot2') end
                sendState()
            end
        end
    elseif kind == 'S' then
        local team = knownSide(sid) or tonumber(v[7])
        local s = ensureRemote(sid, team)
        s.lastSeen = clock
        local x, y = tonumber(v[1]), tonumber(v[2])
        if not (x and y) then return end
        local z = tonumber(v[10]) or 0
        local alive = v[5] == '1'
        if s.x < -400 or (alive and not s.alive) then s.x, s.y, s.px, s.py, s.jumpZ = x, y, x, y, z end
        if s.alive and not alive then markDead(s, false) end
        if alive and not s.alive then s.deadAt = 0 end
        s.tx, s.ty = x, y
        local a = tonumber(v[3])
        if a then
            if not s.gotAng then s.ang, s.gotAng = a, true end
            s.tAng = a
        end
        s.hp, s.alive, s.weapon = tonumber(v[4]) or s.hp, alive, tonumber(v[6]) or s.weapon
        if team and s.team ~= team then s.team = team tint(s.dot, teamColor(team)) end
        s.kills, s.deaths = tonumber(v[8]) or s.kills, tonumber(v[9]) or s.deaths
        s.targetZ = z
        s.duck = v[11] == '1'
        if v[12] == '1' then s.reloadUntil = clock + 0.2 end
        -- Optional observer fields. Older clients simply omit these trailing values.
        local pitch = tonumber(v[13])
        if pitch then s.targetPitch = max(-1.55, min(1.55, pitch)) end
        local eye = tonumber(v[14])
        if eye then s.targetEye = max(10, min(EYE_STAND, eye))
        else s.targetEye = s.duck and EYE_DUCK or EYE_STAND end
        local zoom = tonumber(v[15])
        if zoom then s.zoom = max(0, min(2, floor(zoom))) end
        s.clip = tonumber(v[16]) or s.clip
        s.reserve = tonumber(v[17]) or s.reserve
        local action, elapsed = v[18], tonumber(v[19])
        local viewData = VIEW_DATA[s.weapon]
        if action and viewData and viewData.clips[action] then
            s.specAnim = { action = action, elapsed = max(0, elapsed or 0), receivedAt = clock, weapon = s.weapon }
        end
    elseif kind == 'T' then                               -- the shooter says he hit someone: if that is us (or a bot we run), apply it
        local victim, wIdx, amount = ships[v[1]], tonumber(v[2]), tonumber(v[3])
        if victim and victim.alive and weapons[wIdx] and amount and amount > 0 and amount <= 600 and ships[sid]
                and ships[sid].team ~= victim.team and game.phase == PH_LIVE
                and (victim.isLocal or (victim.isBot and isBotAuthority())) then
            hurt(victim, amount, weapons[wIdx].armorMod, v[4] or 'chest', sid, wIdx)
        end
    elseif kind == 'F' then
        local s = ensureRemote(sid)
        local wIdx, x, y, ang, seed, pitch, spread, eyeZ, damage = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4]),
            tonumber(v[6]), tonumber(v[7]), tonumber(v[8]), tonumber(v[9]), tonumber(v[10])
        if not (wIdx and weapons[wIdx] and x and y and ang and seed and pitch and spread and eyeZ) then return end
        s.shotAt = clock
        playAt(weapons[wIdx].sound, x, y, 2400)
        fireShot(sid, s.team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damage)
    elseif kind == 'H' then
        local h = hosts[tonumber(v[1]) or 0]
        if h and not ((not RP.replay) and ((not online) or authoritySid() == meSid)) then
            h.tx, h.ty, h.tz, h.ang, h.state = tonumber(v[2]) or h.x, tonumber(v[3]) or h.y, tonumber(v[4]) or h.jumpZ,
                tonumber(v[5]) or h.ang, tonumber(v[6]) or h.state
            h.leader = (v[7] ~= '-' and v[7]) or ''
        end
    elseif kind == 'U' then
        if (not RP.replay) and ((not online) or authoritySid() == meSid) then
            local h = hosts[tonumber(v[1]) or 0]
            if h and ships[sid] and ships[sid].alive and ships[sid].team == 1 then useHostage(h, sid) end
        end
    elseif kind == 'N' then
        local s = ensureRemote(sid)
        local id, x, y, z, vx, vy, vz = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4]), tonumber(v[5]),
            tonumber(v[6]), tonumber(v[7])
        if id and weapons[id] and weapons[id].kind == 'nade' and vz then
            s.shotAt = clock
            throwNade(id, sid, s.team, x, y, z, vx, vy, vz)
        end
    elseif kind == 'K' then
        local victim = ships[sid]
        local killerSid, wIdx, headshot = v[1], tonumber(v[2]) or 1, v[3] == '1'
        if victim then
            if victim.alive then markDead(victim, headshot) else victim.headshot = headshot end
            feedLine(ships[killerSid], victim, wIdx, headshot)
        end
        if killerSid == meSid and me then
            me.kills = me.kills + 1
            me.money = min(MAX_MONEY, me.money + ((weapons[wIdx] and weapons[wIdx].kind == 'knife') and 1500 or 300))
            if headshot then playCsSound('cstrike/weapons/headshot2') end
            sendState()
        end
    elseif kind == 'P' then
        plantBomb(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[4]))
        bomb.plantMs = tonumber(v[3]) or bomb.plantMs
    elseif kind == 'I' then                               -- the bomb as an item
        if v[1] == '1' then
            local who = ships[v[2] or sid]
            if who and (who.sid == sid or sid == authoritySid()) then pickupBomb(who) end
        elseif v[1] == '0' then
            local who = ships[v[5] or sid]
            if who and (who.sid == sid or sid == authoritySid()) and not bomb.planted then
                bomb.carrier = nil
                bomb.dropped = { x = tonumber(v[2]) or who.x, y = tonumber(v[3]) or who.y, z = tonumber(v[4]) or who.jumpZ }
                if me and me.team == 0 then pushFeed('THE BOMB HAS BEEN DROPPED') end
            end
        elseif v[1] == 'C' and sid == authoritySid() and not bomb.planted then      -- the host's view, repeated every 2 s
            local c = v[2]
            bomb.carrier = (c and c ~= '-' and ships[c]) and c or nil
            if tonumber(v[3]) and tonumber(v[4]) and not bomb.carrier then
                bomb.dropped = { x = tonumber(v[3]), y = tonumber(v[4]), z = tonumber(v[5]) or 0 }
            elseif bomb.carrier then bomb.dropped = nil end
        end
    elseif kind == 'O' then                               -- doors: somebody pressed E / the host's snapshot of every door
        if BSP and BSP.doorApply then
            if v[1] == 'S' then
                if sid == authoritySid() then BSP.doorApply(v[2]) end
            elseif v[1] == 'U' then
                BSP.useById(v[2], v[3], ships[v[4] or sid] or ships[sid])
            end
        end
    elseif kind == 'D' then
        defuseBomb()
    elseif kind == 'C' then
        if sid == authoritySid() then
            CHEATS.on = v[1] == '1'
            if not CHEATS.on then CHEATS.noclip, CHEATS.god = false, false end
            pushFeed('The host set sv_cheats ' .. (CHEATS.on and 1 or 0))
        end
    elseif kind == 'G' then
        -- the authority's heartbeat / round change. Only the current authority is trusted.
        if sid == authoritySid() then
            applyG(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[3]) or 0, tonumber(v[4]) or 0, tonumber(v[5]) or 0,
                tonumber(v[6]) or -1, (v[7] ~= '-' and v[7]) or '', v[8] == '1', tonumber(v[9]) or 0, tonumber(v[10]) or 0, tonumber(v[11]) or 0, v[12] == '1',
                tonumber(v[13]) or 0)
            local sentAt = tonumber(v[14])
            if sentAt then                                      -- our clock follows the authority's; the fastest message is the most exact
                local skew = sentAt - CLK.ms
                if not CLK.synced or skew > CLK.skew or skew < CLK.skew - 2000 then CLK.skew, CLK.synced = skew, true end
            end
            game.t0 = tonumber(v[15]) or game.t0
        end
    elseif kind == 'M' then
        if sid == authoritySid() then
            CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney =
                tonumber(v[1]) or CFG.freeze, tonumber(v[2]) or CFG.round, tonumber(v[3]) or 0, tonumber(v[4]) or 0,
                tonumber(v[5]) or 0, tonumber(v[6]) or CFG.startMoney
        end
    end
end

local FUNCTION_STOP, FUNCTION_CONTINUE = _G.Function_Stop, _G.Function_Continue
function onMessageCharPlay(sid, message)
    local first = type(message) == 'table' and (message[1] or message[0]) or nil
    if type(first) ~= 'string' or string.sub(first, 1, #PREFIX) ~= PREFIX then
        return FUNCTION_CONTINUE
    end
    if sid ~= meSid then
        local body = string.sub(first, #PREFIX + 1)
        if RP.rec then RP.tap(sid, body) end
        handleNet(sid, body)
    end
    return FUNCTION_STOP
end

local function loadMap()
    local name = _G.songPath
    if type(name) ~= 'string' or not checkFileExists('maps/' .. name .. '/world.txt') then return end
    local chunk, err = loadstring(getTextFromFile('maps/bsp_world.lua'), 'bsp_world')
    if not chunk then debugPrint(tostring(err)) return end
    BSP = chunk({ PHYS = PHYS, map = name })
    game.mode = BSP and BSP.mode or 'bomb'
end

-- The in-game chat: make it exist (also offline), keep it above the game view, and catch our own /commands.
local COMMANDS = 'help noclip god pos kill restart bot_add bot_kick bot_stop bot_status endround lobby leave sv_cheats sky mouse lightmap exposure bot_difficulty bot_info mp_maxrounds mp_winlimit mp_timelimit mp_roundtime mp_freezetime mp_startmoney money give endmatch'
local function setupChat()
    addHaxeLibrary('ChatBox', 'online.objects')
    addHaxeLibrary('SideUI', 'online.gui.sidebar')
    runHaxeCode([[
        try {
            var c = ChatBox.instance;
            if (c == null) {
                c = new ChatBox(game.camOther, 100);
                game.add(c);
                game.chatBox = c;
            }
            game.remove(c, true);
            game.add(c);
            c.cameras = [game.camOther];
            c.y -= 66;
            var input = c.typeText;
            var original = input.callback;
            input.callback = function(text, action) {
                if (action == 'enter' && text.charAt(0) == '/') {
                    var name = text.substr(1).split(' ')[0].toLowerCase();
                    if (']] .. COMMANDS .. [['.split(' ').indexOf(name) >= 0) {
                        game.variables.set('csCommand', text.substr(1));
                        input.text = '';
                        input.hasFocus = false;
                        c.nextFocused = false;
                        return;
                    }
                }
                original(text, action);
            };
            createCallback('csChatOpen', function() {
                var box = ChatBox.instance;
                return (box != null && box.focused) || (SideUI.instance != null && SideUI.instance.active);
            });
            createCallback('csSay', function(line:String) { ChatBox.addMessage(line, true); });
            game.variables.set('csChatStatus', 'ok');
        } catch (e:Dynamic) {
            game.variables.set('csChatStatus', Std.string(e));
        }
    ]])
    local status = getVar('csChatStatus')
    debugPrint('chat commands: ' .. tostring(status))
end

local function say(line)
    if type(_G.csSay) == 'function' then csSay(line) else pushFeed(line) end
end

local function runCommand(text)
    local words = {}
    for w in string.gmatch(text, '%S+') do table.insert(words, string.lower(w)) end
    local cmd, arg = words[1], words[2]
    local allowed = not online or CHEATS.on
    local function needCheats()
        if not allowed then say('Cheats are off. The host can type /sv_cheats 1') end
        return not allowed
    end
    local function needBotAuthority()
        if online and authoritySid() ~= meSid then say('Only the host can manage bots') return false end
        return true
    end
    if cmd == 'help' then
        say('bots (host): /bot_add [count] [ct|t]  /bot_kick [ct|t|all]  /bot_stop [0|1]  /bot_status  /bot_difficulty 0-3  /bot_info')
        say('/noclip  /god  /kill  /pos  /restart  /sv_cheats 0|1  /money N  /give <weapon>')
        say('match (host): /mp_maxrounds N  /mp_winlimit N  /mp_timelimit MIN  /mp_roundtime SEC  /mp_freezetime SEC  /mp_startmoney N  /endmatch  (0 = no limit)')
        say('graphics: /lightmap 0|1  /exposure TEXTURE_GAIN LIGHTMAP_GAIN (default 1.00 1.75)')
    elseif cmd == 'sky' then
        if BSP then BSP.sky(arg == '1') say('sky polygons ' .. (arg == '1' and 'ON' or 'OFF')) end
    elseif cmd == 'mouse' then                              -- debugging: give the pointer back (arrow keys still turn)
        CHEATS.freeMouse = arg ~= '0' and not CHEATS.freeMouse
        if arg == '1' then CHEATS.freeMouse = true end
        runHaxeCode("game.variables.set('csFree', " .. (CHEATS.freeMouse and 'true' or 'false') .. "); FlxG.mouse.visible = " .. (CHEATS.freeMouse and 'true' or 'false') .. ";")
        say('mouse capture ' .. (CHEATS.freeMouse and 'OFF (pointer free)' or 'ON'))
    elseif cmd == 'lightmap' then                           -- debugging: the lightmap layer of the map (on by default)
        if BSP and BSP.lightmap then BSP.lightmap(arg ~= '0') say('lightmaps ' .. (arg ~= '0' and 'ON' or 'OFF')) end
    elseif cmd == 'exposure' then                          -- independently tune texture and lightmap gains
        local tex, light = tonumber(words[2]), tonumber(words[3])
        if not tex or not light or tex < 0 or tex > 4 or light < 0 or light > 4 then
            say('Usage: /exposure TEXTURE_GAIN LIGHTMAP_GAIN (each 0-4)')
            return
        end
        if BSP and BSP.exposure and BSP.exposure(tex, light) then
            say(string.format('exposure: texture %.2f, lightmap %.2f', tex, light))
        else
            say('This map has no lightmap material')
        end
    elseif cmd == 'pos' then
        say(string.format('position %d %d %d   facing %d', floor(me.x), floor(me.y), floor(me.jumpZ), floor(math.deg(me.ang))))
    elseif cmd == 'kill' then
        if me.alive then die(me, me.sid, 0, false) end
    elseif cmd == 'sv_cheats' then
        if online and authoritySid() ~= meSid then say('Only the host can change sv_cheats') return end
        CHEATS.on = arg == '1'
        if not CHEATS.on then CHEATS.noclip, CHEATS.god = false, false end
        net('C|' .. (CHEATS.on and 1 or 0))
        say('sv_cheats ' .. (CHEATS.on and 1 or 0))
    elseif cmd == 'noclip' then
        if needCheats() then return end
        CHEATS.noclip = not CHEATS.noclip
        say('noclip ' .. (CHEATS.noclip and 'ON (SPACE up, CTRL down, SHIFT slow)' or 'OFF'))
    elseif cmd == 'god' then
        if needCheats() then return end
        CHEATS.god = not CHEATS.god
        say('godmode ' .. (CHEATS.god and 'ON' or 'OFF'))
    elseif cmd == 'restart' then
        if online and authoritySid() ~= meSid then say('Only the host can restart') return end
        game.scoreT, game.scoreCT = 0, 0
        setPhase(PH_FREEZE, game.round + 1)
    elseif cmd == 'mp_maxrounds' or cmd == 'mp_winlimit' or cmd == 'mp_timelimit' or cmd == 'mp_roundtime' or cmd == 'mp_freezetime'
        or cmd == 'mp_startmoney' then
        if online and authoritySid() ~= meSid then say('Only the host can change match rules') return end
        local v = tonumber(arg)
        local key = ({ mp_maxrounds = 'maxRounds', mp_winlimit = 'winLimit', mp_timelimit = 'timeLimit', mp_roundtime = 'round',
            mp_freezetime = 'freeze', mp_startmoney = 'startMoney' })[cmd]
        if not v then say(cmd .. ' = ' .. CFG[key]) return end
        CFG[key] = max(0, floor(v))
        if CFG.round < 10 then CFG.round = 10 end
        say(cmd .. ' set to ' .. CFG[key])
        net(string.format('M|%d|%d|%d|%d|%d|%d', CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney))
    elseif cmd == 'endround' then
        if online and authoritySid() ~= meSid then
            say('Only the host can end the round')
            return
        end
        if game.phase ~= PH_LIVE then
            say('There is no active round to end')
            return
        end
        -- End the current round without awarding either team a point.
        setPhase(PH_FREEZE, game.round + 1)

    elseif cmd == 'lobby' or cmd == 'leave' then
        if not online then
            say('You are not in an online room')
            return
        end
        say('Leaving match...')
        if type(_G.arenaLeave) == 'function' then
            arenaLeave()
        end

    elseif cmd == 'endmatch' then
        if online and authoritySid() ~= meSid then say('Only the host can end the match') return end
        setPhase(PH_MATCH, game.round, game.scoreT > game.scoreCT and 0 or 1, '')
    elseif cmd == 'money' then
        if needCheats() then return end
        me.money = min(MAX_MONEY, tonumber(arg) or MAX_MONEY)
        say('money $' .. floor(me.money))
    elseif cmd == 'give' then
        if needCheats() then return end
        local want
        for id, w in ipairs(weapons) do if not w.hidden and (w.key == arg or string.lower(w.name) == arg) then want = id end end
        if not want then say('weapons: usp glock18 deagle ak47 m4a1 mp5 m3 awp knife hegrenade flashbang smokegrenade') return end
        if giveWeapon(me, want) then deploy(want) say('gave ' .. weapons[want].name) else say('cannot carry more') end
    elseif cmd == 'bot_add' and not BSP.hasNav then
        say('This map has no nav mesh (.nav), so bots cannot walk it. Convert it with its .nav file to use bots.')
    elseif cmd == 'bot_add' then
        if not needBotAuthority() then return end
        local count, teamArg = 1, words[2]
        local requested = tonumber(words[2])
        if requested then count, teamArg = requested, words[3] end
        if count < 1 or count > MAX_BOTS or count % 1 ~= 0 then
            say('Usage: /bot_add [count] [ct|t] (max ' .. MAX_BOTS .. ' bots)')
            return
        end
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'auto' then
            say('Usage: /bot_add [count] [ct|t]')
            return
        end
        local added = min(count, MAX_BOTS - botCount())
        if added < 1 then say('Bot limit reached (' .. MAX_BOTS .. ')') return end
        for _ = 1, added do createBot(team or autoBotTeam()) end
        broadcastBots()
        say('Added ' .. added .. (added == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_kick' then
        if not needBotAuthority() then return end
        local teamArg = words[2]
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'all' then
            say('Usage: /bot_kick [ct|t|all]')
            return
        end
        local removed = kickBots(team)
        broadcastBots()
        say('Removed ' .. removed .. (removed == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_status' then
        local ct, t = 0, 0
        for _, s in ipairs(order) do
            if s.isBot then
                if s.team == 1 then ct = ct + 1 else t = t + 1 end
            end
        end
        say(string.format('Bots: CT %d, T %d (total %d/%d, %s)', ct, t, ct + t, MAX_BOTS,
            CHEATS.botStop and 'stopped' or 'moving'))
    elseif cmd == 'bot_difficulty' then
        if not needBotAuthority() then return end
        local v = tonumber(arg)
        if v and v >= 0 and v <= 3 then
            AI.difficulty = floor(v)
            for _, s in ipairs(order) do if s.isBot then s.skill = nil end end
            say('bot difficulty ' .. AI.difficulty .. ' (0 easy, 1 normal, 2 hard, 3 expert): applies from the next round')
        else say('bot_difficulty is ' .. AI.difficulty .. ': use 0, 1, 2 or 3') end
    elseif cmd == 'bot_info' then
        for _, l in ipairs(AI.describe()) do say(l) end
    elseif cmd == 'bot_stop' then
        if not needBotAuthority() then return end
        if arg == nil then CHEATS.botStop = not CHEATS.botStop
        elseif arg == '0' then CHEATS.botStop = false
        elseif arg == '1' then CHEATS.botStop = true
        else say('Usage: /bot_stop [0|1]') return end
        broadcastBots()
        say('bots ' .. (CHEATS.botStop and 'stopped' or 'moving'))
    end
end

local ENDING = false
-- BEGIN SILENT PLACEHOLDER MUSIC
-- Psych calls onSongStart immediately after PlayState.startSong() creates/starts
-- FlxG.sound.music. Muting this global channel silences a stale menu track when
-- the song's Inst asset is absent; weapon/UI sound effects use separate channels.
function onSongStart()
    runHaxeCode("if (FlxG.sound.music != null) FlxG.sound.music.volume = 0;")
end
-- END SILENT PLACEHOLDER MUSIC

function keepMusicGoing(dt)
    timers.music = (timers.music or 0) + dt
    if timers.music < 1 then return end
    timers.music = 0
    if ENDING then return end
    runHaxeCode("if (FlxG.sound.music != null) { FlxG.sound.music.volume = 0; FlxG.sound.music.looped = true; FlxG.sound.music.onComplete = null; }")
end

local function updateChat()
    if not CHEATS.chatReady then
        CHEATS.chatReady = true                              -- done on the first frame, after our HUD exists
        setupChat()
    end
    local open = type(_G.csChatOpen) == 'function' and csChatOpen() == true
    if CHEATS.typing and not open then runHaxeCode("game.variables.remove('csLX'); game.variables.remove('csWait');") end
    CHEATS.typing = open
    local cmd = getVar('csCommand')
    if type(cmd) == 'string' and cmd ~= '' then
        setVar('csCommand', '')
        runCommand(cmd)
    end
end

function onCreate()
    loadMap()
    if not BSP then return end                              -- not a converted map: onCreatePost says so
    addHaxeLibrary('FlxSpriteUtil', 'flixel.util')
    if inRoom() then
        online = true
        addHaxeLibrary('GameClient', 'online')
        runHaxeCode([[
            createCallback('sendArena', function(payload:String) {
                if (GameClient.isConnected()) {
                    GameClient.send('charPlay', [payload, false]);
                }
            });
            createCallback('arenaName', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? sid : p.name;
            });
            createCallback('arenaSide', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? null : p.bfSide;
            });
            createCallback('arenaHostSid', function() {
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return "";
                var h = GameClient.room.state.host;
                return h == null ? "" : h;
            });
            createCallback('arenaEndRoom', function() {
                GameClient.send("requestEndSong");
            });
            createCallback('arenaIsHost', function() {
                return GameClient.isConnected() && GameClient.isOwner;
            });
            createCallback('arenaAllReady', function() {
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return false;
                var playerCount = 0;
                for (sid => player in GameClient.room.state.players) {
                    playerCount++;
                    if (player == null || !player.hasLoaded) return false;
                }
                return playerCount > 0;
            });
            createCallback('arenaLeave', function() {
                GameClient.leaveRoom();
            });
        ]])
    end
    V.started = not online
    runHaxeCode([[
        createCallback('arenaCircle', function(tag:String, r:Int) {
            var s = game.modchartSprites.get(tag);
            if (s == null) return;
            s.makeGraphic(r * 2, r * 2, 0x00000000, true);
            FlxSpriteUtil.drawCircle(s, r, r, r, 0xFFFFFFFF);
            s.antialiasing = true;
        });
        // Raw relative mouse look: lock the pointer to the window and consume every OS movement event.
        // Unlike polling + warpMouse, this cannot run the cursor out of the window during a fast turn.
        var csLookWindow = FlxG.stage.window;
        var csLookDX:Float = 0;
        var csLookDY:Float = 0;
        var csLookLocked:Bool = false;
        csLookWindow.onMouseMoveRelative.add(function(dx:Float, dy:Float) {
            if (game.variables.get('csFree') != true) {
                csLookDX += dx;
                csLookDY += dy;
            }
        });
        createCallback('csLookX', function() {
            var free:Bool = game.variables.get('csFree') == true;
            try {
                if (free) {
                    if (csLookLocked) csLookWindow.mouseLock = false;
                    csLookLocked = false;
                    FlxG.mouse.visible = true;
                    csLookDX = 0;
                    csLookDY = 0;
                    return 0.0;
                }
                FlxG.mouse.visible = false;
                if (!csLookLocked) {
                    csLookDX = 0;
                    csLookDY = 0;
                    csLookWindow.mouseLock = true;
                    csLookLocked = true;
                }
                var dx:Float = csLookDX;
                var dy:Float = csLookDY;
                csLookDX = 0;
                csLookDY = 0;
                game.variables.set('csLY', dy);
                return dx;
            } catch (e:Dynamic) {
                // Keep the failure visible to the caller rather than silently pretending look input works.
                game.variables.set('csMouseLockError', Std.string(e));
                game.variables.set('csLY', 0);
                return 0.0;
            }
        });
        createCallback('csLookY', function() {
            var v = game.variables.get('csLY');
            return v == null ? 0 : v;
        });
        createCallback('csMouseBack', function() {
            try { csLookWindow.mouseLock = false; } catch (e:Dynamic) {}
            csLookLocked = false;
            csLookDX = 0;
            csLookDY = 0;
            FlxG.mouse.visible = true;
        });
        // mouse wheel ticks since the last frame (up is positive)
        createCallback('csWheel', function() { return FlxG.mouse.wheel; });
        // positional sound: pan is -1 (left) .. 1 (right). The CS sounds are mono, so the engine can pan them.
        createCallback('csSound', function(path:String, vol:Float, pan:Float) {
            try {
                var snd = FlxG.sound.play(Paths.sound(path), vol);
                if (snd != null) snd.pan = pan;
            } catch (e:Dynamic) {}
        });
    ]])
    setProperty('skipCountdown', true)
end

-- ===== setup (after the engine objects exist) ===================================================================================
function onCreatePost()
    if not BSP then
        debugPrint('Counter-Strike: no converted map for the song "' .. tostring(_G.songPath) .. '" (maps/<song>/world.txt is missing)')
        makeLuaText('csNoMap', 'There is no converted map for this song.\nmaps/' .. tostring(_G.songPath) .. '/world.txt is missing.', 1000, 140, 300)
        setTextSize('csNoMap', 32)
        addLuaText('csNoMap')
        return
    end
    -- hide everything FNF; the game is drawn by the 3D view of maps/bsp_world.lua
    setProperty('camHUD.visible', false)
    setProperty('camGame.visible', false)
    setProperty('boyfriend.visible', false)
    setProperty('dad.visible', false)
    setProperty('gf.visible', false)
    runHaxeCode('game.camGame.target = null; game.camGame.followLerp = 0; FlxG.mouse.visible = false;')
    setProperty('camZooming', false)
    RP.init()                                               -- watching a replay, or recording this match?
    meSid = RP.replay and 'viewer' or (online and getPlayerSelfSID() or 'me')

    -- the 3D view (maps/bsp_world.lua)
    local ok, err, info = pcall(BSP.createView)
    V.shader = ok and err == ''
    V.viewError = not V.shader and tostring(err) or nil
    V.viewInfo = info
    makeLuaSprite('csShade', '', 0, 0)
    makeGraphic('csShade', VIEW_W, VIEW_H, 'FFFFFF')
    setObjectCamera('csShade', 'other')
    setProperty('csShade.alpha', 0)
    addLuaSprite('csShade', true)
    makeLuaSprite('csScope', 'cstrike/generated/fx/scope', 0, 0)
    setObjectCamera('csScope', 'other')
    setProperty('csScope.visible', false)
    addLuaSprite('csScope', true)
    createMuzzleFlash()

    for i = 1, MAX_TRACERS do tracers[i] = { active = false, x = 0, y = 0, z = 0, endX = 0, endY = 0, endZ = 0, life = 0 } end

    -- crosshair (CS green), drawn under the HUD
    for i = 1, 4 do mkRect('csX' .. i, -20, -20, 2, 2, '32FA32', 0.9) end

    -- radar (top left): a circle that scrolls and turns with you; a fixed picture when the big radar or its shader is missing
    MMS = BSP.radarScale
    V.radarD = 210                                      -- diameter on screen, pixels
    V.radarStill, V.radarMove = 850, 1500               -- map units from the middle to the rim standing still / running
    if BSP.radarHi and initLuaShader and initLuaShader('radar') then
        makeLuaSprite('csRadar', '', MM_X, MM_Y)
        makeGraphic('csRadar', V.radarD, V.radarD, 'FFFFFF')
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
        setSpriteShader('csRadar', 'radar')
        setShaderSampler2D('csRadar', 'radarTex', BSP.radarHi)
        setShaderFloatArray('csRadar', 'uA', { 0.5, 0.5, 0.1, 0.1 })
        setShaderFloatArray('csRadar', 'uB', { 1, 0, 0, 0 })
        V.radar = { zoom = 0, t = nil }
        mkCircle('csMMme', 5)                           -- you, in the middle
        tint('csMMme', 'FFFFFF')
        setProperty('csMMme.x', MM_X + V.radarD / 2 - 5)
        setProperty('csMMme.y', MM_Y + V.radarD / 2 - 5)
    else
        makeLuaSprite('csRadar', BSP.radarImage, MM_X, MM_Y)
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
    end
    for _, name in ipairs(BSP.mode == 'bomb' and { 'A', 'B' } or {}) do
        local sx, sy = BSP.siteGoal(name)
        mkText('csMMT' .. name, name, MM_X + sx * MMS - 10, MM_Y + sy * MMS - 8, 20, 14, 'FFD060', 'center')
    end

    -- players
    local humans = online and sortedSids() or {}
    local others = online and (#humans - 1) or 0
    local spawnDefaultBots = (not RP.replay) and ((not online) or (others <= 0 and isBotAuthority()))
    local myTeam = 1
    if online then
        myTeam = sideTeam(meSid)
    else
        runHaxeCode("game.variables.set('csBF', PlayState.playsAsBF());")
        if getVar('csBF') == false then myTeam = 0 end
    end
    me = createShip(meSid, online and shipName(meSid) or 'YOU', true, false, myTeam)
    resetLocalAmmo()
    giveKit(me)
    me.x, me.y, me.jumpZ, me.ang = BSP.spawn(myTeam, 1)    -- look around the map while waiting for the round
    me.alive = true
    V.nextAttack = weapons[me.weapon].deploy
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon, sound = 1 }
    V.blindUntil, V.blindTotal = 0, 1
    if RP.replay then
        RP.begin()
    elseif spawnDefaultBots and BSP.hasNav then
        for team = 0, 1 do
            local have = (team == myTeam) and 1 or 0
            for _ = 1, BOTS_PER_TEAM - have do createBot(team) end
        end
    end

    -- HUD
    mkText('csScore', '', 0, 10, VIEW_W, 22, 'FFFFFF', 'center')
    mkText('csTimer', '', 0, VIEW_H - 62, VIEW_W, 34, HUD_COLOR, 'center')
    mkText('csBanner', '', 0, 200, VIEW_W, 32, 'FFFFFF', 'center')
    mkText('csPlayers', '', 340, 130, 600, 20, 'FFFFFF', 'left')
    mkText('csFeed', '', VIEW_W - 520, 16, 500, 17, 'FFFFFF', 'right')
    mkText('csMy', '', 28, VIEW_H - 62, 520, 34, HUD_COLOR, 'left')
    mkText('csAmmo', '', VIEW_W - 428, VIEW_H - 62, 400, 34, HUD_COLOR, 'right')
    mkText('csMoney', '', VIEW_W - 428, VIEW_H - 100, 400, 30, 'FFD060', 'right')
    mkRect('csSpecBG', VIEW_W / 2 - 230, VIEW_H - 150, 460, 78, '050A14', 0.78)
    mkText('csSpecName', '', VIEW_W / 2 - 210, VIEW_H - 143, 420, 18, 'FFFFFF', 'left')
    mkText('csSpecInfo', '', VIEW_W / 2 - 210, VIEW_H - 116, 420, 18, 'FFD060', 'left')
    mkText('csSpecHelp', '', VIEW_W / 2 - 210, VIEW_H - 90, 420, 14, 'DDDDDD', 'center')
    setProperty('csSpecBG.visible', false)
    mkRect('csWhite', 0, 0, VIEW_W, VIEW_H, 'FFFFFF', 0)
    setProperty('csWhite.visible', false)
    -- the buy menu, in the style of the CS 1.6 text menu: a translucent panel on the left, orange entries, grey when unaffordable
    mkRect('csBuyBG', BUY.x, BUY.y, BUY.w, BUY.bgH, '000000', 0.55)
    mkText('csBuyT', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFFFFF', 'left')
    mkText('csBuyM', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFD060', 'right')
    for i = 1, BUY.rows do
        mkText('csBuyL' .. i, '', BUY.x + 14, BUY.y + 42 + (i - 1) * BUY.rowH, BUY.w - 120, 18, BUY.on, 'left')
        mkText('csBuyP' .. i, '', BUY.x + BUY.w - 114, BUY.y + 42 + (i - 1) * BUY.rowH, 100, 18, BUY.on, 'right')
    end
    mkText('csBuyNote', '', 0, VIEW_H / 2 + 90, VIEW_W, 20, 'FF5A5A', 'center')
    mkText('csBuyZone', '', 28, VIEW_H - 100, 300, 16, '40E040', 'left')
    setProperty('csBuyBG.visible', false)
    mkText('csTarget', '', 0, VIEW_H / 2 + 60, VIEW_W, 16, 'FFFFFF', 'center')
    mkText('csHint', RP.hintText or 'WASD move  SPACE jump  CTRL crouch  SHIFT walk  B buy  R reload  E plant/defuse/use  1-4 or wheel: weapons  Q last  RMB scope/stab/fire-mode  Z scores  TAB chat',
        0, VIEW_H - 20, VIEW_W, 13, 'DDDDDD', 'center')
    mkRect('csBarBG', VIEW_W / 2 - 150, 520, 300, 14, '000000', 0.6)
    mkRect('csBar', VIEW_W / 2 - 150, 520, 1, 14, 'FFA000', 1)
    mkText('csBarT', '', 0, 496, VIEW_W, 18, 'FFFFFF', 'center')
    setProperty('csBarBG.visible', false)
    setProperty('csBar.visible', false)

    if not V.shader then
        setText('csBanner', '3D VIEW FAILED TO START - please send this message:\n' .. tostring(V.viewError))
    elseif online and others > 0 then
        setText('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(BF side = Counter-Terrorists, Opponent side = Terrorists)')
    end
    sendState()
    broadcastBots()
end

-- CS_SOURCE_SPECTATOR_HOTFIX
-- ===== frame ================================================================================================================
local function livingTeammates()
    local list = {}
    for _, s in ipairs(order) do
        if s ~= me and (RP.replay or s.team == me.team) and s.alive and s.x > -400 then list[#list + 1] = s end
    end
    return list
end

local function cycleSpectator(direction)
    local list = livingTeammates()
    if #list == 0 then return end
    local current = 0
    for i, s in ipairs(list) do
        if s.sid == V.specSid then current = i break end
    end
    if current == 0 and direction < 0 then current = 1 end
    local nextIndex = ((current - 1 + direction) % #list) + 1
    V.specSid = list[nextIndex].sid
    V.specTarget = list[nextIndex]
end

local function camTarget()
    if me.alive or clock - me.deadAt < 2.0 then
        V.specTarget = nil
        return me
    end
    if RP.replay then                                       -- stay on the chosen player for a moment after he dies
        local want = ships[V.specSid or '']
        if want and want.x > -400 and (want.alive or clock - (want.deadAt or -99) < 3) then
            V.specTarget = want
            return want
        end
    end
    local list = livingTeammates()
    if #list == 0 and RP.replay then
        local any = ships[V.specSid or ''] or ships[RP.focus or '']
        if any then V.specTarget = any return any end
    end
    if #list == 0 then
        V.specSid, V.specTarget = nil, nil
        return me
    end
    local target
    for _, s in ipairs(list) do
        if s.sid == V.specSid then target = s break end
    end
    if not target then
        target = list[1]
        V.specSid = target.sid
    end
    V.specTarget = target
    return target
end

function camTargetAng() return camTarget().ang end

local function down(key) return not CHEATS.typing and keyboardPressed(key) and true or false end
local function tapped(key) return not CHEATS.typing and keyboardJustPressed(key) and true or false end
local function clicked(button) return not CHEATS.typing and mouseClicked(button) and true or false end
local function mouseHeld(button) return not CHEATS.typing and mousePressed(button) and true or false end

function cycleSlot(slot)                       -- keys 1-4: the next weapon in that slot
    local list = {}
    for id, w in ipairs(weapons) do if w.slot == slot and ownsWeapon(me, id) then list[#list + 1] = id end end
    if #list == 0 then return end
    local cur
    for i, id in ipairs(list) do if id == me.weapon then cur = i end end
    local pick = list[cur and (cur % #list + 1) or 1]
    if pick ~= me.weapon then deploy(pick) end
end

function cycleWheel(dir)                        -- mouse wheel: through everything you carry, in slot order
    local list = ownedList(me)
    if #list < 2 then return end
    local cur = 1
    for i, id in ipairs(list) do if id == me.weapon then cur = i end end
    deploy(list[((cur - 1 + dir) % #list) + 1])
end

-- the buy menu: n picks entry n of the open page (keys 1-9 and mouse clicks both end up here)
local function buyPress(n)
    if V.buy == 0 then
        if BUY_TREE[n] then V.buy, V.buyMsg = n, '' end
        return
    end
    local item = buyOptions(me, V.buy)[n]
    if not item then return end
    local ok, why = buyItem(me, item.id)
    if ok then
        V.buyMsg = 'Bought ' .. item.name
        playCsSound('cstrike/weapons/clipin1')
        if type(item.id) == 'number' and weapons[item.id].kind ~= 'nade' then deploy(item.id) end
    else
        V.buyMsg = why
    end
end

-- which menu row (1-based) the mouse is over, or nil. Rows are laid out in the HUD pass below (BUY.rowH apart).
local function buyRowAt()
    local mx, my = getMouseX('other'), getMouseY('other')
    if type(mx) ~= 'number' or type(my) ~= 'number' then return nil end
    if mx < BUY.x or mx > BUY.x + BUY.w then return nil end
    local row = floor((my - (BUY.y + 42)) / BUY.rowH) + 1
    if row < 1 or row > BUY.rows then return nil end
    return row
end

local function updateMe(dt, live, frozen)
    local lx, ly = 0, 0
    if V.lookOK and not CHEATS.typing and not CHEATS.freeMouse and type(_G.csLookX) == 'function' then
        local ok, dx = pcall(csLookX)
        if ok and type(dx) == 'number' then lx, ly = dx, (csLookY() or 0) else V.lookOK = false end
    end
    if not me.alive or game.phase == PH_MATCH then
        plantProg, defuseProg = 0, 0
        if not me.alive and game.phase ~= PH_MATCH and clock - me.deadAt >= 2.0 then
            if clicked('left') then
                cycleSpectator(1)
            elseif clicked('right') then
                cycleSpectator(-1)
            else
                local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
                if wheel ~= 0 then cycleSpectator(wheel > 0 and -1 or 1) end
            end
        end
        return
    end
    local sens = 0.0022 * (V.zoom > 0 and ZOOM[V.zoom] * 1.2 or 1)
    me.ang = me.ang + lx * sens + ((down('RIGHT') and 1 or 0) - (down('LEFT') and 1 or 0)) * 2.4 * dt
    me.ang = ((me.ang + PI) % (2 * PI)) - PI
    V.pitch = max(-1.55, min(1.55, V.pitch - ly * sens))

    -- buy menu (B): number keys belong to it while it is open; the mouse pointer is handed back while it is
    local menuWasOpen = V.buy ~= nil                         -- clicks that used the menu must not also shoot or scope
    local escapeTapped = menuWasOpen and tapped('ESCAPE')
    if escapeTapped then V.suppressPauseUntil = clock + 0.35 end
    local wantFree = V.buy ~= nil
    if wantFree ~= V.buyFree then
        V.buyFree = wantFree
        if wantFree then
            runHaxeCode("game.variables.set('csFree', true); FlxG.mouse.visible = true;")
        elseif not CHEATS.freeMouse then
            runHaxeCode("game.variables.set('csFree', false); game.variables.remove('csLX'); game.variables.remove('csWait');")
        end
    end
    local inTime = (game.phase == PH_FREEZE) or (game.phase == PH_LIVE and nowMs() < game.phaseMs + CFG.buyTime * 1000)
    local inZone = me.alive and BSP.inBuyZone(me.x, me.y, me.jumpZ, me.team)
    local canBuyNow = inTime and inZone
    V.inBuyZone, V.canBuy = inZone, canBuyNow
    if tapped('B') then
        if V.buy ~= nil then V.buy = nil
        elseif canBuyNow then V.buy, V.buyMsg = 0, ''
        elseif me.alive then
            V.buyNote = inTime and 'You are not in a buy zone.' or 'The buy time has expired.'
            V.buyNoteUntil = clock + 2
        end
    end
    if V.buy ~= nil and not canBuyNow then V.buy = nil end
    if V.buy ~= nil then
        for n, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' }) do
            if tapped(key) then buyPress(n) end
        end
        -- Esc leaves the menu; Backspace (or the right mouse button) goes up one page. (0 is FNF's mute key, so it is not used.)
        if escapeTapped or tapped('ESCAPE') then
            V.suppressPauseUntil = clock + 0.35
            V.buy = nil
        elseif tapped('BACKSPACE') or clicked('right') then V.buy = (V.buy ~= 0) and 0 or nil end
        if V.buy ~= nil and clicked('left') then
            local row = buyRowAt()
            if row then
                local count = (V.buy == 0) and #BUY_TREE or #buyOptions(me, V.buy)
                if row <= count then buyPress(row)
                elseif row == count + 2 then V.buy = (V.buy ~= 0) and 0 or nil end          -- the Back / Exit row
            end
        end
    else
        for i, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR' }) do
            if tapped(key) then cycleSlot(i) end
        end
        local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
        if wheel ~= 0 then cycleWheel(wheel > 0 and -1 or 1) end
    end
    if tapped('Q') and V.lastWeapon ~= me.weapon and ownsWeapon(me, V.lastWeapon) then deploy(V.lastWeapon) end
    if tapped('R') then beginReload() end

    local w, a = weapons[me.weapon], ammo[me.weapon]
    updateBurstFire()
    if w.scope and not menuWasOpen and clicked('right') and not isReloading() and clock >= V.nextAttack - w.cycle + 0.3 then
        V.zoom = (V.zoom + 1) % 3
        V.resumeZoom = 0
        playCsSound('cstrike/weapons/zoom')
    elseif w.burst and not menuWasOpen and clicked('right') and not isReloading() and clock >= V.nextAttack then
        a.burstMode = not a.burstMode
        a.burstLeft = 0
        playCsSound('cstrike/weapons/clipin1')
    end
    if V.resumeZoom > 0 and clock >= V.nextAttack then V.zoom, V.resumeZoom = V.resumeZoom, 0 end

    -- Stance input. On BSP maps, BSP.move may reject standing when the full
    -- player hull would overlap a ceiling or other low obstacle.
    me.duck = down('CONTROL')
    me.walking = down('SHIFT')

    local site = siteAt(me)
    if game.mode == 'hostage' and me.team == 1 and me.alive and game.phase == PH_LIVE and tapped('E') then
        local h = nearestHostage(me.x, me.y, me.jumpZ, 110)
        if h then
            if (not online) or authoritySid() == meSid then useHostage(h, me.sid) else net('U|' .. h.id) end
            playCsSound('cstrike/weapons/clipin1')
        end
    end
    if me.alive and BSP.use and tapped('E') and not (game.mode == 'hostage' and me.team == 1 and nearestHostage(me.x, me.y, me.jumpZ, 110)) then
        local kind, id = BSP.use(me.x, me.y, me.jumpZ + (me.duck and EYE_DUCK or EYE_STAND), me.ang, me)      -- doors, buttons
        if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. me.sid) end
    end
    local holding = down('E')
    local hasBomb = bomb.carrier == me.sid
    if live and me.alive and bomb.carrier == me.sid and tapped('G') then
        dropBomb(me)
        net(string.format('I|0|%d|%d|%d|%s', floor(me.x), floor(me.y), floor(me.jumpZ), me.sid))
    end
    local planting = live and me.onGround and me.team == 0 and not bomb.planted and site ~= nil and holding and hasBomb
    local defusing = live and me.onGround and me.team == 1 and bomb.planted and not bomb.defused and holding and
        ((me.x - bomb.x) ^ 2 + (me.y - bomb.y) ^ 2) < 64 ^ 2 and abs(me.jumpZ - bomb.z) < 64

    local jump = live and (me.onGround or me.ladder) and not holding and tapped('SPACE') and not CHEATS.noclip
    if jump then
        playCsSound('cstrike/player/pl_jump' .. getRandomInt(1, 2))
    end

    local fw = (down('W') and 1 or 0) - (down('S') and 1 or 0)
    local st = (down('D') and 1 or 0) - (down('A') and 1 or 0)
    local len = sqrt(fw * fw + st * st)
    local maxSpeed = (w.scope and V.zoom > 0) and (w.scopedSpeed or 150) or w.speed
    -- BSP.move applies the stance speed after the collision-approved hull check.
    local wx, wy = 0, 0
    if len > 0 then
        local ca, sa = cos(me.ang), sin(me.ang)
        wx, wy = (ca * fw - sa * st) / len, (sa * fw + ca * st) / len
    end
    if CHEATS.noclip then                                   -- fly where you look, through everything
        local v = (me.walking and 200 or 700) * dt
        local cp, sp = cos(V.pitch), sin(V.pitch)
        local ca, sa = cos(me.ang), sin(me.ang)
        me.x, me.y = me.x + (ca * cp * fw - sa * st) * v, me.y + (sa * cp * fw + ca * st) * v
        me.jumpZ = me.jumpZ + (sp * fw + (down('SPACE') and 1 or 0) - (me.duck and 1 or 0)) * v
        me.vx, me.vy, me.jumpVZ, me.onGround, me.duck, me.hullDuck = 0, 0, 0, false, false, false
    else
        local still = frozen or planting or defusing
        if still then me.vx, me.vy = 0, 0 end
        me.ladderIn = { fw = still and 0 or fw, st = st, pitch = V.pitch, yaw = me.ang }
        BSP.move(me, dt, wx, wy, (len > 0 and not still) and maxSpeed or 0, me.duck, jump, PHYS.duckScale, me.walking, PHYS.walkScale)
    end

    -- Keep eye height in sync with the collision solver's accepted stance.
    -- If a ceiling blocks standing, BSP.move leaves me.duck true and the view
    -- stays at duck height instead of clipping upward through the obstacle.
    local wantEye = me.duck and EYE_DUCK or EYE_STAND
    me.eye = me.eye + max(-140 * dt, min(140 * dt, wantEye - me.eye))

    -- trigger
    local click = clicked('left')
    local held = mouseHeld('left') or down('J')
    if w.kind == 'nade' then
        if not planting and not defusing and V.buy == nil and not menuWasOpen then nadeInput(click, held) end
    elseif live and not planting and not defusing and V.buy == nil and not menuWasOpen then
        if w.kind == 'knife' then
            if click or held then meleeAttack(false) elseif clicked('right') then meleeAttack(true) end
        elseif click or (w.auto and held) then
            primaryAttack()
        end
    end
    if not held and not click then                          -- releasing the trigger lets the recoil pattern reset
        if V.trigger then a.decayAt = clock + 0.4 end
        if w.sp ~= 'rifle' then a.shots = 0
        elseif a.shots > 0 and clock > a.decayAt then a.shots, a.decayAt = a.shots - 1, clock + 0.0225 end
    end
    V.trigger = held

    -- bomb progress
    if planting and len == 0 then
        plantProg = plantProg + dt
        if plantProg >= PLANT_TIME then
            plantBomb(me.x, me.y, me.jumpZ)
            net(string.format('P|%d|%d|%d|%d', floor(me.x), floor(me.y), floor(nowMs()), floor(me.jumpZ)))
            plantProg = 0
        end
    else
        plantProg = 0
    end
    if defusing then
        if defuseProg == 0 then playCsSound('cstrike/weapons/c4_disarm') end
        defuseProg = defuseProg + dt
        aiNoise(bomb.x, bomb.y, bomb.z, 700, 1, 'defuse')
        if defuseProg >= DEFUSE_TIME then
            defuseBomb()
            net('D|1')
            defuseProg = 0
        end
    else
        defuseProg = 0
    end
end

local function updateWorld(dt)
    updateBombItem()
    local botHost = isBotAuthority()
    if BSP and BSP.doorTick then                                -- doors, buttons, triggers; we move the bodies we simulate ourselves
        BSP.doorTick(dt, order, function(s) return s == me or (s.isBot and botHost) end)
    end
    if botHost and BSP and not CHEATS.botStop then AI.tick(dt) end
    local k = min(1, dt * 24)                                   -- how fast other players' bodies catch up with their last packet
    for _, s in ipairs(order) do
        if s.isBot then
            if botHost then
                if not CHEATS.botStop then
                    s.wx, s.wy, s.wspeed, s.wjump, s.wduck, s.ladderWant = 0, 0, 0, false, false, 0
                    updateBot(s, dt)
                    if BSP and s.alive then BSP.move(s, dt, s.wx, s.wy, s.wspeed, s.wduck, s.wjump) end
                end
            else                                                  -- watching the host's bot: glide to its last snapshot
                s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
                s.ang = s.ang + angDiff(s.ang, s.tAng) * k
                s.jumpZ = s.jumpZ + (s.targetZ - s.jumpZ) * k
                s.onGround = s.jumpZ < 2
                if BSP then s.onGround = s.alive and s.jumpZ - BSP.floorUnder(s.x, s.y, s.jumpZ) < 4 end
            end
        end
    end
    for _, s in ipairs(order) do
        if not s.isLocal and not s.isBot then              -- remote players glide to the last position we heard of
            s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
            s.ang = s.ang + angDiff(s.ang, s.tAng) * k
            s.jumpZ = s.jumpZ + (s.targetZ - s.jumpZ) * k
            s.pitch = (s.pitch or 0) + ((s.targetPitch or 0) - (s.pitch or 0)) * k
            s.eye = (s.eye or EYE_STAND) + ((s.targetEye or EYE_STAND) - (s.eye or EYE_STAND)) * k
            s.onGround = s.jumpZ < 2
            if BSP then s.onGround = s.alive and s.jumpZ - BSP.floorUnder(s.x, s.y, s.jumpZ) < 4 end
        end
        -- gait: from the movement we actually see
        if s.px < -400 then s.px, s.py = s.x, s.y end
        local dx, dy = s.x - s.px, s.y - s.py
        local d = sqrt(dx * dx + dy * dy)
        s.px, s.py = s.x, s.y
        if d < 100 then
            s.speed = s.speed + (d / max(dt, 0.001) - s.speed) * min(1, dt * 12)
            if d > 0.3 then s.moveYaw = atan2(dy, dx) end
            s.cycle = s.cycle + d
        end
        -- footsteps: only running makes noise, like CS
        if s.alive and s.onGround and s.speed > 150 then
            s.stepDistance = s.stepDistance + d
            if s.stepDistance >= 90 then
                s.stepDistance = s.stepDistance - 90
                playAt('cstrike/player/pl_step' .. getRandomInt(1, 4), s.x, s.y, 1100)
                aiNoise(s.x, s.y, s.jumpZ, 950, s.team, 'step')
            end
        end
    end
    for _, b in ipairs(tracers) do
        if b.active then
            b.life = b.life - dt
            if b.life <= 0 then b.active = false end
        end
    end
end

local function updateSpotting(dt)
    timers.spot = timers.spot + dt
    if timers.spot < 0.1 then return end
    timers.spot = 0
    for _, e in ipairs(order) do
        if e.team ~= me.team and e.alive then
            for _, f in ipairs(order) do
                if f.team == me.team and f.alive and f.x > -400 and e.x > -400 then
                    local dx, dy = e.x - f.x, e.y - f.y
                    if dx * dx + dy * dy < 2400 ^ 2 and sees(f, e) then
                        e.spotUntil = clock + 0.35
                        break
                    end
                end
            end
        end
    end
end

-- In-between poses (dev-tools/bake_blends.py): the 3D models only have 6-8 keyframes per stride, so the baker appends blended poses
-- after the keyframes and we pick the nearest one for the exact phase of the cycle. The layout must match that script:
--   index = base + (poses of the chains before) + pair * (steps - 1) + (step - 1)
BL = {}                                                -- a global on purpose: the script is at Lua's limit of 200 locals
function BL.chains(base, list)                 -- list of { first, count, steps, wraps }
    local chains, at = {}, base
    for i, c in ipairs(list) do
        local pairs_ = c[4] and c[2] or c[2] - 1
        chains[i] = { first = c[1], count = c[2], steps = c[3], wrap = c[4], at = at }
        at = at + pairs_ * (c[3] - 1)
    end
    return chains
end
do                                                       -- (no table.unpack: Psych Engine runs LuaJIT / Lua 5.1)
    local ch = BL.chains(66, { { 4, 8, 4, true }, { 12, 6, 6, true }, { 18, 6, 6, true }, { 52, 5, 4, false }, { 57, 5, 4, false } })
    BL.run, BL.duck, BL.walk, BL.die, BL.diehs = ch[1], ch[2], ch[3], ch[4], ch[5]
end
BL.host = BL.chains(18, { { 0, 6, 4, true }, { 6, 4, 4, true }, { 10, 8, 4, true } })

-- chain position f (in keyframes, any real number) -> pose to show, plus the two keyframes it sits between and how far (0-1)
function BL.pose(c, f)
    local fl = floor(f)
    local frac = f - fl
    local i
    if c.wrap then i = fl % c.count else i = max(0, min(c.count - 1, fl)) if fl >= c.count - 1 then frac = 0 end end
    local step = floor(frac * c.steps + 0.5)
    if step >= c.steps then
        step = 0
        if c.wrap then i = (i + 1) % c.count else i = min(c.count - 1, i + 1) end
    end
    local a = c.first + i
    if step == 0 then return a, a, a, 0 end
    local b = c.wrap and c.first + (i + 1) % c.count or a + 1
    return c.at + i * (c.steps - 1) + (step - 1), a, b, step / c.steps
end

-- pose numbers, in the order dev-tools/bake_assets.py lays out the player atlas.  blend: use the in-between poses (3D models only)
local function posesFor(s, blend)
    if not s.alive then
        local g = min(4, (clock - s.deadAt) * 7)
        if blend then
            local pose = BL.pose(s.headshot and BL.diehs or BL.die, g)
            return -1, pose, s.ang, 0
        end
        return -1, 52 + (s.headshot and 5 or 0) + floor(g), s.ang, 0
    end
    local legs, legYaw, dz = 0, s.ang, nil
    if not s.onGround then
        legs = 2 + ((s.jumpVZ or 0) < 0 and 1 or 0)
    elseif s.speed > 20 then
        local turn = angDiff(s.ang, s.moveYaw)
        local reverse = abs(turn) > 1.92                    -- backpedalling: face forward, play the cycle backwards
        if reverse then turn = angDiff(s.ang, s.moveYaw + PI) end
        legYaw = s.ang + max(-1.2, min(1.2, turn))
        local first, count, stride = 4, 8, 150
        if s.duck then first, count, stride = 12, 6, 85
        elseif s.speed < 150 then first, count, stride = 18, 6, 135 end
        local f = floor(s.cycle / stride * count) % count
        if reverse then f = count - 1 - f end
        legs = first + f
        if blend then
            local g = s.cycle / stride * count
            if reverse then g = count - 1 - g end
            local ch = s.duck and BL.duck or (s.speed < 150 and BL.walk or BL.run)
            local a, b, t
            legs, a, b, t = BL.pose(ch, g)
            local dzs = LEG_DZ[s.team]
            dz = dzs[a + 1] + (dzs[b + 1] - dzs[a + 1]) * t
        end
    elseif s.duck then
        legs = 1
    end
    local torso
    local w = (weapons[s.weapon] or weapons[1]).cls
    local since = clock - s.shotAt
    if w >= 4 then                                          -- knife and grenades: one aim pose and one "swing / throw" pose
        torso = 62 + (w - 4) * 2 + (since < 0.35 and 1 or 0)
    elseif s.duck then
        torso = 44 + w * 2 + (since < 0.15 and 1 or 0)
    else
        torso = 24 + w * 5
        if since < 0.1 then torso = torso + 1
        elseif since < 0.2 then torso = torso + 2
        elseif s.reloadUntil > clock then torso = torso + 3 + floor(clock * 2) % 2 end
    end
    return legs, torso, legYaw, dz or LEG_DZ[s.team][legs + 1]
end

local function updateCamera(dt)
    V.dmg = max(0, V.dmg - dt * 1.6)
    local len = sqrt(V.punchUp * V.punchUp + V.punchSide * V.punchSide)     -- V_DropPunchAngle
    if len > 0 then
        local keep = max(0, len - (10 + len * 0.5) * dt) / len
        V.punchUp, V.punchSide = V.punchUp * keep, V.punchSide * keep
    end
    if not V.shader then return end
    V.drawMap()
end

function V.drawMap()
    local ct = camTarget()
    local mine = (ct == me)
    local yaw = ct.ang + (mine and math.rad(V.punchSide) or 0)
    local pitch = mine and max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp))) or (ct.pitch or 0)
    local eye = ct.eye or (ct.duck and EYE_DUCK or EYE_STAND)
    if not ct.alive then eye = max(10, eye - (clock - ct.deadAt) * 90) end
    local zoom = mine and V.zoom or (ct.zoom or 0)
    local ez = ct.jumpZ + eye
    BSP.invalidate()                                        -- put the graphics state back after the 2D draws (HUD, chat), see w3Invalidate
    BSP.camera(ct.x, ct.y, ez, yaw, pitch, ZOOM[zoom])

    local slots = 0
    local blend = BSP.blends()                              -- in-between poses baked? then animations run at the full frame rate
    local ddt = min(0.1, max(0, clock - (V.lastDrawAt or clock)))
    V.lastDrawAt = clock
    for _, s in ipairs(order) do
        local visible = s.alive or s.deadAt > 0
        if not (s == ct and (s.alive or clock - s.deadAt < 2.0)) and visible and s.x > -400 and slots < NPL then
            local legs, torso, legYaw, dz = posesFor(s, blend)
            if legs >= 0 then                               -- the hips turn towards the way you run instead of snapping to it
                if not s.legYawS or not s.legYawOn then s.legYawS = legYaw
                else s.legYawS = s.legYawS + angDiff(s.legYawS, legYaw) * min(1, ddt * 16) end
                legYaw = s.legYawS
            end
            s.legYawOn = legs >= 0
            BSP.soldier(slots, s.team, legs, torso, s.ang, legYaw, dz, s.x, s.y, s.jumpZ, ct.x, ct.y, s.pitch or 0,
                        ((s.weapon == W_STAB) and W_KNIFE or s.weapon or 1) - 1)
            slots = slots + 1
        end
    end
    for i = slots, V.lastSlots - 1 do BSP.hideSoldier(i) end
    V.lastSlots = slots
    for i = 1, 4 do                                         -- hostages use slots 20-23
        local h = hosts[i]
        if h and h.state ~= 2 then
            local moving = h.drawX and (abs(h.x - h.drawX) + abs(h.y - h.drawY) > 0.3)
            h.drawX, h.drawY = h.x, h.y
            if moving then h.walkUntil = clock + 0.25 end
            local pose                                      -- 0-5 crouched and waiting, 6-9 standing, 10-17 walking
            if BSP.hostageBlends() then
                if h.state == 0 then pose = BL.pose(BL.host[1], clock * 9.8)
                elseif clock < (h.walkUntil or 0) then pose = BL.pose(BL.host[3], clock * 9.4)
                else pose = BL.pose(BL.host[2], clock * 2.4) end
            elseif h.state == 0 then pose = floor(clock * 9.8) % 6
            elseif clock < (h.walkUntil or 0) then pose = 10 + floor(clock * 9.4) % 8
            else pose = 6 + floor(clock * 2.4) % 4 end
            if not BSP.hostage(19 + i, (i - 1) % 2, pose, h.ang, h.x, h.y, h.jumpZ) then
                local legs, torso, legYaw, dz = posesFor(h)
                BSP.soldier(19 + i, 1, legs, torso, h.ang, legYaw, dz, h.x, h.y, h.jumpZ, ct.x, ct.y)
            end
        else
            BSP.hideSoldier(19 + i)
        end
    end

    local nb = 0
    for _, b in ipairs(tracers) do
        if b.active and nb < 8 then
            BSP.tracer(nb, b.x, b.y, b.z, b.endX, b.endY, b.endZ, ct.x, ct.y, ez)
            nb = nb + 1
        end
    end
    for i = nb, 7 do BSP.hide('B' .. i) end
    if bomb.dropped and not bomb.planted then BSP.bomb(true, bomb.dropped.x, bomb.dropped.y, bomb.dropped.z, false, true)
    else BSP.bomb(bomb.planted and not bomb.defused and not bomb.exploded, bomb.x, bomb.y, bomb.z, clock < V.beepUntil) end
    local ni, bi = 0, 0
    for _, n in ipairs(nades) do
        if not n.dead and ni < 8 then BSP.nade(ni, n.kind, n.x, n.y, n.z, ct.x, ct.y) ni = ni + 1
        elseif n.dead and n.boomUntil and n.kind ~= W_SMOKE and bi < 4 then
            BSP.blast(bi, n.kind, n.x, n.y, n.z, n.kind == W_HE and 70 or 40, ct.x, ct.y) bi = bi + 1
        end
    end
    for i = ni, 7 do BSP.hideNade(i) end
    for i = bi, 3 do BSP.hideBlast(i) end
    for i = 1, 4 do
        local sm = smokes[i]
        if sm and clock < sm.untilT then
            local grow = min(1, (clock - sm.born) / 1.2)
            BSP.smoke(i, sm.x, sm.y, sm.z, 135 * grow, ct.x, ct.y)
        else
            BSP.hideSmoke(i)
        end
    end

    setProperty('csScope.visible', zoom > 0)
    local shade = ct.alive and (mine and V.dmg * 0.45 or 0) or 0.45
    setProperty('csShade.color', ct.alive and getColorFromHex('C00000') or getColorFromHex('000000'))
    setProperty('csShade.alpha', shade)
end

-- the room knows which side everybody picked: make every client agree with it (a client that asked before the room state
-- was complete used to stay on the wrong team forever: "waiting for players on both sides")
function syncTeams()
    for _, s in ipairs(order) do
        local want = (not s.isBot) and knownSide(s.sid) or nil
        if want and s.team ~= want then
            if bomb.carrier == s.sid then dropBomb(s, true) end
            s.team = want
            tint(s.dot, teamColor(want))
            if s.isLocal then
                if game.phase ~= PH_LIVE then
                    local index = 1
                    for i, m in ipairs(teamMembers(want)) do if m == s then index = i end end
                    s.weapon = want == 1 and W_USP or W_GLOCK
                    giveKit(s)
                    resetLocalAmmo()
                    spawnShip(s, index)
                    s.alive = true
                end
                sendState()
            end
        end
    end
end

local function updateNetwork(dt)
    if RP.replay then                                       -- watching: nobody to talk to, but people who stop sending have left
        timers.seen = timers.seen + dt
        if timers.seen >= 1 then
            timers.seen = 0
            for i = #order, 1, -1 do
                local s = order[i]
                if not s.isBot and clock - s.lastSeen > 4 then removeShip(s) end
            end
        end
        return
    end
    if not sends() then return end
    timers.send = timers.send + dt
    if timers.send >= SEND_DT then timers.send = 0 sendState() end
    if isBotAuthority() then
        timers.bots = timers.bots + dt
        if timers.bots >= BOT_SYNC_DT then
            timers.bots = 0
            broadcastBots()
        end
    end
    if BSP and BSP.doorSnapshot and authoritySid() == meSid then
        timers.doors = (timers.doors or 0) + dt
        if timers.doors >= 2 then timers.doors = 0 net('O|S|' .. BSP.doorSnapshot()) end
    end
    if not online then return end
    timers.team = timers.team + dt
    if timers.team >= 1 then timers.team = 0 syncTeams() end
    timers.seen = timers.seen + dt
    if timers.seen >= 1 then
        timers.seen = 0
        local present = {}
        for _, sid in ipairs(sortedSids()) do present[sid] = true end
        for i = #order, 1, -1 do
            local s = order[i]
            if not s.isLocal and not s.isBot and not present[s.sid] and clock - s.lastSeen > 3 then removeShip(s) end
        end
    end
end

local function updateBomb(t)
    if bomb.planted and not bomb.defused and not bomb.exploded and game.phase == PH_LIVE then
        local left = max(0, (bomb.plantMs + BOMB_MS - t) / BOMB_MS)
        if clock >= bomb.nextBeep then
            bomb.nextBeep = clock + 0.15 + left * 1.25          -- beeps speed up as the fuse runs out
            V.beepUntil = clock + 0.08
            playAt('cstrike/weapons/c4_beep1', bomb.x, bomb.y, 2600)
        end
    end
    if bomb.exploded and not bomb.blasted then
        bomb.blasted = true
        for _, s in ipairs(order) do
            local d = sqrt((s.x - bomb.x) ^ 2 + (s.y - bomb.y) ^ 2 + (s.jumpZ - bomb.z) ^ 2)
            if s.alive and (s.isLocal or (s.isBot and isBotAuthority())) and d < 875 then hurt(s, 500 * (1 - d / 875), 1.0, 'chest', s.sid, 0) end
        end
    end
    if not bomb.exploded then bomb.blasted = false end
end

local function updateRadar()
    local R = V.radar
    if not R then                                           -- the fixed radar picture
        for _, s in ipairs(order) do
            local show = s.alive and s.x > -400 and isSpotted(s)
            setProperty(s.dot .. '.visible', show)
            if show then
                setProperty(s.dot .. '.x', MM_X + s.x * MMS - 3)
                setProperty(s.dot .. '.y', MM_Y + s.y * MMS - 3)
            end
        end
        return
    end
    local ct = camTarget()
    local dt = min(0.1, max(0, clock - (R.t or clock)))
    R.t = clock
    -- zoom: out while you move, back in (a little slower) when you stop
    local spd = ct == me and sqrt(me.vx * me.vx + me.vy * me.vy) or (ct.speed or 0)
    local want = max(0, min(1, (spd - 40) / 190))
    R.zoom = R.zoom + (want - R.zoom) * (1 - math.exp(-dt * (want > R.zoom and 2.6 or 1.3)))
    local rw = V.radarStill + (V.radarMove - V.radarStill) * R.zoom          -- map units from the middle to the rim
    local a = ct.ang
    local ca, sa = cos(a), sin(a)
    local half = V.radarD / 2
    local k = half / rw
    setShaderFloatArray('csRadar', 'uA', { ct.x * MMS / BSP.radarW, ct.y * MMS / BSP.radarH, rw * MMS / BSP.radarW, rw * MMS / BSP.radarH })
    setShaderFloatArray('csRadar', 'uB', { -sa, -ca, 0, 0 })
    local cx, cy = MM_X + half, MM_Y + half
    local function place(tag, wx, wy, size, edge)           -- map position -> circle; past the rim it sticks to the rim
        local dx, dy = wx - ct.x, wy - ct.y
        local sx, sy = (-dx * sa + dy * ca) * k, (-dx * ca - dy * sa) * k
        local d = sqrt(sx * sx + sy * sy)
        local lim = half - edge
        local out = d > lim
        if out then sx, sy = sx / d * lim, sy / d * lim end
        setProperty(tag .. '.x', cx + sx - size)
        setProperty(tag .. '.y', cy + sy - size)
        return out
    end
    for _, s in ipairs(order) do
        local show = s ~= ct and s.alive and s.x > -400 and isSpotted(s)
        setProperty(s.dot .. '.visible', show)
        if show then
            local out = place(s.dot, s.x, s.y, 3, 6)
            setProperty(s.dot .. '.alpha', out and 0.55 or 1)
        end
    end
    if BSP.mode == 'bomb' then
        for _, name in ipairs({ 'A', 'B' }) do
            local sx, sy = BSP.siteGoal(name)
            if sx then
                local out = place('csMMT' .. name, sx, sy, 10, 12)
                setProperty('csMMT' .. name .. '.y', getProperty('csMMT' .. name .. '.y') - 7)       -- (text boxes are taller than they are wide)
                setProperty('csMMT' .. name .. '.alpha', out and 0.7 or 1)
            end
        end
    end
end

-- CHudAmmo::DrawCrosshair: the gap grows when moving, jumping and firing, and shrinks when crouched
local function updateCrosshair(dt)
    local w = weapons[me.weapon]
    local show = me.alive and not w.scope and w.kind == nil
    local gap = w.cross[1]
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if not me.onGround then gap = gap * 2
    elseif me.duck then gap = gap * 0.5
    elseif speed >= (w.sp == 'rifle' and 140 or 5) then gap = gap * 1.5 end
    if clock - me.shotAt < 0.05 then V.crossDist = min(15, V.crossDist + w.cross[2]) end
    V.crossDist = max(gap, V.crossDist - (V.crossDist * 0.8 + 6) * dt)
    local g, len = floor(V.crossDist * 1.5), floor(((V.crossDist - gap) * 0.5 + 5) * 1.5)
    local cx, cy = VIEW_W / 2, VIEW_H / 2
    local parts = { { cx - g - len, cy - 1, len, 2 }, { cx + g, cy - 1, len, 2 }, { cx - 1, cy - g - len, 2, len }, { cx - 1, cy + g, 2, len } }
    for i, p in ipairs(parts) do
        local tag = 'csX' .. i
        setProperty(tag .. '.visible', show)
        setProperty(tag .. '.x', p[1])
        setProperty(tag .. '.y', p[2])
        setProperty(tag .. '.scale.x', p[3] / 2)
        setProperty(tag .. '.scale.y', p[4] / 2)
        updateHitbox(tag)
    end
end

local function updateTargetName()       -- "Friend: name" under the crosshair, CS's target ID
    local text, color = '', 'FFFFFF'
    if me.alive then
        local dx, dy, best = cos(me.ang), sin(me.ang), 1600
        for _, s in ipairs(order) do
            if s ~= me and s.alive and s.x > -400 then
                local toX, toY = s.x - me.x, s.y - me.y
                local along = toX * dx + toY * dy
                if along > 0 and along < best and toX * toX + toY * toY - along * along < 15 * 15 then
                    local z = me.jumpZ + me.eye + along * tan(V.pitch) - s.jumpZ
                    if z > 0 and z < (s.duck and 49 or 63) and sees(me, s) then
                        best = along
                        if s.team == me.team then text = string.format('Friend: %s   Health: %d%%', s.name, max(0, floor(s.hp)))
                        else text = 'Enemy: ' .. s.name end
                        color = s.team == me.team and '40FF40' or 'FF4040'
                    end
                end
            end
        end
    end
    setText('csTarget', text)
    if text ~= '' and V.targetColor ~= color then
        V.targetColor = color
        setTextColor('csTarget', color)
    end
end

local function updateHud(dt, t)
    local timerText = ''
    if game.phase == PH_FREEZE then
        timerText = string.format('0:%02d', ceil(max(0, (game.phaseMs + (CFG.freeze * 1000) - t) / 1000)))
    elseif game.phase == PH_LIVE then
        if bomb.planted and not bomb.defused then
            timerText = 'BOMB PLANTED'
        elseif isPractice(#teamMembers(0), #teamMembers(1)) then
            timerText = ''                                   -- nothing to count down to
        else
            local left = max(0, (game.phaseMs + (CFG.round * 1000) - t) / 1000)
            timerText = string.format('%d:%02d', floor(left / 60), floor(left % 60))
        end
    end
    setText('csTimer', timerText)
    setText('csMy', me.alive and string.format('+ %d    AP %d', floor(max(0, me.hp)), floor(me.armor)) or '')
    local a, cw = ammo[me.weapon], weapons[me.weapon]
    local ammoText = string.format('%s   %d | %d', cw.name, a.clip, a.reserve)
    if cw.burst then ammoText = cw.name .. (a.burstMode and '  [BURST]' or (cw.auto and '  [AUTO]' or '  [SEMI]')) .. string.format('   %d | %d', a.clip, a.reserve) end
    if cw.kind == 'knife' then ammoText = cw.name elseif cw.kind == 'nade' then ammoText = cw.name .. '   x' .. a.clip end
    setText('csAmmo', me.alive and ammoText or '')
    setText('csMoney', string.format('$ %d', floor(me.money)))
    local specMode = not me.alive and game.phase ~= PH_MATCH and clock - me.deadAt >= 2.0
    local spec = specMode and V.specTarget or nil
    setProperty('csSpecBG.visible', specMode)
    if spec then
        local id = spec.weapon == W_STAB and W_KNIFE or spec.weapon
        local w = weapons[id] or weapons[W_USP]
        local ammoText = ''
        if w.kind == 'nade' then
            ammoText = string.format('x%d', floor(spec.clip or 0))
        elseif w.kind ~= 'knife' then
            ammoText = string.format('%d / %d', floor(spec.clip or 0), floor(spec.reserve or 0))
        end
        setText('csSpecName', string.format('SPECTATING  |  %s  (%s)', spec.name, spec.team == 1 and 'CT' or 'T'))
        setText('csSpecInfo', string.format('%d HP    %s%s', floor(max(0, spec.hp or 0)), w.name,
            ammoText ~= '' and ('    ' .. ammoText) or ''))
        setText('csSpecHelp', 'LEFT CLICK: NEXT PLAYER    RIGHT CLICK: PREVIOUS PLAYER    MOUSE WHEEL: CYCLE')
    elseif specMode then
        setText('csSpecName', 'SPECTATING')
        setText('csSpecInfo', 'No living teammates available')
        setText('csSpecHelp', 'Waiting for the next round')
    else
        setText('csSpecName', '')
        setText('csSpecInfo', '')
        setText('csSpecHelp', '')
    end
    -- flashbang: a white screen that fades out
    local blind = (V.blindUntil or 0) - clock
    local white = blind > 0 and min(1, blind / max(0.5, (V.blindTotal or 1) * 0.55)) or 0
    if white ~= V.whiteShown then
        V.whiteShown = white
        setProperty('csWhite.alpha', white)
        setProperty('csWhite.visible', white > 0)
    end
    -- the buy menu
    local open = V.buy ~= nil
    if open then
        local title, rows, money = 'Buy', {}, floor(me.money)
        if V.buy == 0 then
            for i, page in ipairs(BUY_TREE) do rows[#rows + 1] = { i .. '. ' .. page.label, '', true, true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { 'Exit  (Esc)', '', true, true }
        else
            title = BUY_TREE[V.buy].label
            for i, o in ipairs(buyOptions(me, V.buy)) do rows[#rows + 1] = { i .. '. ' .. o.name, '$' .. o.price, me.money >= o.price, true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { 'Back  (Backspace)', '', true, true }
            if V.buyMsg and V.buyMsg ~= '' then rows[#rows + 1] = { '', '', true } rows[#rows + 1] = { V.buyMsg, '', true } end
        end
        setText('csBuyT', title)
        setText('csBuyM', '$' .. money)
        local hover = buyRowAt()
        for i = 1, BUY.rows do
            local r = rows[i]
            setText('csBuyL' .. i, r and r[1] or '')
            setText('csBuyP' .. i, r and r[2] or '')
            local color = (r and r[3]) and BUY.on or BUY.off
            if r and r[3] and r[4] and hover == i then color = 'FFFFFF' end                     -- the entry under the pointer
            if V['buyColor' .. i] ~= color then
                V['buyColor' .. i] = color
                setTextColor('csBuyL' .. i, color)
                setTextColor('csBuyP' .. i, color)
            end
        end
        -- the panel is as tall as the page needs; scale about the top edge
        local want = 42 + #rows * BUY.rowH + 14
        local k = want / BUY.bgH
        setProperty('csBuyBG.scale.y', k)
        setProperty('csBuyBG.y', BUY.y - BUY.bgH / 2 * (1 - k))
    else
        for _, tag in ipairs({ 'csBuyT', 'csBuyM' }) do setText(tag, '') end
        for i = 1, BUY.rows do setText('csBuyL' .. i, '') setText('csBuyP' .. i, '') end
    end
    setProperty('csBuyBG.visible', open)
    setText('csBuyNote', (V.buyNote and clock < (V.buyNoteUntil or 0)) and V.buyNote or '')
    setText('csBuyZone', (V.canBuy and me.alive) and 'BUY ZONE  (B)' or '')

    local prog, label = 0, ''
    if plantProg > 0 then prog, label = plantProg / PLANT_TIME, 'PLANTING THE BOMB  (stand still, hold E)' end
    if defuseProg > 0 then prog, label = defuseProg / DEFUSE_TIME, 'DEFUSING  (hold E)' end
    setProperty('csBarBG.visible', prog > 0)
    setProperty('csBar.visible', prog > 0)
    if prog > 0 then setGraphicSize('csBar', max(1, floor(300 * prog)), 14) updateHitbox('csBar') end
    if me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and plantProg == 0 and siteAt(me) then
        label = bomb.carrier == me.sid and 'HOLD E TO PLANT THE BOMB' or ''
    end
    if label == '' and me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and BSP then
        if bomb.carrier == me.sid then label = 'YOU HAVE THE BOMB   (G: drop)'
        elseif bomb.dropped then label = 'THE BOMB IS ON THE GROUND' end
    end
    if game.mode == 'hostage' and me.alive and me.team == 1 and game.phase == PH_LIVE and nearestHostage(me.x, me.y, me.jumpZ, 110) then
        label = 'PRESS E TO USE THE HOSTAGE'
    end
    setText('csBarT', label)
    if V.hintUntil and clock > V.hintUntil then
        setProperty('csHint.visible', false)
        V.hintUntil = nil
    end

    timers.hud = timers.hud + dt                            -- the rest changes rarely
    if timers.hud < 0.1 then return end
    timers.hud = 0
    updateTargetName()
    setText('csScore', string.format('CT  %d   :   %d  T      ROUND %d', game.scoreCT, game.scoreT, max(1, game.round)))
    local lines = {}
    if down('Z') or game.phase == PH_MATCH then
        local list = {}
        for _, s in ipairs(order) do table.insert(list, s) end
        table.sort(list, function(x, y) if x.team ~= y.team then return x.team > y.team end return x.kills > y.kills end)
        table.insert(lines, 'TEAM   PLAYER          KILLS / DEATHS')
        for _, s in ipairs(list) do
            table.insert(lines, string.format('%-4s   %-16s %3d / %d%s', s.team == 1 and 'CT' or 'T', s.name, floor(s.kills),
                floor(s.deaths), s.alive and '' or '   DEAD'))
        end
    end
    setText('csPlayers', table.concat(lines, '\n'))
    if game.phase == PH_WAIT and online then                -- say what we're actually waiting for
        if not V.started then
            setText('csBanner', '')
        else
            local nT, nCT = #teamMembers(0), #teamMembers(1)
            local why = #order < 2 and 'No game data from the other player yet.' or
                (nT == 0 and 'Everyone is on the Counter-Terrorists (BF side).' or 'Everyone is on the Terrorists (Opponent side).')
            setText('csBanner', string.format('WAITING FOR PLAYERS ON BOTH SIDES\nCT %d  -  T %d\n%s', nCT, nT, why))
        end
    end
    for i = #feed, 1, -1 do if feed[i].untilT < clock then table.remove(feed, i) end end
    local fl = {}
    for _, f in ipairs(feed) do table.insert(fl, f.text) end
    setText('csFeed', table.concat(fl, '\n'))
end

-- Esc closes the buy menu instead of pausing the game. The short latch covers
-- the same key event arriving at onPause after updateMe has already closed it.
function onPause()
    if V.buy ~= nil or clock < (V.suppressPauseUntil or 0) then return FUNCTION_STOP end
end


-- the next recorded message
function RP.dispatch(idx, body)
    local sid = RP.sidAt[idx]
    if not sid then return end
    local kind = string.sub(body, 1, 1)
    if kind == 'B' then                                     -- a complete list of the bots
        RP.bm, RP.bo = {}, {}
        local _, recs = body:match('^B|(%d)|(.*)$')
        for rec in string.gmatch(recs or '', '[^;]+') do
            local bsid = rec:match('^([^,]+)')
            if bsid then RP.bo[#RP.bo + 1] = bsid RP.bm[bsid] = rec end
        end
    elseif kind == 'b' then                                 -- only the ones that changed: the rest stays as it was
        local stopped, recs = body:match('^b|(%d)|(.*)$')
        if not stopped then return end
        for rec in string.gmatch(recs, '[^;]+') do
            local bsid = rec:match('^([^,]+)')
            if bsid then
                if not RP.bm[bsid] then RP.bo[#RP.bo + 1] = bsid end
                RP.bm[bsid] = rec
            end
        end
        local all = {}
        for _, bsid in ipairs(RP.bo) do all[#all + 1] = RP.bm[bsid] end
        body = 'B|' .. stopped .. '|' .. table.concat(all, ';')
    end
    RP.cur = sid                                            -- "the authority" is whoever sent this
    local ok, err = pcall(handleNet, sid, body)
    if not ok and RP.errors < 5 then
        RP.errors = RP.errors + 1
        debugPrint('replay: ' .. tostring(err))
    end
end

-- replay: called every frame while one is being watched (dt is already scaled by the replay speed)
function RP.step(dt)
    if not RP.fixed then
        RP.fixed = true                                     -- Psych's own replay player must not press the recorded keys
        runHaxeCode("var rp = game.replayPlayer; if (rp != null) { try { Reflect.setField(rp, 'events', []); } catch (e:Dynamic) {} }")
    end
    RP.t = RP.t + dt * 1000
    while RP.i <= RP.cnt and RP.evT[RP.i] <= RP.t do
        local i = RP.i
        RP.i = i + 1
        RP.dispatch(RP.evI[i], RP.evB[i])
    end
    local tgt = camTarget()                                 -- the invisible spectator stands where the watched player stands
    if tgt and tgt ~= me then me.x, me.y, me.jumpZ, me.team = tgt.x, tgt.y, tgt.jumpZ, tgt.team end
end

function onUpdate(elapsed)
    if not BSP then return end
    if not me then return end
    if RP.replay then elapsed = elapsed * RP.rate() end      -- the replay speed (arrow keys)
    local dt = min(elapsed, RP.replay and 0.15 or 0.05)
    clock = clock + dt
    CLK.ms = (CLK.ms or getSongPosition()) + elapsed * 1000
    if RP.replay then RP.step(dt) end
    keepMusicGoing(dt)
    local t = nowMs()
    setProperty('camZooming', false)

    updateChat()
    if online and not V.started and type(_G.arenaAllReady) == 'function' then
        local ok, ready = pcall(arenaAllReady)
        if ok and ready == true then V.started = true end
    end
    local live = game.phase == PH_LIVE
    local frozen = game.phase == PH_FREEZE or game.phase == PH_WAIT

    updateMe(dt, live, frozen)
    updateNades(dt)
    updateHostages(dt)
    updateWeaponAnimation(dt)
    updateWorld(dt)
    updateSpotting(dt)
    updateBomb(t)
    updateCamera(dt)
    updateViewModel(dt)
    updateCrosshair(dt)
    updateNetwork(dt)

    -- round state machine (only the authority drives it; everybody else follows its G messages)
    if authoritySid() == meSid then
        authorityTick()
        timers.hb = timers.hb + dt
        if timers.hb >= 2 then timers.hb = 0 broadcastG() end
    end

    updateRadar()
    updateHud(dt, t)
    ST.flush()

    if RP.replay and not endedSong and RP.i > RP.cnt and RP.t > RP.endT + 4000 then      -- the recording has run out
        endedSong, ENDING = true, true
        endSong()
    end
    if game.phase == PH_MATCH and not endedSong and clock - matchOverClock > 8 then
        endedSong, ENDING = true, true
        if online and authoritySid() == meSid and type(_G.arenaEndRoom) == 'function' then pcall(arenaEndRoom) end
        ST.finish()                                         -- final numbers, and "finished" so the score gets saved
        endSong()
    end
end

function onGameOver() return FUNCTION_STOP end

-- the song never decides when the match ends: only the rules above do (or the host leaving)
function onEndSong()
    if not ENDING then return FUNCTION_STOP end
    ST.dirty = true
    ST.flush(true)                                          -- the final numbers go in right before Psych reads them for the results screen
end
-- the SERVER says the song is over ("Exit to lobby", or everybody finished): that always goes through, for everybody
function onMessageEndSong()          -- the room is ending the song (everybody finished, or "Exit to lobby")
    ENDING = true
    ST.finish()
end

function onDestroy()
    if type(_G.csMouseBack) == 'function' then pcall(csMouseBack) end
end


-- BEGIN CS SOURCE-STYLE BOT AI (port_cs16_bot_ai.py)
-- END CS SOURCE-STYLE BOT AI
