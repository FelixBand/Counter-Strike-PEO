-- Counter-Strike's hooks into the engine (see engine/gamemode.lua for the list and when each one is called).
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local H = GM.cur
local AMMO_KEYS = { 'COMMA', 'PERIOD' }
local RADIO_KEYS = { 'X', 'C', 'V' }
local NUMBERS = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' }
local act = { planting = false, defusing = false }     -- this frame's hold-E results, read again after the movement

function H.kit(s) giveKit(s) end
function H.spawnBots(myTeam)
    if not BSP.hasNav then return end                     -- no .nav: nobody to walk the map
    for team = 0, 1 do
        local have = (team == myTeam) and 1 or 0
        for _ = 1, BOTS_PER_TEAM - have do createBot(team) end
    end
end
function H.net(sid, body) return handleNet(sid, body) end
function H.suicide(s) s.kills = s.kills - 1 die(s, s.sid, 0, false) end
function H.teamChanging(s) if bomb.carrier == s.sid then dropBomb(s, true) end end
function H.notAlive()
    plantProg, defuseProg = 0, 0
    if V.buy ~= nil or V.buyFree then                       -- died with the buy menu open: it must not keep the mouse
        V.buy, V.buyFree = nil, false
        if not CHEATS.freeMouse then
            runHaxeCode("game.variables.set('csFree', false); game.variables.remove('csLX'); game.variables.remove('csWait');")
        end
    end
end

