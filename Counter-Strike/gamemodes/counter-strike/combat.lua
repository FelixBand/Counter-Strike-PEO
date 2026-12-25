-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== combat ===============================================================================================================
function feedLine(killer, victim, wIdx, headshot)
    ACH.death(killer, victim, wIdx, headshot)
    if CH then CH.onKill(killer, victim, wIdx) end
    local head = (killer and killer.name or '?') .. '  [' .. (weapons[wIdx] and weapons[wIdx].name or 'C4') ..
        (headshot and ' HS' or '') .. ']  '
    local spans = { { #head + 1, #head + #victim.name, teamColor(victim.team) } }          -- the names in their team's colour
    if killer then table.insert(spans, 1, { 1, #(killer.name or '?'), teamColor(killer.team) }) end
    pushFeed(head .. victim.name, spans)
end

function markDead(s, headshot)
    ACH.snap(s)
    if s.alive then SFX.death(s) end
    s.alive, s.hp = false, 0
    s.deadAt, s.headshot = clock, headshot
    s.jumpZ = BSP.floorUnder(s.x, s.y, s.jumpZ + 4)
    s.jumpVZ, s.onGround, s.vx, s.vy = 0, true, 0, 0
    if bomb.carrier == s.sid then dropBomb(s) end
end

-- ===== the bomb as an item ==================================================================================================
-- Like the game: the C4 is a weapon (W_C4, slot 5) that one Terrorist carries. Dropping it, with G or by dying, throws the backpack
-- forward at 400 units/s (CBasePlayer::DropPlayerItem). It flies like a MOVETYPE_TOSS entity: gravity, no bounce, and it comes to rest
-- where it first touches the floor. Only then can a living Terrorist pick it up, by standing on it (CWeaponBox::Touch wants FL_ONGROUND),
-- so a dropped bomb is never grabbed back at once by the one who dropped it.
BOMB_TOSS = 400

function giveBomb(s) s.inv[W_C4] = true end

function removeBomb(s)
    s.inv[W_C4] = nil
    if s == me and me.weapon == W_C4 then deploy(bestWeapon(me)) end            -- RetireWeapon
end

function setBombCarrier(sid)                      -- nil: nobody has it any more
    if bomb.carrier and bomb.carrier ~= sid then
        local old = ships[bomb.carrier]
        if old then removeBomb(old) end
    end
    bomb.carrier = sid
    local new = sid and ships[sid]
    if new then giveBomb(new) end
end

function dropBomb(s, silent)
    if bomb.planted or bomb.carrier ~= s.sid then return end
    local fx, fy = cos(s.ang), sin(s.ang)
    local oz = s.jumpZ + (s.duck and 18 or 36)                          -- pev->origin of a player is the middle of the hull
    local x, y = s.x + fx * 10, s.y + fy * 10
    if BSP then
        local t = BSP.trace(0, s.x, s.y, oz, x, y, oz)                   -- not through a wall in front of you
        if t.fraction < 1 then x, y = t.x, t.y end
    end
    removeBomb(s)
    bomb.carrier = nil
    bomb.dropped = { x = x, y = y, z = oz, vx = fx * BOMB_TOSS, vy = fy * BOMB_TOSS, vz = 0, ground = false, age = 0 }
    if me and me.team == 0 and not silent then pushFeed('THE BOMB HAS BEEN DROPPED') end
end

function pickupBomb(s)
    ACH.bombPicked(s)
    setBombCarrier(s.sid)
    bomb.dropped = nil
    if CH then CH.bombPickedUp(s) end
    if me and me.team == 0 then pushFeed(s == me and 'YOU HAVE THE BOMB' or ('THE BOMB IS CARRIED BY ' .. string.upper(s.name or '?'))) end
    if s.isLocal then playCsSound('cstrike/weapons/clipin1') end
end

function assignBombCarrier()                      -- the same pick on every client
    local prev = bomb.carrier
    bomb.carrier, bomb.dropped = nil, nil
    local pick
    if game.mode == 'bomb' or not BSP then
        local fresh = game.round <= 1 or game.scoreT + game.scoreCT == 0
        local keeper = (not fresh) and prev and ships[prev]               -- a Terrorist who lived with the bomb keeps it
        if keeper and keeper.team == 0 then
            pick = keeper
        else
            local list = teamMembers(0)
            if #list > 0 then pick = list[((game.round * 7919 + 13) % #list) + 1] end
        end
    end
    for _, s in ipairs(order) do if s ~= pick and s.inv[W_C4] then removeBomb(s) end end
    if pick then bomb.carrier = pick.sid giveBomb(pick) end
end

function updateBombItem(dt)                       -- flight of the dropped bomb on every client, pickup by walking over it
    local d = bomb.dropped
    if not d or bomb.planted then return end
    if not d.ground then
        d.age = (d.age or 0) + dt
        if BSP and BSP.toss and d.age < 8 then
            d.x, d.y, d.z, d.vx, d.vy, d.vz, d.ground = BSP.toss(d.x, d.y, d.z, d.vx, d.vy, d.vz, dt)
        else
            d.ground = true
        end
    end
    if not d.ground or game.phase ~= PH_LIVE then return end
    for _, s in ipairs(order) do
        if s.alive and s.team == 0 and (s.isLocal or (s.isBot and isBotAuthority())) and abs(s.x - d.x) <= 16 and abs(s.y - d.y) <= 16
                and d.z >= s.jumpZ - 2 and d.z <= s.jumpZ + (s.duck and 36 or 72) then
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
        if killer == me then ST.kill(victim) end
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
