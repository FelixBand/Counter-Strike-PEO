-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== combat ===============================================================================================================
function feedLine(killer, victim, wIdx, headshot)
    if victim == me then V.killer = killer ~= me and killer or nil end                -- (the death camera turns to him)
    ACH.death(killer, victim, wIdx, headshot)
    if CH then CH.onKill(killer, victim, wIdx) end
    deathNotice(killer, victim, wIdx, headshot)
end

function markDead(s, headshot)
    ACH.snap(s)
    if s.alive then SFX.death(s) end
    s.alive, s.hp = false, 0
    s.deadAt, s.headshot = clock, headshot
    local z = BSP.floorUnder(s.x, s.y, s.jumpZ + 4)
    s.fall, s.jumpZ = max(0, s.jumpZ - z), z                -- (the body falls that far, bodyZ)
    s.jumpVZ, s.onGround, s.vx, s.vy = 0, true, 0, 0
    if bomb.carrier == s.sid then dropBomb(s) end
end

-- ===== the bomb as an item ==================================================================================================
-- Like the game: the C4 is a weapon (W_C4, slot 5) that one Terrorist carries. Dropping it, with G or by dying, throws the backpack
-- forward at 400 units/s (CBasePlayer::DropPlayerItem). It flies like a MOVETYPE_TOSS entity: gravity, no bounce, and it comes to rest
-- where it first touches the floor. Only then can a living Terrorist pick it up, by standing on it (CWeaponBox::Touch wants FL_ONGROUND),
-- so a dropped bomb is never grabbed back at once by the one who dropped it.
BOMB_TOSS = 400

function giveBomb(s) s.inv[W_C4] = true end

function removeBomb(s)
    s.inv[W_C4] = nil
    if s == me and me.weapon == W_C4 then deploy(bestWeapon(me)) end            -- RetireWeapon
end

function setBombCarrier(sid)                      -- nil: nobody has it any more
    if bomb.carrier and bomb.carrier ~= sid then
        local old = ships[bomb.carrier]
        if old then removeBomb(old) end
    end
    bomb.carrier = sid
    local new = sid and ships[sid]
    if new then giveBomb(new) end
end

function dropBomb(s, silent)
    if bomb.planted or bomb.carrier ~= s.sid then return end
    local fx, fy = cos(s.ang), sin(s.ang)
    local oz = s.jumpZ + (s.duck and 18 or 36)                          -- pev->origin of a player is the middle of the hull
    local x, y = s.x + fx * 10, s.y + fy * 10
    if BSP then
        local t = BSP.trace(0, s.x, s.y, oz, x, y, oz)                   -- not through a wall in front of you
        if t.fraction < 1 then x, y = t.x, t.y end
    end
    removeBomb(s)
    bomb.carrier = nil
    bomb.dropped = { x = x, y = y, z = oz, vx = fx * BOMB_TOSS, vy = fy * BOMB_TOSS, vz = 0, ground = false, age = 0 }
    if me and me.team == 0 and not silent then centerMsg(OG.title('Game_bomb_drop', '%s1 dropped the bomb', s.name or '?')) end
end

function pickupBomb(s)
    ACH.bombPicked(s)
    setBombCarrier(s.sid)
    bomb.dropped = nil
    if CH then CH.bombPickedUp(s) end
    if me and me.team == 0 then centerMsg(s == me and OG.title('Got_bomb', 'You picked up the bomb!') or OG.title('Game_bomb_pickup', '%s1 picked up the bomb', s.name or '?')) end
    if s.isLocal then playCsSound('cstrike/weapons/clipin1') end
end

function assignBombCarrier()                      -- the same pick on every client
    local prev = bomb.carrier
    bomb.carrier, bomb.dropped = nil, nil
    local pick
    if game.mode == 'bomb' or not BSP then
        local fresh = game.fresh
        local keeper = (not fresh) and prev and ships[prev]               -- a Terrorist who lived with the bomb keeps it
        if keeper and keeper.team == 0 then
            pick = keeper
        else
            local list = teamMembers(0)
            if #list > 0 then pick = list[((game.round * 7919 + 13) % #list) + 1] end
        end
    end
    for _, s in ipairs(order) do if s ~= pick and s.inv[W_C4] then removeBomb(s) end end
    if pick then bomb.carrier = pick.sid giveBomb(pick) end
