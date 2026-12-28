-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== first-person view model ===============================================================================================
function setAnimation(action)
    V.anim = { action = action, elapsed = 0, weapon = me.weapon, sound = 1 }
end

-- which entry of VIEW_DATA shows the weapon s holds, and the clip of an action in it (with the shield: shield.lua; silencers: silencer.lua)
function viewSlot(s)
    local id = viewOf(s.weapon == W_STAB and W_KNIFE or s.weapon)      -- a weapon of a map pack borrows the models of a stock weapon
    return flagOn(s, FLAG.shield) and SHIELD.views[id] or id
end
function clipOf(s, action)
    local data = VIEW_DATA[viewSlot(s)] or VIEW_DATA[W_KNIFE]
    if action == 'idle' and flagOn(s, FLAG.shieldUp) and data.clips.upIdle then action = 'upIdle' end
    return data.off and not flagOn(s, FLAG.silencer) and data.off[action] or data.clips[action]
end

function deploy(slot)
    setFlag(me, FLAG.shieldUp, false)
    if ammo[me.weapon] then ammo[me.weapon].burstLeft = 0 end
    if slot ~= me.weapon then V.lastWeapon = me.weapon end
    me.weapon = slot
    V.nade, V.nadeSpawned = nil, false
    V.zoom, V.resumeZoom = 0, 0
    V.nextAttack = clock + weapons[slot].deploy
    ammo[slot].shots = 0
    ammo[slot].accuracy = weapons[slot].accuracy
    me.reloadUntil = 0
    setAnimation('draw')
end

function isReloading()
    local a = V.anim.action
    return a == 'reload' or a == 'reloadStart' or a == 'reloadInsert' or a == 'reloadEnd'
end

function beginReload()
    local w, a = weapons[me.weapon], ammo[me.weapon]
    if w.kind or a.clip >= w.mag or a.reserve <= 0 or isReloading() or clock < V.nextAttack or flagOn(me, FLAG.shieldUp) then return end
    V.zoom, V.resumeZoom = 0, 0
    a.accuracy, a.shots = w.accuracy, 0
    setAnimation(w.shells and 'reloadStart' or 'reload')
end

function transferAmmo(amount)
    local w, a = weapons[me.weapon], ammo[me.weapon]
    local loaded = min(w.mag - a.clip, a.reserve, amount or w.mag)
    a.clip, a.reserve = a.clip + loaded, a.reserve - loaded
end

function spawnMyNade()                          -- the moment the grenade leaves the hand
    V.nadeSpawned = true
    local id = me.weapon
    ammo[id].clip = ammo[id].clip - 1                       -- gone now: dying before the arm is back must not drop it again
    local yaw = me.ang + math.rad(V.punchSide)
    local pitch = V.pitch
    local vx, vy, vz, fx, fy, fz = nadeVelocity(yaw, pitch, me.vx, me.vy, me.jumpVZ)
    local ex, ey, ez = me.x, me.y, me.jumpZ + me.eye                  -- from the eye, 16 units along the throw (stopping short of a wall)
    local x, y, z = ex + fx * 16, ey + fy * 16, ez + fz * 16
    if BSP then
        local t = BSP.trace(0, ex, ey, ez, x, y, z)
        if t.fraction < 1 then
            local d = max(0, t.fraction * 16 - 2)
            x, y, z = ex + fx * d, ey + fy * d, ez + fz * d
        end
    end
    throwNade(id, me.sid, me.team, x, y, z, vx, vy, vz)
    net(string.format('N|%d|%d|%d|%d|%d|%d|%d', id, floor(x), floor(y), floor(z), floor(vx), floor(vy), floor(vz)))
end

function finishThrow()
    local id = me.weapon
    local a = ammo[id]
    V.nade, V.nadeSpawned = nil, false
    if a.clip <= 0 then
        me.inv[id] = nil
        deploy(bestWeapon(me))
    else
        V.nextAttack = clock + 0.5
        setAnimation('draw')
    end
end

function updateWeaponAnimation(dt)
    local anim = V.anim
    local clip = clipOf(me, anim.action)
    if not clip then setAnimation('idle') return end         -- the weapon changed in the middle of an action the new one does not have
    local w = weapons[me.weapon]
    anim.elapsed = anim.elapsed + dt
    local events = clip.events                              -- sounds at the exact frames the MDL specifies
    while events[anim.sound] and anim.elapsed >= events[anim.sound][1] do
        if me.alive then playCsSound('cstrike/weapons/' .. events[anim.sound][2]) end
        anim.sound = anim.sound + 1
    end
    me.reloadUntil = isReloading() and clock + 0.1 or 0
    if anim.action == 'idle' then return end
    if anim.action == 'pullpin' then
        if anim.elapsed >= clip.dur then anim.elapsed = clip.dur V.nade = V.nade == 'pin' and 'ready' or V.nade end
    elseif anim.action == 'throw' then
        if V.nade == 'throwing' and not V.nadeSpawned and anim.elapsed >= 0.28 then spawnMyNade() end
        if anim.elapsed >= clip.dur then
            if V.nade == 'throwing' and not V.nadeSpawned then spawnMyNade() end
            finishThrow()
        end
    elseif anim.action == 'reload' then
        if anim.elapsed >= w.reload then transferAmmo(); setAnimation('idle') end
    elseif anim.action == 'reloadStart' then
        if anim.elapsed >= 0.55 then setAnimation('reloadInsert') end
    elseif anim.action == 'reloadInsert' then
        if anim.elapsed >= (w.shellTime or 0.45) then
            transferAmmo(1)
            local a = ammo[me.weapon]
            setAnimation((a.clip < w.mag and a.reserve > 0) and 'reloadInsert' or 'reloadEnd')
        end
    elseif anim.elapsed >= clip.dur then
        if anim.action == 'attach' or anim.action == 'detach' then
            SIL.set(me, me.weapon, anim.action == 'attach')
            setFlag(me, FLAG.silencer, anim.action == 'attach')
        end
        setAnimation('idle')
    end
