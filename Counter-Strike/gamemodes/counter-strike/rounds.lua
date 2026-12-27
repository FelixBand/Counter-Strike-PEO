-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== round logic ==========================================================================================================
function teamMembers(team)
    local list = {}
    for _, s in ipairs(order) do if s.team == team then table.insert(list, s) end end
    table.sort(list, function(a, b) return a.sid < b.sid end)
    return list
end

function sendState()
    if not (sends() and me) then return end
    local a = ammo[me.weapon] or { clip = 0, reserve = 0 }
    local anim = V.anim or { action = 'idle', elapsed = 0 }
    -- Keep the original S fields first; the extra fields extend the packet for in-eye spectators.
    net(string.format('S|%d|%d|%.2f|%d|%d|%d|%d|%d|%d|%d|%d|%d|%.4f|%.1f|%d|%d|%d|%s|%.3f',
        floor(me.x), floor(me.y), me.ang, floor(max(0, me.hp)), me.alive and 1 or 0, me.weapon, me.team,
        me.kills, me.deaths, floor(me.jumpZ), me.duck and 1 or 0, me.reloadUntil > clock and 1 or 0,
        V.pitch or 0, me.eye or EYE_STAND, V.zoom or 0, a.clip or 0, a.reserve or 0,
        anim.action or 'idle', anim.elapsed or 0) .. '|' .. (game.round or 0) .. '|' .. (me.flags or 0))     -- (the round: a late packet of the last round must not kill the respawned)
end

function spawnShip(s, index)                      -- put one ship on its team's spawn number `index`
    resetBody(s)
    s.x, s.y, s.jumpZ, s.ang = BSP.spawn(s.team, index)
    if VIP and VIP.is(s) then VIP.place(s) end
    s.tx, s.ty, s.px, s.py, s.tAng, s.targetZ = s.x, s.y, s.x, s.y, s.ang, s.jumpZ
    s.clip = weapons[s.weapon].mag
    s.goalSite = (getRandomInt(0, 1) == 0) and 'A' or 'B'
end

function startRound()               -- everyone back to their spawn, full health
    clearDroppedWeapons()
    for _, b in ipairs(tracers) do b.active = false end
    nades, smokes = {}, {}
    resetHostages()
    if BSP and BSP.doorReset then BSP.doorReset() end
    V.blindUntil, V.whiteUntil, V.nade, V.nadeSpawned, V.buy = 0, 0, nil, false, nil
    for _, a in ipairs(ammo) do a.burstLeft = 0 end
    -- weapons: everybody starts a match with a pistol and the starting money; the dead lose their gear, survivors keep it
    for _, s in ipairs(order) do
        if game.fresh then
            s.money = CFG.startMoney
            giveKit(s)
        elseif not s.alive then
            giveKit(s)
        end
        s.blind = 0
    end
    GM.call('roundStart')
    if game.fresh then game.streak, game.loserBonus = { [0] = 0, [1] = 0 }, 1400 end
    if RP.replay then V.specSid = RP.focus end             -- every round starts on the recorded player again
    if me.alive and not CFG.buyAmmo then resetLocalAmmo(true) end
    V.pitch, V.punchUp, V.punchSide, V.zoom, V.resumeZoom = 0, 0, 0, 0, 0
    me.weapon = ownsWeapon(me, me.weapon) and me.weapon or bestWeapon(me)
    V.nextAttack = clock + weapons[me.weapon].deploy
    setAnimation('draw')
    CHEATS.noclip = false
    bomb.planted, bomb.defused, bomb.exploded, bomb.freqInt, bomb.planter, bomb.defuser = false, false, false, nil, nil, nil
    plantProg, defuseProg, C4.arming = 0, 0, false
    for team = 0, 1 do
        for i, s in ipairs(teamMembers(team)) do
            spawnShip(s, i)
            if s.isBot then botBuy(s) end
        end
    end
    if not RP.replay then assignBombCarrier() end         -- (a replay hears who carries it from the recording)
    ACH.roundStart()
    if CH then CH.newRound() end
    AI.newRound()                                         -- plans, roles and routes for this round (changes every round)
    sendState()
end

function explodeBomb()
    if bomb.exploded then return end
    bomb.exploded = true
    playAt('cstrike/weapons/c4_explode1', bomb.x, bomb.y, 6000)
    local s = ships[bomb.planter]
    if s and (s.isLocal or (s.isBot and isBotAuthority())) then s.kills = s.kills + 3 end        -- frags for the planter