end

function updateBombItem(dt)                       -- flight of the dropped bomb on every client, pickup by walking over it
    local d = bomb.dropped
    if not d or bomb.planted then return end
    if not d.ground then
        d.age = (d.age or 0) + dt
        if BSP and BSP.toss and d.age < 8 then
            d.x, d.y, d.z, d.vx, d.vy, d.vz, d.ground = BSP.toss(d.x, d.y, d.z, d.vx, d.vy, d.vz, dt)
        else
            d.ground = true
        end
    end
    if not d.ground or game.phase ~= PH_LIVE then return end
    for _, s in ipairs(order) do
        if s.alive and s.team == 0 and (s.isLocal or (s.isBot and isBotAuthority())) and abs(s.x - d.x) <= 16 and abs(s.y - d.y) <= 16
                and d.z >= s.jumpZ - 2 and d.z <= s.jumpZ + (s.duck and 36 or 72) then
            pickupBomb(s)
            net('I|1|' .. s.sid)
            return
        end
    end
end

-- Dropped primary/pistol weapons. Like CBasePlayer::DropPlayerItem, G drops the active
-- droppable item; PackDeadPlayerItems drops the best gun of a player who dies, whatever he had in his hands.
droppedWeapons = droppedWeapons or {}
droppedWeaponIds = droppedWeaponIds or {}
droppedWeaponSerial = droppedWeaponSerial or 0

function canDropWeapon(id)
    local w = weapons[id]
    -- ReGameDLL_CS: primary and pistol weapons CanDrop(); knife and grenades do not.
    return w ~= nil and (w.slot == 1 or w.slot == 2) and w.kind ~= 'nade'
end

function weaponSlotFree(s, id)
    local want = weapons[id]
    if not s or not want or (want.slot ~= 1 and want.slot ~= 2) or VIP and VIP.is(s) then return false end
    if flagOn(s, FLAG.shield) and (want.slot == 1 or want.dual or flagOn(s, FLAG.shieldUp)) then return false end      -- no hand free
    for owned, w in ipairs(weapons) do
        if w.slot == want.slot and s.inv and s.inv[owned] then return false end
    end
    return true
end

local function bestWeaponExcept(s, skipped)
    for _, slot in ipairs({ 1, 2, 3 }) do
        for id, w in ipairs(weapons) do
            if id ~= skipped and s.inv[id] and w.slot == slot then return id end
        end
    end
    return W_KNIFE
end

local function findDroppedWeapon(uid)
    for _, d in ipairs(droppedWeapons) do if d.uid == uid then return d end end
end

local function removeDroppedWeapon(uid)
    for i = #droppedWeapons, 1, -1 do
        local d = droppedWeapons[i]
        if d.uid == uid then
            if BSP and BSP.hideDropWeapon then BSP.hideDropWeapon(d.uid) end
            table.remove(droppedWeapons, i)
            return d
        end
    end
end

-- Apply the same authoritative drop event on the owner and every other client.
function applyWeaponDrop(uid, ownerSid, id, nextWeapon, clip, x, y, z, vx, vy, vz, yaw, death, spare, silenced)
    if droppedWeaponIds[uid] then return true end
    local owner, w = ships[ownerSid], weapons[id]
    if not owner or not w or not canDropWeapon(id) then return false end
    if owner == me and (not owner.inv[id] or (owner.weapon ~= id and not death)) then return false end

    owner.inv[id] = nil
    local selected = weapons[nextWeapon] and nextWeapon or bestWeaponExcept(owner, id)
    if selected == id then selected = bestWeaponExcept(owner, id) end
    if death then owner.diedWith = owner.weapon end        -- (the achievements ask what the victim was holding)
    owner.weapon = selected
    if owner == me then
        if owner.alive and not death then deploy(selected) end
        owner.clip = (ammo[selected] and ammo[selected].clip) or weapons[selected].mag
        owner.reserve = (ammo[selected] and ammo[selected].reserve) or weapons[selected].reserve or 0
    elseif owner.isBot then AI.load(owner)
    else
        owner.clip = weapons[selected].mag or 0
        owner.reserve = weapons[selected].reserve or 0
    end

    droppedWeaponIds[uid] = true
    droppedWeapons[#droppedWeapons + 1] = {
        uid = uid, owner = ownerSid, weapon = id, clip = max(0, min(w.mag or clip or 0, clip or 0)),
        x = x, y = y, z = z, vx = vx or 0, vy = vy or 0, vz = vz or 0,
        ang = yaw or 0, ground = false, age = 0, spare = spare or 0, silenced = silenced
    }
    return true
