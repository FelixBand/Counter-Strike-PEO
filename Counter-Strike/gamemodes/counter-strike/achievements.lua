-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== achievements =========================================================================================================
-- The Counter-Strike: Source achievements, on Psych Online's own achievement system (data/achievements.json lists them, the images
-- are in images/achievements/; both are made by dev-tools/make_achievements.py, which also writes ACHIEVEMENTS.md with what is TODO).
-- Only the local player earns them, and only in this gamemode, in a live match, not in a replay and not with cheats on.
--
-- The hooks (all one-liners elsewhere):  feedLine -> ACH.death   markDead -> ACH.snap   fireBullet -> ACH.hit   firePrimaryRound -> ACH.fired
--   hurt -> ACH.hurt   startRound -> ACH.roundStart   applyG (round over) -> ACH.roundEnd   pickupBomb -> ACH.bombPicked
--   hooks.lua: plant -> ACH.planted, defuse -> ACH.defuseStart / defuseStop / defused   H.lateFrame -> ACH.tick
ACH = { r = {}, pend = {}, rem = {}, done = {}, spree = {}, myOn = {}, onMe = {}, dealt = {}, preHp = {}, preDealt = {}, bombPick = {},
        nextFlush = 0, money = nil, stuck = {} }

local MASTERS = {
    pistol_master = { 'deagle', 'usp', 'glock18', 'p228', 'fiveseven', 'elite' },
    smg_master = { 'mp5', 'ump45', 'tmp', 'mac10', 'p90' },
    shotgun_master = { 'm3', 'xm1014' },
    rifle_master = { 'galil', 'famas', 'ak47', 'm4a1', 'sg552', 'aug', 'scout', 'awp', 'sg550', 'g3sg1', 'm249' },
    master_at_arms = { 'deagle', 'usp', 'glock18', 'p228', 'fiveseven', 'elite', 'mp5', 'ump45', 'tmp', 'mac10', 'p90', 'm3', 'xm1014',
        'ak47', 'm4a1', 'galil', 'famas', 'sg552', 'aug', 'scout', 'awp', 'sg550', 'g3sg1', 'm249', 'hegrenade' },
}
local MAP_ACH = {}                                           -- filled lazily: 'map_<songPath>' exists?

local function callable(name) return type(rawget(_G, name)) == 'function' end

function ACH.on()
    return GM.id == 'counter-strike' and me ~= nil and BSP ~= nil and not RP.replay and not CHEATS.on and callable('unlockAchievement')
end

-- a one-off achievement
function ACH.unlock(id)
    if ACH.done[id] or not ACH.on() then return end
    ACH.done[id] = true                                      -- (also stops a second try if the call below fails)
    if callable('achievementExists') and not achievementExists(id) then return end
    if callable('isAchievementUnlocked') then
        local ok, got = pcall(isAchievementUnlocked, id)
        if ok and got then return end
    end
    pcall(unlockAchievement, id)
    ACH.checkMasters()
end

-- a counter (the achievement has a maxScore); handed to Psych Online every couple of seconds and at the end of every round
function ACH.add(id, n)
    if not ACH.on() or ACH.done[id] then return end
    ACH.pend[id] = (ACH.pend[id] or 0) + (n or 1)
end

function ACH.flush()
    if not callable('addAchievementScore') then return end
    local any = false
    for id, n in pairs(ACH.pend) do
        local whole = floor(n)
        if whole >= 1 then
            ACH.pend[id] = n - whole
            if not ACH.done[id] and (not callable('achievementExists') or achievementExists(id)) then
                pcall(addAchievementScore, id, whole, true)
                any = true
            end
        end
    end
    if any then ACH.checkMasters() end
end

function ACH.checkMasters()
    if not callable('isAchievementUnlocked') then return end
    for id, keys in pairs(MASTERS) do
        if not ACH.done[id] then
            local all = true
            for _, k in ipairs(keys) do
                local ok, got = pcall(isAchievementUnlocked, 'expert_' .. k)
                if not (ok and got) then all = false break end
            end
            if all then ACH.unlock(id) end
        end
    end
end