end

function applyG(phase, round, phaseMs, scoreT, scoreCT, winner, reason, planted, plantMs, bx, by, defused, bz)
    if not V.started and phase ~= PH_WAIT then return end
    local newRound = round ~= game.round
    game.scoreT, game.scoreCT, game.winner, game.reason = scoreT, scoreCT, winner, reason
    if planted and not bomb.planted then
        bomb.planter = bomb.carrier
        bomb.planted, bomb.plantMs, bomb.x, bomb.y, bomb.z = true, plantMs, bx, by, bz or 0
    end
    if defused then bomb.defused = true end
    if phase ~= game.phase or newRound then
        game.phase, game.round, game.phaseMs = phase, round, phaseMs
        if phase == PH_FREEZE and round == 1 then game.t0 = phaseMs end
        if phase == PH_FREEZE and newRound then             -- fresh: the match starts (again), everybody back to a pistol and the starting money
            game.fresh = round <= 1 or reason == 'Restart' or game.mode == 'sandbox'
            if game.fresh then game.draws = 0 end
        end
        if phase == PH_FREEZE and newRound then SFX.clear() startRound() elseif newRound then resetHostages() end     -- (joined in the middle of a round: no start for us)
        if phase == PH_LIVE then SFX.roundStart() if CH then CH.onLive() end end
        if phase == PH_OVER then
            awardRound(winner, reason)
            ST.round(round, winner)
            ACH.roundEnd(round, winner, reason)
            SFX.roundEnd(winner, reason)
            if CH then CH.roundEnd(winner) end
            local drawn = winner ~= 0 and winner ~= 1
            if drawn then game.draws = (game.draws or 0) + 1 end
            setText('csBanner', winPanel(winner, reason) and '' or (game.mode == 'sandbox' or drawn) and reason or ((winner == 1 and 'COUNTER-TERRORISTS WIN' or 'TERRORISTS WIN') .. '\n' .. reason))
            setTextColor('csBanner', drawn and 'FFFFFF' or teamColor(winner))
            if reason == 'The bomb detonated' then explodeBomb() end
        elseif phase == PH_MATCH then
            local drawn = winner ~= 0 and winner ~= 1
            setText('csBanner', 'MATCH OVER\n' .. (drawn and 'THE MATCH IS A DRAW' or teamName(winner) .. ' WIN THE MATCH'))
            setTextColor('csBanner', drawn and 'FFFFFF' or teamColor(winner))
            positionCounterStrikeBanner()
            matchOverClock = clock
        elseif phase == PH_WAIT then
            setText('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(BF side = Counter-Terrorists, Opponent side = Terrorists)')
            setTextColor('csBanner', 'FFFFFF')
        else
            setText('csBanner', phase == PH_FREEZE and round == 1 and 'Game Commencing!' or '')
            setTextColor('csBanner', 'FFFFFF')
        end
    end
end

function authoritySid()
    if RP.replay then return RP.cur or '' end           -- watching a replay: whoever sent the message at hand
    if not online then return meSid end
    if type(_G.arenaHostSid) == 'function' then            -- the room's owner, as every client sees it in the room state
        local ok, host = pcall(arenaHostSid)
        if ok and type(host) == 'string' and host ~= '' then return host end
    end
    if type(_G.arenaIsHost) == 'function' then
        local ok, isHost = pcall(arenaIsHost)
        if ok and isHost then return meSid end
    end
    local l = sortedSids()                                 -- no host information at all: everybody falls back to the same pick
    return l[1] or meSid
end

function isBotAuthority()                         -- the host simulates the bots; everybody else only watches them
    return (not RP.replay) and ((not online) or authoritySid() == meSid)
end

function broadcastBots()
    if not sends() or not isBotAuthority() then return end
    local records = {}
    for _, s in ipairs(order) do
        if s.isBot then
            records[#records + 1] = string.format('%s,%d,%d,%d,%.3f,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d',
                s.sid, s.team, floor(s.x), floor(s.y), s.ang, floor(max(0, s.hp)), s.alive and 1 or 0, s.weapon,
                s.kills, s.deaths, floor(s.jumpZ), s.duck and 1 or 0, floor(max(0, s.armor)), floor(s.zoom or 0), s.flags or 0)
        end
    end
    net('B|' .. (CHEATS.botStop and '1' or '0') .. ':' .. (game.round or 0) .. '|' .. table.concat(records, ';'))
