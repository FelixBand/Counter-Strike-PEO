-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- A message can hold anything: 'nan' and 'inf' are numbers to Lua, and one of them in a position breaks every frame after it.
local rawnumber = tonumber
local function tonumber(v)
    local n = rawnumber(v)
    if n and n > -1e13 and n < 1e13 then return n end
end

-- ===== networking ===========================================================================================================
function applyBotSnapshot(sid, rest)
    if sid ~= authoritySid() then return end
    local stopped, rnd, records = rest:match('^(%d):?(%d*)|(.*)$')
    if not stopped then return end
    if rnd ~= '' and tonumber(rnd) < (game.round or 0) then return end      -- a snapshot of the round before: its bots are dead, ours just respawned
    CHEATS.botStop = stopped == '1'
    local present = {}
    for record in string.gmatch(records, '[^;]+') do
        local f = {}
        for value in string.gmatch(record, '[^,]+') do f[#f + 1] = value end
        if #f >= 14 and f[1]:match('^csbot%d+$') then
            local team, x, y, ang, hp, alive, weapon, kills, deaths, z, duck, armor, zoom =
                tonumber(f[2]), tonumber(f[3]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7]),
                tonumber(f[8]), tonumber(f[9]), tonumber(f[10]), tonumber(f[11]), tonumber(f[12]), tonumber(f[13]), tonumber(f[14])
            if (team == 0 or team == 1) and x and y and ang and hp and (alive == 0 or alive == 1) and weapons[weapon]
                and kills and deaths and z and (duck == 0 or duck == 1) and armor and (zoom == 0 or zoom == 1 or zoom == 2) then
                local bot = ships[f[1]]
                if bot and not bot.isBot then
                    bot = nil
                elseif not bot then
                    bot = createShip(f[1], botName(f[1], team), false, true, team)
                end
                if bot then
                    present[f[1]] = true
                    local isAlive = alive == 1
                    if bot.x < -400 or (isAlive and not bot.alive) then
                        bot.x, bot.y, bot.px, bot.py, bot.jumpZ = x, y, x, y, z
                    end
                    if bot.alive and not isAlive then markDead(bot, false)
                    elseif isAlive and not bot.alive then bot.deadAt = 0 end
                    if bot.team ~= team then tint(bot.dot, teamColor(team)) end                -- (moved over by the team balance)
                    bot.team, bot.tx, bot.ty, bot.tAng, bot.targetZ = team, x, y, ang, z
                    if not bot.gotAng then bot.ang, bot.gotAng = ang, true end
                    bot.hp, bot.alive, bot.weapon = hp, isAlive, weapon
                    bot.kills, bot.deaths, bot.duck, bot.armor, bot.zoom = kills, deaths, duck == 1, armor, zoom
                    bot.flags = tonumber(f[15]) or 0
                    bot.lastSeen = clock
                end
            end
        end
    end
    for i = #order, 1, -1 do
        local bot = order[i]
        if bot.isBot and not present[bot.sid] then
            if bomb.carrier == bot.sid then bomb.carrier = nil end
            removeShip(bot)
        end
    end
end