-- ===== per round ============================================================================================================
function ACH.roundStart()
    if not me then return end
    local enemy = 1 - me.team
    ACH.r = {
        t0 = clock, pistol = (game.scoreT + game.scoreCT == 0), enemies = #teamMembers(enemy), mates = #teamMembers(me.team),
        kills = 0, hs = 0, times = {}, killed = {}, teamDeaths = 0, enemyDeaths = 0, attackers = {}, nAttackers = 0, noisy = false,
        rescued = 0, killedMine = {}, camp = nil, mePlanted = false, bombFromDeath = false, pickedDead = false,
    }
    ACH.dealt, ACH.preHp, ACH.preDealt, ACH.bombPick = {}, {}, {}, {}
    ACH.money = me.money                                     -- (the new money is not "earned")
    ACH.defInt, ACH.defKilled, ACH.defLeft = false, false, nil
end

local function liveFor() local r = ACH.r return r.liveAt and (clock - r.liveAt) or 0 end

function ACH.tick(dt)
    if not ACH.on() then return end
    local r = ACH.r
    if not r.t0 then ACH.roundStart() r = ACH.r end
    if game.phase == PH_LIVE then
        if not r.liveAt then r.liveAt = clock end
        if me.alive and me.onGround and (me.speed or 0) > 150 then r.noisy = true end       -- the footsteps of engine/frame.lua
    end
    -- money earned: every rise of my money counts (buying and dying only lower it)
    if ACH.money == nil then ACH.money = me.money end
    local d = me.money - ACH.money
    if d > 0 then
        ACH.add('war_bonds', d) ACH.add('spoils_of_war', d) ACH.add('blood_money', d)
    elseif d < 0 then
        r.spent = true                                       -- I bought something this round
    end
    ACH.money = me.money
    -- hostages: who led it when it got rescued
    for _, h in ipairs(hosts) do
        if h.state == 1 and h.leader ~= '' then h.achLeader = h.leader end
        if h.state == 2 and not h.achSeen then
            h.achSeen = true
            if h.achLeader == meSid then ACH.rescued() end
        end
    end
    ACH.nextFlush = ACH.nextFlush - dt
    if ACH.nextFlush <= 0 then ACH.nextFlush = 2 ACH.flush() end
end

function ACH.rescued()
    local r = ACH.r
    r.rescued = r.rescued + 1
    ACH.add('cowboy_diplomacy', 1) ACH.add('sar_czar', 1)
    if r.rescued >= #hosts and #hosts > 0 then
        ACH.unlock('good_shepherd')
        if liveFor() <= 90 then ACH.unlock('freed_with_speed') end
    end
end

function ACH.roundEnd(round, winner, reason)
    if not ACH.on() then return end
    local r = ACH.r
    local win = (winner == me.team)
    if win then
        ACH.add('newb_world_order', 1) ACH.add('rounds_200', 1) ACH.add('rounds_5000', 1)
        if me.alive and not r.spent then ACH.add('the_frugal_beret', 1) end
        if MAP_ACH[_G.songPath] == nil then MAP_ACH[_G.songPath] = callable('achievementExists') and achievementExists('map_' .. tostring(_G.songPath)) or false end
        if MAP_ACH[_G.songPath] then ACH.add('map_' .. _G.songPath, 1) end
        if r.pistol then ACH.add('piece_initiative', 1) ACH.add('pistol_rounds_25', 1) ACH.add('piece_treaty', 1) end
        if reason == 'The bomb detonated' and me.team == 0 then ACH.unlock('someone_set_up_us_the_bomb') end
        if r.pickedDead and r.mePlanted then ACH.unlock('blast_will_and_testament') end
        if r.enemies >= 5 and liveFor() < 30 then ACH.unlock('blitzkrieg') end
        if r.enemyDeaths == 0 then ACH.unlock('cold_war') end
        if r.enemies >= 2 and r.teamDeaths == 0 and r.enemyDeaths >= r.enemies and r.kills >= 1 then ACH.unlock('mercy_rule') end
        if not r.noisy and r.kills >= 1 then ACH.unlock('black_bag_operation') end
    end
    if r.nAttackers >= 5 and me.alive then ACH.unlock('target_hardened') end
    ACH.flush()
end

