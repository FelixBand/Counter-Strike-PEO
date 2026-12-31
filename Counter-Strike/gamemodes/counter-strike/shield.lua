-- The tactical shield (Counter-Terrorists, $2200). It takes the place of the primary weapon and stops every bullet and knife that meets it:
-- on your left side while you carry it, in front of you when it is up (right mouse button). While it is up you walk slowly and cannot
-- fire or reload. FLAG.shield and FLAG.shieldUp are the whole state, so everybody sees and hits it the same way.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

SHIELD = {
    speed = 180,                                             -- while it is up
    -- entry of VIEW_DATA with the shield, per weapon that goes with it
    views = { [W_USP] = 30, [W_GLOCK] = 31, [W_DEAGLE] = 32, [W_P228] = 33, [W_FIVESEVEN] = 34, [W_KNIFE] = 35, [W_HE] = 36, [W_FLASH] = 37, [W_SMOKE] = 38 },
    model = 31,                                              -- on the floor (from 0, models/weapons3d/p_weapons.txt)
    items = {},
}
local serial = 0

function SHIELD.has(s) return flagOn(s, FLAG.shield) end
function SHIELD.up(s) return flagOn(s, FLAG.shieldUp) end

-- ===== the plate =====
-- Its middle in front of and left of the player, the way it faces (front, left), and its lowest and highest point above his feet, all measured
-- on the hit box of the original player model. shortcut: it does not tilt when you look up or down, use the pitch if that is ever noticed.
local PLATE = { { 18, 11.5, 0.88, 0.46, 10, 66 }, { 23, 0, 1, 0, 12, 65 }, { 7.4, 11.8, 0.82, 0.57, 2, 56 }, { 16, -2, 1, 0, 3.5, 56 } }
local HALF = 13.4

-- how far (over the ground) a line from x, y, z goes before it meets the shield of s; nil when it does not
function SHIELD.blocks(s, x, y, z, dx, dy, slope)
    if not flagOn(s, FLAG.shield) or s.weapon == W_C4 then return nil end
    local p = PLATE[(s.duck and 3 or 1) + (flagOn(s, FLAG.shieldUp) and 1 or 0)]
    local fx, fy = cos(s.ang), sin(s.ang)                    -- (left of it is fy, -fx: y points down)
    local nx, ny = fx * p[3] + fy * p[4], fy * p[3] - fx * p[4]
    local facing = dx * nx + dy * ny
    if facing > -0.05 then return nil end                    -- from behind, or along it
    local cx, cy = s.x + fx * p[1] + fy * p[2] - x, s.y + fy * p[1] - fx * p[2] - y
    local t = (cx * nx + cy * ny) / facing
    if t <= 0 or abs((dx * t - cx) * ny - (dy * t - cy) * nx) > HALF then return nil end
    local h = z + slope * t - s.jumpZ
    return h > p[5] and h < p[6] and t or nil
end

function SHIELD.hit(s, damage, knife)                        -- something hit it
    if not knife then playAt('cstrike/weapons/ric_metal-' .. getRandomInt(1, 2), s.x, s.y, 1500) end
    if s == me then
        V.punchUp = V.punchUp + max(-4, min(4, damage * getRandomFloat(-0.15, 0.15)))
        V.punchSide = V.punchSide + max(-4, min(4, damage * getRandomFloat(-0.15, 0.15)))
    end
end

-- pose of ct_shield.txt: 8 a stance (aim, shoot, reload with a gun; aim, swing with the knife; aim, throw with a grenade; shield up) x 5 pitches
function SHIELD.pose(s, cls, since)
    local i = 0
    if flagOn(s, FLAG.shieldUp) then i = 7
    elseif cls == 4 then i = since < 0.35 and 4 or 3
    elseif cls == 5 then i = since < 0.35 and 6 or 5
    elseif since < 0.2 then i = 1
    elseif s.reloadUntil > clock then i = 2 end
    local degrees = max(-15, min(15, -(s.pitch or 0) * 57.29578))
    return 2000 + (i + (s.duck and 8 or 0)) * 5 + floor((degrees + 15) * 4 / 30 + 0.5)
end

-- ===== having one =====
function SHIELD.toggle()
    if V.nade or (clock < V.nextAttack and not isReloading()) then return end          -- (raising it breaks a reload off)
    local up = not flagOn(me, FLAG.shieldUp)
    setFlag(me, FLAG.shieldUp, up)
    if ammo[me.weapon] then ammo[me.weapon].burstLeft = 0 end
    me.reloadUntil = 0
    setAnimation(up and 'up' or 'down')
    V.nextAttack = clock + 0.4
end
GM.on('secondary', function()
    if flagOn(me, FLAG.shield) then SHIELD.toggle() return true end
end)

function SHIELD.clear(s) setFlag(s, FLAG.shield, false) setFlag(s, FLAG.shieldUp, false) end

local function give()
    setFlag(me, FLAG.shield, true)
    deploy(me.weapon)
    SIL.hint(byInput('Right mouse button: shield up / down', 'The second fire button raises and lowers the shield'))
    sendState()