end

-- Drop the active primary/pistol, retaining its loaded magazine. Spare ammo stays with the player,
-- as in the default CSSDK weapon-box path. A gun dropped by dying takes the spare ammo along (PackDeadPlayerItems, bPackAmmo).
function dropCurrentWeapon(s, death)
    if not s or not s.alive then return false end
    local id = death and (botHasSlot(s, 1) or botHasSlot(s, 2)) or s.weapon
    local w = weapons[id]
    if not canDropWeapon(id) or not s.inv[id] or not death and VIP and VIP.is(s) then return false end

    local a = s == me and ammo[id] or nil
    local clip = floor(max(0, min(w.mag or 0, (a and a.clip) or (id == s.weapon and s.clip) or (s.mags and s.mags[id]) or w.mag or 0)))
    local spare = death and (a and a.reserve or s.isBot and AI.spare(s, id) or w.reserve) or 0
    local silenced = s.sil and s.sil[id] or false
    local selected = bestWeaponExcept(s, id)
    local ang = s.ang or 0
    local fx, fy = cos(ang), sin(ang)
    local z = s.jumpZ + (s.duck and 18 or 36)
    local x, y, vx, vy, vz
    if death then
        -- PackPlayerItem (PackDeadPlayerItems): drop at the player's origin with 75% of their velocity.
        x, y = s.x, s.y
        vx, vy, vz = (s.vx or 0) * 0.75, (s.vy or 0) * 0.75, (s.jumpVZ or 0) * 0.75
    else
        -- DropPlayerItem: put it just in front of the player and throw it forward at 400 units/s.
        x, y = s.x + fx * 10, s.y + fy * 10
        if BSP and BSP.trace then
            local t = BSP.trace(0, s.x, s.y, z, x, y, z)
            if t and t.fraction < 1 then x, y = t.x, t.y end
        end
        vx, vy, vz = fx * BOMB_TOSS, fy * BOMB_TOSS, 0
    end

    droppedWeaponSerial = droppedWeaponSerial + 1
    local uid = tostring(s.sid) .. ':' .. tostring(droppedWeaponSerial)
    local ok = applyWeaponDrop(uid, s.sid, id, selected, clip, x, y, z, vx, vy, vz, ang, death == true, spare, silenced)
    if not ok then return false end
    net(string.format('W|D|%s|%s|%d|%d|%d|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.4f|%d|%d|%d',
        uid, tostring(s.sid), id, selected, clip, x, y, z, vx, vy, vz, ang, death and 1 or 0, spare, silenced and 1 or 0))
    if s == me and not death then sendState() end
    return true
end

local function pickupWeaponSelection(s, id)
    local current, picked = weapons[s.weapon], weapons[id]
    if not current or picked.slot < current.slot then return id end
    return s.weapon
end

