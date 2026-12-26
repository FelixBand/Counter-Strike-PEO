-- Sandbox rules: the settings (console variables), and the Counter-Strike rules they replace. Loaded after the Counter-Strike modules.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- the sandbox's own settings (the cvars below change them)
SB = {
    respawn = 2,            -- seconds until you come back; -1 = never on your own (use /respawn)
    ff = 1,                 -- friendly fire: teammates can hurt each other
    infammo = 0,            -- 0 = off, 1 = never run out of reserve ammo, 2 = never reload either
    money = 1,              -- infinite money
    buyAnywhere = 1,        -- the buy menu opens anywhere, any time
    armor = 1,              -- spawn with a vest and helmet
    botKnives = 0, botPistols = 0,
    saved = nil,            -- /savepos
}

-- ===== console variables =====
-- SBCV[name] = { get = fn, set = fn(v), def = value, server = true (host-only, shared with everyone in the room), help = 'text' }
SBCV, SBCV_ORDER = {}, {}
local function add(name, def, server, help, get, set)
    SBCV[name] = { name = name, def = def, server = server, help = help, get = get, set = set }
    SBCV_ORDER[#SBCV_ORDER + 1] = name
end
local function field(name, t, key, def, lo, hi, help)         -- a number kept in a table
    add(name, def, true, help, function() return t[key] end, function(v) t[key] = max(lo, min(hi, v)) end)
end

-- movement (GoldSrc names): the whole room moves by the same numbers
field('sv_gravity', PHYS, 'gravity', 800, -4000, 8000, 'gravity, units/s^2 (800)')
field('sv_friction', PHYS, 'friction', 4, 0, 40, 'ground friction (4)')
field('sv_accelerate', PHYS, 'accel', 5, 0, 100, 'ground acceleration (5)')
field('sv_airaccelerate', PHYS, 'airAccel', 10, 0, 1000, 'air acceleration (10)')
field('sv_stopspeed', PHYS, 'stopSpeed', 75, 0, 1000, 'speed below which friction stops you (75)')
field('sb_aircap', PHYS, 'airCap', 30, 0, 2000, 'air wish-speed cap (30)')
field('sb_jump', PHYS, 'jump', 268.33, 0, 2000, 'jump speed (268.33)')
add('sv_maxspeed', 320, true, 'top speed in units/s (320)', function() return PHYS.maxSpeed or 320 end,
    function(v) PHYS.maxSpeed = v ~= 320 and max(1, min(20000, v)) or nil end)      -- (the default is no extra limit)
add('sb_speed', 1, true, 'walk speed multiplier (1)', function() return PHYS.speedMul or 1 end,
    function(v) PHYS.speedMul = max(0.05, min(50, v)) end)
add('host_timescale', 1, true, 'game speed (1)', function() return V.timescale or 1 end,
    function(v) v = max(0.05, min(10, v)) V.timescale = v ~= 1 and v or nil end)
-- rules
add('mp_friendlyfire', 1, true, 'teammates can hurt each other (1)', function() return SB.ff end, function(v) SB.ff = v ~= 0 and 1 or 0 end)
add('sv_infinite_ammo', 0, true, '1 = endless reserve, 2 = endless clip too (0)', function() return SB.infammo end,
    function(v) SB.infammo = max(0, min(2, floor(v))) end)
add('sb_money', 1, true, 'infinite money (1)', function() return SB.money end, function(v) SB.money = v ~= 0 and 1 or 0 end)
add('sb_buyanywhere', 1, true, 'the buy menu opens anywhere (1)', function() return SB.buyAnywhere end, function(v) SB.buyAnywhere = v ~= 0 and 1 or 0 end)
add('sb_respawn', 2, true, 'seconds until you respawn, -1 = never (2)', function() return SB.respawn end, function(v) SB.respawn = max(-1, min(600, v)) end)
add('mp_forcerespawn', 2, true, 'same as sb_respawn', function() return SB.respawn end, function(v) SB.respawn = max(-1, min(600, v)) end)
add('sb_armor', 1, true, 'spawn with a vest and helmet (1)', function() return SB.armor end, function(v) SB.armor = v ~= 0 and 1 or 0 end)
-- bots
add('bot_dont_shoot', 0, true, 'bots never fire (0)', function() return CHEATS.botNoShoot and 1 or 0 end, function(v) CHEATS.botNoShoot = v ~= 0 or nil end)
add('bot_knives_only', 0, true, 'bots only get a knife (0)', function() return SB.botKnives end, function(v) SB.botKnives = v ~= 0 and 1 or 0 end)
add('bot_pistols_only', 0, true, 'bots only get a pistol (0)', function() return SB.botPistols end, function(v) SB.botPistols = v ~= 0 and 1 or 0 end)
-- you
add('fov', 90, false, 'field of view in degrees (90)', function() return V.fovDeg or 90 end,
    function(v) v = max(20, min(150, v)) V.fovDeg = v ZOOM[0] = tan(math.rad(v) / 2) end)
add('cl_showpos', 0, false, 'show position and speed (0)', function() return V.showpos and 1 or 0 end, function(v) V.showpos = v ~= 0 or nil end)

function cvarServerList()                                 -- 'name=value,name=value' of every shared setting
    local out = {}
    for _, name in ipairs(SBCV_ORDER) do
        local c = SBCV[name]
        if c.server then out[#out + 1] = name .. '=' .. string.format('%.5g', c.get()) end
    end
    return table.concat(out, ',')
end

function cvarServerApply(text)
    for name, value in string.gmatch(text, '([%w_]+)=([^,]+)') do
        local c, v = SBCV[name], tonumber(value)
        if c and c.server and v then c.set(v) end
    end
end

function cvarDefaults()
    for _, name in ipairs(SBCV_ORDER) do SBCV[name].set(SBCV[name].def) end
end

-- ===== the rules the sandbox changes =====
-- may this team buy this? anyone may
function teamAllows(want, team) return true end

-- the buy menu works wherever you are, any time you are alive
function buyAllowed()
    if SB.buyAnywhere ~= 0 then return me.alive, true end
    return me.alive and BSP.inBuyZone(me.x, me.y, me.jumpZ, me.team), true
end

-- friendly fire is a setting; your own grenades hurt you
function canHurt(team, owner, target, isNade)
    if target.sid == owner then return isNade == true end
    return target.team ~= team or SB.ff ~= 0
end

-- what you have after spawning: the Counter-Strike kit, and armor if the setting says so
CFG.buyAmmo = false
local csKit = giveKit
function giveKit(s)
    csKit(s)
    if SB.armor ~= 0 then s.armor, s.helmet = 100, true end
end