function handleNet(sid, body)
    local kind = string.sub(body, 1, 1)
    local rest = string.sub(body, 3)
    if kind == 'B' then                                   -- the host's bots
        applyBotSnapshot(sid, rest)
        return
    end
    local v = {}
    for part in string.gmatch(rest, '[^|]+') do table.insert(v, part) end
    if kind == 'Q' then                                   -- a shot of one of the host's bots
        local team, wIdx, x, y, ang, seed, pitch, spread, eyeZ, damage = tonumber(v[2]), tonumber(v[3]), tonumber(v[4]),
            tonumber(v[5]), tonumber(v[6]), tonumber(v[7]), tonumber(v[8]), tonumber(v[9]), tonumber(v[10]), tonumber(v[11])
        local bot = ships[v[1]]
        if sid == authoritySid() and bot and bot.isBot and team == bot.team and weapons[wIdx]
            and x and y and ang and seed and pitch and spread and eyeZ then
            playShot(bot, wIdx)
            fireShot(bot.sid, team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damage and damage > 0 and damage or nil)
        end
    elseif kind == 'Y' then                               -- a grenade of one of the host's bots
        local bot = ships[v[1]]
        local id, x, y, z, vx, vy, vz = tonumber(v[2]), tonumber(v[3]), tonumber(v[4]), tonumber(v[5]), tonumber(v[6]),
            tonumber(v[7]), tonumber(v[8])
        if sid == authoritySid() and bot and bot.isBot and id and weapons[id] and weapons[id].kind == 'nade' and vz then
            throwNade(id, bot.sid, bot.team, x, y, z, vx, vy, vz)
        end
    elseif kind == 'X' then                               -- a bot died (the host decided)
        local victim, killerSid, wIdx, headshot = ships[v[1]], v[2], tonumber(v[3]) or 0, v[4] == '1'
        if sid == authoritySid() and victim and victim.isBot then
            if victim.alive then markDead(victim, headshot) end
            feedLine(ships[killerSid], victim, wIdx, headshot)
            if killerSid == meSid and me then
                killReward(me, victim)
                if headshot then playCsSound('cstrike/weapons/headshot2') end
                sendState()
            end
        end
    elseif kind == 'S' then
        local team = knownSide(sid) or tonumber(v[7])
        if team ~= 0 and team ~= 1 then team = nil end
        local s = ensureRemote(sid, team)
        s.lastSeen = clock
        local theirRound = tonumber(v[20])
        if theirRound and theirRound < (game.round or 0) then return end       -- sent before they reached this round: dead, as in the last one
        local x, y = tonumber(v[1]), tonumber(v[2])
        if not (x and y) then return end
        local z = tonumber(v[10]) or 0
        local alive = v[5] == '1'
        if s.x < -400 or (alive and not s.alive) then s.x, s.y, s.px, s.py, s.jumpZ = x, y, x, y, z end
        if s.alive and not alive then markDead(s, false) end
        if alive and not s.alive then s.deadAt = 0 end
        s.tx, s.ty = x, y
        local a = tonumber(v[3])
        if a then
            if not s.gotAng then s.ang, s.gotAng = a, true end
            s.tAng = a
        end
        local held = tonumber(v[6])
        s.hp, s.alive, s.weapon = tonumber(v[4]) or s.hp, alive, weapons[held or 0] and held or s.weapon
        if team and s.team ~= team then s.team = team tint(s.dot, teamColor(team)) end
        s.kills, s.deaths = tonumber(v[8]) or s.kills, tonumber(v[9]) or s.deaths
        s.targetZ = z
        s.duck = v[11] == '1'
        if v[12] == '1' then s.reloadUntil = clock + 0.2 end
        -- Optional observer fields. Older clients simply omit these trailing values.
        local pitch = tonumber(v[13])
        if pitch then s.targetPitch = max(-1.55, min(1.55, pitch)) end
        local eye = tonumber(v[14])
        if eye then s.targetEye = max(10, min(EYE_STAND, eye))
        else s.targetEye = s.duck and EYE_DUCK or EYE_STAND end
        local zoom = tonumber(v[15])
        if zoom then s.zoom = max(0, min(2, floor(zoom))) end
        s.clip = tonumber(v[16]) or s.clip
        s.reserve = tonumber(v[17]) or s.reserve
        s.flags = tonumber(v[21]) or 0
        local action, elapsed = v[18], tonumber(v[19])
        if action and clipOf(s, action) then
            s.specAnim = { action = action, elapsed = max(0, elapsed or 0), receivedAt = clock, weapon = s.weapon }
        end
    elseif kind == 'T' then                               -- the shooter says he hit someone: if that is us (or a bot we run), apply it
        local victim, wIdx, amount = ships[v[1]], tonumber(v[2]), tonumber(v[3])
        if victim and victim.alive and weapons[wIdx] and amount and amount > 0 and amount <= 800 and ships[sid]
                and canHurt(ships[sid].team, sid, victim) and game.phase == PH_LIVE
                and (victim.isLocal or (victim.isBot and isBotAuthority())) then
            hurt(victim, amount, weapons[wIdx].armorMod, v[4] or 'chest', sid, wIdx)
        end
    elseif kind == 'F' then
        local s = ensureRemote(sid)
        local wIdx, x, y, ang, seed, pitch, spread, eyeZ, damage = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4]),
            tonumber(v[6]), tonumber(v[7]), tonumber(v[8]), tonumber(v[9]), tonumber(v[10])
        if not (wIdx and weapons[wIdx] and x and y and ang and seed and pitch and spread and eyeZ) then return end
        s.shotAt = clock
        playShot(s, wIdx)
        fireShot(sid, s.team, wIdx, x, y, eyeZ, ang, pitch, spread, seed, damage)
    elseif kind == 'H' then
        local h = hosts[tonumber(v[1]) or 0]
        if h and sid == authoritySid() and (RP.replay or online and sid ~= meSid) then
            h.tx, h.ty, h.tz, h.ang, h.state = tonumber(v[2]) or h.x, tonumber(v[3]) or h.y, tonumber(v[4]) or h.jumpZ,
                tonumber(v[5]) or h.ang, tonumber(v[6]) or h.state
            h.alive, h.hp = h.state ~= 3, tonumber(v[8]) or h.hp
            h.leader = (v[7] ~= '-' and v[7]) or ''
        end
    elseif kind == 'U' then
        if (not RP.replay) and ((not online) or authoritySid() == meSid) then
            local h = hosts[tonumber(v[1]) or 0]
            if h and ships[sid] and ships[sid].alive and ships[sid].team == 1 then useHostage(h, sid) end
        end
    elseif kind == 'N' then
        local s = ensureRemote(sid)
        local id, x, y, z, vx, vy, vz = tonumber(v[1]), tonumber(v[2]), tonumber(v[3]), tonumber(v[4]), tonumber(v[5]),
            tonumber(v[6]), tonumber(v[7])
        if id and weapons[id] and weapons[id].kind == 'nade' and vz then
            s.shotAt = clock
            throwNade(id, sid, s.team, x, y, z, vx, vy, vz)
        end
    elseif kind == 'W' then                               -- dropped weapons: D = drop, P = pickup
        if v[1] == 'D' then
            local uid, ownerSid = v[2], v[3]
            local owner = ships[ownerSid] or (ownerSid == sid and ensureRemote(ownerSid))
            local id, nextWeapon, clip = tonumber(v[4]), tonumber(v[5]), tonumber(v[6])
            local allowed = owner and (sid == ownerSid or (owner.isBot and sid == authoritySid()))
            if allowed and uid and id and nextWeapon and clip then
                applyWeaponDrop(uid, ownerSid, id, nextWeapon, clip, tonumber(v[7]) or owner.x, tonumber(v[8]) or owner.y,
                    tonumber(v[9]) or owner.jumpZ, tonumber(v[10]) or 0, tonumber(v[11]) or 0, tonumber(v[12]) or 0,
                    tonumber(v[13]) or owner.ang, v[14] == '1', tonumber(v[15]), v[16] == '1')
            end
        elseif v[1] == 'P' then
            local whoSid, selected = v[3], tonumber(v[4])
            local who = ships[whoSid] or (whoSid == sid and ensureRemote(whoSid))
            if who and selected and (sid == who.sid or (who.isBot and sid == authoritySid())) then
                applyDroppedWeaponPickup(v[2], who.sid, selected, true)
            end
        end
    elseif kind == 'K' then
        local victim = ships[sid]
        local killerSid, wIdx, headshot = v[1], tonumber(v[2]) or 1, v[3] == '1'
        if victim then
            if victim.alive then markDead(victim, headshot) else victim.headshot = headshot end
            feedLine(ships[killerSid], victim, wIdx, headshot)
        end
        if killerSid == meSid and me and victim then
            killReward(me, victim)
            if headshot then playCsSound('cstrike/weapons/headshot2') end
            sendState()
        elseif victim and ships[killerSid] and ships[killerSid].isBot and isBotAuthority() then      -- one of our bots got a player
            killReward(ships[killerSid], victim)
        end
    elseif kind == 'P' then
        plantBomb(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[4]))
        bomb.plantMs = tonumber(v[3]) or bomb.plantMs
    elseif kind == 'I' then                               -- the bomb as an item
        if v[1] == '1' then
            local who = ships[v[2] or sid]
            if who and (who.sid == sid or sid == authoritySid()) then pickupBomb(who) end
        elseif v[1] == '0' then
            local who = ships[v[5] or sid]
            if who and (who.sid == sid or sid == authoritySid()) and not bomb.planted then
                if bomb.carrier == who.sid or who.inv[W_C4] then removeBomb(who) end
                bomb.carrier = nil
                local vx = tonumber(v[6])                                -- flying when the thrower sent the velocity
                bomb.dropped = { x = tonumber(v[2]) or who.x, y = tonumber(v[3]) or who.y, z = tonumber(v[4]) or who.jumpZ,
                    vx = vx or 0, vy = tonumber(v[7]) or 0, vz = tonumber(v[8]) or 0, ground = vx == nil, age = 0 }
                if me and me.team == 0 then centerMsg(OG.title('Game_bomb_drop', '%s1 dropped the bomb', who.name or '?')) end
            end
        elseif v[1] == 'C' and sid == authoritySid() and not bomb.planted then      -- the host's view, repeated every 2 s
            local c = v[2]
            local carrier = (c and c ~= '-' and ships[c]) and c or nil
            if carrier ~= bomb.carrier then setBombCarrier(carrier) end
            if carrier then
                bomb.dropped = nil
            elseif tonumber(v[3]) and tonumber(v[4]) and (v[6] == '1' or not bomb.dropped) then     -- it lies there: the host's word counts
                bomb.dropped = { x = tonumber(v[3]), y = tonumber(v[4]), z = tonumber(v[5]) or 0, vx = 0, vy = 0, vz = 0, ground = true }
            end
        end
    elseif kind == 'O' then                               -- doors: somebody pressed E / the host's snapshot of every door
        if BSP and BSP.doorApply then
            if v[1] == 'S' then
                if sid == authoritySid() then BSP.doorApply(v[2]) end
            elseif v[1] == 'U' then
                BSP.useById(v[2], v[3], ships[v[4] or sid] or ships[sid])
            end
        end
    elseif kind == 'V' then                               -- a bot of the host says a line (bot radio, only its team hears it)
        local bot, idx, pitch = ships[v[1]], tonumber(v[2]), tonumber(v[3])
        if sid == authoritySid() and bot and bot.isBot and idx and CH and not isBotAuthority() then CH.hear(bot.team, idx, pitch, bot.sid) end
    elseif kind == 'R' then                               -- a player used the radio
        SFX.radio(ships[sid], tonumber(v[1]), tonumber(v[2]))
    elseif kind == 'D' then
        defuseBomb(ships[v[1]] and v[1] or sid)              -- (a bot of the host: its own id; an older version sends 1)
    elseif kind == 'C' then
        if sid == authoritySid() then
            local on = v[1] == '1'                          -- (repeated by the host for whoever joins later)
            if on ~= (CHEATS.on == true) then pushFeed('The host set sv_cheats ' .. (on and 1 or 0)) end
            CHEATS.on = on
            if not CHEATS.on then CHEATS.noclip, CHEATS.god = false, false end
        end
    elseif kind == 'G' then
        -- the authority's heartbeat / round change. Only the current authority is trusted.
        if sid == authoritySid() then
            applyG(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[3]) or 0, tonumber(v[4]) or 0, tonumber(v[5]) or 0,
                tonumber(v[6]) or -1, (v[7] ~= '-' and v[7]) or '', v[8] == '1', tonumber(v[9]) or 0, tonumber(v[10]) or 0, tonumber(v[11]) or 0, v[12] == '1',
                tonumber(v[13]) or 0)
            local sentAt = tonumber(v[14])
            if sentAt then                                      -- our clock follows the authority's; the fastest message is the most exact
                local skew = sentAt - (CLK.ms or getSongPosition())       -- (a message can come in before our first frame)
                if not CLK.synced or skew > CLK.skew or skew < CLK.skew - 2000 then CLK.skew, CLK.synced = skew, true end
            end
            game.t0 = tonumber(v[15]) or game.t0
        end
    elseif kind == 'M' then
        if sid == authoritySid() then
            CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney =
                tonumber(v[1]) or CFG.freeze, tonumber(v[2]) or CFG.round, tonumber(v[3]) or 0, tonumber(v[4]) or 0,
                tonumber(v[5]) or 0, tonumber(v[6]) or CFG.startMoney
            CFG.buyTime, CFG.c4timer = tonumber(v[7]) or CFG.buyTime, tonumber(v[8]) or CFG.c4timer
        end
    end
end