-- The pickup packet is sent by the player who touched the weapon box. Receivers trust that
-- actor's slot check; they still apply the inventory change locally and only once per item id.
function applyDroppedWeaponPickup(uid, whoSid, selected, trusted)
    local d, s = findDroppedWeapon(uid), ships[whoSid]
    if not d or not s or not s.alive then return false end
    if not trusted and not weaponSlotFree(s, d.weapon) then return false end

    local oldReserve = s == me and ammo[d.weapon] and ammo[d.weapon].reserve
    if not giveWeapon(s, d.weapon) then return false end
    SIL.set(s, d.weapon, d.silenced)
    if s == me then
        local a = ammo[d.weapon]
        a.clip = min(weapons[d.weapon].mag or d.clip, d.clip or 0)
        a.reserve = min(max(oldReserve, weapons[d.weapon].reserve), oldReserve + d.spare)
        if selected == d.weapon and s.weapon ~= d.weapon then deploy(d.weapon)
        elseif weapons[selected] then s.weapon = selected end
        sendState()
        playCsSound('cstrike/weapons/clipin1')
    else
        if weapons[selected] then s.weapon = selected end
        if s.isBot then
            s.mags = s.mags or {}
            s.mags[d.weapon] = d.clip
            AI.addSpare(s, d.weapon, d.spare or 0)
            AI.load(s)
        elseif s.weapon == d.weapon then s.clip = d.clip end
    end
    removeDroppedWeapon(uid)
    return true
end

local function pickupDroppedWeapon(s, d)
    if not weaponSlotFree(s, d.weapon) then return false end
    local selected = pickupWeaponSelection(s, d.weapon)
    if not applyDroppedWeaponPickup(d.uid, s.sid, selected, false) then return false end
    net(string.format('W|P|%s|%s|%d', d.uid, tostring(s.sid), selected))
    return true
end

function updateDroppedWeapons(dt)
    -- shortcut: 24 guns on the floor, the oldest goes first; only sandbox needs it, its round never ends
    if game.mode == 'sandbox' and #droppedWeapons > 24 then removeDroppedWeapon(droppedWeapons[1].uid) end
    for i = #droppedWeapons, 1, -1 do
        local d = droppedWeapons[i]
        if not d.ground then
            d.age = (d.age or 0) + dt
            if BSP and BSP.toss and d.age < 8 then
                d.x, d.y, d.z, d.vx, d.vy, d.vz, d.ground = BSP.toss(d.x, d.y, d.z, d.vx, d.vy, d.vz, dt)
            else
                d.ground = true
            end
        end
        if d.ground and (game.phase == PH_LIVE or game.phase == PH_FREEZE) then
            for _, s in ipairs(order) do
                if s.alive and (s.isLocal or (s.isBot and isBotAuthority())) and weaponSlotFree(s, d.weapon)
                        and abs(s.x - d.x) <= 18 and abs(s.y - d.y) <= 18
                        and d.z >= s.jumpZ - 2 and d.z <= s.jumpZ + (s.duck and 36 or 72) then
                    if pickupDroppedWeapon(s, d) then return end
                end
            end
        end
    end
end

function clearDroppedWeapons()
    for i = #droppedWeapons, 1, -1 do
        local d = droppedWeapons[i]
        if BSP and BSP.hideDropWeapon then BSP.hideDropWeapon(d.uid) end
    end
    droppedWeapons, droppedWeaponIds = {}, {}
    SHIELD.clearItems()
end

function die(victim, killerSid, wIdx, headshot)
    -- Pack the best gun before death removes C4 (which has its own drop path).
    dropCurrentWeapon(victim, true)
    if victim == me then SHIELD.drop(true) end
    markDead(victim, headshot)
    victim.deaths = victim.deaths + 1
    local killer = ships[killerSid]
    feedLine(killer, victim, wIdx, headshot)
    if sends() and victim.isBot and isBotAuthority() then
        net(string.format('X|%s|%s|%d|%d', victim.sid, tostring(killerSid), wIdx or 0, headshot and 1 or 0))
    end
    if killer and killer ~= victim and (killer.isLocal or (killer.isBot and isBotAuthority()) or not online) then
        killReward(killer, victim)
    end
    if victim == me then
        V.zoom, V.resumeZoom, V.nade, V.nadeSpawned = 0, 0, nil, false
        for _, a in ipairs(ammo) do a.burstLeft = 0 end
        setAnimation('idle')                                 -- a reload or throw ends here: the gun is on the floor now
        if headshot then playCsSound('cstrike/weapons/headshot2') end
        net('K|' .. tostring(killerSid) .. '|' .. wIdx .. '|' .. (headshot and 1 or 0))
        sendState()
    elseif headshot and killer == me then
        playCsSound('cstrike/weapons/headshot2')
    end
end
