-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- match rules. 0 = no limit: the "song" is only a place to run the script in, so a match goes on until a limit is hit or everyone
-- leaves. The host can change them with /mp_maxrounds /mp_winlimit /mp_timelimit /mp_roundtime /mp_freezetime /mp_startmoney
-- /mp_buytime /mp_c4timer (times in seconds).
CFG = { freeze = 6, round = 300, maxRounds = 0, winLimit = 5, timeLimit = 0, startMoney = 800, buyTime = 90, c4timer = 45,
    buyAmmo = true }                    -- buyAmmo: guns come without spare clips and nothing is refilled between rounds
OVER_MS = 4500
MAX_MONEY = 16000
PLANT_TIME, DEFUSE_TIME = 3.0, 5.0
BOTS_PER_TEAM = 3
MAX_BOTS = 16
BOT_SYNC_DT = 0.15
COLOR_T, COLOR_CT = 'FFA640', '5AA9FF'
HUD_COLOR = 'FFA000'            -- the classic CS HUD orange
BUY = { x = 28, y = 150, w = 560, rowH = 26, rows = 12, on = 'FFB000', off = '7A7A7A' }   -- menu layout (one table: Lua caps locals)
BUY.bgH = 42 + BUY.rows * BUY.rowH + 14
if TOUCH then touchBuy() end
