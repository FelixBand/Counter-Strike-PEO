-- assassination maps (as_): one CT is the VIP. He has to reach a safety zone (@vipzone); who he is comes from the host (VP message)
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

VIP = { zones = BSP and BSP.vipZones or {}, last = {}, NO_BUY = OG.title('VIP_cant_buy', 'You are the VIP: you cannot buy anything.') }
local SPEED = 227
GM.on('mapLoaded', function() VIP.zones = BSP and BSP.vipZones or {} end)

function VIP.is(s) return VIP.sid ~= nil and s.sid == VIP.sid end
function VIP.goal() return BSP.boxGoal(VIP.zones) end
function VIP.place(s)                                        -- his own spawn point (info_vip_start)
    local p = BSP.vipStart
    if p then s.x, s.y, s.jumpZ, s.ang = p[1], p[2], p[3], p[4] or s.ang end
end

local function mark(s, on)
    setFlag(s, FLAG.vip, on)
    s.topSpeed = on and SPEED or nil
    if s == me then PHYS.maxSpeed = s.topSpeed end
    tint(s.dot, on and 'FFFFFF' or teamColor(s.team))
end

-- the new one gets his kit, the old one the ordinary one (even if he survived)
local function set(sid)
    if sid == VIP.sid then return end
    local old, new = ships[VIP.sid or ''], ships[sid or '']
    VIP.sid = sid
    if old then mark(old, false) giveKit(old) end
    if not new then return end
    giveKit(new)
    mark(new, true)
    if new == me then
        TR.note('You are the VIP: get to the safety zone!')
        playCsSound('cstrike/items/kevlar', 0.6)
    end
end

-- host: the CT who waited longest, people before bots
local function pick()
    local best, wait
    for _, s in ipairs(teamMembers(1)) do
        local w = (VIP.last[s.sid] or 0) * 2 + (s.isBot and 1 or 0)
        if not best or w < wait then best, wait = s, w end
    end
    if best then VIP.last[best.sid] = game.round end
    return best and best.sid
end
local function tell() net('VP|' .. game.round .. '|' .. (VIP.sid or '-')) end

GM.on('roundStart', function()
    if game.mode ~= 'vip' then return end
    if isBotAuthority() then set(pick()) tell()
    else set(VIP.heard == game.round and VIP.heardSid or nil) end
end)

onNet('VP', function(sid, v)
    if not VIP or sid ~= authoritySid() then return end
    VIP.heard, VIP.heardSid = tonumber(v[1]), v[2] ~= '-' and v[2] or nil
    if VIP.heard ~= game.round or VIP.heardSid == VIP.sid then return end
    set(VIP.heardSid)                                        -- (the message came after the round began)
    if game.phase == PH_FREEZE and VIP.sid == meSid and not RP.replay then spawnShip(me, 1) end
end)

GM.on('authority', function(dt)
    if game.mode ~= 'vip' or not isBotAuthority() or game.phase == PH_WAIT then return end
    VIP.beat = (VIP.beat or 0) + dt
    if VIP.beat < 2 then return end
    VIP.beat = 0
    local s = ships[VIP.sid or '']
    if game.phase == PH_FREEZE and not (s and s.team == 1) then      -- nobody yet, or he left before it began
        set(pick())
        s = ships[VIP.sid or '']
        if s and not (online and not s.isLocal and not s.isBot) then spawnShip(s, 1) end
    end
    tell()
end)

function VIP.check()                                         -- host, while the round runs: winner, reason
    local s = ships[VIP.sid or '']
    if not s or s.team ~= 1 then return end                  -- (he left: the round is an ordinary one)
    if not s.alive then return 0, 'The VIP has been assassinated!' end
    if BSP.inBoxes(VIP.zones, s.x, s.y, s.jumpZ, 16) then return 1, 'The VIP has escaped!' end
end

function VIP.label()
    if game.phase ~= PH_LIVE or not me.alive then return end
    if VIP.is(me) then return 'YOU ARE THE VIP   (get to the safety zone, V on the radar)' end
end

-- the letter on the radar for the zone of this map: V (safety zone) or E (escape zone)
local function zone()
    if BSP.mode == 'vip' then return 'V', BSP.boxGoal(BSP.vipZones) end
    if BSP.mode == 'escape' then return 'E', BSP.boxGoal(BSP.escapeZones) end
end
GM.on('createRadar', function()
    local letter, x, y = zone()
    VIP.mark = x and { x, y }
    if x then mkText('csMMTZone', letter, MM_X + x * MMS - 10, MM_Y + y * MMS - 8, 20, 14, 'FFD060', 'center') end
end)
GM.on('radar', function(place)
    if VIP.mark then setProperty('csMMTZone.alpha', place('csMMTZone', VIP.mark[1], VIP.mark[2], 10, 2) and 0.7 or 1) end
end)
GM.on('shutdown', function()
    if VIP.mark then setProperty('csMMTZone.visible', false) end
    for _, s in ipairs(order) do mark(s, false) end
    VIP = nil
end)