-- ===== events ===============================================================================================================
-- take what the victim looked like just before it died (markDead is about to zero its health and put it on the floor)
function ACH.snap(s)
    local air = s.onGround == false
    local blind, reload
    if s.isLocal then
        blind, reload = (V.blindUntil or 0) > clock, isReloading()
    else
        blind, reload = (s.blind or 0) > clock, (s.reloadUntil or 0) > clock
    end
    local leading = false
    for _, h in ipairs(hosts) do if h.state == 1 and h.leader == s.sid then leading = true break end end
    s.snap = { air = air, blind = blind, reload = reload, zoom = s.zoom or 0, weapon = s.diedWith or s.weapon, hp = s.hp, leading = leading, at = clock }
    s.diedWith = nil
    ACH.r.bombFromDeath = ACH.r.bombFromDeath or (bomb.carrier == s.sid and s.team == (me and me.team))
end

-- I fired a gun (zoom matters when the kill comes later, the bolt-action rifles leave the scope when they fire)
function ACH.fired(wIdx) ACH.lastShot = { w = wIdx, zoom = V.zoom, clock = clock } end

-- one of my bullets hits an enemy for this much (before armour); hp is what he had before
function ACH.hit(target, amount)
    if not ACH.on() or target.team == me.team then return end
    local sid = target.sid
    ACH.preHp[sid], ACH.preDealt[sid] = target.hp, ACH.dealt[sid] or 0
    local real = min(amount, max(0, target.hp))
    ACH.dealt[sid] = (ACH.dealt[sid] or 0) + real
    for _, id in ipairs({ 'points_in_your_favor', 'youve_made_your_points', 'a_million_points_of_blight' }) do ACH.add(id, real) end
end

-- I got hurt (by `killerSid`); wasArmoredHead = the shot hit my helmeted head
function ACH.hurt(s, killerSid, headshotHelmet)
    if s ~= me or not ACH.on() then return end
    if killerSid and killerSid ~= me.sid and ships[killerSid] and ships[killerSid].team ~= me.team and not ACH.r.attackers[killerSid] then
        ACH.r.attackers[killerSid] = true
        ACH.r.nAttackers = ACH.r.nAttackers + 1
    end
    if headshotHelmet and me.hp > 0 then ACH.unlock('safety_first') end
end

function ACH.bombPicked(s)
    ACH.bombPick[s.sid] = clock
    if s == me and ACH.r.bombFromDeath then ACH.r.pickedDead = true end
end

function ACH.planted()
    if not ACH.on() then return end
    ACH.add('boomala_boomala', 1)
    ACH.r.mePlanted = true
    if me.team == 0 and ACH.r.liveAt and clock - ACH.r.liveAt <= 25 then ACH.unlock('short_fuse') end
end

local function bombLeft() return (CFG.c4timer * 1000 - (nowMs() - bomb.plantMs)) / 1000 end

function ACH.defuseStart() ACH.defLeft = bombLeft() end
function ACH.defuseStop()
    if bomb.planted and not bomb.defused then ACH.defInt, ACH.defKilled = true, false end
end
function ACH.defused()
    if not ACH.on() then return end
    ACH.add('the_hurt_blocker', 1)
    local left = bombLeft()
    if left < 1 then ACH.unlock('second_to_none') end
    if me.kit and ACH.defLeft and ACH.defLeft < DEFUSE_TIME * 2 then ACH.unlock('combat_ready') end
    if ACH.defKilled then ACH.unlock('defusus_interruptus') end
end

