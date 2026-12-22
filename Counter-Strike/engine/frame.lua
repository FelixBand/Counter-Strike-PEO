-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- CS_SOURCE_SPECTATOR_HOTFIX
-- ===== frame ================================================================================================================
function livingTeammates()
    local list = {}
    for _, s in ipairs(order) do
        if s ~= me and (RP.replay or s.team == me.team) and s.alive and s.x > -400 then list[#list + 1] = s end
    end
    return list
end

function cycleSpectator(direction)
    local list = livingTeammates()
    if #list == 0 then return end
    local current = 0
    for i, s in ipairs(list) do
        if s.sid == V.specSid then current = i break end
    end
    if current == 0 and direction < 0 then current = 1 end
    local nextIndex = ((current - 1 + direction) % #list) + 1
    V.specSid = list[nextIndex].sid
    V.specTarget = list[nextIndex]
end

function camTarget()
    if me.alive or clock - me.deadAt < 2.0 then
        V.specTarget = nil
        return me
    end
    if RP.replay then                                       -- stay on the chosen player for a moment after he dies
        local want = ships[V.specSid or '']
        if want and want.x > -400 and (want.alive or clock - (want.deadAt or -99) < 3) then
            V.specTarget = want
            return want
        end
    end
    local list = livingTeammates()
    if #list == 0 and RP.replay then
        local any = ships[V.specSid or ''] or ships[RP.focus or '']
        if any then V.specTarget = any return any end
    end
    if #list == 0 then
        V.specSid, V.specTarget = nil, nil
        return me
    end
    local target
    for _, s in ipairs(list) do
        if s.sid == V.specSid then target = s break end
    end
    if not target then
        target = list[1]
        V.specSid = target.sid
    end
    V.specTarget = target
    return target
end

function camTargetAng() return camTarget().ang end

function down(key) return not CHEATS.typing and keyboardPressed(key) and true or false end
function tapped(key) return not CHEATS.typing and keyboardJustPressed(key) and true or false end
function clicked(button) return not CHEATS.typing and mouseClicked(button) and true or false end
function mouseHeld(button) return not CHEATS.typing and mousePressed(button) and true or false end

function cycleSlot(slot)                       -- keys 1-4: the next weapon in that slot
    local list = {}
    for id, w in ipairs(weapons) do if w.slot == slot and ownsWeapon(me, id) then list[#list + 1] = id end end
    if #list == 0 then return end
    local cur
    for i, id in ipairs(list) do if id == me.weapon then cur = i end end
    local pick = list[cur and (cur % #list + 1) or 1]
    if pick ~= me.weapon then deploy(pick) end
end

function cycleWheel(dir)                        -- mouse wheel: through everything you carry, in slot order
    local list = ownedList(me)
    if #list < 2 then return end
    local cur = 1
    for i, id in ipairs(list) do if id == me.weapon then cur = i end end
    deploy(list[((cur - 1 + dir) % #list) + 1])
end

-- the buy menu: n picks entry n of the open page (keys 1-9 and mouse clicks both end up here)
function buyPress(n)
    if V.buy == 0 then
        if BUY_TREE[n] then V.buy, V.buyMsg = n, '' end
        return
    end
    local item = buyOptions(me, V.buy)[n]
    if not item then return end
    local ok, why = buyItem(me, item.id)
    if ok then
        V.buyMsg = 'Bought ' .. item.name
        playCsSound('cstrike/weapons/clipin1')
        if type(item.id) == 'number' and weapons[item.id].kind ~= 'nade' then deploy(item.id) end
    else
        V.buyMsg = why
    end
end

-- which menu row (1-based) the mouse is over, or nil. Rows are laid out in the HUD pass below (BUY.rowH apart).
function buyRowAt()
    local mx, my = getMouseX('other'), getMouseY('other')
    if type(mx) ~= 'number' or type(my) ~= 'number' then return nil end
    if mx < BUY.x or mx > BUY.x + BUY.w then return nil end
    local row = floor((my - (BUY.y + 42)) / BUY.rowH) + 1
    if row < 1 or row > BUY.rows then return nil end
    return row
end

function updateMe(dt, live, frozen)
    local lx, ly = 0, 0
    if V.lookOK and not CHEATS.typing and not CHEATS.freeMouse and type(_G.csLookX) == 'function' then
        local ok, dx = pcall(csLookX)
        if ok and type(dx) == 'number' then lx, ly = dx, (csLookY() or 0) else V.lookOK = false end
    end
    if not me.alive or game.phase == PH_MATCH then
        plantProg, defuseProg = 0, 0
        if not me.alive and game.phase ~= PH_MATCH and clock - me.deadAt >= 2.0 then
            if clicked('left') then
                cycleSpectator(1)
            elseif clicked('right') then
                cycleSpectator(-1)
            else
                local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
                if wheel ~= 0 then cycleSpectator(wheel > 0 and -1 or 1) end
            end
        end
        return
    end
    local sens = 0.0022 * (V.zoom > 0 and ZOOM[V.zoom] * 1.2 or 1)
    me.ang = me.ang + lx * sens + ((down('RIGHT') and 1 or 0) - (down('LEFT') and 1 or 0)) * 2.4 * dt
    me.ang = ((me.ang + PI) % (2 * PI)) - PI
    V.pitch = max(-1.55, min(1.55, V.pitch - ly * sens))

    -- buy menu (B): number keys belong to it while it is open; the mouse pointer is handed back while it is
    local menuWasOpen = V.buy ~= nil                         -- clicks that used the menu must not also shoot or scope
    local escapeTapped = menuWasOpen and tapped('ESCAPE')
    if escapeTapped then V.suppressPauseUntil = clock + 0.35 end
    local wantFree = V.buy ~= nil
    if wantFree ~= V.buyFree then
        V.buyFree = wantFree
        if wantFree then
            runHaxeCode("game.variables.set('csFree', true); FlxG.mouse.visible = true;")
        elseif not CHEATS.freeMouse then
            runHaxeCode("game.variables.set('csFree', false); game.variables.remove('csLX'); game.variables.remove('csWait');")
        end
    end
    local inTime = (game.phase == PH_FREEZE) or (game.phase == PH_LIVE and nowMs() < game.phaseMs + CFG.buyTime * 1000)
    local inZone = me.alive and BSP.inBuyZone(me.x, me.y, me.jumpZ, me.team)
    local canBuyNow = inTime and inZone
    V.inBuyZone, V.canBuy = inZone, canBuyNow
    if tapped('B') then
        if V.buy ~= nil then V.buy = nil
        elseif canBuyNow then V.buy, V.buyMsg = 0, ''
        elseif me.alive then
            V.buyNote = inTime and 'You are not in a buy zone.' or 'The buy time has expired.'
            V.buyNoteUntil = clock + 2
        end
    end
    if V.buy ~= nil and not canBuyNow then V.buy = nil end
    if V.buy ~= nil then
        for n, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' }) do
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
                elseif row == count + 2 then V.buy = (V.buy ~= 0) and 0 or nil end          -- the Back / Exit row
            end
        end
    else
        for i, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR' }) do
            if tapped(key) then cycleSlot(i) end
        end
        local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
        if wheel ~= 0 then cycleWheel(wheel > 0 and -1 or 1) end
    end
    if tapped('Q') and V.lastWeapon ~= me.weapon and ownsWeapon(me, V.lastWeapon) then deploy(V.lastWeapon) end
    if tapped('R') then beginReload() end

    local w, a = weapons[me.weapon], ammo[me.weapon]
    updateBurstFire()
    if w.scope and not menuWasOpen and clicked('right') and not isReloading() and clock >= V.nextAttack - w.cycle + 0.3 then
        V.zoom = (V.zoom + 1) % 3
        V.resumeZoom = 0
        playCsSound('cstrike/weapons/zoom')
    elseif w.burst and not menuWasOpen and clicked('right') and not isReloading() and clock >= V.nextAttack then
        a.burstMode = not a.burstMode
        a.burstLeft = 0
        playCsSound('cstrike/weapons/clipin1')
    end
    if V.resumeZoom > 0 and clock >= V.nextAttack then V.zoom, V.resumeZoom = V.resumeZoom, 0 end

    -- Stance input. On BSP maps, BSP.move may reject standing when the full
    -- player hull would overlap a ceiling or other low obstacle.
    me.duck = down('CONTROL')
    me.walking = down('SHIFT')

    local site = siteAt(me)
    if game.mode == 'hostage' and me.team == 1 and me.alive and game.phase == PH_LIVE and tapped('E') then
        local h = nearestHostage(me.x, me.y, me.jumpZ, 110)
        if h then
            if (not online) or authoritySid() == meSid then useHostage(h, me.sid) else net('U|' .. h.id) end
            playCsSound('cstrike/weapons/clipin1')
        end
    end
    if me.alive and BSP.use and tapped('E') and not (game.mode == 'hostage' and me.team == 1 and nearestHostage(me.x, me.y, me.jumpZ, 110)) then
        local kind, id = BSP.use(me.x, me.y, me.jumpZ + (me.duck and EYE_DUCK or EYE_STAND), me.ang, me)      -- doors, buttons
        if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. me.sid) end
    end
    local holding = down('E')
    local hasBomb = bomb.carrier == me.sid
    if live and me.alive and bomb.carrier == me.sid and tapped('G') then
        dropBomb(me)
        net(string.format('I|0|%d|%d|%d|%s', floor(me.x), floor(me.y), floor(me.jumpZ), me.sid))
    end
    local planting = live and me.onGround and me.team == 0 and not bomb.planted and site ~= nil and holding and hasBomb
    local defusing = live and me.onGround and me.team == 1 and bomb.planted and not bomb.defused and holding and
        ((me.x - bomb.x) ^ 2 + (me.y - bomb.y) ^ 2) < 64 ^ 2 and abs(me.jumpZ - bomb.z) < 64

    local jump = live and (me.onGround or me.ladder) and not holding and tapped('SPACE') and not CHEATS.noclip
    if jump and (me.waterlevel or 0) < 2 then               -- (in the water it is a stroke, not a jump: the movement plays that)
        playCsSound('cstrike/player/pl_jump' .. getRandomInt(1, 2))
    end

    local fw = (down('W') and 1 or 0) - (down('S') and 1 or 0)
    local st = (down('D') and 1 or 0) - (down('A') and 1 or 0)
    local len = sqrt(fw * fw + st * st)
    local maxSpeed = (w.scope and V.zoom > 0) and (w.scopedSpeed or 150) or w.speed
    -- BSP.move applies the stance speed after the collision-approved hull check.
    local wx, wy = 0, 0
    if len > 0 then
        local ca, sa = cos(me.ang), sin(me.ang)
        wx, wy = (ca * fw - sa * st) / len, (sa * fw + ca * st) / len
    end
    if CHEATS.noclip then                                   -- fly where you look, through everything
        local v = (me.walking and 200 or 700) * dt
        local cp, sp = cos(V.pitch), sin(V.pitch)
        local ca, sa = cos(me.ang), sin(me.ang)
        me.x, me.y = me.x + (ca * cp * fw - sa * st) * v, me.y + (sa * cp * fw + ca * st) * v
        me.jumpZ = me.jumpZ + (sp * fw + (down('SPACE') and 1 or 0) - (me.duck and 1 or 0)) * v
        me.vx, me.vy, me.jumpVZ, me.onGround, me.duck, me.hullDuck = 0, 0, 0, false, false, false
    else
        local still = frozen or planting or defusing
        if still then me.vx, me.vy = 0, 0 end
        me.ladderIn = { fw = still and 0 or fw, st = st, pitch = V.pitch, yaw = me.ang, swim = live and down('SPACE') and not holding }
        BSP.move(me, dt, wx, wy, (len > 0 and not still) and maxSpeed or 0, me.duck, jump, PHYS.duckScale, me.walking, PHYS.walkScale)
        WTR.tick(me, dt)
    end

    -- Keep eye height in sync with the collision solver's accepted stance.
    -- If a ceiling blocks standing, BSP.move leaves me.duck true and the view
    -- stays at duck height instead of clipping upward through the obstacle.
    local wantEye = me.duck and EYE_DUCK or EYE_STAND
    me.eye = me.eye + max(-140 * dt, min(140 * dt, wantEye - me.eye))

    -- trigger
    local click = clicked('left')
    local held = mouseHeld('left') or down('J')
    if w.kind == 'nade' then
        if not planting and not defusing and V.buy == nil and not menuWasOpen then nadeInput(click, held) end
    elseif live and not planting and not defusing and V.buy == nil and not menuWasOpen then
        if w.kind == 'knife' then
            if click or held then meleeAttack(false) elseif clicked('right') then meleeAttack(true) end
        elseif click or (w.auto and held) then
            primaryAttack()
        end
    end
    if not held and not click then                          -- releasing the trigger lets the recoil pattern reset
        if V.trigger then a.decayAt = clock + 0.4 end
        if w.sp ~= 'rifle' then a.shots = 0
        elseif a.shots > 0 and clock > a.decayAt then a.shots, a.decayAt = a.shots - 1, clock + 0.0225 end
    end
    V.trigger = held

    -- bomb progress
    if planting and len == 0 then
        plantProg = plantProg + dt
        if plantProg >= PLANT_TIME then
            plantBomb(me.x, me.y, me.jumpZ)
            net(string.format('P|%d|%d|%d|%d', floor(me.x), floor(me.y), floor(nowMs()), floor(me.jumpZ)))
            plantProg = 0
        end
    else
        plantProg = 0
    end
    if defusing then
        if defuseProg == 0 then playCsSound('cstrike/weapons/c4_disarm') end
        defuseProg = defuseProg + dt
        aiNoise(bomb.x, bomb.y, bomb.z, 700, 1, 'defuse')
        if defuseProg >= DEFUSE_TIME then
            defuseBomb()
            net('D|1')
            defuseProg = 0
        end
    else
        defuseProg = 0
    end
end

function updateWorld(dt)
    updateBombItem()
    local botHost = isBotAuthority()
    if BSP and BSP.doorTick then                                -- doors, buttons, triggers; we move the bodies we simulate ourselves
        BSP.doorTick(dt, order, function(s) return s == me or (s.isBot and botHost) end)
    end
    if BSP and BSP.gibTick then
        BSP.gibTick(dt)                                         -- break debris
        BSP.breakTick(dt, order, function(s) return s == me or (s.isBot and botHost) end)      -- breakables that break when touched or stood on
    end
    if botHost and BSP and not CHEATS.botStop then AI.tick(dt) end
    local k = min(1, dt * 24)                                   -- how fast other players' bodies catch up with their last packet
    for _, s in ipairs(order) do
        if s.isBot then
            if botHost then
                if not CHEATS.botStop then
                    s.wx, s.wy, s.wspeed, s.wjump, s.wduck, s.ladderWant = 0, 0, 0, false, false, 0
                    updateBot(s, dt)
                    if BSP and s.alive then BSP.move(s, dt, s.wx, s.wy, s.wspeed, s.wduck, s.wjump) WTR.tick(s, dt) end
                end
            else                                                  -- watching the host's bot: glide to its last snapshot
                s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
                s.ang = s.ang + angDiff(s.ang, s.tAng) * k
                s.jumpZ = s.jumpZ + (s.targetZ - s.jumpZ) * k
                s.onGround = s.jumpZ < 2
                if BSP then s.onGround = s.alive and s.jumpZ - BSP.floorUnder(s.x, s.y, s.jumpZ) < 4 end
            end
        end
    end
    for _, s in ipairs(order) do
        if not s.isLocal and not s.isBot then              -- remote players glide to the last position we heard of
            s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
            s.ang = s.ang + angDiff(s.ang, s.tAng) * k
            s.jumpZ = s.jumpZ + (s.targetZ - s.jumpZ) * k
            s.pitch = (s.pitch or 0) + ((s.targetPitch or 0) - (s.pitch or 0)) * k
            s.eye = (s.eye or EYE_STAND) + ((s.targetEye or EYE_STAND) - (s.eye or EYE_STAND)) * k
            s.onGround = s.jumpZ < 2
            if BSP then s.onGround = s.alive and s.jumpZ - BSP.floorUnder(s.x, s.y, s.jumpZ) < 4 end
        end
        -- gait: from the movement we actually see
        if s.px < -400 then s.px, s.py = s.x, s.y end
        local dx, dy = s.x - s.px, s.y - s.py
        local d = sqrt(dx * dx + dy * dy)
        s.px, s.py = s.x, s.y
        if d < 100 then
            s.speed = s.speed + (d / max(dt, 0.001) - s.speed) * min(1, dt * 12)
            if d > 0.3 then s.moveYaw = atan2(dy, dx) end
            s.cycle = s.cycle + d
        end
        -- footsteps: only running makes noise, like CS
        if s.alive and s.onGround and s.speed > 150 then
            s.stepDistance = s.stepDistance + d
            if s.stepDistance >= 90 then
                s.stepDistance = s.stepDistance - 90
                if BSP.hasWater and BSP.pointContents(s.x, s.y, s.jumpZ + 14.4) == -3 then       -- PM_UpdateStepSound: knee deep (wade)
                    WTR.play('cstrike/player/pl_wade' .. getRandomInt(1, 4), s, 0.65)
                elseif BSP.hasWater and BSP.pointContents(s.x, s.y, s.jumpZ + 1) == -3 then      -- feet in it (slosh)
                    local sl = { 1, 3, 2, 4 }
                    WTR.play('cstrike/player/pl_slosh' .. sl[getRandomInt(1, 4)], s, 0.5)
                else
                    playAt('cstrike/player/pl_step' .. getRandomInt(1, 4), s.x, s.y, 1100)
                end
                aiNoise(s.x, s.y, s.jumpZ, 950, s.team, 'step')
            end
        end
    end
    for _, b in ipairs(tracers) do
        if b.active then
            b.life = b.life - dt
            if b.life <= 0 then b.active = false end
        end
    end
end

function updateSpotting(dt)
    timers.spot = timers.spot + dt
    if timers.spot < 0.1 then return end
    timers.spot = 0
    for _, e in ipairs(order) do
        if e.team ~= me.team and e.alive then
            for _, f in ipairs(order) do
                if f.team == me.team and f.alive and f.x > -400 and e.x > -400 then
                    local dx, dy = e.x - f.x, e.y - f.y
                    if dx * dx + dy * dy < 2400 ^ 2 and sees(f, e) then
                        e.spotUntil = clock + 0.35
                        break
                    end
                end
            end
        end
    end
end

-- In-between poses (dev-tools/bake_blends.py): the 3D models only have 6-8 keyframes per stride, so the baker appends blended poses
-- after the keyframes and we pick the nearest one for the exact phase of the cycle. The layout must match that script:
--   index = base + (poses of the chains before) + pair * (steps - 1) + (step - 1)
BL = {}                                                -- a global on purpose: the script is at Lua's limit of 200 locals
function BL.chains(base, list)                 -- list of { first, count, steps, wraps }
    local chains, at = {}, base
    for i, c in ipairs(list) do
        local pairs_ = c[4] and c[2] or c[2] - 1
        chains[i] = { first = c[1], count = c[2], steps = c[3], wrap = c[4], at = at }
        at = at + pairs_ * (c[3] - 1)
    end
    return chains
end
do                                                       -- (no table.unpack: Psych Engine runs LuaJIT / Lua 5.1)
    local ch = BL.chains(66, { { 4, 8, 4, true }, { 12, 6, 6, true }, { 18, 6, 6, true }, { 52, 5, 4, false }, { 57, 5, 4, false } })
    BL.run, BL.duck, BL.walk, BL.die, BL.diehs = ch[1], ch[2], ch[3], ch[4], ch[5]
end
BL.host = BL.chains(18, { { 0, 6, 4, true }, { 6, 4, 4, true }, { 10, 8, 4, true } })

-- chain position f (in keyframes, any real number) -> pose to show, plus the two keyframes it sits between and how far (0-1)
function BL.pose(c, f)
    local fl = floor(f)
    local frac = f - fl
    local i
    if c.wrap then i = fl % c.count else i = max(0, min(c.count - 1, fl)) if fl >= c.count - 1 then frac = 0 end end
    local step = floor(frac * c.steps + 0.5)
    if step >= c.steps then
        step = 0
        if c.wrap then i = (i + 1) % c.count else i = min(c.count - 1, i + 1) end
    end
    local a = c.first + i
    if step == 0 then return a, a, a, 0 end
    local b = c.wrap and c.first + (i + 1) % c.count or a + 1
    return c.at + i * (c.steps - 1) + (step - 1), a, b, step / c.steps
end

-- pose numbers, in the order dev-tools/bake_assets.py lays out the player atlas.  blend: use the in-between poses (3D models only)
function posesFor(s, blend)
    if not s.alive then
        local g = min(4, (clock - s.deadAt) * 7)
        if blend then
            local pose = BL.pose(s.headshot and BL.diehs or BL.die, g)
            return -1, pose, s.ang, 0
        end
        return -1, 52 + (s.headshot and 5 or 0) + floor(g), s.ang, 0
    end
    local legs, legYaw, dz = 0, s.ang, nil
    if not s.onGround then
        legs = 2 + ((s.jumpVZ or 0) < 0 and 1 or 0)
    elseif s.speed > 20 then
        local turn = angDiff(s.ang, s.moveYaw)
        local reverse = abs(turn) > 1.92                    -- backpedalling: face forward, play the cycle backwards
        if reverse then turn = angDiff(s.ang, s.moveYaw + PI) end
        legYaw = s.ang + max(-1.2, min(1.2, turn))
        local first, count, stride = 4, 8, 150
        if s.duck then first, count, stride = 12, 6, 85
        elseif s.speed < 150 then first, count, stride = 18, 6, 135 end
        local f = floor(s.cycle / stride * count) % count
        if reverse then f = count - 1 - f end
        legs = first + f
        if blend then
            local g = s.cycle / stride * count
            if reverse then g = count - 1 - g end
            local ch = s.duck and BL.duck or (s.speed < 150 and BL.walk or BL.run)
            local a, b, t
            legs, a, b, t = BL.pose(ch, g)
            local dzs = LEG_DZ[s.team]
            dz = dzs[a + 1] + (dzs[b + 1] - dzs[a + 1]) * t
        end
    elseif s.duck then
        legs = 1
    end
    local torso
    local w = (weapons[s.weapon] or weapons[1]).cls
    local since = clock - s.shotAt
    if w >= 4 then                                          -- knife and grenades: one aim pose and one "swing / throw" pose
        torso = 62 + (w - 4) * 2 + (since < 0.35 and 1 or 0)
    elseif s.duck then
        torso = 44 + w * 2 + (since < 0.15 and 1 or 0)
    else
        torso = 24 + w * 5
        if since < 0.1 then torso = torso + 1
        elseif since < 0.2 then torso = torso + 2
        elseif s.reloadUntil > clock then torso = torso + 3 + floor(clock * 2) % 2 end
    end
    return legs, torso, legYaw, dz or LEG_DZ[s.team][legs + 1]
end

function updateCamera(dt)
    V.dmg = max(0, V.dmg - dt * 1.6)
    local len = sqrt(V.punchUp * V.punchUp + V.punchSide * V.punchSide)     -- V_DropPunchAngle
    if len > 0 then
        local keep = max(0, len - (10 + len * 0.5) * dt) / len
        V.punchUp, V.punchSide = V.punchUp * keep, V.punchSide * keep
    end
    if not V.shader then return end
    V.drawMap()
end

function V.drawMap()
    local ct = camTarget()
    local mine = (ct == me)
    local yaw = ct.ang + (mine and math.rad(V.punchSide) or 0)
    local pitch = mine and max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp))) or (ct.pitch or 0)
    local eye = ct.eye or (ct.duck and EYE_DUCK or EYE_STAND)
    if not ct.alive then eye = max(10, eye - (clock - ct.deadAt) * 90) end
    local zoom = mine and V.zoom or (ct.zoom or 0)
    local ez = ct.jumpZ + eye
    BSP.invalidate()                                        -- put the graphics state back after the 2D draws (HUD, chat), see w3Invalidate
    BSP.camera(ct.x, ct.y, ez, yaw, pitch, ZOOM[zoom])

    local slots = 0
    local blend = BSP.blends()                              -- in-between poses baked? then animations run at the full frame rate
    local ddt = min(0.1, max(0, clock - (V.lastDrawAt or clock)))
    V.lastDrawAt = clock
    for _, s in ipairs(order) do
        local visible = s.alive or s.deadAt > 0
        if not (s == ct and (s.alive or clock - s.deadAt < 2.0)) and visible and s.x > -400 and slots < NPL then
            local legs, torso, legYaw, dz = posesFor(s, blend)
            if legs >= 0 then                               -- the hips turn towards the way you run instead of snapping to it
                if not s.legYawS or not s.legYawOn then s.legYawS = legYaw
                else s.legYawS = s.legYawS + angDiff(s.legYawS, legYaw) * min(1, ddt * 16) end
                legYaw = s.legYawS
            end
            s.legYawOn = legs >= 0
            BSP.soldier(slots, s.team, legs, torso, s.ang, legYaw, dz, s.x, s.y, s.jumpZ, ct.x, ct.y, s.pitch or 0,
                        ((s.weapon == W_STAB) and W_KNIFE or s.weapon or 1) - 1)
            slots = slots + 1
        end
    end
    for i = slots, V.lastSlots - 1 do BSP.hideSoldier(i) end
    V.lastSlots = slots
    for i = 1, 4 do                                         -- hostages use slots 20-23
        local h = hosts[i]
        if h and h.state ~= 2 then
            local moving = h.drawX and (abs(h.x - h.drawX) + abs(h.y - h.drawY) > 0.3)
            h.drawX, h.drawY = h.x, h.y
            if moving then h.walkUntil = clock + 0.25 end
            local pose                                      -- 0-5 crouched and waiting, 6-9 standing, 10-17 walking
            if BSP.hostageBlends() then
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

    local nb = 0
    for _, b in ipairs(tracers) do
        if b.active and nb < 8 then
            BSP.tracer(nb, b.x, b.y, b.z, b.endX, b.endY, b.endZ, ct.x, ct.y, ez)
            nb = nb + 1
        end
    end
    for i = nb, 7 do BSP.hide('B' .. i) end
    if bomb.dropped and not bomb.planted then BSP.bomb(true, bomb.dropped.x, bomb.dropped.y, bomb.dropped.z, false, true)
    else BSP.bomb(bomb.planted and not bomb.defused and not bomb.exploded, bomb.x, bomb.y, bomb.z, clock < V.beepUntil) end
    local ni, bi = 0, 0
    for _, n in ipairs(nades) do
        if not n.dead and ni < 8 then BSP.nade(ni, n.kind, n.x, n.y, n.z, ct.x, ct.y) ni = ni + 1
        elseif n.dead and n.boomUntil and n.kind ~= W_SMOKE and bi < 4 then
            BSP.blast(bi, n.kind, n.x, n.y, n.z, n.kind == W_HE and 70 or 40, ct.x, ct.y) bi = bi + 1
        end
    end
    for i = ni, 7 do BSP.hideNade(i) end
    for i = bi, 3 do BSP.hideBlast(i) end
    for i = 1, 4 do
        local sm = smokes[i]
        if sm and clock < sm.untilT then
            local grow = min(1, (clock - sm.born) / 1.2)
            BSP.smoke(i, sm.x, sm.y, sm.z, 135 * grow, ct.x, ct.y)
        else
            BSP.hideSmoke(i)
        end
    end

    -- under water: the engine fogs everything with the colour of the water texture (GL_EXP, density from the texture). The 3D view
    -- has no fog, so the same thing is approximated: the view is cleared to the fog colour (what the sky would be) and tinted by
    -- how much fog there is at an average distance of 400 units.
    do
        local fr, fg, fb, dens
        if BSP.hasWater then
            local eyeZ = ct.jumpZ + (ct.duck and EYE_DUCK or EYE_STAND)
            fr, fg, fb, dens = BSP.waterFog(ct.x, ct.y, eyeZ)
        end
        if fr then
            local hex = string.format('%02X%02X%02X', fr, fg, fb)
            if V.waterHex ~= hex then
                V.waterHex = hex
                setProperty('csWater.color', getColorFromHex(hex))
                BSP.clearColor(fr * 65536 + fg * 256 + fb)
            end
            setProperty('csWater.alpha', min(0.7, 1 - math.exp(-dens * 400)))
        elseif V.waterHex then
            V.waterHex = nil
            setProperty('csWater.alpha', 0)
            BSP.clearColor(0x96B0CD)                         -- the sky colour of the map (bsp2port.py SKY_COLOR)
        end
    end

    setProperty('csScope.visible', zoom > 0)
    local shade = ct.alive and (mine and V.dmg * 0.45 or 0) or 0.45
    setProperty('csShade.color', ct.alive and getColorFromHex('C00000') or getColorFromHex('000000'))
    setProperty('csShade.alpha', shade)
end

-- the room knows which side everybody picked: make every client agree with it (a client that asked before the room state
-- was complete used to stay on the wrong team forever: "waiting for players on both sides")
function syncTeams()
    for _, s in ipairs(order) do
        local want = (not s.isBot) and knownSide(s.sid) or nil
        if want and s.team ~= want then
            if bomb.carrier == s.sid then dropBomb(s, true) end
            s.team = want
            tint(s.dot, teamColor(want))
            if s.isLocal then
                if game.phase ~= PH_LIVE then
                    local index = 1
                    for i, m in ipairs(teamMembers(want)) do if m == s then index = i end end
                    s.weapon = want == 1 and W_USP or W_GLOCK
                    giveKit(s)
                    resetLocalAmmo()
                    spawnShip(s, index)
                    s.alive = true
                end
                sendState()
            end
        end
    end
end

function updateNetwork(dt)
    if RP.replay then                                       -- watching: nobody to talk to, but people who stop sending have left
        timers.seen = timers.seen + dt
        if timers.seen >= 1 then
            timers.seen = 0
            for i = #order, 1, -1 do
                local s = order[i]
                if not s.isBot and clock - s.lastSeen > 4 then removeShip(s) end
            end
        end
        return
    end
    if not sends() then return end
    timers.send = timers.send + dt
    if timers.send >= SEND_DT then timers.send = 0 sendState() end
    if isBotAuthority() then
        timers.bots = timers.bots + dt
        if timers.bots >= BOT_SYNC_DT then
            timers.bots = 0
            broadcastBots()
        end
    end
    if BSP and BSP.doorSnapshot and authoritySid() == meSid then
        timers.doors = (timers.doors or 0) + dt
        if timers.doors >= 2 then timers.doors = 0 net('O|S|' .. BSP.doorSnapshot()) end
    end
    if not online then return end
    timers.team = timers.team + dt
    if timers.team >= 1 then timers.team = 0 syncTeams() end
    timers.seen = timers.seen + dt
    if timers.seen >= 1 then
        timers.seen = 0
        local present = {}
        for _, sid in ipairs(sortedSids()) do present[sid] = true end
        for i = #order, 1, -1 do
            local s = order[i]
            if not s.isLocal and not s.isBot and not present[s.sid] and clock - s.lastSeen > 3 then removeShip(s) end
        end
    end
end

function updateBomb(t)
    if bomb.planted and not bomb.defused and not bomb.exploded and game.phase == PH_LIVE then
        local left = max(0, (bomb.plantMs + BOMB_MS - t) / BOMB_MS)
        if clock >= bomb.nextBeep then
            bomb.nextBeep = clock + 0.15 + left * 1.25          -- beeps speed up as the fuse runs out
            V.beepUntil = clock + 0.08
            playAt('cstrike/weapons/c4_beep1', bomb.x, bomb.y, 2600)
        end
    end
    if bomb.exploded and not bomb.blasted then
        bomb.blasted = true
        for _, s in ipairs(order) do
            local d = sqrt((s.x - bomb.x) ^ 2 + (s.y - bomb.y) ^ 2 + (s.jumpZ - bomb.z) ^ 2)
            if s.alive and (s.isLocal or (s.isBot and isBotAuthority())) and d < 875 then hurt(s, 500 * (1 - d / 875), 1.0, 'chest', s.sid, 0) end
        end
    end
    if not bomb.exploded then bomb.blasted = false end
end

function updateRadar()
    local R = V.radar
    if not R then                                           -- the fixed radar picture
        for _, s in ipairs(order) do
            local show = s.alive and s.x > -400 and isSpotted(s)
            setProperty(s.dot .. '.visible', show)
            if show then
                setProperty(s.dot .. '.x', MM_X + s.x * MMS - 3)
                setProperty(s.dot .. '.y', MM_Y + s.y * MMS - 3)
            end
        end
        return
    end
    local ct = camTarget()
    local dt = min(0.1, max(0, clock - (R.t or clock)))
    R.t = clock
    -- zoom: out while you move, back in (a little slower) when you stop
    local spd = ct == me and sqrt(me.vx * me.vx + me.vy * me.vy) or (ct.speed or 0)
    local want = max(0, min(1, (spd - 40) / 190))
    R.zoom = R.zoom + (want - R.zoom) * (1 - math.exp(-dt * (want > R.zoom and 2.6 or 1.3)))
    local rw = V.radarStill + (V.radarMove - V.radarStill) * R.zoom          -- map units from the middle to the rim
    local a = ct.ang
    local ca, sa = cos(a), sin(a)
    local half = V.radarD / 2
    local k = half / rw
    setShaderFloatArray('csRadar', 'uA', { ct.x * MMS / BSP.radarW, ct.y * MMS / BSP.radarH, rw * MMS / BSP.radarW, rw * MMS / BSP.radarH })
    setShaderFloatArray('csRadar', 'uB', { -sa, -ca, 0, 0 })
    local cx, cy = MM_X + half, MM_Y + half
    local function place(tag, wx, wy, size, edge)           -- map position -> circle; past the rim it sticks to the rim
        local dx, dy = wx - ct.x, wy - ct.y
        local sx, sy = (-dx * sa + dy * ca) * k, (-dx * ca - dy * sa) * k
        local d = sqrt(sx * sx + sy * sy)
        local lim = half - edge
        local out = d > lim
        if out then sx, sy = sx / d * lim, sy / d * lim end
        setProperty(tag .. '.x', cx + sx - size)
        setProperty(tag .. '.y', cy + sy - size)
        return out
    end
    for _, s in ipairs(order) do
        local show = s ~= ct and s.alive and s.x > -400 and isSpotted(s)
        setProperty(s.dot .. '.visible', show)
        if show then
            local out = place(s.dot, s.x, s.y, 3, 6)
            setProperty(s.dot .. '.alpha', out and 0.55 or 1)
        end
    end
    if BSP.mode == 'bomb' then
        for _, name in ipairs({ 'A', 'B' }) do
            local sx, sy = BSP.siteGoal(name)
            if sx then
                local out = place('csMMT' .. name, sx, sy, 10, 12)
                setProperty('csMMT' .. name .. '.y', getProperty('csMMT' .. name .. '.y') - 7)       -- (text boxes are taller than they are wide)
                setProperty('csMMT' .. name .. '.alpha', out and 0.7 or 1)
            end
        end
    end
end

-- CHudAmmo::DrawCrosshair: the gap grows when moving, jumping and firing, and shrinks when crouched
function updateCrosshair(dt)
    local w = weapons[me.weapon]
    local show = me.alive and not w.scope and w.kind == nil
    local gap = w.cross[1]
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if not me.onGround then gap = gap * 2
    elseif me.duck then gap = gap * 0.5
    elseif speed >= (w.sp == 'rifle' and 140 or 5) then gap = gap * 1.5 end
    if clock - me.shotAt < 0.05 then V.crossDist = min(15, V.crossDist + w.cross[2]) end
    V.crossDist = max(gap, V.crossDist - (V.crossDist * 0.8 + 6) * dt)
    local g, len = floor(V.crossDist * 1.5), floor(((V.crossDist - gap) * 0.5 + 5) * 1.5)
    local cx, cy = VIEW_W / 2, VIEW_H / 2
    local parts = { { cx - g - len, cy - 1, len, 2 }, { cx + g, cy - 1, len, 2 }, { cx - 1, cy - g - len, 2, len }, { cx - 1, cy + g, 2, len } }
    for i, p in ipairs(parts) do
        local tag = 'csX' .. i
        setProperty(tag .. '.visible', show)
        setProperty(tag .. '.x', p[1])
        setProperty(tag .. '.y', p[2])
        setProperty(tag .. '.scale.x', p[3] / 2)
        setProperty(tag .. '.scale.y', p[4] / 2)
        updateHitbox(tag)
    end
end

function updateTargetName()       -- "Friend: name" under the crosshair, CS's target ID
    local text, color = '', 'FFFFFF'
    if me.alive then
        local dx, dy, best = cos(me.ang), sin(me.ang), 1600
        for _, s in ipairs(order) do
            if s ~= me and s.alive and s.x > -400 then
                local toX, toY = s.x - me.x, s.y - me.y
                local along = toX * dx + toY * dy
                if along > 0 and along < best and toX * toX + toY * toY - along * along < 15 * 15 then
                    local z = me.jumpZ + me.eye + along * tan(V.pitch) - s.jumpZ
                    if z > 0 and z < (s.duck and 49 or 63) and sees(me, s) then
                        best = along
                        if s.team == me.team then text = string.format('Friend: %s   Health: %d%%', s.name, max(0, floor(s.hp)))
                        else text = 'Enemy: ' .. s.name end
                        color = s.team == me.team and '40FF40' or 'FF4040'
                    end
                end
            end
        end
    end
    setText('csTarget', text)
    if text ~= '' and V.targetColor ~= color then
        V.targetColor = color
        setTextColor('csTarget', color)
    end
end

function updateHud(dt, t)
    local timerText = ''
    if game.phase == PH_FREEZE then
        timerText = string.format('0:%02d', ceil(max(0, (game.phaseMs + (CFG.freeze * 1000) - t) / 1000)))
    elseif game.phase == PH_LIVE then
        if bomb.planted and not bomb.defused then
            timerText = 'BOMB PLANTED'
        elseif isPractice(#teamMembers(0), #teamMembers(1)) then
            timerText = ''                                   -- nothing to count down to
        else
            local left = max(0, (game.phaseMs + (CFG.round * 1000) - t) / 1000)
            timerText = string.format('%d:%02d', floor(left / 60), floor(left % 60))
        end
    end
    setText('csTimer', timerText)
    setText('csMy', me.alive and string.format('+ %d    AP %d', floor(max(0, me.hp)), floor(me.armor)) or '')
    local a, cw = ammo[me.weapon], weapons[me.weapon]
    local ammoText = string.format('%s   %d | %d', cw.name, a.clip, a.reserve)
    if cw.burst then ammoText = cw.name .. (a.burstMode and '  [BURST]' or (cw.auto and '  [AUTO]' or '  [SEMI]')) .. string.format('   %d | %d', a.clip, a.reserve) end
    if cw.kind == 'knife' then ammoText = cw.name elseif cw.kind == 'nade' then ammoText = cw.name .. '   x' .. a.clip end
    setText('csAmmo', me.alive and ammoText or '')
    setText('csMoney', string.format('$ %d', floor(me.money)))
    local specMode = not me.alive and game.phase ~= PH_MATCH and clock - me.deadAt >= 2.0
    local spec = specMode and V.specTarget or nil
    setProperty('csSpecBG.visible', specMode)
    if spec then
        local id = spec.weapon == W_STAB and W_KNIFE or spec.weapon
        local w = weapons[id] or weapons[W_USP]
        local ammoText = ''
        if w.kind == 'nade' then
            ammoText = string.format('x%d', floor(spec.clip or 0))
        elseif w.kind ~= 'knife' then
            ammoText = string.format('%d / %d', floor(spec.clip or 0), floor(spec.reserve or 0))
        end
        setText('csSpecName', string.format('SPECTATING  |  %s  (%s)', spec.name, spec.team == 1 and 'CT' or 'T'))
        setText('csSpecInfo', string.format('%d HP    %s%s', floor(max(0, spec.hp or 0)), w.name,
            ammoText ~= '' and ('    ' .. ammoText) or ''))
        setText('csSpecHelp', 'LEFT CLICK: NEXT PLAYER    RIGHT CLICK: PREVIOUS PLAYER    MOUSE WHEEL: CYCLE')
    elseif specMode then
        setText('csSpecName', 'SPECTATING')
        setText('csSpecInfo', 'No living teammates available')
        setText('csSpecHelp', 'Waiting for the next round')
    else
        setText('csSpecName', '')
        setText('csSpecInfo', '')
        setText('csSpecHelp', '')
    end
    -- flashbang: a white screen that fades out
    local blind = (V.blindUntil or 0) - clock
    local white = blind > 0 and min(1, blind / max(0.5, (V.blindTotal or 1) * 0.55)) or 0
    if white ~= V.whiteShown then
        V.whiteShown = white
        setProperty('csWhite.alpha', white)
        setProperty('csWhite.visible', white > 0)
    end
    -- the buy menu
    local open = V.buy ~= nil
    if open then
        local title, rows, money = 'Buy', {}, floor(me.money)
        if V.buy == 0 then
            for i, page in ipairs(BUY_TREE) do rows[#rows + 1] = { i .. '. ' .. page.label, '', true, true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { 'Exit  (Esc)', '', true, true }
        else
            title = BUY_TREE[V.buy].label
            for i, o in ipairs(buyOptions(me, V.buy)) do rows[#rows + 1] = { i .. '. ' .. o.name, '$' .. o.price, me.money >= o.price, true } end
            rows[#rows + 1] = { '', '', true }
            rows[#rows + 1] = { 'Back  (Backspace)', '', true, true }
            if V.buyMsg and V.buyMsg ~= '' then rows[#rows + 1] = { '', '', true } rows[#rows + 1] = { V.buyMsg, '', true } end
        end
        setText('csBuyT', title)
        setText('csBuyM', '$' .. money)
        local hover = buyRowAt()
        for i = 1, BUY.rows do
            local r = rows[i]
            setText('csBuyL' .. i, r and r[1] or '')
            setText('csBuyP' .. i, r and r[2] or '')
            local color = (r and r[3]) and BUY.on or BUY.off
            if r and r[3] and r[4] and hover == i then color = 'FFFFFF' end                     -- the entry under the pointer
            if V['buyColor' .. i] ~= color then
                V['buyColor' .. i] = color
                setTextColor('csBuyL' .. i, color)
                setTextColor('csBuyP' .. i, color)
            end
        end
        -- the panel is as tall as the page needs; scale about the top edge
        local want = 42 + #rows * BUY.rowH + 14
        local k = want / BUY.bgH
        setProperty('csBuyBG.scale.y', k)
        setProperty('csBuyBG.y', BUY.y - BUY.bgH / 2 * (1 - k))
    else
        for _, tag in ipairs({ 'csBuyT', 'csBuyM' }) do setText(tag, '') end
        for i = 1, BUY.rows do setText('csBuyL' .. i, '') setText('csBuyP' .. i, '') end
    end
    setProperty('csBuyBG.visible', open)
    setText('csBuyNote', (V.buyNote and clock < (V.buyNoteUntil or 0)) and V.buyNote or '')
    setText('csBuyZone', (V.canBuy and me.alive) and 'BUY ZONE  (B)' or '')

    local prog, label = 0, ''
    if plantProg > 0 then prog, label = plantProg / PLANT_TIME, 'PLANTING THE BOMB  (stand still, hold E)' end
    if defuseProg > 0 then prog, label = defuseProg / DEFUSE_TIME, 'DEFUSING  (hold E)' end
    setProperty('csBarBG.visible', prog > 0)
    setProperty('csBar.visible', prog > 0)
    if prog > 0 then setGraphicSize('csBar', max(1, floor(300 * prog)), 14) updateHitbox('csBar') end
    if me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and plantProg == 0 and siteAt(me) then
        label = bomb.carrier == me.sid and 'HOLD E TO PLANT THE BOMB' or ''
    end
    if label == '' and me.alive and game.phase == PH_LIVE and me.team == 0 and not bomb.planted and BSP then
        if bomb.carrier == me.sid then label = 'YOU HAVE THE BOMB   (G: drop)'
        elseif bomb.dropped then label = 'THE BOMB IS ON THE GROUND' end
    end
    if game.mode == 'hostage' and me.alive and me.team == 1 and game.phase == PH_LIVE and nearestHostage(me.x, me.y, me.jumpZ, 110) then
        label = 'PRESS E TO USE THE HOSTAGE'
    end
    setText('csBarT', label)
    if V.hintUntil and clock > V.hintUntil then
        setProperty('csHint.visible', false)
        V.hintUntil = nil
    end

    timers.hud = timers.hud + dt                            -- the rest changes rarely
    if timers.hud < 0.1 then return end
    timers.hud = 0
    updateTargetName()
    setText('csScore', string.format('CT  %d   :   %d  T      ROUND %d', game.scoreCT, game.scoreT, max(1, game.round)))
    local lines = {}
    if down('Z') or game.phase == PH_MATCH then
        local list = {}
        for _, s in ipairs(order) do table.insert(list, s) end
        table.sort(list, function(x, y) if x.team ~= y.team then return x.team > y.team end return x.kills > y.kills end)
        table.insert(lines, 'TEAM   PLAYER          KILLS / DEATHS')
        for _, s in ipairs(list) do
            table.insert(lines, string.format('%-4s   %-16s %3d / %d%s', s.team == 1 and 'CT' or 'T', s.name, floor(s.kills),
                floor(s.deaths), s.alive and '' or '   DEAD'))
        end
    end
    setText('csPlayers', table.concat(lines, '\n'))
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
    for i = #feed, 1, -1 do if feed[i].untilT < clock then table.remove(feed, i) end end
    local fl = {}
    for _, f in ipairs(feed) do table.insert(fl, f.text) end
    setText('csFeed', table.concat(fl, '\n'))
end

-- Esc closes the buy menu instead of pausing the game. The short latch covers
-- the same key event arriving at onPause after updateMe has already closed it.
function onPause()
    if V.buy ~= nil or clock < (V.suppressPauseUntil or 0) then return FUNCTION_STOP end
end


-- the next recorded message
function RP.dispatch(idx, body)
    local sid = RP.sidAt[idx]
    if not sid then return end
    local kind = string.sub(body, 1, 1)
    if kind == 'B' then                                     -- a complete list of the bots
        RP.bm, RP.bo = {}, {}
        local _, recs = body:match('^B|(%d)|(.*)$')
        for rec in string.gmatch(recs or '', '[^;]+') do
            local bsid = rec:match('^([^,]+)')
            if bsid then RP.bo[#RP.bo + 1] = bsid RP.bm[bsid] = rec end
        end
    elseif kind == 'b' then                                 -- only the ones that changed: the rest stays as it was
        local stopped, recs = body:match('^b|(%d)|(.*)$')
        if not stopped then return end
        for rec in string.gmatch(recs, '[^;]+') do
            local bsid = rec:match('^([^,]+)')
            if bsid then
                if not RP.bm[bsid] then RP.bo[#RP.bo + 1] = bsid end
                RP.bm[bsid] = rec
            end
        end
        local all = {}
        for _, bsid in ipairs(RP.bo) do all[#all + 1] = RP.bm[bsid] end
        body = 'B|' .. stopped .. '|' .. table.concat(all, ';')
    end
    RP.cur = sid                                            -- "the authority" is whoever sent this
    local ok, err = pcall(handleNet, sid, body)
    if not ok and RP.errors < 5 then
        RP.errors = RP.errors + 1
        debugPrint('replay: ' .. tostring(err))
    end
end

-- replay: called every frame while one is being watched (dt is already scaled by the replay speed)
function RP.step(dt)
    if not RP.fixed then
        RP.fixed = true                                     -- Psych's own replay player must not press the recorded keys
        runHaxeCode("var rp = game.replayPlayer; if (rp != null) { try { Reflect.setField(rp, 'events', []); } catch (e:Dynamic) {} }")
    end
    RP.t = RP.t + dt * 1000
    while RP.i <= RP.cnt and RP.evT[RP.i] <= RP.t do
        local i = RP.i
        RP.i = i + 1
        RP.dispatch(RP.evI[i], RP.evB[i])
    end
    local tgt = camTarget()                                 -- the invisible spectator stands where the watched player stands
    if tgt and tgt ~= me then me.x, me.y, me.jumpZ, me.team = tgt.x, tgt.y, tgt.jumpZ, tgt.team end
end

function onUpdate(elapsed)
    if not BSP then return end
    if not me then return end
    if RP.replay then elapsed = elapsed * RP.rate() end      -- the replay speed (arrow keys)
    local dt = min(elapsed, RP.replay and 0.15 or 0.05)
    clock = clock + dt
    CLK.ms = (CLK.ms or getSongPosition()) + elapsed * 1000
    if RP.replay then RP.step(dt) end
    keepMusicGoing(dt)
    local t = nowMs()
    setProperty('camZooming', false)

    updateChat()
    if online and not V.started and type(_G.arenaAllReady) == 'function' then
        local ok, ready = pcall(arenaAllReady)
        if ok and ready == true then V.started = true end
    end
    local live = game.phase == PH_LIVE
    local frozen = game.phase == PH_FREEZE or game.phase == PH_WAIT

    updateMe(dt, live, frozen)
    updateNades(dt)
    updateHostages(dt)
    updateWeaponAnimation(dt)
    updateWorld(dt)
    updateSpotting(dt)
    updateBomb(t)
    updateCamera(dt)
    updateViewModel(dt)
    updateCrosshair(dt)
    updateNetwork(dt)

    -- round state machine (only the authority drives it; everybody else follows its G messages)
    if authoritySid() == meSid then
        authorityTick()
        timers.hb = timers.hb + dt
        if timers.hb >= 2 then timers.hb = 0 broadcastG() end
    end

    updateRadar()
    updateHud(dt, t)
    ST.flush()

    if RP.replay and not endedSong and RP.i > RP.cnt and RP.t > RP.endT + 4000 then      -- the recording has run out
        endedSong, ENDING = true, true
        endSong()
    end
    if game.phase == PH_MATCH and not endedSong and clock - matchOverClock > 8 then
        endedSong, ENDING = true, true
        if online and authoritySid() == meSid and type(_G.arenaEndRoom) == 'function' then pcall(arenaEndRoom) end
        ST.finish()                                         -- final numbers, and "finished" so the score gets saved
        endSong()
    end
end

function onGameOver() return FUNCTION_STOP end

-- the song never decides when the match ends: only the rules above do (or the host leaving)
function onEndSong()
    if not ENDING then return FUNCTION_STOP end
    ST.dirty = true
    ST.flush(true)                                          -- the final numbers go in right before Psych reads them for the results screen
end
-- the SERVER says the song is over ("Exit to lobby", or everybody finished): that always goes through, for everybody
function onMessageEndSong()          -- the room is ending the song (everybody finished, or "Exit to lobby")
    ENDING = true
    ST.finish()
end

function onDestroy()
    if type(_G.csMouseBack) == 'function' then pcall(csMouseBack) end
end


-- BEGIN CS SOURCE-STYLE BOT AI (port_cs16_bot_ai.py)
-- END CS SOURCE-STYLE BOT AI
