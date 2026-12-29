-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== soldiers ==============================================================================================================
function resetBody(s)
    s.hp, s.alive = MAX_HP, true
    s.vx, s.vy, s.jumpZ, s.jumpVZ, s.onGround, s.duck, s.eye = 0, 0, 0, 0, true, false, EYE_STAND
    s.slow, s.stamina, s.duckT = 1, 0, 0
    s.cycle, s.stepWait, s.speed, s.moveYaw = 0, 0, 0, s.ang
    s.shotAt, s.reloadUntil, s.deadAt, s.headshot, s.walking = -10, 0, 0, false, false
    s.botPlant, s.botDefuse, s.thinkT, s.seenFor, s.burst, s.fireT, s.spotUntil = 0, 0, 0, 0, 0, 0, 0
    s.hullDuck, s.nav = false, nil
    s.drownDmg, s.drownBack = 0, 0
    s.ladder, s.ladderWant, s.ladderCool = nil, 0, 0
    s.pitch, s.targetPitch, s.eye, s.targetEye, s.zoom = 0, 0, EYE_STAND, EYE_STAND, 0
    s.specAnim = nil
end

function createShip(sid, name, isLocal, isBot, team)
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
    mkIcon(s.dot, 'dot', -500, -500)
    tint(s.dot, teamColor(team))
    setProperty(s.dot .. '.visible', false)
    ships[sid] = s
    table.insert(order, s)
    return s
end

function removeShip(s)
    removeLuaSprite(s.dot, true)
    ships[s.sid] = nil
    for i, o in ipairs(order) do if o == s then table.remove(order, i) break end end
end

-- a gamemode without teams (the sandbox: GM.cur.noTeams) has players who are all on their own: nobody is a friend, everybody a target.
-- s.team stays what it was (a body class: which spawn points, which legs), it only stops meaning "on my side".
function noTeams() return GM ~= nil and GM.cur ~= nil and GM.cur.noTeams == true end
function allied(a, b) return a == b or (not noTeams() and a.team == b.team) end       -- the same side (every player is allied with himself)
function hostile(a, b) return a ~= b and (noTeams() or a.team ~= b.team) end           -- somebody to shoot at

function isSpotted(s)               -- the radar: any teammate has line of sight
    if not me or allied(s, me) then return true end
    return s.spotUntil > clock
end

function ensureRemote(sid, team)
    local s = ships[sid]
    if s then return s end
    return createShip(sid, shipName(sid), false, false, team or sideTeam(sid))
end

function spawnTracer(x, y, z, endX, endY, endZ)
    for _, b in ipairs(tracers) do
        if not b.active then
            b.active, b.x, b.y, b.z, b.endX, b.endY, b.endZ, b.life = true, x, y, z, endX, endY, endZ, 0.05
            return
        end
    end
end

function pushFeed(text, spans)                  -- spans: { { first, last, 'RRGGBB' } } = byte offsets of the words to colour
    table.insert(feed, { text = text, spans = spans, untilT = clock + 6 })
    while #feed > 5 do table.remove(feed, 1) end
end

-- m_rgAmmo: spare rounds belong to a calibre, not to a gun, so an MP5 bought with a Glock in your pocket also has the Glock's 9mm rounds
local spare = {}
local function sharedReserve(a, w)
    local calibre = w.ammo or w.bullet or w.key
    return setmetatable(a, {
        __index = function(_, k) if k == 'reserve' then return spare[calibre] or 0 end end,
        __newindex = function(t, k, v) if k == 'reserve' then spare[calibre] = v else rawset(t, k, v) end end })
end

function resetLocalAmmo(keepOwned)              -- keepOwned: a surviving player keeps the weapons and tops up the ammo
    if not keepOwned then spare = {} end
    for i, w in ipairs(weapons) do
        local a = ammo[i]
        if keepOwned and a and w.kind ~= 'nade' then
            a.clip, a.reserve = w.mag, max(a.reserve, w.reserve)
            a.accuracy, a.shots, a.lastFire, a.decayAt = w.accuracy, 0, 0, 0
            a.burstMode, a.burstLeft, a.dualSide = w.defaultBurst or false, 0, false
        elseif not (keepOwned and a) then
            ammo[i] = sharedReserve({ clip = (w.kind == 'nade') and 0 or w.mag, accuracy = w.accuracy, shots = 0, lastFire = 0, decayAt = 0, burstMode = w.defaultBurst or false, burstLeft = 0, burstNext = 0, dualSide = false }, w)
            ammo[i].reserve = max(ammo[i].reserve, w.reserve)
        end
    end
end