end

function SHIELD.buy(price)
    if not teamAllows(EQUIP.shield.team, me.team) then return false, OG.title('Weapon_Not_Available', 'Not for your team') end
    if flagOn(me, FLAG.shield) then return false, OG.title('Already_Have_One', 'You already have that') end
    if me.inv[W_ELITE] then return false, 'Not with the Dual Berettas' end
    local gun = botHasSlot(me, 1)
    if gun then                                              -- it takes the hand of the primary weapon
        if me.weapon ~= gun then deploy(gun) end
        dropCurrentWeapon(me, false)
    end
    me.money = me.money - price
    give()
    return true
end

-- ===== on the floor =====
local function num(v)                                        -- a number of a message ('nan' and 'inf' are numbers too)
    v = tonumber(v)
    return v and v > -1e6 and v < 1e6 and v or nil
end

local function remove(i)
    BSP.hideDropWeapon(SHIELD.items[i].uid)
    table.remove(SHIELD.items, i)
end

local function add(uid, owner, x, y, z, vx, vy, ang)
    for _, d in ipairs(SHIELD.items) do if d.uid == uid then return end end
    if #SHIELD.items >= 12 then remove(1) end
    SHIELD.items[#SHIELD.items + 1] = { uid = uid, owner = owner, x = x, y = y, z = z, vx = vx, vy = vy, vz = 0, ang = ang, born = clock }
end

function SHIELD.drop(death)                                  -- thrown forward like a gun; false when there is none to drop
    if not flagOn(me, FLAG.shield) then return false end
    SHIELD.clear(me)
    local z, fx, fy = me.jumpZ + (me.duck and 18 or 36), cos(me.ang), sin(me.ang)
    local t = BSP.trace(0, me.x, me.y, z, me.x + fx * 10, me.y + fy * 10, z)
    local speed = death and 0 or BOMB_TOSS
    serial = serial + 1
    local uid = 'shield' .. me.sid .. ':' .. serial .. ':' .. floor(nowMs())
    add(uid, me.sid, t.x, t.y, z, fx * speed, fy * speed, me.ang)
    net(string.format('WS|D|%s|%.1f|%.1f|%.1f|%.1f|%.1f|%.3f', uid, t.x, t.y, z, fx * speed, fy * speed, me.ang))
    if not death then deploy(me.weapon) sendState() end
    return true
end

function SHIELD.clearItems() for i = #SHIELD.items, 1, -1 do remove(i) end end

-- WS|D|uid|x|y|z|vx|vy|yaw: the sender dropped his. WS|P|uid: the sender picked it up. (Who has one is in the state messages.)
onNet('WS', function(sid, v)
    local uid = v[2]
    if not ships[sid] or not uid or uid == '' or #uid > 80 then return end
    if v[1] == 'D' then
        local x, y, z, vx, vy, ang = num(v[3]), num(v[4]), num(v[5]), num(v[6]), num(v[7]), num(v[8])
        if x and y and z and vx and vy and ang then add(uid, sid, x, y, z, vx, vy, ang) end
    elseif v[1] == 'P' then
        for i = #SHIELD.items, 1, -1 do if SHIELD.items[i].uid == uid then remove(i) end end
    end
end)

-- shortcut: only a Counter-Terrorist without a primary picks one up; Terrorists have no poses with it here, and bots leave it alone
local function mayTake() return me.alive and me.team == 1 and not flagOn(me, FLAG.shield) and not flagOn(me, FLAG.vip) and not botHasSlot(me, 1) and not me.inv[W_ELITE] end

GM.on('worldTick', function(dt)
    for i = #SHIELD.items, 1, -1 do
        local d = SHIELD.items[i]
        if not d.ground then
            if clock - d.born < 8 then d.x, d.y, d.z, d.vx, d.vy, d.vz, d.ground = BSP.toss(d.x, d.y, d.z, d.vx, d.vy, d.vz, dt)
            else d.ground = true end
        elseif me and mayTake() and (game.phase == PH_LIVE or game.phase == PH_FREEZE) and (d.owner ~= me.sid or clock - d.born > 2)
                and abs(me.x - d.x) <= 18 and abs(me.y - d.y) <= 18 and d.z >= me.jumpZ - 2 and d.z <= me.jumpZ + 72 then
            net('WS|P|' .. d.uid)
            remove(i)
            playCsSound('cstrike/items/gunpickup2')
            give()
        end
    end
end)

GM.on('drawObjects', function(ct)
    for _, d in ipairs(SHIELD.items) do BSP.dropWeapon(d.uid, SHIELD.model, d.x, d.y, d.z, d.ang, ct.x, ct.y) end
end)

GM.on('teamChanging', function(s) SHIELD.clear(s) end)
GM.on('shutdown', function() SHIELD.clearItems() for _, s in ipairs(order) do SHIELD.clear(s) end end)
GM.on('help', function(say) say('SHIELD: Counter-Terrorists, buy menu > Equipment. Right mouse button raises and lowers it, G drops it. No primary weapon with it', 190) end)
