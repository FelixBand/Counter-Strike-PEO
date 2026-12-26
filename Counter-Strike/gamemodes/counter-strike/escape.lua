-- escape maps (es_): the terrorists have to reach the escape zone (@escapezone). The host counts them (ES message); after three rounds the
-- teams change sides (TR.beforeRound)
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

ESC = { zones = BSP and BSP.escapeZones or {}, escaped = {}, have = 0, num = 0 }
GM.on('mapLoaded', function() ESC.zones = BSP and BSP.escapeZones or {} end)
local NEEDED = 0.5                                           -- of the terrorists who started the round

function ESC.goal() return BSP.boxGoal(ESC.zones) end
function ESC.ratio() return ESC.num > 0 and ESC.have / ESC.num or 0 end

local function escape(s)
    ESC.escaped[s.sid], ESC.have = true, ESC.have + 1
    pushFeed(s.name .. ' has escaped')
    if s == me then TR.note('You have escaped!') end
end
local function tell()
    local list = {}
    for sid in pairs(ESC.escaped) do list[#list + 1] = sid end
    net('ES|' .. game.round .. '|' .. ESC.num .. '|' .. table.concat(list, ','))
end

GM.on('roundStart', function() ESC.escaped, ESC.have, ESC.num = {}, 0, #teamMembers(0) end)

onNet('ES', function(sid, v)
    if not ESC or sid ~= authoritySid() or tonumber(v[1]) ~= game.round then return end
    ESC.num = tonumber(v[2]) or ESC.num
    for one in string.gmatch(v[3] or '', '[^,]+') do
        if ships[one] and not ESC.escaped[one] then escape(ships[one]) end
    end
end)

GM.on('authority', function(dt)
    if game.mode ~= 'escape' or not isBotAuthority() or game.phase ~= PH_LIVE then return end
    ESC.beat = (ESC.beat or 0) + dt
    for _, s in ipairs(order) do
        if s.team == 0 and s.alive and not ESC.escaped[s.sid] and BSP.inBoxes(ESC.zones, s.x, s.y, s.jumpZ, 16) then escape(s) ESC.beat = 2 end
    end
    if ESC.beat >= 2 then ESC.beat = 0 tell() end
end)

function ESC.check(aliveT)                                   -- host, while the round runs: winner, reason
    if ESC.num == 0 then return end
    if ESC.ratio() >= NEEDED then return 0, 'The terrorists have escaped!' end
    if aliveT == 0 then return 1, 'The CTs have prevented most of the terrorists from escaping!' end
end

function ESC.label()
    if game.mode == 'escape' and game.phase == PH_LIVE and me.alive and me.team == 0 and not ESC.escaped[me.sid] then
        return 'ESCAPE!   (E on the radar)'
    end
end
GM.on('shutdown', function() ESC = nil end)
