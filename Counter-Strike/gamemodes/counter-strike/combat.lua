-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== combat ===============================================================================================================
function feedLine(killer, victim, wIdx, headshot)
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
