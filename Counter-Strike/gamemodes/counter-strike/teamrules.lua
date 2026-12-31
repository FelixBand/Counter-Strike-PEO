-- team rules: friendly fire, team killers, hostage killers, even teams, changing sides. Only the counter-strike gamemode loads this (TR is nil elsewhere)
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

cvar('mp_friendlyfire', 0, { help = '1: bullets (at 35 %) and grenades hurt teammates' })
cvar('mp_tkpunish', 0, { help = '1: who kills a teammate dies at the start of the next round' })
cvar('mp_autokick', 1, { help = '1: a guest who kills three teammates leaves the room' })
cvar('mp_autoteambalance', 1, { help = '1: bots change sides when the teams are uneven', changed = function() if TR then TR.uneven = false end end })
cvar('mp_limitteams', 0, { max = 20, help = '/bot_add <team> stops at this many more than the other team (0 = no limit, the original has 2)' })
cvar('mp_hostagepenalty', 13, { max = 99, help = 'a guest who kills this many hostages leaves the room (0 = never)' })
cvar('mp_forcecamera', 1, { max = 2, help = 'dead players watch: 0 anybody and free cameras, 1 their team until it is fully dead (default), 2 their team in first person until it is fully dead' })

TR = { rounds = 0, warned = false, uneven = false, kits = false }
local TEAM_BULLET, TK_LIMIT = 0.35, 3

function TR.note(text) V.buyNote, V.buyNoteUntil = text, clock + 2.5 end

-- ===== teammates =====
local function attacked(sid)
    local s = ships[sid]
    if s and me and s.team == me.team then pushFeed(OG.title('Game_teammate_attack', '%s1 attacked a teammate', s.name)) end
end
onNet('TA', function(_, v) attacked(v[1]) end)

-- the victim's side: what is left of a hit by a teammate (a grenade keeps its full damage)
function TR.scale(s, amount, killerSid, wIdx)
    local k = ships[killerSid]
    if not k or k == s or k.team ~= s.team then return amount end
    if clock >= (k.attackSaid or 0) then
        k.attackSaid = clock + 0.6
        attacked(killerSid)
        net('TA|' .. killerSid)
    end
    return wIdx == W_HE and amount or amount * TEAM_BULLET
end

-- one more offence: tells the player, and lets a guest who reaches the limit leave the room (the host, offline play and bots only pay the fine)
function TR.strike(s, key, limit, label)
    s[key] = (s[key] or 0) + 1
    if s ~= me or limit <= 0 then return end
    pushFeed(label .. ': ' .. s[key] .. ' of ' .. limit)
    if s[key] >= limit and online and not RP.replay and authoritySid() ~= meSid and type(_G.arenaLeave) == 'function' then arenaLeave() end
end

function TR.teamKill(killer)
    if killer == me then TR.note('You killed a teammate!') end
    if CV.mp_tkpunish == 1 then killer.punished = true end
    TR.strike(killer, 'teamKills', CV.mp_autokick == 1 and TK_LIMIT or 0, 'Teammate kills')
end

-- ===== changing sides =====
-- the room keeps its own sides; game.swapped turns them round for everybody (knownSide in engine/helpers.lua)
local function turn(swapped, now)
    game.swapped, TR.turned = swapped, true                  -- (turned: whoever is the host keeps telling it)
    if not now then return end                               -- heard too late: syncTeams and the bots' snapshots put everybody right
    for _, s in ipairs(order) do
        GM.call('teamChanging', s)
        s.team = not s.isBot and knownSide(s.sid) or 1 - s.team
        s.botBuyPrefs = nil
        tint(s.dot, teamColor(s.team))
    end
    TR.kits = true
end

function TR.swap()                                           -- host, between two rounds
    turn(not game.swapped, true)
    game.scoreT, game.scoreCT = game.scoreCT, game.scoreT
    net('TB|' .. (game.swapped and 1 or 0) .. '|' .. game.round + 1)
    TR.rounds = 0
end
onNet('TB', function(sid, v)
    local swapped = v[1] == '1'
    if TR and sid == authoritySid() and swapped ~= (game.swapped == true) then turn(swapped, (tonumber(v[2]) or 0) > game.round) end
end)