end

function botName(sid, team)                          -- a common name from BotProfile.db (the same on every client, no two bots alike)
    local n = tonumber(sid:match('(%d+)$'))
    local real = OG.profiles()                           -- (the file itself; the baked copy of it when the folder is not there)
    local list = type(_G.CHATTER_DB) == 'table' and CHATTER_DB.profiles
    local name
    if n and real and #real > 0 then
        name = real[((n * 53) % #real) + 1].name
    elseif n and list and #list > 0 then
        name = list[((n * 53) % #list) + 1][1]
    else
        name = (team == 1 and 'CT BOT ' or 'T BOT ') .. (sid:match('(%d+)$') or sid)
    end
    return name .. ' (Bot)'
end

-- The name of a bot follows from its id (every client works it out), and its profile from its name: so the host picks an id whose name is
-- a profile that suits the difficulty and is not in the game yet.
local function profileFits(sid, team)
    if CV.bot_profiles == 0 or not OG.profiles() then return true end
    local name = botName(sid, team)
    for _, s in pairs(ships) do if s.name == name then return false end end
    local p = OG.profile(name)
    local bit = ({ [0] = 1, 2, 4, 8 })[AI and AI.difficulty or 1] or 2
    return not p or floor(p.mask / bit) % 2 == 1
end

function createBot(team)
    if not BSP.hasNav then return nil end                -- bots walk the nav mesh: no nav, no bots
    local tries = 0
    repeat
        timers.botSeq = (timers.botSeq or 0) + 1
        tries = tries + 1
    until not ships["csbot" .. timers.botSeq] and (tries > 300 or profileFits("csbot" .. timers.botSeq, team))
    local sid = "csbot" .. timers.botSeq
    local bot = createShip(sid, botName(sid, team), false, true, team)
    bot.lateJoin = true
    for i, member in ipairs(teamMembers(team)) do
        if member == bot then spawnShip(bot, i) break end
    end
    return bot
end

function botCount()
    local count = 0
    for _, s in ipairs(order) do if s.isBot then count = count + 1 end end
    return count
end

function autoBotTeam()
    local t, ct = #teamMembers(0), #teamMembers(1)
    if t < ct then return 0 end
    if ct < t then return 1 end
    return getRandomInt(0, 1)
end

function kickBots(team)
    local removed = 0
    for i = #order, 1, -1 do
        local s = order[i]
        if s.isBot and (team == nil or s.team == team) then
            if bomb.carrier == s.sid then dropBomb(s, true) end
            removeShip(s)
            removed = removed + 1
        end
    end
    return removed
end

function broadcastRules()
    net(string.format('M|%d|%d|%d|%d|%d|%d|%d|%d', CFG.freeze, CFG.round, CFG.maxRounds, CFG.winLimit, CFG.timeLimit, CFG.startMoney,
        CFG.buyTime, CFG.c4timer))
end

function broadcastG()
    local g = game
    local reason = (g.reason or ''):gsub('|', '/')
    if reason == '' then reason = '-' end                 -- empty fields would shift the others when splitting
    local msg = string.format('%d|%d|%d|%d|%d|%d|%s|%d|%d|%d|%d|%d|%d', g.phase, g.round, floor(g.phaseMs), g.scoreT, g.scoreCT, g.winner,
        reason, bomb.planted and 1 or 0, floor(bomb.plantMs), floor(bomb.x), floor(bomb.y), bomb.defused and 1 or 0,
        floor(bomb.z or 0)) .. '|' .. nowMs() .. '|' .. game.t0
    net('G|' .. msg)
    local d = bomb.dropped
    net('I|C|' .. (bomb.carrier or '-') .. (d and string.format('|%d|%d|%d|%d', floor(d.x), floor(d.y), floor(d.z), d.ground and 1 or 0) or ''))
    broadcastRules()
    net('C|' .. (CHEATS.on and 1 or 0))
end

function matchWinner()                              -- -1: a draw
    if game.scoreT == game.scoreCT then return -1 end
    return game.scoreT > game.scoreCT and 0 or 1
end

function setPhase(phase, round, winner, reason)    -- authority only
    if not V.started and phase ~= PH_WAIT then return end
    local p = game
    local scoreT, scoreCT = p.scoreT, p.scoreCT
    if phase == PH_OVER then
        if winner == 1 then
            scoreCT = scoreCT + 1
        elseif winner == 0 then
            scoreT = scoreT + 1
        end
    end
    applyG(phase, round, nowMs(), scoreT, scoreCT, winner or -1, reason or '', bomb.planted, bomb.plantMs, bomb.x, bomb.y, bomb.defused)
    broadcastG()
end

-- A map without a nav mesh has no bots, so a lone player (or a sandbox map, one that is not a CS map at all) has nobody to play a round
-- against: nobody has to be on the other side, and a round does not end by elimination or by the clock, only when everyone is dead.
function isPractice(nT, nCT)
    return BSP ~= nil and not BSP.hasNav and (BSP.mode == 'sandbox' or nT == 0 or nCT == 0)
end

-- the clock ran out: who wins that depends on the map (CheckRoundTimeExpired); a map without an objective ends in a draw
local TIMEOUT = {
    bomb = { 1, 'Time ran out' }, hostage = { 0, 'The hostages were not rescued' }, vip = { 0, 'The VIP has not escaped!' },
    escape = { 1, 'The terrorists have not escaped!' },
}

function authorityTick()
    if not V.started then return end
    local g = game
    local t = nowMs()
    local nT, nCT = #teamMembers(0), #teamMembers(1)
    local practice = isPractice(nT, nCT)
    if g.phase == PH_WAIT then
        if (nT > 0 and nCT > 0) or (practice and nT + nCT > 0) then setPhase(PH_FREEZE, 1) end
    elseif g.phase == PH_FREEZE then
        if t >= g.phaseMs + (CFG.freeze * 1000) then setPhase(PH_LIVE, g.round) end
    elseif g.phase == PH_LIVE then
        local aliveT, aliveCT = 0, 0
        for _, s in ipairs(order) do
            if s.alive then if s.team == 0 then aliveT = aliveT + 1 else aliveCT = aliveCT + 1 end end
        end
        -- CheckWinConditions: the VIP, the escape, the bomb, then who is still alive, and the hostages last
        local winner, reason
        if g.mode == 'vip' and VIP then winner, reason = VIP.check()
        elseif g.mode == 'escape' and ESC then winner, reason = ESC.check(aliveT) end
        if winner then                                       -- (decided by the map's own rule)
        elseif bomb.defused then winner, reason = 1, 'Bomb has been defused'
        elseif bomb.planted and t >= bomb.plantMs + CFG.c4timer * 1000 then winner, reason = 0, 'The bomb detonated'
        elseif practice then
            local alive = aliveT + aliveCT
            if alive == 0 or (nT + nCT >= 2 and alive <= 1 and g.mode == 'sandbox') then winner, reason = aliveCT > 0 and 1 or 0, 'Round over' end
        elseif aliveT + aliveCT == 0 and (nT == 0 or nCT == 0) then winner, reason = -1, 'Round Draw!'     -- (an empty team has not been eliminated)
        elseif aliveCT == 0 and nCT > 0 then winner, reason = 0, 'All Counter-Terrorists eliminated'
        elseif aliveT == 0 and nT > 0 and not bomb.planted then winner, reason = 1, 'All Terrorists eliminated' end
        if not winner and g.mode == 'hostage' and hostagesDone() then winner, reason = 1, 'All hostages have been rescued' end
        if not winner and not practice and not bomb.planted and t >= g.phaseMs + (CFG.round * 1000) then
            local over = TIMEOUT[g.mode]
            winner, reason = over and over[1] or -1, over and over[2] or 'Round Draw!'
        end
        if winner then setPhase(PH_OVER, g.round, winner, reason) end
    elseif g.phase == PH_OVER then
        if t >= g.phaseMs + OVER_MS then
            local played = g.scoreT + g.scoreCT + (g.draws or 0)
            local over = (CFG.winLimit > 0 and (g.scoreT >= CFG.winLimit or g.scoreCT >= CFG.winLimit))
                or (CFG.maxRounds > 0 and played >= CFG.maxRounds)
                or (CFG.timeLimit > 0 and t >= game.t0 + CFG.timeLimit * 60000)
            if over then
                setPhase(PH_MATCH, g.round, matchWinner(), '')
            else
                if TR then TR.beforeRound() end
                setPhase(PH_FREEZE, g.round + 1)
            end
        end
    end
end