end

function createMuzzleFlash()              -- the first-person weapon is a 3D model (BSP.vm); only the muzzle flash is a sprite
    makeLuaSprite('csFlash', '', 0, 0)
    RAW.share('cstrike/generated/fx/muzzle')
    loadGraphic('csFlash', 'cstrike/generated/fx/muzzle', 72, 72)       -- the two muzzle flash sprites of the game, three pictures each
    setObjectCamera('csFlash', 'other')
    setBlendMode('csFlash', 'add')
    setProperty('csFlash.visible', false)
    addLuaSprite('csFlash', true)
end

function updateViewModel(dt)
    local spec = (not me.alive and clock - me.deadAt >= 2.0 and V.specTarget and V.specTarget.alive) and V.specTarget or nil
    local held = spec and spec.weapon or me.weapon
    local slot = viewSlot(spec or me)
    local zoom = spec and (spec.zoom or 0) or V.zoom
    local show = (me.alive or spec ~= nil) and (zoom == 0 or zoomTan(weapons[held], zoom) > 0.4) and V.shader and not V.buyOpenHide and not V.cam
    -- the 3D view model (models/weapons3d, engine/raw/viewmodels.lua)
    if not (show and BSP.vmLoad(slot)) then
        BSP.vmHide()
        setProperty('csFlash.visible', false)
        return
    end

    local who = spec or me
    local action, elapsed
    if spec then
        local anim = spec.specAnim
        if anim and anim.weapon == spec.weapon then
            action = anim.action
            elapsed = anim.elapsed + max(0, clock - anim.receivedAt)
        else
            action = (spec.reloadUntil > clock and clipOf(spec, 'reload') and 'reload') or
                (clock - (spec.shotAt or -10) < 0.22 and clipOf(spec, 'shoot') and 'shoot') or 'idle'
            elapsed = action == 'shoot' and max(0, clock - (spec.shotAt or clock)) or 0
        end
    else
        action, elapsed = V.anim.action, V.anim.elapsed
    end
    local clip = clipOf(who, action)
    if not clip then action, elapsed, clip = 'idle', 0, clipOf(who, 'idle') end
    -- CS_FIRSTPERSON_VM_INTERPOLATION_V1: keep sub-frame progress instead of snapping to the nearest sample;
    -- w3VM blends the adjacent vertex poses in the Away3D geometry.
    local frameOffset = 0
    if clip.count > 1 then frameOffset = min(clip.count - 1, max(0, elapsed / clip.dur * (clip.count - 1))) end
    local frame = clip.first + frameOffset

    -- V_CalcBob (HLSDK cl_dll/view.cpp), with the client defaults of 1.6: cl_bob 0.01, cl_bobcycle 0.8, cl_bobup 0.5. The time of the cycle only runs on the ground,
    -- in the air the bob stays what it was; it is the speed on the ground times cl_bob, 0.3 + 0.7 sin(cycle) of it, between -7 and 4.
    -- In-eye spectators inherit the target's bob as well.
    local speed = spec and (spec.speed or 0) or sqrt(me.vx * me.vx + me.vy * me.vy)
    local airborne = not spec and not me.onGround
    if not airborne then
        V.bobTime = V.bobTime + dt
        local cycle = CV.cl_bobcycle
        local at = (V.bobTime - floor(V.bobTime / cycle) * cycle) / cycle
        local up = CV.cl_bobup
        at = at < up and PI * at / up or PI + PI * (at - up) / (1 - up)
        local b = speed * CV.cl_bob
        V.bob = max(-7, min(4, b * 0.3 + b * 0.7 * sin(at)))
    end
    local bob = V.bob or 0
    -- V_CalcRefdef: the gun is bob * 0.4 along the view direction further, and turned by bob * 0.5 in yaw, bob * 1 in roll, bob * 0.3 in pitch (the vertical
    -- bob of the gun is the one of the eye, so against the screen it cancels). BSP.vm does the moving; the sprites of the muzzle flash follow by the same angles.
    BSP.vm(slot, frame, bob, not flagOn(who, FLAG.silencer) and action ~= 'attach' and action ~= 'detach')
    local s = 1.035
    local ox = VIEW_W / 2 * (1 - s) + 640 * tan(math.rad(bob * 0.5))
    local oy = VIEW_H / 2 * (1 - s) + 13 + 640 * tan(math.rad(bob * 0.3))

    local weapon = weapons[held == W_STAB and W_KNIFE or held] or weapons[W_KNIFE]
    local flash = spec and (clock - (spec.shotAt or -10) < 0.06 and weapon.flash > 0) or
        (not spec and clock < V.flashUntil and weapon.flash > 0)
    setProperty('csFlash.visible', flash)
    local shoot = clip.muzzle and clip or clipOf(who, 'shoot') or clipOf(who, 'shootlast')
    if flash and shoot and shoot.muzzle then
        local size, shot = shoot.muzzle[3], spec and floor(spec.shotAt * 50) or V.shotCount
        setProperty('csFlash.animation.frameIndex', (shoot.muzzle[4] - 1) * 3 + shot % 3)
        setGraphicSize('csFlash', size, size)
        updateHitbox('csFlash')
        setProperty('csFlash.x', ox + shoot.muzzle[1] * s - size / 2)
        setProperty('csFlash.y', oy + shoot.muzzle[2] * s - size / 2)
        setProperty('csFlash.angle', (shot * 67) % 360)
    end
end