-- ===== even teams =====
local SAID = { OG.title('Auto_Team_Balance_Next_Round', 'Auto-Team Balance next round'), 'The teams have been balanced', 'The teams are uneven: somebody could change sides in the room' }
local function tell(n) pushFeed(SAID[n]) net('TN|' .. n) end
onNet('TN', function(sid, v) local text = SAID[tonumber(v[1]) or 0] if sid == authoritySid() and text then pushFeed(text) end end)

local function balance()
    local nT, nCT = #teamMembers(0), #teamMembers(1)
    local from, moves = nT > nCT and 0 or 1, min(4, floor(abs(nT - nCT) / 2))
    if moves == 0 or CV.mp_autoteambalance == 0 or TR.uneven then TR.warned = false return end
    if not TR.warned then TR.warned = true tell(1) return end
    TR.warned = false
    local moved = 0
    for i = #order, 1, -1 do                                 -- the last to join go first; people keep the side they picked in the room
        local b = order[i]
        if moved < moves and b.isBot and b.team == from and b.sid ~= (VIP and VIP.sid) then
            GM.call('teamChanging', b)
            b.team, b.botBuyPrefs, moved = 1 - from, nil, moved + 1
            tint(b.dot, teamColor(b.team))
            giveKit(b)
        end
    end
    tell(moved > 0 and 2 or 3)
end

-- /bot_add with a team: how many of them mp_limitteams allows. Teams made uneven on purpose stay that way.
function TR.allow(team, count, say)
    local ahead = #teamMembers(team) - #teamMembers(1 - team)
    local n = CV.mp_limitteams > 0 and max(0, min(count, CV.mp_limitteams - ahead)) or count
    if n < count then say('Too many on that team: /mp_limitteams 0 takes the limit off') end
    if ahead + n > 1 and CV.mp_autoteambalance == 1 then
        TR.uneven = true
        say('Uneven teams: the auto balance is off until the next /bot_kick')
    end
    return n
end

function TR.beforeRound()                                    -- host: a round is over and the next one comes
    TR.rounds = TR.rounds + 1
    if game.mode == 'escape' and TR.rounds >= 3 then TR.swap() end
    balance()
end

-- ===== hooks =====
GM.on('roundStart', function()
    for _, s in ipairs(order) do
        if TR.kits or (game.mode == 'escape' and s.team == 0) then giveKit(s) end      -- (escaping terrorists start from nothing every round)
        if s.punished then s.punished, s.slayAt = nil, clock + 1 end
    end
    TR.kits = false
end)

GM.on('authority', function(dt)
    for _, s in ipairs(order) do
        if s.slayAt and clock >= s.slayAt then
            s.slayAt = nil
            if s.alive and not RP.replay and (s.isLocal or (s.isBot and isBotAuthority())) then
                if s == me then TR.note('Slain for killing a teammate') end
                die(s, s.sid, 0, false)
            end
        end
    end
    if TR.turned and authoritySid() == meSid then            -- (for who missed it, or came later)
        TR.beat = (TR.beat or 0) + dt
        if TR.beat >= 2 then TR.beat = 0 net('TB|' .. (game.swapped and 1 or 0) .. '|0') end
    end
end)

GM.on('command', function(cmd, arg, words, ctx)
    if cmd == 'bot_kick' then TR.uneven = false end
    if cmd ~= 'swapteams' then return end
    if online and authoritySid() ~= meSid then ctx.say('Only the host can do that') return true end
    TR.swap()
    setPhase(PH_FREEZE, game.round + 1)
    return true
end)
COMMANDS = COMMANDS .. ' swapteams'
GM.on('help', function(say)
    say('TEAMS  (host): /mp_friendlyfire 0-1  /mp_tkpunish 0-1  /mp_autokick 0-1  /mp_autoteambalance 0-1  /mp_limitteams n  /mp_hostagepenalty n  /mp_forcecamera 0-2  /swapteams')
end)
GM.on('shutdown', function() TR, game.swapped = nil, nil end)
