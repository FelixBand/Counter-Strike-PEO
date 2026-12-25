-- Sandbox hooks: no rounds. The Counter-Strike hooks stay (shooting, bots, grenades, buying, ...), these replace the round machinery.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local H = GM.cur
local CS = {}                                              -- the Counter-Strike versions of the hooks this file wraps
for k, v in pairs(H) do CS[k] = v end

function H.init()
    if CS.init then CS.init() end
    SB.prevCheats = CHEATS.on
    CHEATS.on = true                                       -- this is a sandbox: cheats are on (the host can still turn them off)
end

-- leaving (/gamemode): the rules, speeds and cheats go back to normal
function H.shutdown()
    cvarDefaults()
    CHEATS.notarget, CHEATS.botNoShoot, CHEATS.noclip, CHEATS.god = nil, nil, false, false
    CHEATS.on = SB.prevCheats or false
    V.showpos = nil
    setText('sbInfo', '')
end

function H.mapLoaded()
    game.mode = 'sandbox'                                  -- no bomb, no hostages to rescue: the bots roam and fight (AI.planElim)
    if BSP then BSP.mode = 'sandbox' end
end

function H.spawnBots() end                                 -- nobody to start with: /bot_add

-- a fresh body: the kit, a random spawn point, full health. Bots buy a weapon first (they have all the money in the world).
function sbRespawn(s)
    if s.isBot then s.money = MAX_MONEY end
    giveKit(s)
    spawnShip(s, getRandomInt(1, 16))                      -- (wraps around the map's spawn points)
    if s.isBot then
        if SB.botKnives ~= 0 then
            s.inv, s.weapon = { [W_KNIFE] = true }, W_KNIFE
        elseif SB.botPistols == 0 then
            botBuy(s)
        end
        s.clip = weapons[s.weapon].mag
        SB.replan = clock + 0.4                            -- (one new plan for all the bots that come back around now)
    end
    if s == me then
        me.weapon = bestWeapon(me)
        V.pitch, V.punchUp, V.punchSide, V.zoom, V.resumeZoom = 0, 0, 0, 0, 0
        V.nextAttack = clock + weapons[me.weapon].deploy
        V.specSid, V.specTarget, V.buy = nil, nil, nil
        setAnimation('draw')
    end
    sendState()
end

-- /cleanup: the grenades, smoke, tracers are gone and the doors are shut again
function sbCleanup()
    for _, b in ipairs(tracers) do b.active = false end
    nades, smokes = {}, {}
    clearDroppedWeapons()
    if BSP and BSP.doorReset then BSP.doorReset() end
end

-- ===== the host's tick: the game is always on =====
function H.authority(dt)
    if authoritySid() ~= meSid then return end
    if V.started and game.phase ~= PH_LIVE and game.phase ~= PH_MATCH then
        if game.phase == PH_FREEZE then setPhase(PH_LIVE, game.round)
        else setPhase(PH_FREEZE, game.round + 1) end       -- (that is what puts everybody on a spawn point, once)
    end
    timers.sbhb = (timers.sbhb or 0) + dt
    if timers.sbhb >= 2 then
        timers.sbhb = 0
        broadcastG()
        GM.beat(2)
        net('V|' .. cvarServerList())                      -- the room's settings (also for whoever came in late)
    end
end

function H.net(sid, body)
    if string.sub(body, 1, 2) == 'V|' then
        if sid == authoritySid() and sid ~= meSid then
            local rest = string.sub(body, 3)
            if rest == '!cleanup' then sbCleanup() else cvarServerApply(rest) end
        end
        return
    end
    return CS.net(sid, body)
end

-- ===== every frame: respawns, endless money and ammo =====
function H.worldTick(dt)
    CS.worldTick(dt)
    if game.phase ~= PH_LIVE then return end
    if SB.money ~= 0 then me.money = MAX_MONEY end
    if me.alive and SB.infammo > 0 then
        for id, w in ipairs(weapons) do
            local a = ammo[id]
            if a and me.inv[id] then
                if w.kind == 'nade' then
                    if SB.infammo >= 2 then a.clip = max(a.clip, w.max or 1) end
                elseif id == me.weapon or SB.infammo >= 2 then
                    a.reserve = max(a.reserve, w.reserve)
                    if SB.infammo >= 2 and me.reloadUntil <= clock then a.clip = max(a.clip, w.mag) end
                end
            end
        end
    end
    if SB.respawn >= 0 then
        if not me.alive and clock - me.deadAt >= SB.respawn then sbRespawn(me) end
        if isBotAuthority() then
            for _, s in ipairs(order) do
                if s.isBot and not s.alive and clock - s.deadAt >= SB.respawn then sbRespawn(s) end
            end
        end
    end
    if SB.replan and clock >= SB.replan then
        SB.replan = nil
        if isBotAuthority() and BSP.hasNav then AI.newRound() end
    end
end

-- ===== hud =====
function H.createHud()
    CS.createHud()
    mkText('sbInfo', '', VIEW_W - 360, 10, 340, 60, 'FFFFFF', 'right')
end
function H.hud(dt, t)
    CS.hud(dt, t)
    setText('csTimer', '')
    if SB.money ~= 0 then setText('csMoney', '') end
    if V.showpos then
        local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
        setText('sbInfo', string.format('pos  %d %d %d\nang  %d  %d\nspeed  %d', floor(me.x), floor(me.y), floor(me.jumpZ),
            floor(math.deg(me.ang)), floor(math.deg(V.pitch)), floor(speed)))
    else
        setText('sbInfo', '')
    end
end
function H.hudSlow()
    CS.hudSlow()
    setText('csScore', '')
end
