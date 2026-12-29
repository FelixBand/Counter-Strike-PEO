-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== inventory, money and the buy menu =====================================================================================
function bestWeapon(s)                           -- primary, then pistol, then knife
    for _, slot in ipairs({ 1, 2, 3 }) do
        local pick
        for id, w in ipairs(weapons) do if s.inv[id] and w.slot == slot and not pick then pick = id end end
        if pick then return pick end
    end
    return W_KNIFE
end

function ownsWeapon(s, id)
    local w = weapons[id]
    if not (s.inv[id] and w) then return false end
    if w.kind == 'nade' then return s == me and ammo[id] and ammo[id].clip > 0 or s ~= me end
    return true
end

function ownedList(s)                            -- in slot order, for the mouse wheel and the number keys
    local list = {}
    for slot = 1, 5 do
        for id, w in ipairs(weapons) do
            if w.slot == slot and ownsWeapon(s, id) then list[#list + 1] = id end
        end
    end
    return list
end

function giveWeapon(s, id)                       -- returns false when it does not fit
    local w = weapons[id]
    if w.kind == 'nade' then
        if s == me then
            local a = ammo[id]
            if a.clip >= (w.max or 1) then return false end
            a.clip = a.clip + 1
        end
        s.inv[id] = true
        return true
    end
    if w.slot == 1 or w.slot == 2 then                 -- a new primary / pistol replaces the old one
        for oid, ow in ipairs(weapons) do if ow.slot == w.slot then s.inv[oid] = nil end end
        if s == me and (w.slot == 1 or w.dual) then SHIELD.drop() end
    end
    SIL.set(s, id, false)
    s.inv[id] = true
    if s == me then
        local a = ammo[id]
        a.clip, a.accuracy, a.shots = w.mag, w.accuracy, 0
        if not CFG.buyAmmo then a.reserve = max(a.reserve, w.reserve) end
        a.burstMode, a.burstLeft, a.dualSide = w.defaultBurst or false, 0, false
    elseif s.mags then s.mags[id] = nil end                  -- (a bot's new gun is loaded)
    return true
end

function giveKit(s)                              -- what you have at the start of a match or after dying
    s.inv = { [W_KNIFE] = true }
    s.inv[s.team == 1 and W_USP or W_GLOCK] = true
    s.armor, s.helmet, s.kit, s.nvg, s.sil = 0, false, false, false, nil
    SHIELD.clear(s)
    if s == me then
        for id, w in ipairs(weapons) do if w.kind == 'nade' then ammo[id].clip = 0 end end
        resetLocalAmmo(true)
        if CFG.buyAmmo then                      -- CBasePlayer::GiveDefaultItems
            for _, a in ipairs(ammo) do a.reserve = 0 end
            if s.team == 1 then ammo[W_USP].reserve = 24 else ammo[W_GLOCK].reserve = 40 end
        end
    elseif s.isBot then
        s.mags, s.spare = {}, {}
        AI.addSpare(s, s.team == 1 and W_USP or W_GLOCK, s.team == 1 and 24 or 40)
    end
    if VIP and VIP.is(s) then s.armor, s.helmet = 200, true end
    s.weapon = bestWeapon(s)
end

BUY_TREE = {
    { label = 'Handguns', items = { W_USP, W_GLOCK, W_DEAGLE, W_P228, W_FIVESEVEN, W_ELITE } },
    { label = 'Shotguns', items = { W_M3, W_XM1014 } },
    { label = 'Sub-Machine Guns', items = { W_MP5, W_TMP, W_MAC10, W_UMP45, W_P90 } },
    { label = 'Rifles', items = { W_AK, W_M4, W_GALIL, W_FAMAS, W_SG552, W_AUG } },
    { label = 'Sniper Rifles', items = { W_AWP, W_SCOUT, W_SG550, W_G3SG1 } },
    { label = 'Machine Guns', items = { W_M249 } },
    { label = 'Primary Ammo', ammo = 1, items = {} },
    { label = 'Secondary Ammo', ammo = 2, items = {} },
    { label = 'Equipment', items = { 'kevlar', 'helmet', 'defuser', 'nvg', W_HE, W_FLASH, W_SMOKE, 'shield' } },
}
EQUIP = { kevlar = { name = 'Kevlar Vest', price = 650 }, helmet = { name = 'Kevlar + Helmet', price = 1000 },
          defuser = { name = 'Defuse Kit', price = 200, team = 1 },      -- halves the 10 s it takes to defuse the bomb
          nvg = { name = 'Night Vision', price = 1250 },
          shield = { name = 'Tactical Shield', price = 2200, team = 1 } }

-- may this team buy this (a weapon's or an item's `team` field)? A gamemode can replace this.
function teamAllows(want, team) return want == nil or want == team end

-- can `me` open the buy menu right now? returns inZone, inTime and, for some, why not (a gamemode can replace this)
function buyAllowed()
    local inTime = (game.phase == PH_FREEZE) or (game.phase == PH_LIVE and nowMs() < game.phaseMs + CFG.buyTime * 1000)
    if VIP and VIP.is(me) then return false, inTime, VIP.NO_BUY end
    local inZone = me.alive and BSP.inBuyZone(me.x, me.y, me.jumpZ, me.team)
    return inZone, inTime
end

-- may `attacker` (team, sid) hurt `target` with a bullet or a grenade? Teammates are safe unless mp_friendlyfire is on (teamrules.lua)
-- (your own grenade does hurt you)
function canHurt(team, owner, target, isNade)
    if target.sid == owner then return isNade == true end
    if target.sid == owner then return isNade == true end      -- (your own grenade always hurts you)
    return target.team ~= team or CV.mp_friendlyfire == 1
end

local function equipPrice(s, id)
    if id == 'helmet' and s.armor >= 100 then return EQUIP.helmet.price - EQUIP.kevlar.price end      -- the helmet alone
    if id == 'helmet' and s.helmet then return EQUIP.kevlar.price end                                  -- the vest alone
    return EQUIP[id].price
end

function buyOptions(s, page)                    -- the entries shown for a menu page, for this player's team
    local out = {}
    for _, it in ipairs(BUY_TREE[page].items) do
        local w, e = weapons[it], EQUIP[it]
        if e then if teamAllows(e.team, s.team) then out[#out + 1] = { id = it, name = e.name, price = equipPrice(s, it) } end
        elseif w and teamAllows(w.team, s.team) then out[#out + 1] = { id = it, name = w.name, price = w.price } end
    end
    return out
end

-- returns true on success, or false and the reason
function buyItem(s, id)
    if VIP and VIP.is(s) then return false, VIP.NO_BUY end
    local price = EQUIP[id] and equipPrice(s, id) or weapons[id].price
    if s.money < price then return false, OG.title('Not_Enough_Money', 'Not enough money') end
    if id == 'defuser' then
        if not teamAllows(EQUIP.defuser.team, s.team) then return false, OG.title('Weapon_Not_Available', 'Not for your team') end
        if s.kit then return false, OG.title('Already_Have_One', 'You already have that') end
        s.kit, s.money = true, s.money - price
        return true
    end
    if id == 'nvg' then
        if s.nvg then return false, OG.title('Already_Have_One', 'You already have that') end
        s.nvg, s.money = true, s.money - price
        if s == me then playCsSound('cstrike/items/equip_nvg', 0.8) end
        return true
    end
    if id == 'shield' then return SHIELD.buy(price) end
    if EQUIP[id] then
        local wantHelmet = id == 'helmet'
        if s.armor >= 100 and (s.helmet or not wantHelmet) then
            return false, OG.title(s.helmet and 'Already_Have_Kevlar_Helmet' or 'Already_Have_Kevlar', 'You already have that')
        end
        s.armor, s.helmet = 100, s.helmet or wantHelmet
        if s == me then SFX.armor() end
    else
        local w = weapons[id]
        if not teamAllows(w.team, s.team) then return false, OG.title('Weapon_Not_Available', 'Not for your team') end
        if s.inv[id] and w.kind ~= 'nade' then return false, OG.title('Already_Have_One', 'You already have that') end
        if w.dual and flagOn(s, FLAG.shield) then return false, 'Not with a shield' end
        if not giveWeapon(s, id) then return false, OG.title('Cannot_Carry_Anymore', 'You cannot carry more') end
        if s == me and w.buyReserve ~= nil then ammo[id].reserve = w.buyReserve end
    end
    s.money = s.money - price
    return true
end

-- BuyGunAmmo: rounds in one clip and its price, per calibre
local AMMO_CLIP = { ['338'] = { 10, 125 }, ['357sig'] = { 13, 50 }, ['45acp'] = { 12, 25 }, ['50ae'] = { 7, 40 }, ['556'] = { 30, 60 }, ['556box'] = { 30, 60 },
    ['57mm'] = { 50, 50 }, ['762'] = { 30, 80 }, ['9mm'] = { 30, 20 }, buckshot = { 8, 65 } }

-- ammo for your gun in this slot (1 primary, 2 pistol): one clip, or as much as you can pay for and carry
function buyAmmo(slot, all)
    if VIP and VIP.is(me) then return false, VIP.NO_BUY end
    local id = botHasSlot(me, slot)
    if not id then return false, 'You have no such weapon' end
    local w, a = weapons[id], ammo[id]
    local clip = AMMO_CLIP[w.ammo or w.bullet] or AMMO_CLIP['556']
    if a.reserve >= w.reserve then return false, OG.title('Cannot_Carry_Anymore', 'You cannot carry more') end
    if me.money < clip[2] then return false, OG.title('Not_Enough_Money', 'Not enough money') end
    repeat
        a.reserve, me.money = min(w.reserve, a.reserve + clip[1]), me.money - clip[2]
    until not all or a.reserve >= w.reserve or me.money < clip[2]
    playCsSound('cstrike/items/9mmclip1')
    return true
end

-- BEGIN CS SOURCE-STYLE BOT AI (port_cs16_bot_ai.py)
-- Weapon pools and preference flags are adapted from ReGameDLL_CS's CS bot BuyState.
-- Team 0 = Terrorists; team 1 = Counter-Terrorists.
BOT_PRIMARY_BUY = {
    [0] = { -- Terrorists
        { W_M3,       'shotgun', false }, { W_XM1014, 'shotgun', false },
        { W_MAC10,    'smg',     false }, { W_MP5,    'smg',     false },
        { W_UMP45,    'smg',     false }, { W_P90,    'smg',     false },
        { W_GALIL,    'rifle',   true  }, { W_AK,     'rifle',   true  },
        { W_SCOUT,    'sniper',  false }, { W_SG552,  'rifle',   true  },
        { W_AWP,      'sniper',  true  }, { W_G3SG1,  'sniper',  true  },
        { W_M249,     'machine', false },
    },
    [1] = { -- Counter-Terrorists
        { W_M3,       'shotgun', false }, { W_XM1014, 'shotgun', false },
        { W_TMP,      'smg',     false }, { W_MP5,    'smg',     false },
        { W_UMP45,    'smg',     false }, { W_P90,    'smg',     false },
        { W_FAMAS,    'rifle',   true  }, { W_SCOUT,  'sniper',  false },
        { W_M4,       'rifle',   true  }, { W_AUG,    'rifle',   false },
        { W_SG550,    'sniper',  true  }, { W_AWP,    'sniper',  true  },
        { W_M249,     'machine', false },
    },
}
BOT_PISTOL_BUY = {
    [0] = { W_P228, W_DEAGLE, W_ELITE },
    [1] = { W_P228, W_DEAGLE, W_FIVESEVEN },
}

function botHasSlot(s, slot)
    for id, w in ipairs(weapons) do
        if w.slot == slot and s.inv and s.inv[id] then return id end
    end
    return nil
end

function botBuyPreferences(b)
    -- Keep one preference profile for the life of the bot, as in CS botprofile weapon preferences.
    if b.botBuyPrefs then return b.botBuyPrefs end
    local style
    if b.aggr > 0.72 then style = 'aggressive'
    elseif b.skill > 0.70 and b.aggr < 0.38 then style = 'marksman'
    elseif b.teamwork > 0.78 then style = 'team'
    else style = 'balanced' end
    b.botBuyStyle = style

    local scored = {}
    for _, row in ipairs(BOT_PRIMARY_BUY[b.team] or BOT_PRIMARY_BUY[0]) do
        local id, class, preferred = row[1], row[2], row[3]
        local score = getRandomFloat(0, 2.0)
        if b.skill >= 0.68 and preferred then score = score + 5.0 end
        if style == 'aggressive' then
            if class == 'smg' then score = score + 5.0
            elseif class == 'shotgun' then score = score + 3.5
            elseif class == 'rifle' then score = score + 1.5
            elseif class == 'sniper' then score = score - 2.0
            else score = score - 1.0 end
        elseif style == 'marksman' then
            if class == 'sniper' then score = score + 5.0
            elseif class == 'rifle' then score = score + 2.5
            elseif class == 'smg' then score = score - 1.5 end
        elseif style == 'team' then
            if class == 'rifle' then score = score + 3.0
            elseif class == 'smg' then score = score + 1.5 end
        else -- balanced
            if class == 'rifle' then score = score + 2.0
            elseif class == 'smg' then score = score + 1.0 end
        end
        -- Do not let an expensive sniper/machine gun dominate every profile's affordable buys.
        local w = weapons[id]
        score = score - ((w and w.price or 0) / 5000) * (style == 'marksman' and 0.5 or 1.2)
        scored[#scored + 1] = { id = id, score = score }
    end
    table.sort(scored, function(a, c)
        if a.score == c.score then return a.id < c.id end
        return a.score > c.score
    end)
    -- the guns the profile asks for (WeaponPreference, best first) come before everything the scores above made of it
    local mine, have = {}, {}
    for _, key in ipairs(b.prof and b.prof.prefs or {}) do
        for id, w in ipairs(weapons) do
            if w.key == key and not w.hidden and w.slot == 1 then mine[#mine + 1] = id have[id] = true break end        -- ("shield" is not a gun: the code above buys that)
        end
    end
    b.botBuyPrefs, b.botProfPrefs = {}, #mine
    for _, id in ipairs(mine) do b.botBuyPrefs[#b.botBuyPrefs + 1] = id end
    for _, item in ipairs(scored) do
        if not have[item.id] then b.botBuyPrefs[#b.botBuyPrefs + 1] = item.id end
    end
    return b.botBuyPrefs
end

function botAffordableCandidates(b, ids, reserve)
    local out = {}
    for _, id in ipairs(ids) do
        local w = weapons[id]
        if w and (w.team == nil or w.team == b.team) and w.price <= b.money - reserve then
            out[#out + 1] = id
        end
    end
    return out
end

function botPickPistol(b)
    local pool = BOT_PISTOL_BUY[b.team] or BOT_PISTOL_BUY[0]
    local affordable = botAffordableCandidates(b, pool, 0)
    if #affordable == 0 then return nil end
    -- Deagles are more attractive to accurate bots; aggressive bots are more likely to use Elite.
    if b.skill > 0.75 and getRandomInt(1, 100) <= 45 then
        for _, id in ipairs(affordable) do if id == W_DEAGLE then return id end end
    end
    if b.botBuyStyle == 'aggressive' then
        for _, id in ipairs(affordable) do if id == W_ELITE then return id end end
    end
    return affordable[getRandomInt(1, #affordable)]
end

function botReloadDuration(w, clip)
    if not w then return 2.0 end
    if w.shells then
        return min(3.0, max(0.8, (w.mag - (clip or 0)) * (w.reload or 0.55) + 0.45))
    end
    return w.reload or 2.0
end
-- END CS SOURCE-STYLE BOT AI

function botBuyAmmo(b, slot)                     -- as much for this gun as he can pay for and carry, at the player's prices
    local id = botHasSlot(b, slot)
    if not id or not CFG.buyAmmo then return end
    local w = weapons[id]
    local clip = AMMO_CLIP[w.ammo or w.bullet] or AMMO_CLIP['556']
    while b.money >= clip[2] and AI.spare(b, id) < (w.reserve or 0) do
        AI.addSpare(b, id, clip[1])
        b.money = b.money - clip[2]
    end
end

function botBuy(b) -- CS-style: preferences first for harder bots, otherwise choose from the team's legal buy pool
    if AI then AI.init(b) end
    local startingMoney = b.money
    local prefs = botBuyPreferences(b)
    local function try(id) return id and buyItem(b, id) or false end

    -- ReGameDLL's BuyState refuses purchases outside a buy zone.
    if BSP and BSP.inBuyZone and not BSP.inBuyZone(b.x, b.y, b.jumpZ, b.team) then
        b.weapon = AI.bestGun(b)
        AI.load(b)
        return
    end

    -- As in BuyState, try the bot's ranked weapon preferences before random fallback.
    -- A surviving primary is kept when it is already the first preference; otherwise
    -- the bot may replace it with its preferred affordable weapon this round.
    local currentPrimary = botHasSlot(b, 1)
    if currentPrimary then
        for _, preferred in ipairs(prefs) do
            if preferred == currentPrimary then break end               -- everything further down the list is a step back
            if #botAffordableCandidates(b, { preferred }, 0) > 0 then try(preferred) break end
        end
    else
        local candidates = botAffordableCandidates(b, prefs, 0)
        if #candidates > 0 then
            local pick
            local first = candidates[1]
            local wanted = false                                         -- is the first gun it can pay for one of the profile's own choices?
            for i = 1, b.botProfPrefs or 0 do if prefs[i] == first then wanted = true end end
            if wanted then pick = first                                  -- BuyState: the first WeaponPreference that it can pay for
            elseif b.skill >= 0.70 then
                -- Harder bots bias toward their strongest preferences, with some variety.
                pick = candidates[getRandomInt(1, min(3, #candidates))]
            else
                pick = candidates[getRandomInt(1, #candidates)]
            end
            try(pick)
        end
    end

    botBuyAmmo(b, 1)

    -- Buy armor after the primary, matching the CS bot buy sequence.
    if (b.armor or 0) < 100 then
        if b.money >= 1000 then try('helmet')
        elseif b.money >= 650 then try('kevlar') end
    elseif not b.helmet and b.money >= 350 then
        try('helmet')
    end

    if b.team == 1 and not b.kit and b.money >= 200 and getRandomInt(1, 100) <= 70 then try('defuser') end        -- CS bots buy a defuser

    -- Replace only the team-default pistol; do not keep spending on a pistol we already upgraded.
    local pistol = botHasSlot(b, 2)
    local defaultPistol = b.team == 1 and W_USP or W_GLOCK
    local pistolChance = not pistol and 100 or (pistol == defaultPistol and ((startingMoney < 1000) and 75 or 33) or 0)
    if pistolChance > 0 and getRandomInt(1, 100) <= pistolChance then
        try(botPickPistol(b))
    end
    botBuyAmmo(b, 2)

    -- ReGameDLL buys one grenade with a 33.3% chance; avoid flashes beside humans.
    local allBots, hasGrenade = true, false
    for _, mate in ipairs(order) do
        if mate.team == b.team and not mate.isBot then allBots = false end
    end
    hasGrenade = b.inv and (b.inv[W_HE] or b.inv[W_FLASH] or b.inv[W_SMOKE]) or false
    if not hasGrenade and getRandomInt(1, 100) <= 33 then
        local roll = getRandomInt(1, 100)
        local grenade
        if allBots then
            grenade = roll <= 10 and W_SMOKE or (roll <= 35 and W_FLASH or W_HE)
        else
            grenade = roll <= 10 and W_SMOKE or W_HE
        end
        try(grenade)
    end

    b.weapon = AI.bestGun(b)
    AI.load(b)
end


-- one kill for the killer, on the client that answers for him: frags and money, a teammate and the VIP counted as the game does
function killReward(killer, victim)
    local mate = TR ~= nil and not noTeams() and victim.team == killer.team
    killer.kills = killer.kills + (mate and -1 or 1)
    local gain = mate and -3300 or VIP and VIP.is(victim) and 2500 or 300
    killer.money = max(0, min(MAX_MONEY, killer.money + gain))
    if mate then TR.teamKill(killer) elseif killer == me then ST.kill(victim) end
end

-- CHalfLifeMultiplay: what the winners get, by the way the round ended (everything that is not in the list: 3250)
ROUND_MONEY = {
    ['The bomb detonated'] = 3500, ['All hostages have been rescued'] = 2500,
    ['The VIP has escaped!'] = 3500, ['The terrorists have escaped!'] = 3150, ['The terrorists have not escaped!'] = 0,
    ['The CTs have prevented most of the terrorists from escaping!'] = 3500,
}
local function winMoney(reason)
    local gain = ROUND_MONEY[reason] or (game.mode ~= 'bomb' and reason:find('^All .* eliminated') and 3000) or 3250
    if game.mode == 'escape' and ESC and game.winner == 1 then gain = floor(gain * (1 - ESC.ratio())) end     -- less for every one that got away
    return gain
end

-- round results, applied to everybody on every client (each client only trusts its own money)
function awardRound(winner, reason)
    if AI then AI.hist.tLost = (winner ~= 0) end
    if winner ~= 0 and winner ~= 1 then return end             -- a draw pays nobody
    local lost, loser = game.streak, 1 - winner
    -- the losers' bonus: 1400, then 500 more for every lost round in a row up to 3400; ending a losing streak brings it back to 1500
    if lost[winner] > 1 then game.loserBonus = 1500 end
    lost[winner], lost[loser] = 0, lost[loser] + 1
    if lost[loser] > 1 and game.loserBonus < 3000 then game.loserBonus = game.loserBonus + 500 end
    local touched, rescued = 0, rescuedCount()
    for _, h in ipairs(hosts) do if h.used then touched = touched + 1 end end
    for _, s in ipairs(order) do
        local gain
        if s.team == winner then
            gain = winMoney(reason)
        elseif s.alive and ((reason == 'Time ran out' and s.team == 0) or reason == 'The hostages were not rescued') then
            gain = 0                                         -- sat the round out without going for the objective
        elseif game.mode == 'escape' and s.team == 0 then
            gain = 0                                         -- (escape maps have no bonus for the terrorists)
        else
            gain = game.loserBonus
            if s.team == 0 and reason == 'Bomb has been defused' then gain = gain + 800 end      -- at least it was planted
        end
        if s.team == 1 then gain = gain + 100 * touched + 750 * rescued end
        if reason == 'The VIP has escaped!' and VIP and VIP.is(s) then gain = gain + 2500 end
        s.money = min(MAX_MONEY, s.money + gain)
    end
end