-- somebody died (every client sees every death once; killer may be nil)
function ACH.death(killer, victim, wIdx, headshot)
    if not ACH.on() or game.phase ~= PH_LIVE then return end
    local r = ACH.r
    local sn = victim.snap or {}
    local ksid, vsid = killer and killer.sid, victim.sid
    -- bookkeeping that needs every death
    local vSpree = ACH.spree[vsid] or 0
    ACH.spree[vsid] = 0
    if killer and killer ~= victim then ACH.spree[ksid] = (ACH.spree[ksid] or 0) + 1 end
    if victim.team == me.team then
        r.teamDeaths = r.teamDeaths + 1
        if killer and killer.team ~= me.team then r.killedMine[ksid] = (r.killedMine[ksid] or 0) + 1 end
    else
        r.enemyDeaths = r.enemyDeaths + 1
    end
    if not killer or killer == victim then return end
    local mine = (killer == me)
    if victim == me then                                      -- somebody killed me: dominations reset on my side
        ACH.onMe[ksid] = (ACH.onMe[ksid] or 0) + 1
        ACH.myOn[ksid] = 0
        return
    end
    if killer.team == victim.team then return end              -- (a team kill is nothing)
    if not mine then
        if victim.team ~= me.team and (ACH.dealt[vsid] or 0) >= 95 then ACH.unlock('primer') end
        return
    end
    -- ---- I killed an enemy ----
    local w = weapons[wIdx] or {}
    local shot = ACH.lastShot
    ACH.add('body_bagger', 1) ACH.add('corpseman', 1) ACH.add('god_of_war', 1)
    if headshot then ACH.add('battle_sight_zero', 1) end
    if w.key then ACH.add('expert_' .. w.key, 1) end
    r.kills = r.kills + 1
    if headshot then r.hs = r.hs + 1 end
    if not r.killed[vsid] then r.killed[vsid] = true r.nKilled = (r.nKilled or 0) + 1 end
    table.insert(r.times, clock)
    while #r.times > 0 and clock - r.times[1] > 15 do table.remove(r.times, 1) end
    if #r.times >= 5 then ACH.unlock('ballistic') end
    if r.kills >= 10 then ACH.unlock('unstoppable_force') end
    if r.hs >= 5 then ACH.unlock('head_shred_redemption') end
    if r.enemies >= 5 and (r.nKilled or 0) >= r.enemies then ACH.unlock('cleaner') end
    if sn.air then
        ACH.unlock('bunny_hunt')
        if not me.onGround then ACH.unlock('aerial_necrobatics') end
    end
    if (V.blindUntil or 0) > clock then ACH.unlock('blind_fury') end
    if me.alive and me.hp == 1 then ACH.unlock('dead_man_stalking') end
    if sn.reload then ACH.unlock('shot_with_their_pants_down') end
    if wIdx == W_ELITE and sn.weapon == W_ELITE then ACH.unlock('akimbo_king') end
    if w.kind == 'knife' and r.pistol then ACH.unlock('street_fighter') end
    if not me.alive and wIdx == W_HE then ACH.unlock('premature_burial') end
    if w.sp ~= 'sniper' and not w.kind and ammo[wIdx] and ammo[wIdx].clip == 0 and wIdx == me.weapon then ACH.unlock('magic_bullet') end
    local zoomed = shot and shot.w == wIdx and shot.zoom > 0
    if w.sp == 'sniper' then
        if not zoomed then ACH.unlock('hip_shot') end
        local vw = weapons[sn.weapon]
        if zoomed and vw and vw.sp == 'sniper' and (sn.zoom or 0) > 0 then ACH.unlock('eye_to_eye') end
        if zoomed then
            local c = r.camp
            if c and (c.x - me.x) ^ 2 + (c.y - me.y) ^ 2 < 64 then c.n = c.n + 1 else r.camp = { x = me.x, y = me.y, n = 1 } end
            if r.camp.n >= 2 then ACH.unlock('happy_camper') end
        end
    end
    local pre = ACH.preHp[vsid]
    if pre and pre <= 5 and (ACH.preDealt[vsid] or 0) == 0 then ACH.unlock('finishing_schooled') end
    if (r.killedMine[vsid] or 0) >= 10 then ACH.unlock('immovable_object') end
    if vSpree >= 3 then ACH.unlock('kill_one_get_one') end
    if ACH.bombPick[vsid] and clock - ACH.bombPick[vsid] <= 3 then ACH.unlock('participation_award') end
    if ACH.defInt and victim.team == 0 then ACH.defKilled = true end
    if me.team == 0 and sn.leading then ACH.unlock('dead_shepherd') end
    -- dominations: 4 kills in a row on the same player without him killing me in between
    local n = ACH.myOn[vsid] or 0
    if (ACH.onMe[vsid] or 0) >= 4 then
        ACH.unlock('insurgent')
        ACH.add('cant_keep_a_good_man_down', 1)
    end
    ACH.onMe[vsid] = 0
    if n >= 4 then ACH.unlock('overkill') end
    if n >= 7 then ACH.unlock('excessive_brutality') end
    ACH.myOn[vsid] = n + 1
    if n + 1 == 4 then ACH.unlock('repeat_offender') ACH.add('decimator', 1) end
end
