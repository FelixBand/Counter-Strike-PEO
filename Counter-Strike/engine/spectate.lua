-- spectator cameras (dlls/observer.cpp, the client's view of a dead player): your own death, the six cameras of the original and the
-- security cameras of a map. Everything ends in V.cam: where the view is when it is not somebody's eye (nil = it is).
-- mp_forcecamera (host): 0 = watch anybody and fly free (off by default: type /mp_forcecamera 0), 1 = only your team while it has survivors (the default), 2 = only your team in first person while it has survivors
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

cvar('cl_rollangle', 0, { min = 0, max = 10, float = true, own = true, help = 'degrees the view leans while strafing' })
cvar('spec_mode', 4, { min = 1, max = 6, own = true,
    help = 'spectator camera (SPACE): 1 locked chase, 2 free chase, 3 free look, 4 first person, 5 free overview, 6 chase overview' })

local LOCKED, CHASE, ROAM, EYE, MAP, MAPCHASE = 1, 2, 3, 4, 5, 6
local NAME = { 'Locked Chase Cam', 'Free Chase Cam', 'Free Look', 'First Person', 'Free Overview', 'Chase Overview' }
local NEXT = { CHASE, EYE, MAP, ROAM, MAPCHASE, LOCKED }
local DEATH_TIME, CHASE_DIST, FLY_SPEED = 2.0, 112, 500     -- (sv_spectatormaxspeed 500)

SPEC = { yaw = 0, pitch = 0, x = 0, y = 0, z = 0, vx = 0, vy = 0, vz = 0, mx = 0, my = 0, wide = 0 }
local cam = { duck = false, speed = 0, alive = true }       -- the one camera (it stands in for a player, so jumpZ and ang as well)

local function force() return RP.replay and 0 or CV.mp_forcecamera or 0 end

local function ownTeamDead()
    if noTeams() or not me then return true end
    for _, s in ipairs(order or {}) do
        if s.team == me.team and s.alive then return false end
    end
    return true
end

function SPEC.may(s)                                        -- may the dead watch this player?
    return force() == 0 or noTeams() or s.team == me.team or ownTeamDead()
end

local function allowed(mode)
    local target = V.specTarget
    if target and target.team ~= me.team and ownTeamDead() then
        return true
    end
    return force() == 0 and (mode < MAP or V.radar) or force() == 1 and (mode <= CHASE or mode == EYE) or mode == EYE
end

function SPEC.mode()                                        -- the camera in use (nobody left to watch: fly around, or stay at your body)
    if not V.specTarget then return force() == 0 and ROAM or CHASE end
    return allowed(CV.spec_mode) and CV.spec_mode or EYE
end

function SPEC.watching() return not me.alive and clock - me.deadAt >= DEATH_TIME end

-- the big map is shown now
function SPEC.overview() return SPEC.mode() >= MAP and SPEC.watching() and game.phase ~= PH_MATCH end

local function place(x, y, z, yaw, pitch)
    cam.x, cam.y, cam.z, cam.jumpZ, cam.ang, cam.pitch = x, y, z, z - EYE_STAND, yaw, pitch
    V.cam = cam
    return cam
end

-- V_GetChaseOrigin: behind the point, as far as the walls allow
local function chase(x, y, z, yaw, pitch, dist)
    local cp = cos(pitch)
    local t = BSP.trace(0, x, y, z, x - cos(yaw) * cp * dist, y - sin(yaw) * cp * dist, z - sin(pitch) * dist)
    if t.startsolid then return place(x, y, z, yaw, pitch) end
    return place(t.x + t.nx * 4, t.y + t.ny * 4, t.z + t.nz * 4, yaw, pitch)
end

function bodyZ(s)                                           -- the feet as they are drawn: who is shot in the air falls first (gravity 800)
    return s.alive and s.jumpZ or s.jumpZ + max(0, (s.fall or 0) - 400 * (clock - s.deadAt) ^ 2)
end

local function turn(from, to, step)                         -- V_SmoothInterpolateAngles: 120 degrees a second
    local d = angDiff(from, to)
    return from + max(-step, min(step, d))
end

-- V_GetDeathCam: out of the head, back from the body, and round to the killer
local function deathCam(dt)
    if SPEC.diedAt ~= me.deadAt then 
        SPEC.diedAt, SPEC.back, SPEC.yaw, SPEC.pitch, SPEC.was, SPEC.last = me.deadAt, 0, me.ang, V.pitch, nil, nil
    end
    SPEC.back = min(168, max(SPEC.back, 40) + 96 * dt)
    local z, k = bodyZ(me) + 24, V.killer
    local yaw, pitch = SPEC.yaw, -1.2                       -- nobody did it: down at the body
    if k and k.x > -400 then
        local dx, dy = k.x - me.x, k.y - me.y
        yaw, pitch = atan2(dy, dx), atan((k.jumpZ + 36 - z) / max(1, sqrt(dx * dx + dy * dy)))
    end
    SPEC.yaw, SPEC.pitch = turn(SPEC.yaw, yaw, 2.1 * dt), SPEC.pitch + max(-2.1 * dt, min(2.1 * dt, pitch - SPEC.pitch))
    return chase(me.x, me.y, z, SPEC.yaw, SPEC.pitch, SPEC.back)
end

local function startAt(x, y, z, yaw, pitch)
    SPEC.x, SPEC.y, SPEC.z, SPEC.yaw, SPEC.pitch, SPEC.vx, SPEC.vy, SPEC.vz = x, y, z, yaw, pitch, 0, 0, 0
end

-- once a frame, before the view is drawn: the camera for it, or nil when it is the eye of ct
function SPEC.camera(ct)
    local dt = min(0.1, max(0, clock - (SPEC.at or clock)))
    SPEC.at, V.cam = clock, nil
    local view = V.mapView
    if view then                                            -- a monitor in the wall was used
        if me.alive and clock < view.untilT then return place(view.x, view.y, view.z, view.yaw, view.pitch) end
        V.mapView = nil
    end
    if me.alive then return end
    if not SPEC.watching() then
        if me.x > -400 then return deathCam(dt) end
        return
    end
    if ct == me and me.x <= -400 then return end            -- (not in the match yet, and nobody to watch)
    local mode = SPEC.mode()
    local eyeZ = ct.jumpZ + (ct.duck and EYE_DUCK or EYE_STAND)
    if SPEC.was ~= mode then
        local l = SPEC.last
        if mode == ROAM and l then startAt(l.x, l.y, l.z, l.yaw, l.pitch)
        elseif mode == ROAM then startAt(ct.x, ct.y, eyeZ, ct.ang, ct.pitch or 0)
        elseif mode == CHASE then SPEC.yaw, SPEC.pitch = ct.ang, -0.2 end
        if mode == MAP then SPEC.mx, SPEC.my = ct.x, ct.y end
        SPEC.was, SPEC.lockYaw, SPEC.lockPitch = mode, ct.ang, ct.pitch or 0
    end
    if mode == ROAM then
        place(SPEC.x, SPEC.y, SPEC.z, SPEC.yaw, SPEC.pitch)
    elseif mode == CHASE then
        chase(ct.x, ct.y, eyeZ, SPEC.yaw, SPEC.pitch, CHASE_DIST)
    elseif mode ~= EYE or not ct.alive then
        SPEC.lockYaw = turn(SPEC.lockYaw, ct.ang, 2.1 * dt)
        SPEC.lockPitch = SPEC.lockPitch + max(-2.1 * dt, min(2.1 * dt, (ct.pitch or 0) - SPEC.lockPitch))
        chase(ct.x, ct.y, ct.alive and eyeZ or ct.jumpZ + 24, SPEC.lockYaw, SPEC.lockPitch, CHASE_DIST)
    end
    local l = SPEC.last or {}
    SPEC.last = l
    if V.cam then l.x, l.y, l.z, l.yaw, l.pitch = cam.x, cam.y, cam.z, cam.ang, cam.pitch
    else l.x, l.y, l.z, l.yaw, l.pitch = ct.x, ct.y, eyeZ, ct.ang, ct.pitch or 0 end
    return V.cam
end

-- who hears, and whose place the radar shows
function SPEC.ear() return V.cam or camTarget() end
function SPEC.radarAt()
    if V.cam and SPEC.was == ROAM and SPEC.watching() then return cam end
    return camTarget()
end

-- the dead player's keys (updateMe)
function SPEC.input(dt, lx, ly)
    local mode = SPEC.mode()
    if tapped('SPACE') then
        local want = NEXT[mode]
        while not allowed(want) do want = NEXT[want] end
        cvarSet('spec_mode', want)
        return
    end
    local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
    local step = clicked('left') and 1 or clicked('right') and -1 or 0
    if mode >= MAP and wheel ~= 0 then SPEC.wide = max(500, min(SPEC.widest(), SPEC.wide * (wheel > 0 and 0.8 or 1.25)))
    elseif wheel ~= 0 and step == 0 then step = wheel > 0 and -1 or 1 end
    if step ~= 0 then
        cycleSpectator(step)
        local s = V.specTarget
        if s and mode == ROAM then startAt(s.x, s.y, s.jumpZ + EYE_STAND, s.ang, s.pitch or 0)
        elseif s and mode == MAP then SPEC.mx, SPEC.my = s.x, s.y end
    end
    if mode == CHASE or mode == ROAM then
        SPEC.yaw = ((SPEC.yaw + lx * 0.0022 + PI) % (2 * PI)) - PI
        SPEC.pitch = max(-1.55, min(1.55, SPEC.pitch - ly * 0.0022))
    end
    if mode ~= ROAM and mode ~= MAP then return end
    local fw = (down('W') and 1 or 0) - (down('S') and 1 or 0)
    local st = (down('D') and 1 or 0) - (down('A') and 1 or 0)
    if type(inputMove) == 'function' then fw, st = inputMove(fw, st) elseif TOUCH then fw, st = touchMove(fw, st) end
    if mode == MAP then
        SPEC.mx = max(0, min(BSP.radarW / MMS, SPEC.mx + st * SPEC.wide * dt))
        SPEC.my = max(0, min(BSP.radarH / MMS, SPEC.my - fw * SPEC.wide * dt))
        return
    end
    local v = down('SHIFT') and FLY_SPEED * 0.52 or FLY_SPEED
    local ca, sa, cp, sp = cos(SPEC.yaw), sin(SPEC.yaw), cos(SPEC.pitch), sin(SPEC.pitch)
    local k = min(1, dt * 8)                                -- (gets going and stops softly; it flies through walls, like the original)
    SPEC.vx = SPEC.vx + ((ca * cp * fw - sa * st) * v - SPEC.vx) * k
    SPEC.vy = SPEC.vy + ((sa * cp * fw + ca * st) * v - SPEC.vy) * k
    SPEC.vz = SPEC.vz + (sp * fw * v - SPEC.vz) * k
    SPEC.x, SPEC.y, SPEC.z = SPEC.x + SPEC.vx * dt, SPEC.y + SPEC.vy * dt, SPEC.z + SPEC.vz * dt
end

-- ===== the overview: the radar, as big as the screen allows, square and with north up =====
function SPEC.widest() return max(BSP.radarW, BSP.radarH) / MMS * 0.52 end

-- left, top, size on screen and map units from the middle to the edge; nil = the normal radar. Sizes the picture when that changes.
function SPEC.radarBox()
    local on = SPEC.overview()
    local size = CS_SCREEN_H - 190
    local key = on and CS_SCREEN_W * 10000 + CS_SCREEN_H or 0
    if key ~= (SPEC.boxKey or 0) then
        SPEC.boxKey = key
        local d = on and size or V.radarD
        setProperty('csRadar.scale.x', d / V.radarD)
        setProperty('csRadar.scale.y', d / V.radarD)
        updateHitbox('csRadar')
        SPEC.bx, SPEC.by = CS_SCREEN_ORIGIN_X + (CS_SCREEN_W - size) / 2, CS_SCREEN_ORIGIN_Y + 34
        setProperty('csRadar.x', on and SPEC.bx or MM_X)
        setProperty('csRadar.y', on and SPEC.by or MM_Y)
        setProperty('csMMme.x', (on and SPEC.bx or MM_X) + d / 2 - 5)
        setProperty('csMMme.y', (on and SPEC.by or MM_Y) + d / 2 - 5)
        if on and SPEC.wide == 0 then SPEC.wide = SPEC.widest() * 0.8 end
    end
    local me5 = not (on and SPEC.mode() == MAP)
    if SPEC.dot ~= me5 then SPEC.dot = me5 setProperty('csMMme.visible', me5) end
    if not on then return end
    if SPEC.mode() == MAP then return SPEC.bx, SPEC.by, size, SPEC.wide, SPEC.mx, SPEC.my end
    local ct = camTarget()
    return SPEC.bx, SPEC.by, size, SPEC.wide, ct.x, ct.y
end

-- ===== the panel at the bottom =====
function SPEC.title() return NAME[SPEC.mode()] end
local CLICK = 'LEFT / RIGHT CLICK: PLAYER   SPACE: CAMERA'
local KEYS = { CLICK, CLICK, 'WASD: FLY   CLICK: PLAYER   SPACE: CAMERA', CLICK, 'WASD   WHEEL: ZOOM   CLICK: PLAYER   SPACE: CAMERA', 'WHEEL: ZOOM   CLICK: PLAYER   SPACE: CAMERA' }
function SPEC.keys()
    local target = V.specTarget
    if force() == 2 and not (target and target.team ~= me.team and ownTeamDead()) then
        return 'LEFT / RIGHT CLICK, WHEEL: OTHER PLAYER'
    end
    return KEYS[SPEC.mode()]
end

GM.on('help', function(say)
    say('SPECTATING: SPACE next camera  /spec_mode 1-6  left / right click: other player  /mp_forcecamera 0-2 (host; 0 lets you watch anybody, 1/2 also let you watch opponents after your whole team is dead)     VIEW: /cl_rollangle 0-10', 145)
end, true)

-- ===== what a guest does not know about the host's bots: rounds left and how far they look up or down =====
-- KS|sid,clip,reserve,pitch;...   four times a second, only while somebody dead may be watching; a replay always gets it
local since, count = 0, 0
GM.on('netTick', function(dt)
    since = since + dt
    if since < 0.25 or not isBotAuthority() then return end
    since, count = 0, count + 1
    local dead = false
    for _, s in ipairs(order) do dead = dead or not (s.isBot or s.isLocal or s.alive) end
    if not dead and not RP.rec then return end
    local list
    for _, s in ipairs(order) do
        if s.isBot and s.alive then
            local rec = string.format('%s,%d,%d,%.2f', s.sid, floor(s.clip or 0), floor(s.reserve or 0), s.pitch or 0)
            if rec ~= s.specRec or count % 8 == 0 then      -- (all of them every two seconds: a message can get lost)
                s.specRec, list = rec, list or {}
                list[#list + 1] = rec
            end
        end
    end
    if not list then return end
    if dead then net('KS|' .. table.concat(list, ';')) else RP.tap(meSid, 'KS|' .. table.concat(list, ';')) end
end, true)

onNet('KS', function(sid, v)
    if sid ~= authoritySid() or (isBotAuthority() and not RP.replay) then return end
    for bot, clip, reserve, pitch in string.gmatch(v[1] or '', '([%w_]+),(%d+),(%d+),(%-?[%d%.]+)') do
        local s = ships[bot]
        pitch = tonumber(pitch)
        if s and s.isBot and pitch then
            s.clip, s.reserve = min(999, tonumber(clip)), min(999, tonumber(reserve))
            s.targetPitch, s.pitchAt = max(-1.55, min(1.55, pitch)), clock
        end
    end
end)
