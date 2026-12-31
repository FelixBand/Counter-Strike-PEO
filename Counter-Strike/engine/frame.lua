-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- CS_SOURCE_SPECTATOR_HOTFIX
-- ===== frame ================================================================================================================
function livingTeammates()
    local list = {}
    for _, s in ipairs(order) do
        if s ~= me and (RP.replay or allied(s, me)) and s.alive and s.x > -400 then list[#list + 1] = s end
    end
    if not RP.replay then                                   -- the opponents after your own team, if mp_forcecamera lets you
        for _, s in ipairs(order) do
            if s ~= me and hostile(s, me) and s.alive and s.x > -400 and SPEC.may(s) then list[#list + 1] = s end
        end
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
    do                                                      -- stay on the chosen player for a moment after he dies
        local want = ships[V.specSid or '']
        if want and want ~= me and want.x > -400 and SPEC.may(want) and (want.alive or clock - (want.deadAt or -99) < 3) then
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

function cycleSlot(slot)                       -- keys 1-5: the next weapon in that slot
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
        local page = BUY_TREE[n]
        if page and page.ammo then
            local ok, why = buyAmmo(page.ammo, true)
            if not ok then V.buyNote, V.buyNoteUntil = why, clock + 2 end
        elseif page then V.buy, V.buyMsg = n, '' end
        return
    end
    local item = buyOptions(me, V.buy)[n]
    if not item then return end
    local ok, why = buyItem(me, item.id)
    if ok then
        V.buyMsg = 'Bought ' .. item.name
        playCsSound('cstrike/weapons/clipin1')
        local w = weapons[item.id]
        if w and w.kind ~= 'nade' then
            deploy(item.id)
            if ammo[item.id].reserve == 0 then
                V.buyMsg = V.buyMsg .. '. ' .. byInput('Press ' .. (w.slot == 1 and ',' or '.') .. ' for spare ammo', 'Spare ammo: see Back')
            end
        end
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

function onResume()                                      -- what the mouse did in the pause menu is not a look around
    if type(_G.csLookX) == 'function' then pcall(csLookX) end
end

function updateMe(dt, live, frozen)
    local lx, ly = 0, 0
    if V.lookOK and not CHEATS.freeMouse and type(_G.csLookX) == 'function' then
        local ok, dx = pcall(csLookX)
        if not ok or type(dx) ~= 'number' then V.lookOK = false
        elseif not CHEATS.typing then lx, ly = dx, (csLookY() or 0) end        -- (read and dropped while typing, or it all comes at once afterwards)
    end
    if not me.alive or game.phase == PH_MATCH then
        GM.call('notAlive')
        if SPEC.watching() and game.phase ~= PH_MATCH then SPEC.input(dt, lx, ly) end
        return
    end
    local canMove = live or game.phase == PH_WAIT
    local sens = 0.0022 * (V.zoom > 0 and zoomTan(weapons[me.weapon], V.zoom) * 1.2 or 1)
    me.ang = me.ang + lx * sens + ((down('RIGHT') and 1 or 0) - (down('LEFT') and 1 or 0)) * 2.4 * dt
    me.ang = ((me.ang + PI) % (2 * PI)) - PI
    V.pitch = max(-1.55, min(1.55, V.pitch - ly * sens))

    -- the gamemode's menus (a click that used one must not also shoot); numbersTaken: the number keys belong to one you can shoot through
    local menuWasOpen, menuOpen, numbersTaken = GM.call('input', dt)
    if not menuOpen and not numbersTaken then
        for i, key in ipairs({ 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE' }) do
            if tapped(key) then cycleSlot(i) end
        end
        local wheel = (type(_G.csWheel) == 'function' and not CHEATS.typing) and (csWheel() or 0) or 0
        if wheel ~= 0 then cycleWheel(wheel > 0 and -1 or 1) end
    end
    if tapped('Q') and V.lastWeapon ~= me.weapon and ownsWeapon(me, V.lastWeapon) then deploy(V.lastWeapon) end
    if tapped('R') then beginReload() end

    local w, a = weapons[me.weapon], ammo[me.weapon]
    if canMove then updateBurstFire() end
    if not menuWasOpen and clicked('right') and GM.call('secondary') == true then
        -- (the gamemode had something for it: silencers, the shield)
    elseif w.scope and not menuWasOpen and clicked('right') and not isReloading() and clock >= V.nextAttack - w.cycle + 0.3 then
        V.zoom = (V.zoom + 1) % (#(w.zooms or ZOOM) + 1)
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

    local fw = (down('W') and 1 or 0) - (down('S') and 1 or 0)
    local st = (down('D') and 1 or 0) - (down('A') and 1 or 0)
    fw, st = inputMove(fw, st)
    local len = sqrt(fw * fw + st * st)
    if GM.call('use') ~= true and me.alive and BSP.use and tapped('E') then
        local kind, id = BSP.use(me.x, me.y, me.jumpZ + (me.duck and EYE_DUCK or EYE_STAND), me.ang, me)      -- doors, buttons
        if kind then net('O|U|' .. kind .. '|' .. id .. '|' .. me.sid) end
        local bombNear = type(_G.bomb) == 'table' and bomb.planted and not bomb.defused and abs(bomb.x - me.x) < 100 and abs(bomb.y - me.y) < 100
        playFlat((kind or bombNear or (BSP.nearTrigger and BSP.nearTrigger(me.x, me.y, me.jumpZ))) and 'cstrike/common/wpn_select' or 'cstrike/common/wpn_denyselect', 0.4)       -- CBasePlayer::PlayerUse / UseEmpty
    end
    local holding = down('E')
    local busy = GM.call('actions', dt, live, len, holding)       -- the gamemode's hold-to-act things (plant, defuse...)

    local jump = canMove and (me.onGround or me.ladder) and not holding and tapped('SPACE') and not CHEATS.noclip

    local maxSpeed = (w.scope and V.zoom > 0) and (w.scopedSpeed or 150) or flagOn(me, FLAG.shieldUp) and SHIELD.speed or w.speed
    maxSpeed = maxSpeed * (PHYS.speedMul or 1)              -- (sandbox cvars: sb_speed, sv_maxspeed)
    if PHYS.maxSpeed and maxSpeed > PHYS.maxSpeed then maxSpeed = PHYS.maxSpeed end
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
        local still = frozen or busy
        if still then me.vx, me.vy = 0, 0 end
        me.ladderIn = { fw = still and 0 or fw, st = st, pitch = V.pitch, yaw = me.ang, swim = canMove and down('SPACE') and not holding }
        BSP.move(me, dt, wx, wy, (len > 0 and not still) and maxSpeed or 0, me.duck, jump, PHYS.duckScale, me.walking, PHYS.walkScale)
        WTR.tick(me, dt)
    end

    -- Keep eye height in sync with the collision solver's accepted stance.
    -- If a ceiling blocks standing, BSP.move leaves me.duck true and the view
    -- stays at duck height instead of clipping upward through the obstacle.
    local wantEye = me.duck and EYE_DUCK or EYE_STAND
    if (me.duckT or 0) > 0 then                             -- going down (PM_Duck, PM_SplineFraction)
        local t = min(1, me.duckT / BSP.DUCK_TIME)
        me.eye = EYE_STAND + (EYE_DUCK - EYE_STAND) * t * t * (3 - 2 * t)
    elseif not me.onGround then me.eye = wantEye            -- in the air at once, the feet moved with it
    else me.eye = me.eye + max(-140 * dt, min(140 * dt, wantEye - me.eye)) end

    -- trigger
    local click = clicked('left')
    local held = mouseHeld('left') or down('J')
    if flagOn(me, FLAG.shieldUp) then
        -- (behind a raised shield you do not fire)
    elseif w.kind == 'nade' then
        if canMove and not busy and not menuOpen and not menuWasOpen then nadeInput(click, held) end
    elseif canMove and not busy and not menuOpen and not menuWasOpen then
        if w.kind == 'c4' then
            -- (the gamemode's actions hook arms the bomb while the trigger is held)
        elseif w.kind == 'knife' then
            if click or held then meleeAttack(false) elseif clicked('right') and not flagOn(me, FLAG.shield) then meleeAttack(true) end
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

    GM.call('actionsPost', dt, len)
end

-- Somebody we only watch: their body glides between packets, so on stairs it hangs up to a step above the floor. They say themselves when they jump.
local function watchedOnGround(s)
    if not BSP then return s.jumpZ < 2 end
    return s.alive and not flagOn(s, FLAG.hop) and BSP.onFloor(s)
end

function updateWorld(dt)
    GM.call('worldTick', dt)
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
                    if BSP and s.alive then BSP.move(s, dt, s.wx, s.wy, min(s.wspeed, s.topSpeed or 999), s.wduck, s.wjump) WTR.tick(s, dt) end
                end
            else                                                  -- watching the host's bot: glide to its last snapshot
                s.x, s.y = s.x + (s.tx - s.x) * k, s.y + (s.ty - s.y) * k
                s.ang = s.ang + angDiff(s.ang, s.tAng) * k
                s.jumpZ = s.jumpZ + (s.targetZ - s.jumpZ) * k
                s.pitch = (s.pitch or 0) + ((s.targetPitch or 0) - (s.pitch or 0)) * k       -- (KS, engine/spectate.lua)
                s.onGround = watchedOnGround(s)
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
            s.onGround = watchedOnGround(s)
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
        if MAT.walk(s, dt) then aiNoise(s.x, s.y, s.jumpZ, 950, s.team, 'step') end      -- footsteps: only running makes noise, like CS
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
        if hostile(e, me) and e.alive then
            for _, f in ipairs(order) do
                if allied(f, me) and f.alive and f.x > -400 and e.x > -400 then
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

-- In-between poses: 6-8 keyframes per stride are not enough, so engine/raw/players.lua puts blended poses after the keyframes (its lists of
-- chains must match these) and we pick the nearest one for the exact phase of the cycle:
--   index = base + (poses of the chains before) + pair * (steps - 1) + (step - 1)
BL = {}                                       -- a global on purpose: the script is at Lua's limit of 200 locals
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
    local list = { { 4, 8, 4, true }, { 12, 6, 6, true }, { 18, 6, 6, true }, { 52, 5, 4, false }, { 57, 5, 4, false } }
    for v = 0, 3 do list[#list + 1] = { CLIP.dieAt + v * CLIP.die, CLIP.die, 2, false } end       -- (the order of player() in engine/raw/players.lua)
    local ch = BL.chains(CLIP.keys, list)
    BL.run, BL.duck, BL.walk, BL.die, BL.diehs = ch[1], ch[2], ch[3], ch[4], ch[5]
    BL.dies = { ch[6], ch[7], ch[8], ch[9] }                -- the ways to die: the first, the second, the headshot, the shot in the belly
end
-- which of the `count` poses of an animation that lasts `sec` seconds, `t` seconds after it began (the last one stays)
function BL.sample(count, t, sec) return max(0, min(count - 1, floor(t / sec * (count - 1) + 0.5))) end
BL.host = BL.chains(28, { { 0, 6, 4, true }, { 6, 4, 4, true }, { 10, 8, 4, true }, { 18, 6, 4, false } })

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

-- pose numbers, in the order of player() in engine/raw/players.lua
function posesFor(s)
    local lt = legTeam(s)                                   -- (the models of the `model` command have the animations of a counter-terrorist)
    local sec = CLIP.sec[lt] or CLIP.sec[1]
    if not s.alive then
        local v                                             -- the way to die stays the same for as long as he lies there
        if s.headshot then v = 3 else v = ({ 1, 2, 4 })[floor(abs((s.deadAt or 0) * 977 + (s.kills or 0)) % 3) + 1] end
        local pose = BL.pose(BL.dies[v], min(1, (clock - s.deadAt) / sec.die[v]) * (CLIP.die - 1))
        return -1, pose, s.ang, 0
    end
    local legs, legYaw, dz = 0, s.ang, nil
    local hop = flagOn(s, FLAG.hop)                         -- only a jump has the jump legs: off a ledge or down the stairs they keep walking
    if hop then
        legs = 2 + ((s.jumpVZ or 0) < 0 and 1 or 0)
    elseif s.speed > 20 then
        local turn = angDiff(s.ang, s.moveYaw)
        local reverse = abs(turn) > 1.92                    -- backpedalling: face forward, play the cycle backwards
        if reverse then turn = angDiff(s.ang, s.moveYaw + PI) end
        legYaw = s.ang + max(-1.2, min(1.2, turn))
        local ch, stride = BL.run, 150
        if s.duck then ch, stride = BL.duck, 85
        elseif s.speed < 150 then ch, stride = BL.walk, 135 end
        local g = s.cycle / stride * ch.count
        if reverse then g = ch.count - 1 - g end
        local a, b, t
        legs, a, b, t = BL.pose(ch, g)
        local dzs = LEG_DZ[legTeam(s)]
        dz = dzs[a + 1] + (dzs[b + 1] - dzs[a + 1]) * t
    elseif s.duck then
        legs = 1
    end
    local torso
    local weapon = weapons[s.weapon] or weapons[1]
    local w = weapon.cls
    local ext = w
    if w < 4 then                                           -- how this one is held, as the game does (the weapon a map pack borrows the model of is held like it)
        local look = weapons[weapon.viewId or 0] or weapon
        ext = weapon.ext or ANIM_EXT[look.key] or ANIM_EXT[weapon.key] or w
    end
    local since = clock - s.shotAt
    if s.reloadUntil > clock then s.rlFrom = s.rlFrom or clock else s.rlFrom = nil end           -- (when this reload began)
    if w >= 4 then                                          -- knife and grenades: an aim pose, and the swing / throw of the model
        local kind = min(1, w - 4)
        local dur = kind == 0 and sec.melee or sec.nade
        if since < dur then torso = CLIP.base + CLIP.reload * CLIP.exts * 2 + kind * CLIP.melee + BL.sample(CLIP.melee, since, dur)
        else torso = CLIP.base - 4 + (w - 4) * 2 end
    elseif s.rlFrom then                                    -- the reload, played over the time the weapon takes to do it
        torso = CLIP.base + (s.duck and CLIP.reload * CLIP.exts or 0) + ext * CLIP.reload + BL.sample(CLIP.reload, clock - s.rlFrom, max(0.3, weapon.reload or sec.reload[ext + 1]))
    elseif s.duck then
        torso = CLIP.crouch + ext * 2 + (since < 0.15 and 1 or 0)
    else
        torso = 24 + ext * 5
        if since < 0.1 then torso = torso + 1
        elseif since < 0.2 then torso = torso + 2 end
    end
    local shield = flagOn(s, FLAG.shield) and s.team == 1 and BSP.shields()
    if shield then torso = SHIELD.pose(s, w, since) end
    -- upper bodies are made at the height of standing or of crouched hips: move them to the hips of the legs shown below them
    -- (the knife and the grenades only have standing ones; in the air the legs are standing ones, also when you crouch)
    dz = dz or LEG_DZ[lt][legs + 1]
    if s.duck then
        if not hop then dz = dz - HIP_DROP[lt] end
        if w < 4 or shield then dz = dz + HIP_DROP[lt] end
    end
    return legs, torso, legYaw, dz
end

function updateCamera(dt)
    V.dmg = max(0, V.dmg - dt * 1.6)
    local len = sqrt(V.punchUp * V.punchUp + V.punchSide * V.punchSide + V.punchRoll * V.punchRoll)     -- V_DropPunchAngle
    if len > 0 then
        local keep = max(0, len - (10 + len * 0.5) * dt) / len
        V.punchUp, V.punchSide, V.punchRoll = V.punchUp * keep, V.punchSide * keep, V.punchRoll * keep
    end
    if me.onGround and me.jumpZ > V.stairZ then             -- the end of V_CalcRefdef: up a step the view follows at 150 units a second
        V.stairZ = max(me.jumpZ - 18, min(me.jumpZ, V.stairZ + dt * 150))
    else V.stairZ = me.jumpZ end
    if not V.shader then return end
    V.drawMap()
end

function V.drawMap()
    local ct = camTarget()
    local cam = SPEC.camera(ct)                             -- not somebody's eye: the cameras of engine/spectate.lua
    local at = cam or ct
    local mine = (ct == me) and not cam
    local yaw = ct.ang + (mine and math.rad(V.punchSide) or 0)
    local pitch = mine and max(-1.55, min(1.55, V.pitch + math.rad(V.punchUp))) or (ct.pitch or 0)
    local eye = ct.eye or (ct.duck and EYE_DUCK or EYE_STAND)
    if not ct.alive then eye = max(10, eye - (clock - ct.deadAt) * 90) end
    local zoom = cam and 0 or mine and V.zoom or (ct.zoom or 0)
    local ez = (mine and V.stairZ or ct.jumpZ) + eye
    local roll = 0
    if mine then                                            -- a hard landing tilts the view, strafing does with cl_rollangle
        local side = CV.cl_rollangle > 0 and (me.vy * cos(me.ang) - me.vx * sin(me.ang)) / 200 or 0
        roll = V.punchRoll + max(-1, min(1, side)) * CV.cl_rollangle
    end
    BSP.invalidate()                                        -- put the graphics state back after the 2D draws (HUD, chat), see w3Invalidate
    local fovTan = zoomTan(weapons[mine and me.weapon or ct.weapon], zoom)
    if cam then yaw, pitch, ez = cam.ang, cam.pitch, cam.z end
    BSP.camera(at.x, at.y, ez, yaw, pitch, fovTan, roll)

    local slots = 0
    local ddt = min(0.1, max(0, clock - (V.lastDrawAt or clock)))
    V.lastDrawAt = clock
    for _, s in ipairs(order) do
        local visible = s.alive or s.deadAt > 0
        if (cam or not (s == ct and (s.alive or clock - s.deadAt < 2.0))) and visible and s.x > -400 and slots < NPL then
            local legs, torso, legYaw, dz = posesFor(s)
            if legs >= 0 then                               -- the hips turn towards the way you run instead of snapping to it
                if not s.legYawS or not s.legYawOn then s.legYawS = legYaw
                else s.legYawS = s.legYawS + angDiff(s.legYawS, legYaw) * min(1, ddt * 16) end
                legYaw = s.legYawS
            end
            s.legYawOn = legs >= 0
            BSP.soldier(slots, s.team, legs, torso, s.ang, legYaw, dz, s.x, s.y, bodyZ(s), at.x, at.y, s.pitch or 0,
                        SIL.model((s.weapon == W_STAB) and W_KNIFE or s.weapon or 1, flagOn(s, FLAG.silencer)), flagOn(s, FLAG.vip), playerModel(s))
            slots = slots + 1
        end
    end
    for i = slots, V.lastSlots - 1 do BSP.hideSoldier(i) end
    V.lastSlots = slots
    GM.call('drawSoldiers', at)

    local nb = 0
    for _, b in ipairs(tracers) do
        if b.active and nb < 8 then
            BSP.tracer(nb, b.x, b.y, b.z, b.endX, b.endY, b.endZ, at.x, at.y, ez)
            nb = nb + 1
        end
    end
    for i = nb, 7 do BSP.hide('B' .. i) end
    GM.call('drawObjects', at)

    -- under water: the engine fogs everything with the colour of the water texture (GL_EXP, density from the texture). The 3D view
    -- has no fog, so the same thing is approximated: the view is cleared to the fog colour (what the sky would be) and tinted by
    -- how much fog there is at an average distance of 400 units.
    do
        local fr, fg, fb, dens
        if BSP.hasWater then
            local eyeZ = at.jumpZ + (at.duck and EYE_DUCK or EYE_STAND)
            fr, fg, fb, dens = BSP.waterFog(at.x, at.y, eyeZ)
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
            BSP.clearColor(0x96B0CD)                         -- the sky colour of the map (SKY_COLOR in engine/raw/mesh.lua)
        end
    end

    local showScopeOverlay = zoom > 0 and fovTan < 0.4       -- the AUG and SG 552 zoom without the black scope picture
    for _, csBar in ipairs({'csScopeBarT', 'csScopeBarB', 'csScopeBarL', 'csScopeBarR'}) do
        setProperty(csBar .. '.visible', showScopeOverlay)
    end
    setProperty('csScope.visible', showScopeOverlay)
    local shade = at.alive and (mine and V.dmg * 0.45 or 0) or 0.45
    setProperty('csShade.color', at.alive and getColorFromHex('C00000') or getColorFromHex('000000'))
    setProperty('csShade.alpha', shade)
end

-- the room knows which side everybody picked: make every client agree with it (a client that asked before the room state
-- was complete used to stay on the wrong team forever: "waiting for players on both sides")
function syncTeams()
    for _, s in ipairs(order) do
        local want = (not s.isBot) and knownSide(s.sid) or nil
        if want and s.team ~= want then
            GM.call('teamChanging', s)
            s.team = want
            tint(s.dot, teamColor(want))
            if s.isLocal then
                if game.phase ~= PH_LIVE then
                    local index = 1
                    for i, m in ipairs(teamMembers(want)) do if m == s then index = i end end
                    s.weapon = want == 1 and W_USP or W_GLOCK
                    resetLocalAmmo()
                    GM.call('kit', s)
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
    GM.call('netTick', dt)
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
            if not s.isLocal and not s.isBot and not present[s.sid] and clock - s.lastSeen > 3 then
                GM.call('teamChanging', s)                      -- (leaves the bomb behind)
                removeShip(s)
            end
        end
    end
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
    local ct = SPEC.radarAt()
    local big = SPEC.overview()
    local bx, by, size, wide, ox, oy = SPEC.radarBox()      -- the spectator's overview (nil: the round one)
    local dt = min(0.1, max(0, clock - (R.t or clock)))
    R.t = clock
    -- zoom: out while you move, back in (a little slower) when you stop
    local spd = ct == me and sqrt(me.vx * me.vx + me.vy * me.vy) or (ct.speed or 0)
    local want = max(0, min(1, (spd - 40) / 190))
    R.zoom = R.zoom + (want - R.zoom) * (1 - math.exp(-dt * (want > R.zoom and 2.6 or 1.3)))
    local rw = V.radarStill + (V.radarMove - V.radarStill) * R.zoom          -- map units from the middle to the rim
    if big then rw = wide else ox, oy = ct.x, ct.y end
    local a = big and -PI / 2 or ct.ang                     -- (the overview does not turn)
    local ca, sa = cos(a), sin(a)
    local half = (size or V.radarD) / 2
    local k = half / rw
    setShaderFloatArray('csRadar', 'uA', { ox * MMS / BSP.radarW, oy * MMS / BSP.radarH, rw * MMS / BSP.radarW, rw * MMS / BSP.radarH })
    setShaderFloatArray('csRadar', 'uB', { -sa, -ca, big and 1 or 0, 0 })
    local cx, cy = (bx or MM_X) + half, (by or MM_Y) + half
    local function place(tag, wx, wy, size, edge)           -- map position -> circle; keep the whole marker inside the rim
        local dx, dy = wx - ox, wy - oy
        local sx, sy = (-dx * sa + dy * ca) * k, (-dx * ca - dy * sa) * k
        local d = big and max(abs(sx), abs(sy)) or sqrt(sx * sx + sy * sy)
        -- Use the marker's actual hitbox. In particular, A/B are FlxText
        -- fields, not 20px square dots, and their full box must stay inside the circle.
        local markerW = tonumber(getProperty(tag .. '.width')) or 0
        local markerH = tonumber(getProperty(tag .. '.height')) or 0
        if markerW <= 0 then markerW = (size or 0) * 2 end
        if markerH <= 0 then markerH = (size or 0) * 2 end
        local halfW, halfH = markerW * 0.5, markerH * 0.5
        local markerRadius = sqrt(halfW * halfW + halfH * halfH)
        local lim = max(0, half * 0.985 - markerRadius - (edge or 0))
        local out = d > lim
        if out then sx, sy = sx / d * lim, sy / d * lim end
        setProperty(tag .. '.x', cx + sx - halfW)
        setProperty(tag .. '.y', cy + sy - halfH)
        return out
    end
    for _, s in ipairs(order) do
        local show = (big and (ox ~= s.x or oy ~= s.y) and SPEC.may(s) or not big and s ~= ct and isSpotted(s)) and s.alive and s.x > -400
        setProperty(s.dot .. '.visible', show)
        if show then
            local out = place(s.dot, s.x, s.y, 3, 6)
            setProperty(s.dot .. '.alpha', out and 0.55 or 1)
        end
    end
    GM.call('radar', place)
end

-- the crosshair settings of the original's options page
local CROSS_SIZE = { [0] = 1.5, 1.25, 1.6, 2 }
local CROSS_COLOR = { [0] = '32FA32', 'FA3232', '3232FA', 'FAFA32', '32FAFA' }
function paintCrosshair()
    if not MADE.csX1 then return end                        -- (a saved setting is read before the crosshair is made)
    for i = 1, 4 do
        tint('csX' .. i, CROSS_COLOR[CV.cl_crosshair_color])
        setProperty('csX' .. i .. '.alpha', CV.cl_crosshair_translucent ~= 0 and 0.75 or 1)
    end
end
cvar('cl_crosshair_size', 0, { max = 3, own = true, help = '0 auto, 1 small, 2 medium, 3 large' })
cvar('cl_crosshair_color', 0, { max = 4, own = true, changed = paintCrosshair, help = '0 green, 1 red, 2 blue, 3 yellow, 4 light blue' })
cvar('cl_crosshair_translucent', 1, { own = true, changed = paintCrosshair, help = '1 = you see through it' })
cvar('cl_dynamiccrosshair', 1, { own = true, help = '1 = it opens while you move and jump' })
cvar('cl_bob', 0.01, { max = 0.05, float = true, own = true, help = 'how much the weapon bobs while you move (0 = not at all)' })
cvar('cl_bobcycle', 0.8, { min = 0.1, max = 2, float = true, own = true, help = 'seconds of one step of the weapon bob' })
cvar('cl_bobup', 0.5, { min = 0.1, max = 0.9, float = true, own = true, help = 'the part of the bob cycle in which the weapon goes up' })
local function crossBar(tag, show, x, y, w, h)
    setProperty(tag .. '.visible', show)
    if not show then return end
    setProperty(tag .. '.x', x)
    setProperty(tag .. '.y', y)
    setProperty(tag .. '.scale.x', w / 2)
    setProperty(tag .. '.scale.y', h / 2)
    updateHitbox(tag)
end

-- CHudAmmo::DrawCrosshair: the gap grows when moving, jumping and firing, and shrinks when crouched
function updateCrosshair(dt)
    local w = weapons[me.weapon]
    local show = me.alive and w.sp ~= 'sniper' and w.kind == nil and not flagOn(me, FLAG.shieldUp)
    local gap = w.cross[1]
    local speed = sqrt(me.vx * me.vx + me.vy * me.vy)
    if CV.cl_dynamiccrosshair == 0 then speed = 0
    elseif not me.onGround then gap = gap * 2
    elseif me.duck then gap = gap * 0.5
    elseif speed >= (w.sp == 'rifle' and 140 or 5) then gap = gap * 1.5 end
    if V.crossShot ~= me.shotAt then V.crossShot, V.crossDist = me.shotAt, min(15, V.crossDist + w.cross[2]) end    -- once for every shot
    V.crossDist = max(gap, V.crossDist - (V.crossDist * 0.8 + 6) * dt)
    local size = CROSS_SIZE[CV.cl_crosshair_size]
    local g, len = floor(V.crossDist * size), floor(((V.crossDist - gap) * 0.5 + 5) * size)
    local cx, cy = VIEW_W / 2, VIEW_H / 2
    crossBar('csX1', show, cx - g - len, cy - 1, len, 2)
    crossBar('csX2', show, cx + g, cy - 1, len, 2)
    crossBar('csX3', show, cx - 1, cy - g - len, 2, len)
    crossBar('csX4', show, cx - 1, cy + g, 2, len)
end

-- how far away body s is when you aim at it, or nil. Teammates are named from afar, an enemy only when he is close.
local function aimedAt(s)
    if s == me or not s.alive or s.x <= -400 then return end
    local toX, toY = s.x - me.x, s.y - me.y
    local along = toX * cos(me.ang) + toY * sin(me.ang)
    if along <= 0 or along > (allied(s, me) and 2048 or 800) or toX * toX + toY * toY - along * along >= 15 * 15 then return end
    local z = me.jumpZ + me.eye + along * tan(V.pitch) - s.jumpZ
    if z > 0 and z < (s.duck and 49 or 63) and sees(me, s) then return along end
end

function updateTargetName()       -- "Friend: name" under the crosshair, CS's target ID
    local text, color, best = '', 'FFFFFF', 1e9
    if me.alive and clock >= V.blindUntil then
        for _, s in ipairs(order) do
            local far = aimedAt(s)
            if far and far < best then
                best = far
                if noTeams() then text, color = s.name, 'FFFFFF'
                elseif s.team == me.team then text, color = string.format('Friend: %s   Health: %d%%', s.name, max(0, floor(s.hp))), '40FF40'
                else text, color = 'Enemy: ' .. s.name, 'FF4040' end
            end
        end
        for _, h in ipairs(hosts or {}) do
            local far = h.state ~= 2 and aimedAt(h)
            if far and far < best then best, text, color = far, 'Hostage', 'FFD060' end
        end
    end
    if text == '' and me.alive and clock - (V.mapTextAt or -9) < 2 then text = V.mapText end      -- a trigger's message ("Seems to be locked.")
    setText('csTarget', text)
    if text ~= '' and V.targetColor ~= color then
        V.targetColor = color
        setTextColor('csTarget', color)
    end
end

function updateHud(dt, t)
    GM.call('hud', dt, t)
    local specMode = not me.alive and game.phase ~= PH_MATCH and clock - me.deadAt >= 2.0
    local spec = specMode and V.specTarget or nil
    V.specMode = specMode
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
        setText('csSpecName', noTeams() and string.format('%s  |  %s', SPEC.title(), spec.name) or string.format('%s  |  %s  (%s)', SPEC.title(), spec.name, spec.team == 1 and 'CT' or 'T'))
        setText('csSpecInfo', string.format('%d HP    %s%s', floor(max(0, spec.hp or 0)), w.name,
            ammoText ~= '' and ('    ' .. ammoText) or ''))
        setText('csSpecHelp', byInput(SPEC.keys(),
            'TAP RIGHT: NEXT PLAYER    TAP LEFT: PREVIOUS', 'RT: NEXT PLAYER    LT: PREVIOUS    A: CAMERA'))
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
    local blind = V.whiteUntil - clock
    local white = blind > 0 and V.whiteAlpha * min(1, blind / V.whiteFade) or 0
    if white ~= V.whiteShown then
        V.whiteShown = white
        setProperty('csWhite.alpha', white)
        setProperty('csWhite.visible', white > 0)
    end

    if V.hintUntil and clock > V.hintUntil then
        setProperty('csHint.visible', false)
        V.hintUntil = nil
    end

    timers.hud = timers.hud + dt                            -- the rest changes rarely
    if timers.hud < 0.1 then return end
    timers.hud = 0
    updateTargetName()
    GM.call('hudSlow')
    for i = #feed, 1, -1 do if feed[i].untilT < clock then table.remove(feed, i) end end
    local fl, marks, key, at = {}, {}, {}, 0                -- at: characters before this line (FlxText counts characters, not bytes)
    for _, f in ipairs(feed) do
        table.insert(fl, f.text)
        table.insert(key, f.text)
        for _, sp in ipairs(f.spans or {}) do
            local before = utf8Length(f.text:sub(1, sp[1] - 1))
            local len = utf8Length(f.text:sub(sp[1], sp[2]))
            marks[#marks + 1] = string.format('t.addFormat(new FlxTextFormat(0xFF%s), %d, %d);', sp[3], at + before, at + before + len)
            table.insert(key, sp[3] .. sp[1] .. sp[2])
        end
        at = at + utf8Length(f.text) + 1                     -- (+ the line break)
    end
    setText('csFeed', table.concat(fl, '\n'))
    local sig = table.concat(key, '|')
    if sig ~= V.feedSig then                                -- the colours only change when the lines do
        V.feedSig = sig
        runHaxeCode("var t = game.modchartTexts.get('csFeed'); if (t != null) { t.clearFormats(); " .. table.concat(marks, ' ') .. " }")
    end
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
    local kind = string.match(body, '^%u%u|') or string.sub(body, 1, 1)
    if kind == 'B' then                                     -- a complete list of the bots
        RP.bm, RP.bo = {}, {}
        local _, recs = body:match('^B|(%d:?%d*)|(.*)$')
        for rec in string.gmatch(recs or '', '[^;]+') do
            local bsid = rec:match('^([^,]+)')
            if bsid then RP.bo[#RP.bo + 1] = bsid RP.bm[bsid] = rec end
        end
    elseif kind == 'b' then                                 -- only the ones that changed: the rest stays as it was
        local stopped, recs = body:match('^b|(%d:?%d*)|(.*)$')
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
    local ok, err = pcall(netBody, sid, body)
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

-- PlayState.waitReadySpr ("PRESS ACCEPT TO START", then "waiting for other player..."): PEO hides it itself when its server says "startSong", which does not come in
-- the case of a player who leaves during the loading screen. The mod starts the match then (arenaAllReady), and the text goes with it.
function hideWaitText()
    runHaxeCode([==[
        var s = Reflect.getProperty(game, 'waitReadySpr');
        if (s != null) {
            var f = Reflect.getProperty(game, 'freakyFlicker');
            if (f != null) { try { f.stop(); } catch (e:Dynamic) {} }
            var t = Reflect.getProperty(game, 'readyTween');
            if (t != null) { try { t.cancel(); } catch (e:Dynamic) {} }
            s.alpha = 0;
            s.visible = false;
            try { game.remove(s, true); } catch (e:Dynamic) {}
        }
    ]==])
end

function onUpdate(elapsed)
    if not BSP then return end
    if not me then return end
    if V.timescale then elapsed = elapsed * V.timescale end       -- host_timescale
    if RP.replay then elapsed = elapsed * RP.rate() end      -- the replay speed (arrow keys)
    local dt = min(elapsed, RP.replay and 0.15 or 0.05)
    clock = clock + dt
    CLK.ms = (CLK.ms or getSongPosition()) + elapsed * 1000
    if RP.replay then RP.step(dt) end
    keepMusicGoing(dt)
    local t = nowMs()
    setProperty('camZooming', false)

    updateChat()
    inputTick(dt)                                           -- touch buttons and gamepad (engine/touch.lua)
    if online and not V.started and type(_G.arenaAllReady) == 'function' then
        local ok, ready = pcall(arenaAllReady)
        if ok and ready == true then V.started = true V.waitHideUntil = clock + 4 end
    end
    if online and not V.waitDone and getProperty('startedCountdown') == true then V.waitDone = true V.waitHideUntil = V.waitHideUntil or clock + 4 end      -- (the countdown began: either way)
    if V.waitHideUntil and clock >= (V.waitHideAt or 0) then      -- PEO's "waiting for other player...": it stays on screen when somebody left while it was loading
        V.waitHideAt = clock + 0.25
        hideWaitText()
        if clock > V.waitHideUntil then V.waitHideUntil = nil end
    end
    local live = game.phase == PH_LIVE
    local frozen = game.phase == PH_FREEZE

    updateMe(dt, live, frozen)
    GM.call('afterMe', dt)
    updateWeaponAnimation(dt)
    updateWorld(dt)
    updateSpotting(dt)
    GM.call('afterWorld', dt, t)
    updateCamera(dt)
    updateDirectionalAudio()
    RV.tick()
    updateViewModel(dt)
    updateCrosshair(dt)
    updateNetwork(dt)

    GM.call('authority', dt)

    updateRadar()
    updateHud(dt, t)
    GM.call('lateFrame', dt, t)

    if RP.replay and not endedSong and RP.i > RP.cnt and RP.t > RP.endT + 4000 then      -- the recording has run out
        endedSong, ENDING = true, true
        endSong()
    end
    GM.call('endCheck', dt, t)
end

function onGameOver() return FUNCTION_STOP end

-- the song never decides when the match ends: only the rules above do (or the host leaving)
function onEndSong()
    if not ENDING then return FUNCTION_STOP end
    GM.call('songEnding')                                   -- the final numbers go in right before Psych reads them for the results screen
end
-- the SERVER says the song is over ("Exit to lobby", or everybody finished): that always goes through, for everybody
function onMessageEndSong()          -- the room is ending the song (everybody finished, or "Exit to lobby")
    ENDING = true
    GM.call('songEnded')
end

function onDestroy()
    -- Unregister the window-resize listener so it cannot retain this PlayState after leaving the song.
    runHaxeCode([==[
        var csResizeHandler = game.variables.get('csOverlayResizeHandler');
        if (csResizeHandler != null) {
            FlxG.signals.gameResized.remove(csResizeHandler);
            game.variables.remove('csOverlayResizeHandler');
        }
    ]==])
    if type(_G.csMouseBack) == 'function' then pcall(csMouseBack) end
    if type(_G.csLoopStopAll) == 'function' then pcall(csLoopStopAll) end
    if type(_G.csRoomClose) == 'function' then pcall(csRoomClose) end
    if RAW.host.close then pcall(RAW.host.close) end
end


-- BEGIN CS SOURCE-STYLE BOT AI (port_cs16_bot_ai.py)
-- END CS SOURCE-STYLE BOT AI