-- a weapon that came with the map (see engine/weapons.lua) shows up on the buy page its `buy` field names
function H.weaponAdded(def, id)
    if not def.buy or (def.price or 0) <= 0 then return end
    for _, page in ipairs(BUY_TREE) do
        if page.label == def.buy then page.items[#page.items + 1] = id return end
    end
    table.insert(BUY_TREE, #BUY_TREE, { label = def.buy, items = { id } })       -- a new page, before Equipment
end

-- ===== input =====
function H.input(dt)
    -- buy menu (B): number keys belong to it while it is open; the mouse pointer is handed back while it is
    local menuWasOpen = V.buy ~= nil                         -- clicks that used the menu must not also shoot or scope
    local escapeTapped = menuWasOpen and tapped('ESCAPE')
    if escapeTapped then V.suppressPauseUntil = clock + 0.35 end
    local wantFree = V.buy ~= nil
    if wantFree ~= V.buyFree and not TOUCH then
        V.buyFree = wantFree
        if wantFree then
            runHaxeCode("game.variables.set('csFree', true); FlxG.mouse.visible = true;")
        elseif not CHEATS.freeMouse then
            runHaxeCode("game.variables.set('csFree', false); game.variables.remove('csLX'); game.variables.remove('csWait');")
        end
    end
    local inZone, inTime, whyNot = buyAllowed()
    local canBuyNow = inTime and inZone
    V.inBuyZone, V.canBuy = inZone, canBuyNow
    if tapped('B') then
        if V.buy ~= nil then V.buy = nil
        elseif canBuyNow then V.buy, V.buyMsg = 0, ''
        elseif me.alive then
            V.buyNote = whyNot or (inTime and 'You are not in a buy zone.' or 'The buy time has expired.')
            V.buyNoteUntil = clock + 2
        end
    end
    if V.buy ~= nil and not canBuyNow then V.buy = nil end
    for slot, key in ipairs(AMMO_KEYS) do                    -- buyammo1 / buyammo2, one clip at a time
        if canBuyNow and tapped(key) then
            local ok, why = buyAmmo(slot)
            if not ok then V.buyNote, V.buyNoteUntil = why, clock + 2 end
        end
    end
    if V.buy ~= nil then
        for n, key in ipairs(NUMBERS) do
            if tapped(key) then buyPress(n) end
        end
        -- Esc leaves the menu; Backspace (or the right mouse button) goes up one page. (0 is FNF's mute key, so it is not used.)
        if escapeTapped or tapped('ESCAPE') then
            V.suppressPauseUntil = clock + 0.35
            V.buy = nil
        elseif tapped('BACKSPACE') or clicked('right') then V.buy = (V.buy ~= 0) and 0 or nil end
        if V.buy ~= nil and clicked('left') then
            local row = buyRowAt()
            if row then
                local count = (V.buy == 0) and #BUY_TREE or #buyOptions(me, V.buy)
                if row <= count then buyPress(row)
                elseif V.buy == 0 and row == count + 1 then V.buy, V.buyMsg = 'presets', ''
                elseif row == count + 2 then V.buy = (V.buy ~= 0) and 0 or nil end          -- the Back / Exit row
            end
        end
    end
    -- the radio menus: a number says the line, the same key closes the menu
    for page, key in ipairs(RADIO_KEYS) do
        if tapped(key) then V.radio = V.radio ~= page and page or nil end
    end
    if V.buy ~= nil then V.radio = nil end
    local radio = V.radio
    if radio then
        for n = 1, #RADIO[radio] do
            if tapped(NUMBERS[n]) then
                V.radio = nil
                if clock >= (V.radioNext or 0) then
                    V.radioNext = clock + 1.5
                    SFX.radio(me, radio, n)
                    net('R|' .. radio .. '|' .. n)
                end
            end
        end
    end
    return menuWasOpen, V.buy ~= nil, radio ~= nil
end

-- the use key on a hostage (doors and buttons are the engine's)
function H.use()
    if game.mode ~= 'hostage' or me.team ~= 1 or not me.alive or not tapped('E') then return false end
    local h = nearestHostage(me.x, me.y, me.jumpZ, 110)
    if not h then return false end
    playFlat('cstrike/common/wpn_select', 0.4)
    if game.phase == PH_LIVE then
        if (not online) or authoritySid() == meSid then useHostage(h, me.sid) else net('U|' .. h.id) end
        playCsSound('cstrike/weapons/clipin1')
    end
    return true
end

local function say(text) V.buyNote, V.buyNoteUntil = text, clock + 2 end

function defuseTime(s) return s.kit and DEFUSE_TIME or DEFUSE_TIME * 2 end      -- 5 s with a kit, 10 s without

-- CC4::PrimaryAttack / WeaponIdle: with the C4 out, holding the trigger on a bomb site arms it; the check repeats every 0.3 s while the
-- trigger is held, the bomb is down after 3 s, and letting go, leaving the site or the ground cancels it. You cannot move meanwhile.
local function c4Arming()
    local attack = mouseHeld('left') or down('J')
    local site = siteAt(me)
    local ok = game.phase == PH_LIVE and me.alive and me.team == 0 and me.weapon == W_C4 and me.inv[W_C4] and not bomb.planted
    if not ok then
        C4.arming, plantProg = false, 0
        return false
    end
    if not C4.arming then
        if attack and clock >= C4.nextAttack and clock >= V.nextAttack then
            if not site then
                say('YOU MUST BE AT A BOMB SITE TO PLANT THE BOMB')
                C4.nextAttack = clock + 1.0
            elseif not me.onGround then
                say('YOU MUST BE ON THE GROUND TO PLANT THE BOMB')
                C4.nextAttack = clock + 1.0
            else
                C4.arming, C4.placed, C4.armedAt, C4.nextCheck = true, false, clock + PLANT_TIME, clock + 0.3
                setAnimation('arm')
            end
        end
    elseif not attack then
        C4.arming, plantProg, C4.nextAttack = false, 0, clock + 1.0
        setAnimation(C4.placed and 'draw' or 'idle')
    elseif clock >= C4.nextCheck then
        C4.nextCheck = clock + 0.3
        if site and me.onGround then
            if clock >= C4.armedAt then
                plantBomb(me.x, me.y, me.jumpZ)
                ACH.planted()
                net(string.format('P|%d|%d|%d|%d', floor(me.x), floor(me.y), floor(nowMs()), floor(me.jumpZ)))
                C4.arming, plantProg = false, 0
                return false
            elseif not C4.placed and C4.armedAt - 0.75 <= clock then
                C4.placed = true
                setAnimation('place')
            end
        else
            say(site and 'YOU MUST BE ON THE GROUND TO PLANT THE BOMB' or 'ARMING CANCELLED')
            C4.arming, plantProg, C4.nextAttack = false, 0, clock + 1.5
            setAnimation(C4.placed and 'draw' or 'idle')
        end
    end
    plantProg = C4.arming and max(0.001, clock - (C4.armedAt - PLANT_TIME)) or 0
    return C4.arming
end

function H.actions(dt, live, len, holding)
    if me.alive and (live or game.phase == PH_FREEZE) and tapped('G') then
        if me.weapon == W_C4 and bomb.carrier == me.sid and not bomb.planted then
            dropBomb(me)
            local d = bomb.dropped
            if d then
                net(string.format('I|0|%d|%d|%d|%s|%d|%d|%d', floor(d.x), floor(d.y), floor(d.z), me.sid, floor(d.vx), floor(d.vy), floor(d.vz)))
            end
        elseif not SHIELD.drop() and not dropCurrentWeapon(me, false) then
            playFlat('cstrike/common/wpn_denyselect', 0.4)
        end
    end
    act.planting = c4Arming()
    act.defusing = live and me.onGround and me.team == 1 and bomb.planted and not bomb.defused and holding and
        ((me.x - bomb.x) ^ 2 + (me.y - bomb.y) ^ 2) < 64 ^ 2 and abs(me.jumpZ - bomb.z) < 64
    return act.planting or act.defusing
end

function H.actionsPost(dt, len)
    local defusing = act.defusing
    if defusing then
        if defuseProg == 0 then playCsSound('cstrike/weapons/c4_disarm') ACH.defuseStart() end
        defuseProg = defuseProg + dt
        aiNoise(bomb.x, bomb.y, bomb.z, 700, 1, 'defuse')
        if defuseProg >= defuseTime(me) then
            defuseBomb(me.sid)
            me.kills = me.kills + 3                          -- frags for the defuser
            ACH.defused()
            net('D|1')
            defuseProg = 0
        end
    else
        if defuseProg > 0 then ACH.defuseStop() end
        defuseProg = 0
    end
end

-- ===== frame =====
function H.afterMe(dt) updateNades(dt) updateHostages(dt) end
function H.worldTick(dt) updateBombItem(dt) updateDroppedWeapons(dt) end
function H.afterWorld(dt, t) updateBomb(t) end
function H.authority(dt)
    -- round state machine (only the authority drives it; everybody else follows its G messages)
    if authoritySid() == meSid then
        authorityTick()
        if CH then CH.tick(dt) end
        timers.hb = timers.hb + dt
        if timers.hb >= 2 then timers.hb = 0 broadcastG() end
        GM.beat(dt)
    end

end
function H.netTick(dt)
    if isBotAuthority() then
        timers.bots = timers.bots + dt
        if timers.bots >= BOT_SYNC_DT then
            timers.bots = 0
            broadcastBots()
        end
    end
end
function H.lateFrame(dt, t) ST.flush() SFX.tick() ACH.tick(dt) end
function H.endCheck(dt, t)
    if game.phase == PH_MATCH and not endedSong and clock - matchOverClock > 8 then
        endedSong, ENDING = true, true
        if online and authoritySid() == meSid and type(_G.arenaEndRoom) == 'function' then pcall(arenaEndRoom) end
        ST.finish()                                         -- final numbers, and "finished" so the score gets saved
        endSong()
    end
end
function H.songEnding() ST.dirty = true ST.flush(true) end
function H.songEnded() ST.finish() end

-- ===== 3D objects =====
function H.drawSoldiers(ct)
    for i = 1, HOST.SLOTS do                                -- hostages use the slots after the 20 of the players
        local h = hosts[i]
        if h and h.state ~= 2 then
            local moving = h.drawX and (abs(h.x - h.drawX) + abs(h.y - h.drawY) > 0.3)
            h.drawX, h.drawY = h.x, h.y
            if moving then h.walkUntil = clock + 0.25 end
            local pose                                      -- 0-5 crouched and waiting, 6-9 standing, 10-17 walking, 18-23 dying, 24-27 flinching
            local flinch = clock - (h.flinchAt or -9)
            if h.state == 3 then
                local f = (clock - (h.deadAt or 0)) * 3.2
                pose = BSP.hostageBlends() and BL.pose(BL.host[4], f) or 18 + min(5, floor(f))
            elseif flinch < HOST.FLINCH and clock >= (h.walkUntil or 0) then pose = 24 + floor(flinch / HOST.FLINCH * 4)
            elseif BSP.hostageBlends() then
                if h.state == 0 then pose = BL.pose(BL.host[1], clock * 9.8)
                elseif clock < (h.walkUntil or 0) then pose = BL.pose(BL.host[3], clock * 9.4)
                else pose = BL.pose(BL.host[2], clock * 2.4) end
            elseif h.state == 0 then pose = floor(clock * 9.8) % 6
            elseif clock < (h.walkUntil or 0) then pose = 10 + floor(clock * 9.4) % 8
            else pose = 6 + floor(clock * 2.4) % 4 end
            if not BSP.hostage(19 + i, (i - 1) % 2, pose, h.ang, h.x, h.y, h.jumpZ) then
                local legs, torso, legYaw, dz = posesFor(h)
                BSP.soldier(19 + i, 1, legs, torso, h.ang, legYaw, dz, h.x, h.y, h.jumpZ, ct.x, ct.y)
            end
        else
            BSP.hideSoldier(19 + i)
        end
    end
end
function H.drawObjects(ct)
    if bomb.dropped and not bomb.planted then BSP.bomb(true, bomb.dropped.x, bomb.dropped.y, bomb.dropped.z, false, true)
    else BSP.bomb(bomb.planted and not bomb.defused and not bomb.exploded, bomb.x, bomb.y, bomb.z, clock < V.beepUntil) end
    for _, d in ipairs(droppedWeapons) do
        BSP.dropWeapon(d.uid, SIL.model(d.weapon, d.silenced), d.x, d.y, d.z, d.ang, ct.x, ct.y)
    end
    local ni, bi = 0, 0
    for _, n in ipairs(nades) do
        if not n.dead and ni < 8 then if not n.rest then n.spin = clock * 9 end BSP.nade(ni, n.kind, n.x, n.y, n.z + 2, ct.x, ct.y, n.spin or 0) ni = ni + 1
        elseif n.dead and n.boomUntil and clock < n.boomUntil and n.kind ~= W_SMOKE and bi < 4 then
            BSP.blast(bi, n.kind, n.x, n.y, n.z, n.kind == W_HE and 70 or 40, ct.x, ct.y, clock - (n.boomAt or clock)) bi = bi + 1
        end
    end
    for i = ni, 7 do BSP.hideNade(i) end
    if bomb.exploded and bomb.blastAt and clock - bomb.blastAt < 4.5 then BSP.bombBlast(clock - bomb.blastAt, bomb.x, bomb.y, bomb.z, ct.x, ct.y)
    else BSP.hideBombBlast() end
    for i = bi, 3 do BSP.hideBlast(i) end
    for i = 1, 8 do
        local sm
        for _, s in ipairs(smokes) do if s.slot == i then sm = s end end
        if sm and clock < sm.untilT then BSP.smoke(i, sm, clock, ct.x, ct.y) else BSP.hideSmoke(i) end
    end

end

-- ===== radar / HUD =====
function H.createRadar()
    for _, name in ipairs(BSP.mode == 'bomb' and { 'A', 'B' } or {}) do
        local sx, sy = BSP.siteGoal(name)
        if BSP.sites[name] then mkText('csMMT' .. name, name, MM_X + sx * MMS - 10, MM_Y + sy * MMS - 8, 20, 14, 'FFD060', 'center') end
    end
end
function H.radar(place)
    if BSP.mode ~= 'bomb' and V.siteLabels then             -- (the gamemode was switched away from bomb defusal)
        for _, name in ipairs({ 'A', 'B' }) do setProperty('csMMT' .. name .. '.visible', false) end
        V.siteLabels = nil
    end
    if BSP.mode == 'bomb' then
        for _, name in ipairs({ 'A', 'B' }) do
            local sx, sy = BSP.siteGoal(name)
            if BSP.sites[name] then
                V.siteLabels = true
                setProperty('csMMT' .. name .. '.visible', true)
                local out = place('csMMT' .. name, sx, sy, 10, 2)
                setProperty('csMMT' .. name .. '.alpha', out and 0.7 or 1)
            end
        end
    end
end
function H.createHud()
    mkText('csScore', '', 0, 10, VIEW_W, 22, 'FFFFFF', 'center')
    for i = 1, 4 do                                           -- who is talking on the radio (bots), bottom right
        local y = VIEW_H - 150 - i * 30
        mkRect('csVoiceBG' .. i, VIEW_W - 250, y, 220, 26, '000000', 0)
        mkRect('csVoiceBar' .. i, VIEW_W - 250, y, 5, 26, 'FFFFFF', 0)
        mkText('csVoice' .. i, '', VIEW_W - 238, y + 3, 200, 17, 'FFFFFF', 'left')
    end
    mkText('csBanner', '', 0, 200, VIEW_W, 32, 'FFFFFF', 'center')
    -- the buy menu, in the style of the CS 1.6 text menu: a translucent panel on the left, orange entries, grey when unaffordable
    mkRect('csBuyBG', BUY.x, BUY.y, BUY.w, BUY.bgH, '000000', 0.55)
    mkRect('csBuyHot', BUY.x + 6, BUY.y, BUY.w - 12, BUY.rowH, 'C01C00', 0.55)        -- the entry under the pointer, in the Source look
    setProperty('csBuyHot.visible', false)
    mkText('csBuyT', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFFFFF', 'left')
    mkText('csBuyM', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFD060', 'right')
    for i = 1, BUY.rows do
        mkText('csBuyL' .. i, '', BUY.x + 14, BUY.y + 42 + (i - 1) * BUY.rowH, BUY.w - 28, 18, BUY.on, 'left')
        mkText('csBuyP' .. i, '', BUY.x + BUY.w - 114, BUY.y + 42 + (i - 1) * BUY.rowH, 100, 18, BUY.on, 'right')
    end
    mkText('csBuyNote', '', 0, VIEW_H / 2 + 90, VIEW_W, 20, 'FF5A5A', 'center')
    setProperty('csBuyBG.visible', false)
    mkRect('csBarBG', VIEW_W / 2 - 150, 520, 300, 14, '000000', 0.6)
    mkRect('csBar', VIEW_W / 2 - 150, 520, 1, 14, 'FFA000', 1)
    mkText('csBarT', '', 0, 496, VIEW_W, 18, 'FFFFFF', 'center')
    setProperty('csBarBG.visible', false)
    setProperty('csBar.visible', false)

end
function H.hud(dt, t)
    if CH then CH.hud() end
    -- the buy menu
    if not me.alive then V.radio = nil end
    local open = V.buy ~= nil or V.radio ~= nil
    if open then
        local title, rows, money = 'Buy', {}, '$' .. floor(me.money)
        if V.radio then
            title, money = RADIO[V.radio].title, ''
            for i, line in ipairs(RADIO[V.radio]) do rows[i] = { i .. '. ' .. line[1], '', true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { byInput('Close  (' .. RADIO_KEYS[V.radio] .. ')', 'Close'), '', true }
        elseif V.buy == 0 then
            for i, page in ipairs(BUY_TREE) do rows[#rows + 1] = { i .. '. ' .. page.label, '', true, true } end
            rows[#rows + 1] = { byInput('P. ', '') .. BUY_TREE.presets.label, '', true, true }
            rows[#rows + 1] = { byInput('Exit  (Esc)', 'Exit'), '', true, true }
        else
            title = BUY_TREE[V.buy].label
            local options, at = buyOptions(me, V.buy), buyRowAt()
            V.buyItem = options[at] or V.buyPage == V.buy and V.buyItem or options[1]       -- (the picture next to the menu)
            V.buyPage = V.buy
            for i, o in ipairs(options) do rows[#rows + 1] = { i .. '. ' .. o.name, o.price and '$' .. o.price or '', me.money >= (o.price or 0), true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { byInput('Back  (Backspace)', 'Back'), '', true, true }
            if V.buyMsg and V.buyMsg ~= '' then rows[#rows + 1] = { '', '', true } rows[#rows + 1] = { V.buyMsg, '', true } end
        end
        setText('csBuyT', title)
        setText('csBuyM', money)
        local hover, hot = buyRowAt(), false
        for i = 1, BUY.rows do
            local r = rows[i]
            setText('csBuyL' .. i, r and r[1] or '')
            setText('csBuyP' .. i, r and r[2] or '')
            local color = (r and r[3]) and BUY.on or BUY.off
            if r and r[3] and r[4] and hover == i then                                          -- the entry under the pointer
                color, hot = 'FFFFFF', CV.cl_hud == 1
                setProperty('csBuyHot.y', BUY.y + 39 + (i - 1) * BUY.rowH)
            end
            if V['buyColor' .. i] ~= color then
                V['buyColor' .. i] = color
                setTextColor('csBuyL' .. i, color)
                setTextColor('csBuyP' .. i, color)
            end
        end
        setProperty('csBuyHot.visible', hot)
        -- the panel is as tall as the page needs; scale about the top edge
        local want = 42 + #rows * BUY.rowH + 14
        local k = want / BUY.bgH
        setProperty('csBuyBG.scale.y', k)
        setProperty('csBuyBG.y', BUY.y - BUY.bgH / 2 * (1 - k))
    else
        setProperty('csBuyHot.visible', false)
        V.buyPage = nil
        for _, tag in ipairs({ 'csBuyT', 'csBuyM' }) do setText(tag, '') end
        for i = 1, BUY.rows do setText('csBuyL' .. i, '') setText('csBuyP' .. i, '') end
    end
    setProperty('csBuyBG.visible', open)
    setText('csBuyNote', (V.buyNote and clock < (V.buyNoteUntil or 0)) and V.buyNote or '')
    local prog, label = 0, ''
    if plantProg > 0 then prog, label = min(1, plantProg / PLANT_TIME), byInput('PLANTING THE BOMB  (keep the mouse button down)', 'PLANTING THE BOMB  (keep holding FIRE)', 'PLANTING THE BOMB  (keep holding RT)') end
    if defuseProg > 0 then prog, label = min(1, defuseProg / defuseTime(me)), (me.kit and 'DEFUSING WITH THE DEFUSE KIT' or 'DEFUSING WITHOUT A DEFUSE KIT') .. byInput('  (hold E)', '  (keep holding USE)', '  (keep holding X)') end
    setProperty('csBarBG.visible', prog > 0)
    setProperty('csBar.visible', prog > 0)
    if prog > 0 then setGraphicSize('csBar', max(1, floor(300 * prog)), 14) updateHitbox('csBar') end
    if me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and plantProg == 0 and siteAt(me) and bomb.carrier == me.sid then
        label = me.weapon == W_C4 and byInput('HOLD THE MOUSE BUTTON TO PLANT THE BOMB', 'HOLD FIRE TO PLANT THE BOMB', 'HOLD RT TO PLANT THE BOMB') or byInput('YOU ARE AT A BOMB SITE   (5: take out the C4)', 'YOU ARE AT A BOMB SITE   (tap C4)', 'YOU ARE AT A BOMB SITE   (Y: take out the C4)')
    end
    if game.mode == 'hostage' and me.alive and me.team == 1 and game.phase == PH_LIVE and nearestHostage(me.x, me.y, me.jumpZ, 110) then
        label = byInput('PRESS E TO USE THE HOSTAGE', 'PRESS USE FOR THE HOSTAGE', 'PRESS X FOR THE HOSTAGE')
    end
    if label == '' and VIP and ESC then label = VIP.label() or ESC.label() or '' end
    setText('csBarT', label)
end
function H.hudSlow()
    setText('csScore', string.format('CT  %d   :   %d  T      ROUND %d', game.scoreCT, game.scoreT, max(1, game.round)))
    if game.phase == PH_WAIT and online then                -- say what we're actually waiting for
        if not V.started then
            setText('csBanner', '')
        else
            local nT, nCT = #teamMembers(0), #teamMembers(1)
            local why = #order < 2 and 'No game data from the other player yet.' or
                (nT == 0 and 'Everyone is on the Counter-Terrorists (BF side).' or 'Everyone is on the Terrorists (Opponent side).')
            setText('csBanner', string.format('WAITING FOR PLAYERS ON BOTH SIDES\nCT %d  -  T %d\n%s', nCT, nT, why))
        end
    end
end

-- ===== chat commands =====
local function availableWeaponKeys()
    local names = {}
    for _, w in ipairs(weapons) do
        -- Use the command key so every listed entry can be passed directly to /give.
        -- The C4 and hidden/internal entries are not ordinary giveable weapons.
        if not w.hidden and w.kind ~= 'c4' and w.kind ~= 'bomb' then
            names[#names + 1] = w.key or string.lower(w.name)
        end
    end
    return table.concat(names, ', ')
end

function H.command(cmd, arg, words, ctx)
    local say, needCheats = ctx.say, ctx.needCheats
    local function needBotAuthority()
        if online and authoritySid() ~= meSid then say('Only the host can manage bots') return false end
        return true
    end
    if false then
    elseif cmd == 'restart' then
        if online and authoritySid() ~= meSid then say('Only the host can restart') return end
        game.scoreT, game.scoreCT = 0, 0
        setPhase(PH_FREEZE, game.round + 1, -1, 'Restart')
    elseif cmd == 'mp_maxrounds' or cmd == 'mp_winlimit' or cmd == 'mp_timelimit' or cmd == 'mp_roundtime' or cmd == 'mp_freezetime'
        or cmd == 'mp_startmoney' or cmd == 'mp_buytime' or cmd == 'mp_c4timer' then
        if online and authoritySid() ~= meSid then say('Only the host can change match rules') return end
        local v = tonumber(arg)
        local key = ({ mp_maxrounds = 'maxRounds', mp_winlimit = 'winLimit', mp_timelimit = 'timeLimit', mp_roundtime = 'round',
            mp_freezetime = 'freeze', mp_startmoney = 'startMoney', mp_buytime = 'buyTime', mp_c4timer = 'c4timer' })[cmd]
        if not v then say(cmd .. ' = ' .. CFG[key]) return end
        CFG[key] = max(0, floor(v))
        if CFG.round < 10 then CFG.round = 10 end
        CFG.c4timer = max(10, CFG.c4timer)
        say(cmd .. ' set to ' .. CFG[key])
        broadcastRules()
    elseif cmd == 'bot_chatter' and CH then
        if not needBotAuthority() then return end
        local v = (arg or ''):lower()
        if v == 'normal' or v == 'minimal' or v == 'off' then CH.setVerbosity(v) end
        say('bot_chatter = ' .. CH.verbosity .. '  (normal, minimal, off)')
    elseif cmd == 'endround' then
        if online and authoritySid() ~= meSid then
            say('Only the host can end the round')
            return
        end
        if game.phase ~= PH_LIVE then
            say('There is no active round to end')
            return
        end
        -- End the current round without awarding either team a point.
        setPhase(PH_FREEZE, game.round + 1)

    elseif cmd == 'endmatch' then
        if online and authoritySid() ~= meSid then say('Only the host can end the match') return end
        setPhase(PH_MATCH, game.round, matchWinner(), '')
    elseif cmd == 'money' then
        if needCheats() then return end
        me.money = min(MAX_MONEY, tonumber(arg) or MAX_MONEY)
        say('money $' .. floor(me.money))
    elseif cmd == 'give' then
        if needCheats() then return end
        if not arg then
            say('Usage: /give <weapon>')
            say('Available weapons: ' .. availableWeaponKeys())
            return
        end
        local want
        for id, w in ipairs(weapons) do
            if not w.hidden and w.kind ~= 'c4' and w.kind ~= 'bomb'
                and (w.key == arg or string.lower(w.name) == arg) then
                want = id
                break
            end
        end
        if not want then
            say('No weapon called ' .. tostring(arg) .. '.')
            say('Available weapons: ' .. availableWeaponKeys())
            return
        end
        if giveWeapon(me, want) then deploy(want) say('gave ' .. weapons[want].name) else say('cannot carry more') end
    elseif cmd == 'bot_add' and not BSP.hasNav then
        say('This map has no nav mesh (.nav), so bots cannot walk it. Put its .nav file beside the .bsp to use bots.')
    elseif cmd == 'bot_add' then
        if not needBotAuthority() then return end
        local count, teamArg = 1, words[2]
        local requested = tonumber(words[2])
        if requested then count, teamArg = requested, words[3] end
        if count < 1 or count > MAX_BOTS or count % 1 ~= 0 then
            say('Usage: /bot_add [count] [ct|t] (max ' .. MAX_BOTS .. ' bots)')
            return
        end
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'auto' then
            say('Usage: /bot_add [count] [ct|t]')
            return
        end
        local added = min(count, MAX_BOTS - botCount())
        if added < 1 then say('Bot limit reached (' .. MAX_BOTS .. ')') return end
        if team and TR then added = TR.allow(team, added, say) end
        for _ = 1, added do createBot(team or autoBotTeam()) end
        if (CV.bot_quota or -1) >= 0 then cvarSet('bot_quota', botCount()) end          -- (or the quota would undo it)
        broadcastBots()
        say('Added ' .. added .. (added == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_kick' then
        if not needBotAuthority() then return end
        local teamArg = words[2]
        local team
        if teamArg == 'ct' or teamArg == '1' then team = 1
        elseif teamArg == 't' or teamArg == '0' then team = 0
        elseif teamArg ~= nil and teamArg ~= 'all' then
            say('Usage: /bot_kick [ct|t|all]')
            return
        end
        local removed = kickBots(team)
        if (CV.bot_quota or -1) >= 0 then cvarSet('bot_quota', botCount()) end
        broadcastBots()
        say('Removed ' .. removed .. (removed == 1 and ' bot' or ' bots'))
    elseif cmd == 'bot_status' then
        local ct, t = 0, 0
        for _, s in ipairs(order) do
            if s.isBot then
                if s.team == 1 then ct = ct + 1 else t = t + 1 end
            end
        end
        say(string.format('Bots: CT %d, T %d (total %d/%d, %s)', ct, t, ct + t, MAX_BOTS,
            CHEATS.botStop and 'stopped' or 'moving'))
    elseif cmd == 'bot_difficulty' then
        if not needBotAuthority() then return end
        local v = tonumber(arg)
        if v and v >= 0 and v <= 3 then
            AI.difficulty = floor(v)
            for _, s in ipairs(order) do if s.isBot then s.skill = nil end end
            say('bot difficulty ' .. AI.difficulty .. ' (0 easy, 1 normal, 2 hard, 3 expert): applies from the next round')
        else say('bot_difficulty is ' .. AI.difficulty .. ': use 0, 1, 2 or 3') end
    elseif cmd == 'bot_info' then
        for _, l in ipairs(AI.describe()) do say(l) end
    elseif cmd == 'bot_stop' then
        if not needBotAuthority() then return end
        if arg == nil then CHEATS.botStop = not CHEATS.botStop
        elseif arg == '0' then CHEATS.botStop = false
        elseif arg == '1' then CHEATS.botStop = true
        else say('Usage: /bot_stop [0|1]') return end
        broadcastBots()
        say('bots ' .. (CHEATS.botStop and 'stopped' or 'moving'))
    else
        return false
    end
    return true
end

-- ===== the bomb =====
-- CGrenade::C4Think: the beep sound changes in waves (c4_beep1 .. c4_beep5, each one a faster pattern, quieter to louder as the attenuation
-- falls), the first wave at once, the next after fuse / 4 seconds, every following one 10 % sooner; a beep every 1.4 s.
local BEEPS = { { 'c4_beep1', 1.5 }, { 'c4_beep2', 1.0 }, { 'c4_beep3', 0.8 }, { 'c4_beep4', 0.5 }, { 'c4_beep5', 0.2 } }
BOMB_DAMAGE, BOMB_RADIUS = 500, 500 * 3.5                    -- m_flBombRadius 500: RadiusDamage(.., radius = damage * 3.5)

function updateBomb(t)
    if bomb.planted and not bomb.defused and not bomb.exploded and game.phase == PH_LIVE then
        if not bomb.freqInt then                             -- (a client that joins late starts where the fuse is now)
            local elapsed = max(0, (t - bomb.plantMs) / 1000)
            bomb.wave, bomb.freqInt, bomb.nextFreq = 0, floor(CFG.c4timer / 4), clock - elapsed
            bomb.nextBeep, bomb.nextBlink, bomb.beep = clock + max(0, 0.5 - elapsed), clock + 2 - (elapsed % 2), nil
        end
        while clock >= bomb.nextFreq and bomb.wave < 60 do
            local w = BEEPS[bomb.wave + 1]
            if w then bomb.beep, bomb.attn = w[1], w[2] end
            bomb.nextFreq = bomb.nextFreq + bomb.freqInt
            bomb.freqInt = bomb.freqInt * 0.9
            bomb.wave = bomb.wave + 1
        end
        if clock >= bomb.nextBeep and bomb.beep then
            bomb.nextBeep = clock + 1.4
            V.beepUntil = clock + 0.15
            playAt('cstrike/weapons/' .. bomb.beep, bomb.x, bomb.y, 1000 / bomb.attn)       -- a sound is heard 1000 / attenuation units away
        end
        if clock >= bomb.nextBlink then                      -- TE_GLOWSPRITE on the C4 every 2 s
            bomb.nextBlink = clock + 2.0
            V.beepUntil = max(V.beepUntil or 0, clock + 0.3)
        end
    end
    if bomb.exploded and not bomb.blasted then
        bomb.blasted, bomb.blastAt = true, clock
        GM.call('explosion', bomb.x, bomb.y, bomb.z, 2)
        if BSP and BSP.bombed then BSP.bombed(bomb.x, bomb.y, bomb.z) end      -- what the map does with it (more explosions, steam)
        for _, s in ipairs(order) do
            local d = sqrt((s.x - bomb.x) ^ 2 + (s.y - bomb.y) ^ 2 + (s.jumpZ - bomb.z) ^ 2)
            if s.alive and (s.isLocal or (s.isBot and isBotAuthority())) and d < BOMB_RADIUS
                    and (not BSP or BSP.los(bomb.x, bomb.y, bomb.z + 8, s.x, s.y, s.jumpZ + 36)) then      -- walls stop the blast
                hurt(s, BOMB_DAMAGE * (1 - d / BOMB_RADIUS), 1.0, 'chest', s.sid, 0)
            end
        end
    end
    if not bomb.exploded then bomb.blasted = false end
end
