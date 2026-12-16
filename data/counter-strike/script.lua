-- This is a Counter-Strike clone made in Psych Online as a cool experiment as to what Psych Online can do.
-- Silent 4 minute "song" = lobby + shared clock; everything FNF is hidden and the whole 3D view is ONE fragment shader
-- (shaders/cs3d_v2.frag): a GPU raycaster over the tile map (walls/crates/containers with different heights, textured floor with
-- baked sun shadows, GoldSrc mesh soldiers and animated weapons, hitscan tracers). Movement and collision remain 2D.
--   BF side = Defenders (blue), Opponent side = Raiders (orange). Alone in a room you get bots.
-- Raiders arm the charge on site A or B (hold E), Defenders disarm it (hold E) or eliminate the raiders.
--
-- Networking (no server code): every player simulates their own character and broadcasts through the built-in "charPlay"
-- message (relayed to everyone WITH the sender's id; swallowed with Function_Stop). Messages (prefix BL|):
--   S|x|y|yaw|hp|alive|weapon|team|kills|deaths     own state, 15x/s
--   F|weapon|x|y|yaw|songMs|seed|pitch               a shot (everybody traces the same hitscan)
--   K|killerSid|weapon                              "I died" (the victim decides about hits)
--   P|x|y|songMs   charge armed          D|   charge disarmed
--   G|phase|round|phaseMs|scoreT|scoreCT|winner|reason|planted|plantMs|bx|by|defused   round state from the "authority"
-- The authority is the player with the lowest session id; it decides when rounds start/end and repeats G every 2 s.

-- ===== tuning ==============================================================================================================
local TS = 40                         -- tile size in px
local VIEW_W, VIEW_H = 1280, 720
local SHIP_R = 14
local BASE_SPEED = 235
local MAX_HP = 100
local FREEZE_MS, ROUND_MS, OVER_MS = 4000, 100000, 4500
local BOMB_MS = 35000
local PLANT_TIME, DEFUSE_TIME = 3.0, 5.0
local SITE_RADIUS = 130
local WIN_ROUNDS = 6                  -- first team to this many rounds wins the match
local MATCH_END_MS = 232000
local VIEW_RANGE = 1000               -- how far a teammate can spot an enemy for the minimap radar (needs line of sight)
local SEND_DT = 1 / 15
local MAX_TRACERS, MAX_FX = 120, 24
local BOTS_PER_TEAM = 3               -- when you're alone: you + bots vs bots
local PREFIX = 'BL|'
local COLOR_T, COLOR_CT = 'FFA640', '5AA9FF'
local JUMP_SPEED, GRAVITY = 4.8, 12
local FOOTSTEP_DISTANCE = 78
local renderQuality = 2
local renderQualityNames = { 'Low', 'Balanced', 'High' }

local weapons = {
    { name = 'USP',   model = 'cstrike/models/v_usp.mdl',   sound = 'cstrike/weapons/usp1',   cd = 0.30, dmg = 25, range = 950,  pellets = 1, spread = 0.025, recoil = 0.012, auto = false, move = 1.00, mag = 12, reserve = 100 },
    { name = 'AK-47', model = 'cstrike/models/v_ak47.mdl',  sound = 'cstrike/weapons/ak47-1', cd = 0.10, dmg = 17, range = 1100, pellets = 1, spread = 0.060, recoil = 0.018, auto = true,  move = 0.92, mag = 30, reserve = 90 },
    { name = 'M3',    model = 'cstrike/models/v_m3.mdl',   sound = 'cstrike/weapons/m3-1',   cd = 0.80, dmg = 15, range = 520,  pellets = 6, spread = 0.200, recoil = 0.025, auto = false, move = 0.97, mag = 8, reserve = 32 },
    { name = 'AWP',   model = 'cstrike/models/v_awp.mdl',  sound = 'cstrike/weapons/awp1',   cd = 1.40, dmg = 100, range = 2300, pellets = 1, spread = 0.000, recoil = 0.035, auto = false, move = 0.78, mag = 10, reserve = 30 },
}
local weaponClips = {
    { idle = { 0, 8, 11, 16, true }, shoot = { 8, 8, 31, 30 }, reload = { 16, 12, 101, 37 }, draw = { 28, 7, 49, 48 } },
    { idle = { 0, 8, 17, 30, true }, shoot = { 8, 8, 17, 20 }, reload = { 16, 12, 91, 37 }, draw = { 28, 7, 31, 30 } },
    {
        idle = { 0, 8, 11, 12, true }, shoot = { 8, 8, 38, 32 }, draw = { 16, 7, 31, 30 },
        reloadStart = { 23, 4, 16, 30 }, reloadInsert = { 27, 8, 28, 65 }, reloadEnd = { 35, 7, 34, 38 },
    },
    { idle = { 0, 8, 9, 16, true }, shoot = { 8, 8, 42, 35 }, reload = { 16, 12, 88, 30 }, draw = { 28, 7, 31, 30 } },
}
local weaponScreenBounds = {
    {
        idle = { -0.22631, 0.54503, -0.29386, 0.00231 }, shoot = { -0.23356, 0.54704, -0.30021, 0.08230 },
        reload = { -0.23857, 0.60251, -0.47689, 0.12532 }, draw = { -0.27149, 0.55714, -0.82338, 0.16871 },
    },
    {
        idle = { -0.38746, 0.69701, -0.34905, -0.01899 }, shoot = { -0.43752, 0.69701, -0.35333, -0.00662 },
        reload = { -0.40933, 0.76479, -0.43495, 0.10908 }, draw = { -0.45163, 0.69701, -1.33813, 0.04190 },
    },
    {
        idle = { -0.33144, 0.64300, -0.29759, -0.01642 }, shoot = { -0.39143, 0.64087, -0.67164, 0.20681 },
        draw = { -0.40590, 0.64300, -0.74218, -0.01520 },
        reloadStart = { -0.35474, 0.64087, -0.49202, 0.28201 },
        reloadInsert = { -0.36456, 0.41217, -0.49202, 0.29539 },
        reloadEnd = { -0.36456, 0.64087, -0.69585, 0.28829 },
    },
    {
        idle = { -0.43869, 0.74228, -0.32621, -0.02942 }, shoot = { -0.44099, 0.99841, -0.39815, 0.02390 },
        reload = { -0.47065, 0.75645, -0.53824, 0.09135 }, draw = { -0.43869, 0.86522, -0.54550, 0.02565 },
    },
}
local reloadSounds = {
    { out = 'usp_clipout', clipIn = 'usp_clipin', bolt = 'usp_sliderelease' },
    { out = 'ak47_clipout', clipIn = 'ak47_clipin', bolt = 'ak47_boltpull' },
    { shell = 'm3_insertshell', bolt = 'm3_pump' },
    { out = 'awp_clipout', clipIn = 'awp_clipin', bolt = 'boltpull1' },
}

local MAP_ROWS = {
    "########################################################################################",
    "########################################################################################",
    "########################################################################################",
    "########################################################################################",
    "##################################....................##################################",
    "######......................######....................######.......................#####",
    "######......................######..p..............p..######.......................#####",
    "######......................######....................######.......................#####",
    "######............cc....................cc................................cc.......#####",
    "######....kkkk....cc....................cc........................kkkk....cc.......#####",
    "######....kkkk................................cc..................kkkk.............#####",
    "######........................................cc...................................#####",
    "######..............cc.............................................................#####",
    "######..............cc......######....................######..................kk...#####",
    "######......................##########............##########..................kk...#####",
    "######................cc....##########............##########..........cc......kk...#####",
    "######...cc...kk......cc....##########............##########...cc.....cc......kk...#####",
    "######...cc...kk............##########............##########...cc..................#####",
    "######........kk............##########............##########................cc.....#####",
    "######........kk...............#######............#######...................cc.....#####",
    "######.........................#######............#######..........................#####",
    "######.........................#######............#######..........................#####",
    "########..........######........................................####.........###########",
    "########..........######........................................####.........###########",
    "########..........######...................pp...................####.........###########",
    "########......kk..######.......p........................p.......####.........###########",
    "########......kk..########....................................#....................#####",
    "########......kk..########....................................#....................#####",
    "########...cc.....########....................................#....................#####",
    "########...cc.....########............############............#...kkkk.......cc....#####",
    "########..........########............############............#...kkkk.......cc....#####",
    "########..........########............############............#....................#####",
    "########..............................############...cc.......#....................#####",
    "########..............................############...cc............................#####",
    "########...cc....................cc...############.................................#####",
    "########...cc....................cc...############......................kk.........#####",
    "########..............................############...............kk.....kk.........#####",
    "########..............................############...............kk.....kk.........#####",
    "########.....cc.......................############......................kk.........#####",
    "########.....cc...########.........................................................#####",
    "########..........########..........................cc.............................#####",
    "########..........########..........................cc........#....................#####",
    "########..........########.....p........................p.....#....cc..............#####",
    "########..........########.................pp.................#....cc..............#####",
    "########.cc.......########....................................#................cc..#####",
    "########.cc.......########....................................#................cc..#####",
    "########..........#####################..........##############....................#####",
    "########..........#####################..........##############....................#####",
    "########..........#####################..........##############....................#####",
    "########..........#####################..........###################.............#######",
    "########..........#####################..........###################.............#######",
    "########..........##########................................########.............#######",
    "########....................................................########.............#######",
    "########............................................cc...........................#######",
    "########..............cc.........cc.................cc.......................###########",
    "########..............cc.........cc.....................................cc...###########",
    "########....................................kkkk..............kkk.......cc...###########",
    "########....................................kkkk..............kkk............###########",
    "########................................................cc...................###########",
    "############################..........cc................cc...................###########",
    "############################..........cc....................############################",
    "############################................................############################",
    "############################................................############################",
    "########################################################################################"
}
local FLOOR_RECTS = {{34,4,20,2},{6,5,22,3},{60,5,23,3},{34,6,2,8},{37,6,14,2},{52,6,2,8},{36,7,1,7},{51,7,1,7},{6,8,12,1},{20,8,14,4},{37,8,3,6},{42,8,9,2},{54,8,20,1},{76,8,7,5},{6,9,4,7},{14,9,4,7},{54,9,12,4},{70,9,4,6},{18,10,2,12},{40,10,6,14},{48,10,3,4},{74,10,2,50},{10,11,4,5},{66,11,4,11},{22,12,12,1},{46,12,2,17},{22,13,6,2},{60,13,6,3},{76,13,2,5},{80,13,3,9},{20,14,2,8},{38,14,2,15},{48,14,2,15},{24,15,4,11},{72,15,2,20},{6,16,3,6},{11,16,3,12},{16,16,2,43},{60,16,3,10},{65,16,1,6},{22,17,2,5},{70,17,2,43},{78,17,2,5},{9,18,2,26},{63,18,2,4},{28,19,3,27},{57,19,3,27},{14,20,2,5},{76,20,2,2},{8,22,1,37},{31,22,7,3},{50,22,7,3},{63,22,1,27},{68,22,2,7},{76,22,1,38},{40,24,3,5},{45,24,1,5},{32,25,6,9},{43,25,2,4},{50,25,6,7},{26,26,2,20},{31,26,1,16},{56,26,1,16},{60,26,2,20},{64,26,4,3},{77,26,6,3},{13,28,3,10},{64,29,2,7},{79,29,4,15},{11,30,2,4},{66,31,4,5},{77,31,2,23},{18,32,8,7},{50,32,3,8},{55,32,1,14},{62,33,1,8},{32,34,1,12},{35,34,3,12},{53,34,2,6},{11,36,2,23},{33,36,2,10},{64,36,1,13},{67,36,3,6},{15,38,1,21},{65,38,2,11},{38,39,12,4},{72,39,2,16},{13,40,2,19},{50,40,2,6},{54,40,1,6},{52,42,2,4},{69,42,1,18},{31,43,1,3},{38,43,5,3},{45,43,5,3},{56,43,1,3},{43,44,2,12},{67,44,2,5},{81,44,2,5},{9,46,2,13},{39,46,4,13},{45,46,4,10},{79,46,2,8},{68,49,1,11},{28,51,11,3},{49,51,11,2},{18,52,10,2},{49,53,3,10},{54,53,14,3},{18,54,4,5},{24,54,9,5},{35,54,4,5},{52,55,2,8},{22,56,2,3},{33,56,2,7},{43,56,1,7},{48,56,1,7},{54,56,8,2},{65,56,3,4},{72,57,2,3},{44,58,4,5},{54,58,2,5},{58,58,7,2},{28,59,5,4},{35,59,3,4},{40,59,3,4},{56,60,4,3},{38,61,2,2}}
local SPAWN_T = {{31,54},{31,59},{35,58},{40,55},{42,60},{46,58},{50,55},{34,53},{48,53},{44,53}}
local SPAWN_CT = {{38,6},{42,6},{46,6},{50,10},{36,10},{40,11},{48,12},{42,9},{44,12},{52,6}}
local SITES = { A = {16,12}, B = {71,12} }


local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local sqrt, cos, sin, floor, ceil, max, min, abs = math.sqrt, math.cos, math.sin, math.floor, math.ceil, math.max, math.min, math.abs
local PI = math.pi

local MW, MH = #MAP_ROWS[1], #MAP_ROWS
local MAP_W, MAP_H = MW * TS, MH * TS
local MMS = 300 / MAP_W            -- minimap scale
local solid = {}
for y = 0, MH - 1 do
    local row = MAP_ROWS[y + 1]
    for x = 0, MW - 1 do solid[y * MW + x + 1] = string.sub(row, x + 1, x + 1) ~= '.' end
end

-- phases
local PH_WAIT, PH_FREEZE, PH_LIVE, PH_OVER, PH_MATCH = 0, 1, 2, 3, 4

-- ===== state ================================================================================================================
local online, botsOn = false, false
local meSid = 'me'
local me = nil
local ships, order = {}, {}
local tracers, fx = {}, {}
local clock = 0
local sendTimer, hbTimer, seenCheck, spotTimer = 0, 0, 0, 0
local shipCount = 0
local feed = {}
local camX, camY = MAP_W / 2, MAP_H / 2
local endedSong = false
local V = {
    pitch = 0, recoilPitch = 0, recoilYaw = 0, kick = 0, muzzle = 0, dmg = 0, lastSlots = 12, lastTracer = 20,
    lookOK = true, shader = false, anim = { action = 'idle', elapsed = 0, weapon = 2 },
}
local ammo = {}
local NPL, NBUL = 12, 20
local distCache = {}

local game = {                        -- round state (identical on every client, driven by the authority's G messages)
    phase = PH_WAIT, round = 0, phaseMs = 0, scoreT = 0, scoreCT = 0, winner = -1, reason = '',
}
local bomb = { planted = false, defused = false, x = 0, y = 0, plantMs = 0 }
local plantProg, defuseProg = 0, 0
local matchOverClock = 0

-- ===== helpers ==============================================================================================================
local function inRoom()
    return type(_G.isRoomConnected) == 'function' and type(_G.getPlayerSelfSID) == 'function' and isRoomConnected()
end

local function net(payload)
    if online and type(_G.sendArena) == 'function' then sendArena(payload) end
end

local function nowMs() return getSongPosition() end

local function playCsSound(path, volume)
    if type(_G.playSound) == 'function' then playSound(path, volume or 1) end
end

local function mkRect(tag, x, y, w, h, color, alpha, cam)
    makeLuaSprite(tag, '', x, y)
    makeGraphic(tag, w, h, color)
    setObjectCamera(tag, cam or 'game')
    if alpha then setProperty(tag .. '.alpha', alpha) end
    addLuaSprite(tag, true)
end

local function mkCircle(tag, r, cam)
    makeLuaSprite(tag, '', -500, -500)
    makeGraphic(tag, r * 2, r * 2, 'FFFFFF')
    if type(_G.arenaCircle) == 'function' then arenaCircle(tag, r) end
    setObjectCamera(tag, cam or 'game')
    addLuaSprite(tag, true)
end

local function mkText(tag, text, x, y, w, size, color, align, cam)
    makeLuaText(tag, text, w, x, y)
    setTextSize(tag, size)
    setTextColor(tag, color or 'FFFFFF')
    setTextAlignment(tag, align or 'left')
    setTextBorder(tag, 1.5, '000000')
    setObjectCamera(tag, cam or 'other')
    addLuaText(tag)
end

local function tint(tag, hex) setProperty(tag .. '.color', getColorFromHex(hex)) end
local function teamColor(team) return team == 1 and COLOR_CT or COLOR_T end
local function teamName(team) return team == 1 and 'DEFENDERS' or 'RAIDERS' end

local function shipName(sid)
    if type(_G.arenaName) == 'function' then
        local ok, n = pcall(arenaName, sid)
        if ok and n then return tostring(n) end
    end
    return tostring(sid)
end

local function sideTeam(sid)             -- BF side = Defenders (1), opponent side = Raiders (0)
    if type(_G.arenaSide) == 'function' then
        local ok, bf = pcall(arenaSide, sid)
        if ok and bf ~= nil then return bf and 1 or 0 end
    end
    return 1
end

local function solidAt(tx, ty)
    if tx < 0 or ty < 0 or tx >= MW or ty >= MH then return true end
    return solid[ty * MW + tx + 1]
end

local function circleRectHit(cx, cy, r, rx, ry, rw, rh)
    local nx, ny = max(rx, min(cx, rx + rw)), max(ry, min(cy, ry + rh))
    local dx, dy = cx - nx, cy - ny
    return dx * dx + dy * dy < r * r
end

local function blocked(x, y, r)
    local x0, x1 = floor((x - r) / TS), floor((x + r) / TS)
    local y0, y1 = floor((y - r) / TS), floor((y + r) / TS)
    for ty = y0, y1 do
        for tx = x0, x1 do
            if solidAt(tx, ty) and circleRectHit(x, y, r, tx * TS, ty * TS, TS, TS) then return true end
        end
    end
    return false
end

local function moveShip(s, dx, dy)
    if not blocked(s.x + dx, s.y, SHIP_R) then s.x = s.x + dx end
    if not blocked(s.x, s.y + dy, SHIP_R) then s.y = s.y + dy end
end

local function hasLOS(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local d = sqrt(dx * dx + dy * dy)
    local steps = max(1, ceil(d / 14))
    for i = 1, steps - 1 do
        local t = i / steps
        if solidAt(floor((x1 + dx * t) / TS), floor((y1 + dy * t) / TS)) then return false end
    end
    return true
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

-- Park-Miller: small enough to be exact in doubles, so every client rolls the same pellet spread from a seed
local function seededRand(seed, i)
    local v = (seed * 7919 + i * 104729 + 12345) % 2147483647
    if v <= 0 then v = v + 2147483646 end
    v = (v * 16807) % 2147483647
    v = (v * 16807) % 2147483647
    return v / 1073741823 - 1       -- -1 .. 1
end

-- walking distance (in tiles) from every tile to a goal tile; bots just follow the numbers downhill
local function distMap(tx, ty)
    local key = tx .. ',' .. ty
    if distCache[key] then return distCache[key] end
    local m = {}
    for i = 1, MW * MH do m[i] = -1 end
    local q, qh, qt = { ty * MW + tx }, 1, 1
    m[ty * MW + tx + 1] = 0
    local dirs = { {1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1} }
    while qh <= qt do
        local idx = q[qh]; qh = qh + 1
        local x = idx % MW
        local y = (idx - x) / MW
        local d = m[idx + 1]
        for _, dd in ipairs(dirs) do
            local nx, ny = x + dd[1], y + dd[2]
            if not solidAt(nx, ny) and m[ny * MW + nx + 1] < 0 then
                local diagOk = dd[1] == 0 or dd[2] == 0 or (not solidAt(x + dd[1], y) and not solidAt(x, y + dd[2]))
                if diagOk then
                    m[ny * MW + nx + 1] = d + 1
                    qt = qt + 1; q[qt] = ny * MW + nx
                end
            end
        end
    end
    distCache[key] = m
    return m
end

local function nextStep(x, y, m)          -- world position of the next tile center on the way down the distance map
    local tx, ty = floor(x / TS), floor(y / TS)
    local best, bx, by = m[ty * MW + tx + 1], nil, nil
    if best == nil or best < 0 then return nil end
    for dx = -1, 1 do
        for dy = -1, 1 do
            if dx ~= 0 or dy ~= 0 then
                local nx, ny = tx + dx, ty + dy
                if not solidAt(nx, ny) then
                    local d = m[ny * MW + nx + 1]
                    local diagOk = dx == 0 or dy == 0 or (not solidAt(tx + dx, ty) and not solidAt(tx, ty + dy))
                    if d >= 0 and d < best and diagOk then best, bx, by = d, nx, ny end
                end
            end
        end
    end
    if bx then return bx * TS + TS / 2, by * TS + TS / 2, best end
    return nil
end

local function siteCenter(name) return SITES[name][1] * TS + TS / 2, SITES[name][2] * TS + TS / 2 end
local function inSite(x, y)
    for name, _ in pairs(SITES) do
        local sx, sy = siteCenter(name)
        if (x - sx) ^ 2 + (y - sy) ^ 2 < SITE_RADIUS ^ 2 then return name end
    end
    return nil
end

-- ===== ships ================================================================================================================
local function createShip(sid, name, isLocal, isBot, team)
    shipCount = shipCount + 1
    local n = shipCount
    local s = {
        sid = sid, name = name, n = n, team = team, isLocal = isLocal, isBot = isBot,
        x = -500, y = -500, tx = -500, ty = -500, ang = 0, tAng = 0, hp = MAX_HP, alive = false, kills = 0, deaths = 0,
        weapon = isBot and (getRandomInt(1, 100) < 60 and 2 or getRandomInt(1, 3)) or 2, fireT = 0, flash = 0,
        lastSeen = clock, spotUntil = 0, thinkT = 0, strafe = 1, botFire = 1, aimErr = 0, botPlant = 0, botDefuse = 0, goalSite = 'A',
        walk = 0, speed = 0, px = -500, py = -500, gotAng = false,
        jumpZ = 0, jumpVZ = 0, onGround = true, stepDistance = 0,
        label = 'blS' .. n .. 'name', dot = 'blD' .. n,
    }
    local col = teamColor(team)
    mkText(s.label, name, 0, 0, 160, 15, col, 'center', 'other')
    setProperty(s.label .. '.visible', false)
    mkCircle(s.dot, 4, 'other')
    tint(s.dot, col)
    ships[sid] = s
    table.insert(order, s)
    return s
end

local function removeShip(s)
    setProperty(s.label .. '.visible', false)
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
    if botsOn then                          -- a real player showed up: the bots leave
        botsOn = false
        for i = #order, 1, -1 do if order[i].isBot then removeShip(order[i]) end end
        game.phase, game.round = PH_WAIT, 0
    end
    return createShip(sid, shipName(sid), false, false, team or sideTeam(sid))
end

-- ===== tracers / fx / feed ================================================================================================
local function spawnTracer(owner, team, wIdx, x, y, endX, endY)
    local b
    for _, c in ipairs(tracers) do if not c.active then b = c break end end
    if not b then return end
    b.active, b.owner, b.team, b.w = true, owner, team, wIdx
    b.x, b.y, b.endX, b.endY = x, y, endX, endY
    b.life = 0.075
end

local function killTracer(b)
    b.active = false
end

local function spawnFx() end

local function pushFeed(text)
    table.insert(feed, { text = text, untilT = clock + 6 })
    while #feed > 5 do table.remove(feed, 1) end
end

local function resetLocalAmmo()
    for i, w in ipairs(weapons) do
        ammo[i] = { clip = w.mag, reserve = w.reserve }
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
    if not (online and me) then return end
    net(string.format('S|%d|%d|%.2f|%d|%d|%d|%d|%d|%d|%.3f', floor(me.x), floor(me.y), me.ang, floor(max(0, me.hp)),
        me.alive and 1 or 0, me.weapon, me.team, me.kills, me.deaths, me.jumpZ))
end

local function startRound()               -- everyone back to their spawn, full health, tracers cleared
    for _, b in ipairs(tracers) do if b.active then killTracer(b) end end
    resetLocalAmmo()
    V.pitch, V.recoilPitch, V.recoilYaw = 0, 0, 0
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon }
    bomb.planted, bomb.defused = false, false
    plantProg, defuseProg = 0, 0
    distCache = {}
    for team = 0, 1 do
        local spawns = team == 1 and SPAWN_CT or SPAWN_T
        for i, s in ipairs(teamMembers(team)) do
            local p = spawns[((i - 1) % #spawns) + 1]
            s.x, s.y = p[1] * TS + TS / 2, p[2] * TS + TS / 2
            s.tx, s.ty = s.x, s.y
            s.hp, s.alive, s.fireT, s.spotUntil = MAX_HP, true, 0, 0
            s.jumpZ, s.jumpVZ, s.onGround, s.stepDistance = 0, 0, true, 0
            s.botPlant, s.botDefuse, s.thinkT = 0, 0, 0
            s.goalSite = (getRandomInt(0, 1) == 0) and 'A' or 'B'
            spawnFx(s.x, s.y, teamColor(team), false)
        end
    end
    -- all Terrorist bots go to the same site so they actually do something together
    local pick = (getRandomInt(0, 1) == 0) and 'A' or 'B'
    for _, s in ipairs(teamMembers(0)) do if s.isBot then s.goalSite = pick end end
    sendState()
end

local function applyG(phase, round, phaseMs, scoreT, scoreCT, winner, reason, planted, plantMs, bx, by, defused)
    local newRound = round ~= game.round
    game.scoreT, game.scoreCT, game.winner, game.reason = scoreT, scoreCT, winner, reason
    if planted and not bomb.planted then
        bomb.planted, bomb.plantMs, bomb.x, bomb.y = true, plantMs, bx, by
    end
    if defused then bomb.defused = true end
    if phase ~= game.phase or newRound then
        game.phase, game.round, game.phaseMs = phase, round, phaseMs
        if phase == PH_FREEZE and newRound then startRound() end
        if phase == PH_OVER then
            setTextString('csBanner', (winner == 1 and 'COUNTER-TERRORISTS WIN' or 'TERRORISTS WIN') .. '\n' .. reason)
            setTextColor('csBanner', teamColor(winner))
            if reason == 'The bomb detonated' then spawnFx(bomb.x, bomb.y, 'FF6030', true) end
        elseif phase == PH_MATCH then
            setTextString('csBanner', 'MATCH OVER\n' .. teamName(winner) .. ' WIN THE MATCH')
            setTextColor('csBanner', teamColor(winner))
            matchOverClock = clock
        elseif phase == PH_WAIT then
            setTextString('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(Blue = Defenders = BF side, Orange = Raiders = Opponent side)')
            setTextColor('csBanner', 'FFFFFF')
        else
            setTextString('csBanner', '')
        end
    end
end

local function authoritySid()
    if not online then return meSid end
    local l = sortedSids()
    return l[1] or meSid
end

local function broadcastG()
    local g = game
    local msg = string.format('%d|%d|%d|%d|%d|%d|%s|%d|%d|%d|%d|%d', g.phase, g.round, floor(g.phaseMs), g.scoreT, g.scoreCT, g.winner,
        (g.reason or ''):gsub('|', '/'), bomb.planted and 1 or 0, floor(bomb.plantMs), floor(bomb.x), floor(bomb.y), bomb.defused and 1 or 0)
    net('G|' .. msg)
end

local function setPhase(phase, round, winner, reason)    -- authority only
    local p = game
    local scoreT, scoreCT = p.scoreT, p.scoreCT
    if phase == PH_OVER then
        if winner == 1 then scoreCT = scoreCT + 1 else scoreT = scoreT + 1 end
    end
    applyG(phase, round, nowMs(), scoreT, scoreCT, winner or -1, reason or '', bomb.planted, bomb.plantMs, bomb.x, bomb.y, bomb.defused)
    broadcastG()
end

local function authorityTick()
    local g = game
    local t = nowMs()
    local nT, nCT = #teamMembers(0), #teamMembers(1)
    if g.phase == PH_WAIT then
        if nT > 0 and nCT > 0 then setPhase(PH_FREEZE, 1) end
    elseif g.phase == PH_FREEZE then
        if t >= g.phaseMs + FREEZE_MS then setPhase(PH_LIVE, g.round) end
    elseif g.phase == PH_LIVE then
        local aliveT, aliveCT = 0, 0
        for _, s in ipairs(order) do
            if s.alive then if s.team == 0 then aliveT = aliveT + 1 else aliveCT = aliveCT + 1 end end
        end
        if bomb.defused then
            setPhase(PH_OVER, g.round, 1, 'Bomb has been defused')
        elseif bomb.planted and t >= bomb.plantMs + BOMB_MS then
            setPhase(PH_OVER, g.round, 0, 'The bomb detonated')
        elseif aliveCT == 0 then
            setPhase(PH_OVER, g.round, 0, 'All Counter-Terrorists eliminated')
        elseif aliveT == 0 and not bomb.planted then
            setPhase(PH_OVER, g.round, 1, 'All Terrorists eliminated')
        elseif not bomb.planted and t >= g.phaseMs + ROUND_MS then
            setPhase(PH_OVER, g.round, 1, 'Time ran out')
        end
    elseif g.phase == PH_OVER then
        if t >= g.phaseMs + OVER_MS then
            if g.scoreT >= WIN_ROUNDS or g.scoreCT >= WIN_ROUNDS then
                setPhase(PH_MATCH, g.round, g.scoreT > g.scoreCT and 0 or 1, '')
            elseif t >= MATCH_END_MS then
                setPhase(PH_MATCH, g.round, g.scoreT > g.scoreCT and 0 or 1, '')
            else
                setPhase(PH_FREEZE, g.round + 1)
            end
        end
    end
end

-- ===== combat ===============================================================================================================
local function die(victim, killerSid, wIdx)
    victim.alive = false
    victim.hp = 0
    victim.jumpZ, victim.jumpVZ, victim.onGround = 0, 0, true
    victim.deaths = victim.deaths + 1
    spawnFx(victim.x, victim.y, teamColor(victim.team), false)
    local killer = ships[killerSid]
    pushFeed((killer and killer.name or '?') .. '  [' .. (weapons[wIdx] and weapons[wIdx].name or '?') .. ']  ' .. victim.name)
    if killer and killer.isLocal then
        killer.kills = killer.kills + 1
    elseif online and victim == me then
        net('K|' .. tostring(killerSid) .. '|' .. wIdx)
    end
    if victim == me then sendState() end
end

local function hurt(s, b)
    killTracer(b)
    s.hp = s.hp - (b.damage or weapons[b.w].dmg)
    s.flash = 0.08
    if s == me then V.dmg = 1 end
    if s.hp <= 0 then die(s, b.owner, b.w) elseif s == me then sendState() end
end

local function fireHitscan(owner, team, wIdx, x, y, ang, pitch, canDamage)
    local w = weapons[wIdx]
    local dx, dy = cos(ang), sin(ang)
    local startX, startY = x + dx * 24, y + dy * 24
    local horizontalRange = w.range * max(cos(pitch), 0.01)
    local wallDistance = horizontalRange
    for distance = 0, horizontalRange, 10 do
        if solidAt(floor((startX + dx * distance) / TS), floor((startY + dy * distance) / TS)) then
            wallDistance = max(0, distance - 10)
            break
        end
    end

    local hit, hitDistance
    hitDistance = wallDistance
    local source = ships[owner]
    local originZ = 1.6 + (source and source.jumpZ or 0)
    for _, target in ipairs(order) do
        if target.alive and target.team ~= team and target.sid ~= owner then
            local toX, toY = target.x - startX, target.y - startY
            local along = toX * dx + toY * dy
            local lateral2 = toX * toX + toY * toY - along * along
            local radius2 = SHIP_R * SHIP_R
            if along > 0 and lateral2 < radius2 then
                local contact = along - sqrt(radius2 - lateral2)
                local shotZ = originZ + contact / TS * math.tan(pitch)
                if contact < hitDistance and shotZ >= target.jumpZ and shotZ <= target.jumpZ + 1.8 then
                    hit, hitDistance = target, contact
                end
            end
        end
    end

    local endX, endY = startX + dx * hitDistance, startY + dy * hitDistance
    spawnTracer(owner, team, wIdx, startX, startY, endX, endY)
    if hit and canDamage and (hit.isLocal or (owner == meSid and hit.isBot)) then
        hurt(hit, { active = true, owner = owner, team = team, w = wIdx })
    end
end

local function setWeaponAnimation(action)
    V.anim = { action = action, elapsed = 0, weapon = me.weapon }
    if action == 'reloadInsert' then
        playCsSound('cstrike/weapons/' .. reloadSounds[me.weapon].shell)
    elseif action == 'reloadEnd' then
        playCsSound('cstrike/weapons/' .. reloadSounds[me.weapon].bolt)
    end
end

local function isReloading()
    return V.anim.action == 'reload' or V.anim.action == 'reloadStart' or
        V.anim.action == 'reloadInsert' or V.anim.action == 'reloadEnd'
end

local function beginReload()
    local w = weapons[me.weapon]
    local a = ammo[me.weapon]
    if not a or a.clip >= w.mag or a.reserve <= 0 or isReloading() then return end
    setWeaponAnimation(me.weapon == 3 and 'reloadStart' or 'reload')
    local sound = reloadSounds[me.weapon]
    if sound.out then playCsSound('cstrike/weapons/' .. sound.out) end
end

local function fireWeapon(s)
    local w = weapons[s.weapon]
    local seed = (floor(clock * 1000) + s.n * 131) % 100000
    local shotAngle = s.ang + (s == me and V.recoilYaw or 0)
    local shotPitch = s == me and max(-1.5698, min(1.5698, V.pitch + V.recoilPitch)) or 0
    if s == me then
        local a = ammo[s.weapon]
        if not a or a.clip <= 0 or isReloading() then return end
        a.clip = a.clip - 1
        setWeaponAnimation('shoot')
    end
    for i = 1, w.pellets do
        local ang = shotAngle + seededRand(seed, i) * w.spread
        fireHitscan(s.sid, s.team, s.weapon, s.x, s.y, ang, shotPitch, game.phase == PH_LIVE)
    end
    if s == me then
        V.recoilPitch = min(0.65, V.recoilPitch + w.recoil)
        V.recoilYaw = V.recoilYaw + seededRand(seed + 317, 1) * w.recoil * 0.32
        V.kick, V.muzzle = 1, 0.07
        playCsSound(w.sound)
        net(string.format('F|%d|%d|%d|%.3f|%d|%d|%.4f', s.weapon, floor(s.x), floor(s.y), shotAngle,
            floor(nowMs()), seed, shotPitch))
    elseif s.isBot then
        local volume = 1
        if me then
            local distance = sqrt((me.x - s.x) ^ 2 + (me.y - s.y) ^ 2)
            volume = max(0.12, 1 - distance / (VIEW_RANGE * 2))
        end
        playCsSound(w.sound, volume)
    end
end

local function transferAmmo(amount)
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if not a then return end
    local loaded = min(w.mag - a.clip, a.reserve, amount or w.mag)
    a.clip, a.reserve = a.clip + loaded, a.reserve - loaded
end

local function updateWeaponAnimation(dt)
    V.recoilPitch = max(0, V.recoilPitch - dt * 0.28)
    V.recoilYaw = V.recoilYaw * max(0, 1 - dt * 1.5)
    if V.anim.weapon ~= me.weapon then setWeaponAnimation('draw') end
    local anim = V.anim
    local clip = weaponClips[me.weapon][anim.action]
    if not clip then
        setWeaponAnimation('idle')
        return
    end
    if anim.action == 'idle' then
        anim.elapsed = anim.elapsed + dt
        return
    end

    anim.elapsed = anim.elapsed + dt
    local duration = max(0.01, (clip[3] - 1) / clip[4])
    if anim.action == 'reload' then
        local sound = reloadSounds[me.weapon]
        if not anim.clipInPlayed and anim.elapsed >= duration * 0.55 then
            anim.clipInPlayed = true
            playCsSound('cstrike/weapons/' .. sound.clipIn)
        end
        if not anim.boltPlayed and anim.elapsed >= duration * 0.88 then
            anim.boltPlayed = true
            playCsSound('cstrike/weapons/' .. sound.bolt)
        end
    end
    if anim.elapsed < duration then return end

    if anim.action == 'reload' then
        transferAmmo()
        setWeaponAnimation('idle')
    elseif anim.action == 'reloadStart' then
        setWeaponAnimation('reloadInsert')
    elseif anim.action == 'reloadInsert' then
        transferAmmo(1)
        local a = ammo[me.weapon]
        if a.clip < weapons[me.weapon].mag and a.reserve > 0 then
            setWeaponAnimation('reloadInsert')
        else
            setWeaponAnimation('reloadEnd')
        end
    else
        setWeaponAnimation('idle')
    end
end

local function plantBomb(x, y)
    if bomb.planted then return end
    bomb.planted, bomb.defused, bomb.x, bomb.y, bomb.plantMs = true, false, x, y, nowMs()
    pushFeed('THE CHARGE IS ARMED')
    spawnFx(x, y, 'FF3030', false)
end

local function defuseBomb()
    if not bomb.planted or bomb.defused then return end
    bomb.defused = true
    pushFeed('Bomb has been defused')
    spawnFx(bomb.x, bomb.y, '30FF60', false)
end

-- ===== bots =================================================================================================================
local function enemyInSight(b, range)
    local target, best = nil, range
    for _, e in ipairs(order) do
        if e.alive and e.team ~= b.team then
            local d = sqrt((e.x - b.x) ^ 2 + (e.y - b.y) ^ 2)
            if d < best and hasLOS(b.x, b.y, e.x, e.y) then target, best = e, d end
        end
    end
    return target, best
end

local function updateBot(b, dt)
    if not b.alive or game.phase ~= PH_LIVE then return end
    local w = weapons[b.weapon]
    local speed = BASE_SPEED * w.move * 0.72
    local target, dist = enemyInSight(b, 760)
    b.fireT = b.fireT - dt
    if target then
        local want = atan2(target.y - b.y, target.x - b.x)
        local d = angDiff(b.ang, want + b.aimErr)
        b.ang = b.ang + max(-6 * dt, min(6 * dt, d))
        b.thinkT = b.thinkT - dt
        if b.thinkT <= 0 then
            b.thinkT = getRandomFloat(0.5, 1.2)
            b.strafe = (getRandomInt(0, 1) == 0) and 1 or -1
            b.aimErr = getRandomFloat(-0.14, 0.14)
        end
        local mx, my = cos(want + 1.5708) * b.strafe * 0.7, sin(want + 1.5708) * b.strafe * 0.7
        if dist > w.range * 0.55 then mx, my = mx + cos(want), my + sin(want) end
        local len = sqrt(mx * mx + my * my)
        if len > 0 then moveShip(b, mx / len * speed * 0.6 * dt, my / len * speed * 0.6 * dt) end
        if b.fireT <= 0 and abs(d) < 0.12 then
            b.fireT = w.cd * getRandomFloat(1.0, 1.7) + 0.05
            fireWeapon(b)
        end
        return
    end

    -- no enemy in sight: walk to the objective
    local gx, gy, m
    if b.team == 1 and bomb.planted and not bomb.defused then
        gx, gy = bomb.x, bomb.y
    else
        gx, gy = siteCenter(b.goalSite)
        if b.team == 0 and bomb.planted then          -- guard the bomb
            gx, gy = bomb.x, bomb.y
        end
    end
    m = distMap(floor(gx / TS), floor(gy / TS))
    local dGoal = sqrt((gx - b.x) ^ 2 + (gy - b.y) ^ 2)

    if b.team == 0 and not bomb.planted and dGoal < SITE_RADIUS * 0.6 then
        b.botPlant = b.botPlant + dt                    -- planting: stand still
        if b.botPlant >= PLANT_TIME then plantBomb(b.x, b.y) end
        return
    end
    if b.team == 1 and bomb.planted and not bomb.defused and dGoal < 45 then
        b.botDefuse = b.botDefuse + dt
        if b.botDefuse >= DEFUSE_TIME then defuseBomb() end
        return
    end
    b.botPlant, b.botDefuse = 0, 0
    if dGoal < 70 and not (b.team == 0 and not bomb.planted) then return end
    local nx, ny = nextStep(b.x, b.y, m)
    if nx then
        local want = atan2(ny - b.y, nx - b.x)
        local dx, dy = nx - b.x, ny - b.y
        local len = sqrt(dx * dx + dy * dy)
        if len > 1 then moveShip(b, dx / len * speed * dt, dy / len * speed * dt) end
        b.ang = b.ang + max(-5 * dt, min(5 * dt, angDiff(b.ang, want)))
    end
end

-- ===== networking ===========================================================================================================
local function handleNet(sid, body)
    local kind = string.sub(body, 1, 1)
    local rest = string.sub(body, 3)
    local v = {}
    for part in string.gmatch(rest, '[^|]+') do table.insert(v, part) end
    if kind == 'S' then
        local team = tonumber(v[7])
        local s = ensureRemote(sid, team)
        s.lastSeen = clock
        local x, y = tonumber(v[1]), tonumber(v[2])
        if not (x and y) then return end
        local alive = v[5] == '1'
        if s.x < -400 then s.x, s.y = x, y end
        if s.alive and not alive then spawnFx(s.x, s.y, teamColor(s.team), false) end
        s.tx, s.ty = x, y
        local a = tonumber(v[3])
        if a then
            if not s.gotAng then s.ang, s.gotAng = a, true end
            s.tAng = a
        end
        s.hp, s.alive, s.weapon = tonumber(v[4]) or s.hp, alive, tonumber(v[6]) or s.weapon
        if team then s.team = team end
        s.kills, s.deaths = tonumber(v[8]) or s.kills, tonumber(v[9]) or s.deaths
        s.jumpZ = max(0, tonumber(v[10]) or s.jumpZ)
    elseif kind == 'F' then
        local s = ensureRemote(sid)
        local wIdx, x, y, ang, t, seed, pitch = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4]),
            tonumber(v[5]), tonumber(v[6]), tonumber(v[7]) or 0
        if not (wIdx and weapons[wIdx] and x and y and ang) then return end
        local w = weapons[wIdx]
        local volume = 1
        if me then
            local distance = sqrt((me.x - s.x) ^ 2 + (me.y - s.y) ^ 2)
            volume = max(0.12, 1 - distance / (VIEW_RANGE * 2))
        end
        playCsSound(w.sound, volume)
        for i = 1, w.pellets do
            fireHitscan(sid, s.team, wIdx, x, y, ang + seededRand(seed or 0, i) * w.spread, pitch, game.phase == PH_LIVE)
        end
    elseif kind == 'K' then
        local victim = ships[sid]
        local killerSid, wIdx = v[1], tonumber(v[2])
        local killer = ships[killerSid]
        if victim then
            victim.alive = false
            pushFeed((killer and killer.name or '?') .. '  [' .. (weapons[wIdx or 1] and weapons[wIdx or 1].name or '?') .. ']  ' .. victim.name)
            spawnFx(victim.x, victim.y, teamColor(victim.team), false)
        end
        if killerSid == meSid and me then me.kills = me.kills + 1 sendState() end
    elseif kind == 'P' then
        plantBomb(tonumber(v[1]) or 0, tonumber(v[2]) or 0)
        bomb.plantMs = tonumber(v[3]) or bomb.plantMs
    elseif kind == 'D' then
        defuseBomb()
    elseif kind == 'G' then
        -- the authority's heartbeat / round change. Only the current authority is trusted.
        if sid == authoritySid() then
            applyG(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[3]) or 0, tonumber(v[4]) or 0, tonumber(v[5]) or 0,
                tonumber(v[6]) or -1, v[7] or '', v[8] == '1', tonumber(v[9]) or 0, tonumber(v[10]) or 0, tonumber(v[11]) or 0, v[12] == '1')
        end
    end
end

local FUNCTION_STOP, FUNCTION_CONTINUE = _G.Function_Stop, _G.Function_Continue
function onMessageCharPlay(sid, message)
    local first = type(message) == 'table' and (message[1] or message[0]) or nil
    if type(first) ~= 'string' or string.sub(first, 1, #PREFIX) ~= PREFIX then
        return FUNCTION_CONTINUE
    end
    if sid ~= meSid then handleNet(sid, string.sub(first, #PREFIX + 1)) end
    return FUNCTION_STOP
end

-- ===== setup ================================================================================================================
function onCreate()
    addHaxeLibrary('FlxSpriteUtil', 'flixel.util')
    addHaxeLibrary('FlxPoint', 'flixel.math')
    if inRoom() then
        online = true
        addHaxeLibrary('GameClient', 'online')
        runHaxeCode([[
            createCallback('sendArena', function(payload:String) {
                if (GameClient.isConnected()) {
                    GameClient.send('charPlay', ['BL|' + payload, false]);
                }
            });
            createCallback('arenaName', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? sid : p.name;
            });
            createCallback('arenaSide', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? true : p.bfSide;
            });
        ]])
    end
    runHaxeCode([[
        createCallback('arenaCircle', function(tag:String, r:Int) {
            var s = game.modchartSprites.get(tag);
            if (s == null) return;
            s.makeGraphic(r * 2, r * 2, 0x00000000, true);
            FlxSpriteUtil.drawCircle(s, r, r, r, 0xFFFFFFFF);
            s.antialiasing = true;
        });
        // mouse look: the pointer is pulled back to the window center whenever it strays; we report the movement since last frame
        createCallback('csLookX', function() {
            FlxG.mouse.visible = false;
            var dx:Float = 0;
            var dy:Float = 0;
            try {
                var w = FlxG.stage.window;
                var mx:Float = FlxG.stage.mouseX;
                var my:Float = FlxG.stage.mouseY;
                var cx:Float = FlxG.stage.stageWidth / 2;
                var cy:Float = FlxG.stage.stageHeight / 2;
                var st = game.variables;
                var wait:Int = st.exists('csWait') ? st.get('csWait') : 0;
                if (wait > 0) {
                    // a warp is in flight: wait until the pointer has landed near the center (or give up after a few frames)
                    if ((Math.abs(mx - cx) < 60 && Math.abs(my - cy) < 60) || wait > 6) {
                        st.set('csWait', 0);
                        st.set('csLX', mx);
                        st.set('csLY0', my);
                    } else {
                        st.set('csWait', wait + 1);
                    }
                } else {
                    if (st.exists('csLX')) {
                        dx = mx - st.get('csLX');
                        dy = my - st.get('csLY0');
                    }
                    st.set('csLX', mx);
                    st.set('csLY0', my);
                    if (Math.abs(mx - cx) > 120 || Math.abs(my - cy) > 90) {
                        var kx:Float = w.width / FlxG.stage.stageWidth;
                        var ky:Float = w.height / FlxG.stage.stageHeight;
                        w.warpMouse(Std.int(cx * kx), Std.int(cy * ky));
                        st.set('csWait', 1);
                    }
                }
            } catch (e:Dynamic) {}
            game.variables.set('csLY', dy);
            return dx;
        });
        createCallback('csLookY', function() {
            var v = game.variables.get('csLY');
            return v == null ? 0 : v;
        });
        createCallback('csMouseBack', function() { FlxG.mouse.visible = true; });
    ]])
    setProperty('skipCountdown', true)
end

function onCreatePost()
    -- hide everything FNF; the 3D view is a full screen sprite with the raycaster shader on it
    setProperty('camHUD.visible', false)
    setProperty('camGame.visible', false)
    setProperty('boyfriend.visible', false)
    setProperty('dad.visible', false)
    setProperty('gf.visible', false)
    runHaxeCode('game.camGame.target = null; game.camGame.followLerp = 0; FlxG.mouse.visible = false;')
    setProperty('camZooming', false)
    meSid = online and getPlayerSelfSID() or 'me'

    -- the 3D view
    makeLuaSprite('csView', '', 0, 0)
    makeGraphic('csView', VIEW_W, VIEW_H, 'FFFFFF')
    setObjectCamera('csView', 'other')
    addLuaSprite('csView', true)
    V.shader = (initLuaShader and initLuaShader('cs3d_v2')) and true or false
    if V.shader then
        setSpriteShader('csView', 'cs3d_v2')
        setShaderSampler2D('csView', 'mapTex', 'bl_map')
        setShaderSampler2D('csView', 'modelDataTex', 'cstrike/generated/mesh/model_data_v2')
        setShaderSampler2D('csView', 'playerSkinTex', 'cstrike/generated/mesh/player_skin')
        setShaderSampler2D('csView', 'weaponSkinTex', 'cstrike/generated/mesh/weapon_skin')
        setShaderFloatArray('csView', 'uPlayerInfo0', { 0, 255, 1275, 837 })
        setShaderFloatArray('csView', 'uPlayerInfo1', { 7971, 255, 9246, 740 })
        setShaderFloatArray('csView', 'uWeaponMeshInfo0', { 60614, 413, 62679, 1103 })
        setShaderFloatArray('csView', 'uWeaponMeshInfo1', { 259013, 303, 260528, 1048 })
        setShaderFloatArray('csView', 'uWeaponMeshInfo2', { 447072, 445, 449297, 1119 })
        setShaderFloatArray('csView', 'uWeaponMeshInfo3', { 687644, 511, 690199, 1366 })
        setShaderFloatArray('csView', 'uWeaponFrameBase', { 65988, 263672, 452654, 694297 })
        setShaderFloatArray('csView', 'uWeaponAnim', { 0, 0, 0, 0 })
        for i = 0, NPL - 1 do
            setShaderFloatArray('csView', 'uP' .. i .. 'a', { 0, 0, 0, 0 })
            setShaderFloatArray('csView', 'uP' .. i .. 'b', { -1, 0, 0, 0 })
        end
        for i = 0, NBUL - 1 do setShaderFloatArray('csView', 'uB' .. i, { 0, 0, 0, 0 }) end
        setShaderFloatArray('csView', 'uSite', { SITES.A[1], SITES.A[2], SITES.B[1], SITES.B[2] })
    end

    for i = 1, MAX_TRACERS do
        tracers[i] = { active = false, owner = '', team = 0, w = 1, x = 0, y = 0, endX = 0, endY = 0, life = 0 }
    end

    -- players
    local humans = online and sortedSids() or {}
    local others = online and (#humans - 1) or 0
    botsOn = (not online) or others <= 0
    local myTeam = online and sideTeam(meSid) or 1
    me = createShip(meSid, online and shipName(meSid) or 'YOU', true, false, myTeam)
    me.weapon = 2
    for i, w in ipairs(weapons) do ammo[i] = { clip = w.mag, reserve = w.reserve } end
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon }
    if botsOn then
        local n = 0
        for team = 0, 1 do
            local have = (team == myTeam) and 1 or 0
            for i = 1, BOTS_PER_TEAM - have do
                n = n + 1
                createShip('bot' .. n, (team == 1 and 'DEF ' or 'RAID ') .. 'BOT ' .. i, true, true, team)
            end
        end
    end

    -- HUD (screen space)
    mkText('csScore', '', 0, 14, VIEW_W, 28, 'FFFFFF', 'center')
    mkText('csTimer', '', 0, 46, VIEW_W, 22, 'FFFFFF', 'center')
    mkText('csBanner', '', 0, 250, VIEW_W, 36, 'FFFFFF', 'center')
    mkText('csPlayers', '', 24, 24, 420, 15, 'FFFFFF', 'left')
    mkText('csFeed', '', VIEW_W - 460, 24, 440, 15, 'FFFFFF', 'right')
    mkText('csMy', '', 24, VIEW_H - 74, 700, 22, 'FFFFFF', 'left')
    mkText('csHint', 'WASD move   SPACE jump   mouse look   click shoot   R reload   E arm / disarm   1-4 weapon   Q detail: Balanced', 0, VIEW_H - 28, VIEW_W, 14, 'DDDDDD', 'center')
    mkRect('csBarBG', VIEW_W / 2 - 150, 560, 300, 14, '000000', 0.6, 'other')
    mkRect('csBar', VIEW_W / 2 - 150, 560, 1, 14, 'FFFFFF', 1, 'other')
    mkText('csBarT', '', 0, 536, VIEW_W, 18, 'FFFFFF', 'center')
    setProperty('csBarBG.visible', false)
    setProperty('csBar.visible', false)

    -- crosshair
    mkRect('csX1', VIEW_W / 2 - 16, VIEW_H / 2 - 1, 11, 2, 'FFFFFF', 0.85, 'other')
    mkRect('csX2', VIEW_W / 2 + 5, VIEW_H / 2 - 1, 11, 2, 'FFFFFF', 0.85, 'other')
    mkRect('csX3', VIEW_W / 2 - 1, VIEW_H / 2 - 16, 2, 11, 'FFFFFF', 0.85, 'other')
    mkRect('csX4', VIEW_W / 2 - 1, VIEW_H / 2 + 5, 2, 11, 'FFFFFF', 0.85, 'other')

    -- minimap (bottom right)
    local MM = MMS
    local mx0, my0 = VIEW_W - MAP_W * MM - 16, VIEW_H - MAP_H * MM - 40
    mkRect('csMMbg', mx0 - 3, my0 - 3, MAP_W * MM + 6, MAP_H * MM + 6, '000000', 0.7, 'other')
    for i, r in ipairs(FLOOR_RECTS) do
        mkRect('csMM' .. i, mx0 + r[1] * TS * MM, my0 + r[2] * TS * MM, r[3] * TS * MM, r[4] * TS * MM, '5A5A78', 1, 'other')
    end
    for name, _ in pairs(SITES) do
        local sx, sy = siteCenter(name)
        mkText('csMMT' .. name, name, mx0 + sx * MM - 10, my0 + sy * MM - 8, 20, 14, 'FF6A6A', 'center')
    end
    mkCircle('csMMbomb', 5, 'other')
    tint('csMMbomb', 'FF2020')
    setProperty('csMMbomb.visible', false)
    setProperty('csMMbg.alpha', 0.7)

    if not V.shader then
        setTextString('csBanner', 'SHADERS ARE OFF - turn on "Shaders" in the options (the 3D view is a shader)')
    elseif not botsOn then
        setTextString('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(Blue = Defenders = BF side, Orange = Raiders = Opponent side)')
    end
    sendState()
end

-- ===== frame ================================================================================================================
local function camTarget()
    if me.alive then return me end
    for _, s in ipairs(order) do if s.alive and s.team == me.team then return s end end
    return me
end

local function updateMe(dt, t, mxs, mys, live, frozen)
    -- mouse look (arrow keys turn as a fallback)
    local lx, ly = 0, 0
    if V.lookOK and type(_G.csLookX) == 'function' then
        local ok, dx = pcall(csLookX)
        if ok and type(dx) == 'number' then lx, ly = dx, (csLookY() or 0) else V.lookOK = false end
    end
    if keyboardJustPressed('Q') then
        renderQuality = renderQuality % #renderQualityNames + 1
        setTextString('csHint', 'WASD move   SPACE jump   mouse look   click shoot   R reload   E arm / disarm   1-4 weapon   Q detail: ' .. renderQualityNames[renderQuality])
    end
    if me.alive and game.phase ~= PH_MATCH then
        me.ang = me.ang + lx * 0.0026 + ((keyboardPressed('RIGHT') and 1 or 0) - (keyboardPressed('LEFT') and 1 or 0)) * 2.4 * dt
        me.ang = ((me.ang + PI) % (2 * PI)) - PI
        V.pitch = max(-1.5698, min(1.5698, V.pitch - ly * 0.0022))

        for i, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR' }) do
            if keyboardJustPressed(key) and me.weapon ~= i then
                me.weapon = i
                setWeaponAnimation('draw')
            end
        end
        if keyboardJustPressed('R') then beginReload() end

        if live and me.onGround and not keyboardPressed('E') and keyboardJustPressed('SPACE') then
            me.jumpVZ, me.onGround = JUMP_SPEED, false
            playCsSound('cstrike/player/pl_jump' .. getRandomInt(1, 2))
        end

        local fw = (keyboardPressed('W') and 1 or 0) - (keyboardPressed('S') and 1 or 0)
        local st = (keyboardPressed('D') and 1 or 0) - (keyboardPressed('A') and 1 or 0)
        local len = sqrt(fw * fw + st * st)
        local w = weapons[me.weapon]
        local site = inSite(me.x, me.y)
        local holding = keyboardPressed('E')
        local planting = live and me.onGround and me.team == 0 and not bomb.planted and site ~= nil and holding
        local defusing = live and me.onGround and me.team == 1 and bomb.planted and not bomb.defused and holding and
            ((me.x - bomb.x) ^ 2 + (me.y - bomb.y) ^ 2) < 55 ^ 2

        local oldX, oldY = me.x, me.y
        if not frozen and not planting and not defusing and len > 0 then
            local sp = BASE_SPEED * w.move
            local ca, sa = cos(me.ang), sin(me.ang)
            local dx, dy = ca * fw - sa * st, sa * fw + ca * st
            moveShip(me, dx / len * sp * dt, dy / len * sp * dt)
        end
        if me.onGround then
            me.stepDistance = me.stepDistance + sqrt((me.x - oldX) ^ 2 + (me.y - oldY) ^ 2)
            if me.stepDistance >= FOOTSTEP_DISTANCE then
                me.stepDistance = me.stepDistance - FOOTSTEP_DISTANCE
                playCsSound('cstrike/player/pl_step' .. getRandomInt(1, 4), 0.7)
            end
        end
        if not me.onGround then
            me.jumpZ = me.jumpZ + me.jumpVZ * dt
            me.jumpVZ = me.jumpVZ - GRAVITY * dt
            if me.jumpZ <= 0 then
                me.jumpZ, me.jumpVZ, me.onGround = 0, 0, true
            end
        end

        me.fireT = me.fireT - dt
        if live and not planting and not defusing then
            local pressed = (w.auto and mousePressed('left')) or mouseClicked('left') or (w.auto and keyboardPressed('J'))
            if pressed then
                local canInterruptShellReload = me.weapon == 3 and V.anim.action == 'reloadInsert'
                if canInterruptShellReload then setWeaponAnimation('idle') end
                if ammo[me.weapon].clip <= 0 then
                    beginReload()
                elseif not isReloading() and me.fireT <= 0 then
                    me.fireT = w.cd
                    fireWeapon(me)
                end
            end
        end

        -- charge arm / disarm progress
        if planting and len == 0 then
            plantProg = plantProg + dt
            if plantProg >= PLANT_TIME then
                plantBomb(me.x, me.y)
                net(string.format('P|%d|%d|%d', floor(me.x), floor(me.y), floor(nowMs())))
                plantProg = 0
            end
        else
            plantProg = 0
        end
        if defusing then
            defuseProg = defuseProg + dt
            if defuseProg >= DEFUSE_TIME then
                defuseBomb()
                net('D|1')
                defuseProg = 0
            end
        else
            defuseProg = 0
        end
    else
        plantProg, defuseProg = 0, 0
    end
end

local function updateWorld(dt, t, mxs, mys, live, frozen)
    if botsOn then
        for _, s in ipairs(order) do if s.isBot then updateBot(s, dt) end end
    end

    -- remote ships glide to the last position we heard of
    local k = min(1, dt * 14)
    for _, s in ipairs(order) do
        if not s.isLocal then
            s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
            s.ang = s.ang + (((s.tAng - s.ang + PI) % (2 * PI)) - PI) * k
        end
    end

end

local function updateTracers(dt, t, mxs, mys, live, frozen)
    for _, b in ipairs(tracers) do
        if b.active then
            b.life = b.life - dt
            if b.life <= 0 then killTracer(b) end
        end
    end
end

local function updateSpotting(dt, t, mxs, mys, live, frozen)
    -- who can my team see? (line of sight, shared between teammates)
    spotTimer = spotTimer + dt
    if spotTimer >= 0.1 then
        spotTimer = 0
        for _, e in ipairs(order) do
            if e.team ~= me.team and e.alive then
                for _, f in ipairs(order) do
                    if f.team == me.team and f.alive and f.x > -400 and e.x > -400 then
                        local dx, dy = e.x - f.x, e.y - f.y
                        if dx * dx + dy * dy < VIEW_RANGE ^ 2 and hasLOS(f.x, f.y, e.x, e.y) then
                            e.spotUntil = clock + 0.35
                            break
                        end
                    end
                end
            end
        end
    end

end

local TANH, ASPECT = 0.85, 16 / 9
local function setU(name, a, b, c, d) setShaderFloatArray('csView', name, { a, b, c, d }) end

local function weaponAnimationFrames(weapon, useLocalAnimation)
    local anim = useLocalAnimation and V.anim or { action = 'idle', elapsed = clock }
    local clip = weaponClips[weapon][anim.action] or weaponClips[weapon].idle
    local sourceFrame = anim.elapsed * clip[4]
    if clip[5] then
        sourceFrame = sourceFrame % clip[3]
    else
        sourceFrame = min(sourceFrame, clip[3] - 1)
    end
    local frame = sourceFrame * (clip[2] - 1) / max(clip[3] - 1, 1)
    local first = floor(frame)
    local blend = frame - first
    local nextFrame = first + 1
    if nextFrame >= clip[2] then
        if clip[5] then nextFrame = 0 else nextFrame, blend = first, 0 end
    end
    return clip[1] + first, clip[1] + nextFrame, blend
end

local function updateCamera(dt, t, mxs, mys, live, frozen)
    if not V.shader then return end
    local ct = camTarget()
    -- walk cycle of everybody (from the movement we actually see)
    for _, s in ipairs(order) do
        if s.px < -400 then s.px, s.py = s.x, s.y end
        local d = sqrt((s.x - s.px) ^ 2 + (s.y - s.py) ^ 2)
        s.px, s.py = s.x, s.y
        local sp = min(1, (d / max(dt, 0.001)) / (BASE_SPEED * 0.9))
        s.speed = s.speed + (sp - s.speed) * min(1, dt * 10)
        s.walk = s.walk + d / TS * 5.2
    end
    V.kick = max(0, V.kick - dt * 7)
    V.muzzle = max(0, V.muzzle - dt)
    V.dmg = max(0, V.dmg - dt * 1.6)
    local mine = (ct == me)
    local cameraYaw = ct.ang + (mine and V.recoilYaw or 0)
    local pitch = mine and max(-1.5698, min(1.5698, V.pitch + V.recoilPitch)) or 0
    local eye = 1.6 + ct.jumpZ + sin(ct.walk * 2) * 0.025 * ct.speed
    if not ct.alive then eye = 0.5 end
    local pulse = 0.5 + 0.5 * sin(clock * (bomb.planted and (8 + 14 * min(1, (nowMs() - bomb.plantMs) / BOMB_MS)) or 8))

    setU('uCam', ct.x / TS, ct.y / TS, cameraYaw, pitch)
    setU('uSt', clock, eye, mine and V.kick or 0, ct.weapon - 1)
    local frameA, frameB, frameBlend = weaponAnimationFrames(ct.weapon, mine)
    setU('uWeaponAnim', frameA, frameB, frameBlend, 0)
    local displayAction = mine and V.anim.action or 'idle'
    local screenBounds = weaponScreenBounds[ct.weapon][displayAction] or weaponScreenBounds[ct.weapon].idle
    setU('uWeaponScreenBounds', screenBounds[1], screenBounds[2], screenBounds[3], screenBounds[4])
    setU('uView', sin(ct.walk) * 0.012 * ct.speed, -abs(sin(ct.walk)) * 0.012 * ct.speed, ct.team, renderQuality)
    setU('uFx', mine and V.dmg or 0, (mine and V.muzzle > 0) and (V.muzzle / 0.07) or 0, ct.alive and 0 or 1, pulse)
    setU('uBomb', bomb.x / TS, bomb.y / TS, (bomb.planted and not bomb.defused) and 1 or 0, 0)

    -- other soldiers
    local slots = 0
    for _, s in ipairs(order) do
        if s ~= ct and s.alive and s.x > -400 and slots < NPL then
            setU('uP' .. slots .. 'a', s.x / TS, s.y / TS, s.ang, s.walk)
            setU('uP' .. slots .. 'b', s.team, s.speed, s.flash > 0 and 1 or 0, s.jumpZ)
            slots = slots + 1
        end
    end
    for i = slots, V.lastSlots - 1 do setU('uP' .. i .. 'b', -1, 0, 0, 0) end
    V.lastSlots = slots

    -- tracers
    local nb = 0
    for _, b in ipairs(tracers) do
        if b.active and nb < NBUL then
            setU('uB' .. nb, b.x / TS, b.y / TS, b.endX / TS, b.endY / TS)
            nb = nb + 1
        end
    end
    for i = nb, V.lastTracer - 1 do setU('uB' .. i, 0, 0, 0, 0) end
    V.lastTracer = nb

    -- name tags above teammates (projected by hand, only with line of sight)
    local ca, sa = cos(cameraYaw), sin(cameraYaw)
    local cp, sp2 = cos(pitch), sin(pitch)
    for _, s in ipairs(order) do
        local show = false
        if s ~= ct and s.alive and s.team == ct.team and s.x > -400 and ct.alive then
            local vx, vy = (s.x - ct.x) / TS, (s.y - ct.y) / TS
            local fd, sd = vx * ca + vy * sa, -vx * sa + vy * ca
            local dz = 2.0 - eye
            local F, U = fd * cp + dz * sp2, -fd * sp2 + dz * cp
            if F > 0.4 and hasLOS(ct.x, ct.y, s.x, s.y) then
                local sx = VIEW_W / 2 + (sd / F) / TANH * (VIEW_W / 2)
                local sy = VIEW_H / 2 - (U / F) / (TANH / ASPECT) * (VIEW_H / 2)
                if sx > 0 and sx < VIEW_W and sy > 0 and sy < VIEW_H then
                    show = true
                    setProperty(s.label .. '.x', sx - 80)
                    setProperty(s.label .. '.y', sy - 10)
                end
            end
        end
        setProperty(s.label .. '.visible', show)
    end
end

local function updateNetwork(dt, t, mxs, mys, live, frozen)
    -- network
    if online then
        sendTimer = sendTimer + dt
        if sendTimer >= SEND_DT then sendTimer = 0 sendState() end
        seenCheck = seenCheck + dt
        if seenCheck >= 1 then
            seenCheck = 0
            local present = {}
            for _, sid in ipairs(sortedSids()) do present[sid] = true end
            for i = #order, 1, -1 do
                local s = order[i]
                if not s.isLocal and not present[s.sid] and clock - s.lastSeen > 3 then removeShip(s) end
            end
        end
    end

end

local function updateBombAndMap(dt, t, mxs, mys, live, frozen)
    local mx0, my0 = VIEW_W - MAP_W * MMS - 16, VIEW_H - MAP_H * MMS - 40
    if bomb.planted and not bomb.defused then
        setProperty('csMMbomb.visible', true)
        setProperty('csMMbomb.x', mx0 + bomb.x * MMS - 5)
        setProperty('csMMbomb.y', my0 + bomb.y * MMS - 5)
    else
        setProperty('csMMbomb.visible', false)
    end
    for _, s in ipairs(order) do
        local show = s.alive and s.x > -400 and isSpotted(s)
        setProperty(s.dot .. '.visible', show)
        if show then
            setProperty(s.dot .. '.x', mx0 + s.x * MMS - 4)
            setProperty(s.dot .. '.y', my0 + s.y * MMS - 4)
        end
    end
end

local function updateHud(dt, t, mxs, mys, live, frozen)
    -- HUD text
    setTextString('csScore', string.format('DEF  %d   :   %d  RAID      ROUND %d', game.scoreCT, game.scoreT, max(1, game.round)))
    local timerText = ''
    if game.phase == PH_FREEZE then
        timerText = string.format('GET READY  %.1f', max(0, (game.phaseMs + FREEZE_MS - t) / 1000))
    elseif game.phase == PH_LIVE then
        if bomb.planted and not bomb.defused then
            timerText = string.format('CHARGE  %.1f', max(0, (bomb.plantMs + BOMB_MS - t) / 1000))
        else
            local left = max(0, (game.phaseMs + ROUND_MS - t) / 1000)
            timerText = string.format('%d:%02d', floor(left / 60), floor(left % 60))
        end
    end
    setTextString('csTimer', timerText)
    local list = {}
    for _, s in ipairs(order) do table.insert(list, s) end
    table.sort(list, function(a, b) if a.team ~= b.team then return a.team > b.team end return a.kills > b.kills end)
    local lines = {}
    for _, s in ipairs(list) do
        table.insert(lines, string.format('%s %s   %d / %d%s', s.team == 1 and 'DEF' or 'RAID', s.name, floor(s.kills), floor(s.deaths), s.alive and '' or '   (dead)'))
    end
    setTextString('csPlayers', table.concat(lines, '\n'))
    for i = #feed, 1, -1 do if feed[i].untilT < clock then table.remove(feed, i) end end
    local fl = {}
    for _, f in ipairs(feed) do table.insert(fl, f.text) end
    setTextString('csFeed', table.concat(fl, '\n'))
    local currentAmmo = ammo[me.weapon]
    setTextString('csMy', me.alive and string.format('%s   HP %d   [%s]   %d / %d', teamName(me.team),
        floor(max(0, me.hp)), weapons[me.weapon].name, currentAmmo.clip, currentAmmo.reserve)
        or 'ELIMINATED - spectating your team until the next round')

    local prog, label = 0, ''
    if plantProg > 0 then prog, label = plantProg / PLANT_TIME, 'ARMING THE CHARGE  (stand still, hold E)' end
    if defuseProg > 0 then prog, label = defuseProg / DEFUSE_TIME, 'DISARMING  (hold E)' end
    setProperty('csBarBG.visible', prog > 0)
    setProperty('csBar.visible', prog > 0)
    if prog > 0 then setGraphicSize('csBar', max(1, 300 * prog), 14) end
    setTextString('csBarT', label)
    if me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and inSite(me.x, me.y) and plantProg == 0 then
        setTextString('csBarT', 'HOLD E TO ARM THE CHARGE')
    end

end

function onUpdate(elapsed)
    if not me then return end
    local dt = min(elapsed, 0.05)
    clock = clock + dt
    local t = nowMs()
    setProperty('camZooming', false)

    local mxs, mys = 0, 0

    local live = game.phase == PH_LIVE
    local frozen = game.phase == PH_FREEZE or game.phase == PH_WAIT

    for _, s in ipairs(order) do
        if s.flash > 0 then s.flash = s.flash - dt end
        if s.fireT > 0 and s ~= me then s.fireT = s.fireT - dt end
    end

    updateMe(dt, t, mxs, mys, live, frozen)
    updateWeaponAnimation(dt)
    updateWorld(dt, t, mxs, mys, live, frozen)
    updateTracers(dt, t, mxs, mys, live, frozen)
    updateSpotting(dt, t, mxs, mys, live, frozen)
    updateCamera(dt, t, mxs, mys, live, frozen)
    updateNetwork(dt, t, mxs, mys, live, frozen)

    -- round state machine (only the authority drives it; everybody else follows its G messages)
    if authoritySid() == meSid then
        authorityTick()
        hbTimer = hbTimer + dt
        if hbTimer >= 2 then hbTimer = 0 broadcastG() end
    end

    updateBombAndMap(dt, t, mxs, mys, live, frozen)
    updateHud(dt, t, mxs, mys, live, frozen)

    -- match over: leave after a few seconds
    if game.phase == PH_MATCH and not endedSong and clock - matchOverClock > 8 then
        endedSong = true
        endSong()
    end
end

function onGameOver() return FUNCTION_STOP end

function onDestroy()
    if type(_G.csMouseBack) == 'function' then pcall(csMouseBack) end
end
