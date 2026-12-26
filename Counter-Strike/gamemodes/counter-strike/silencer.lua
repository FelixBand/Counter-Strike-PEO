-- Silencers of the USP and the M4A1. The right mouse button puts one on or takes it off; letting go of the gun in the middle of it
-- cancels it. Which guns of a player wear one is in s.sil[weapon] (me and the bots of the host), it goes to the floor with the gun and to
-- whoever picks it up. Everybody else only needs to know about the gun in the hand: FLAG.silencer.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

SIL = {
    time = { [W_USP] = 3.13, [W_M4] = 2.0 },                 -- how long it takes
    bare = { [W_USP] = 29, [W_M4] = 30 },                    -- hand and floor model without it (from 0, models/weapons3d/p_weapons.txt)
    gun = {},
}
-- what is different with it on; `heard` is how far players hear it, `noise` how far bots do
local function silenced(id, change) SIL.gun[id] = setmetatable(change, { __index = weapons[id] }) end
silenced(W_USP, { damage = 30, pf = { 1.3, 0.25, 0.125, 0.15 }, sound = 'cstrike/weapons/usp1', sound2 = 'cstrike/weapons/usp2', noise = 1000, heard = 1200 })
silenced(W_M4, { damage = 33, rangeMod = 0.95, rf = { 0.035, 0.4, 0.035, 0.07, 0, 0.025 }, sound = 'cstrike/weapons/m4a1-1', sound2 = false, noise = 1000, heard = 1200 })

-- the numbers of the gun `id` in the hands of s
function gunOf(s, id) return s and SIL.gun[id] and flagOn(s, FLAG.silencer) and SIL.gun[id] or weapons[id] end
function gunSound(w) return w.sound2 and getRandomInt(0, 1) == 1 and w.sound2 or w.sound end
function playShot(s, id)                                     -- somebody else's shot, where he stands
    local w = gunOf(s, id)
    playAt(gunSound(w), s.x, s.y, w.heard or 2400)
end

function SIL.set(s, id, on)
    if not SIL.time[id] then return end
    s.sil = s.sil or {}
    s.sil[id] = on or nil
end
function SIL.model(id, on) return not on and SIL.bare[id] or viewOf(id) - 1 end

local told = {}
function SIL.hint(text)                                      -- which button does it, once per match
    if told[text] then return end
    told[text] = true
    V.buyNote, V.buyNoteUntil = text, clock + 5
end

function SIL.toggle()
    local id = me.weapon
    local time = SIL.time[id]
    if not time or isReloading() or clock < V.nextAttack then return end
    setAnimation(me.sil and me.sil[id] and 'detach' or 'attach')      -- (the gun changes when it ends: updateWeaponAnimation)
    V.nextAttack = clock + time
end
GM.on('secondary', function()
    if SIL.time[me.weapon] and not flagOn(me, FLAG.shield) then SIL.toggle() return true end
end)

-- Bots (CCSBot: some prefer a silencer, by profile): every other one screws it on while nobody is in sight
local function botTick(b)
    local id = b.weapon
    if not SIL.time[id] or b.sil and b.sil[id] or tonumber(b.sid:match('%d+$') or 1) % 2 == 1 then b.silAt = nil return end
    if b.silAt and b.silGun == id then
        if clock >= b.silAt then SIL.set(b, id, true) b.silAt = nil end
    elseif b.ai and not b.ai.vis and (b.ai.alertUntil or 0) < clock and b.reloadUntil <= clock then
        b.silAt, b.silGun, b.fireT = clock + SIL.time[id], id, SIL.time[id]
    end
end

GM.on('worldTick', function()
    local host = isBotAuthority()
    for _, s in ipairs(order) do
        if s == me or s.isBot and host then
            if s.isBot and s.alive and game.phase == PH_LIVE then botTick(s) end
            setFlag(s, FLAG.silencer, s.sil and s.sil[s.weapon] and not flagOn(s, FLAG.shield))
        end
    end
    if me and me.alive and SIL.time[me.weapon] and not flagOn(me, FLAG.shield) then
        SIL.hint(byInput('Right mouse button: silencer on / off', 'The second fire button puts the silencer on or takes it off'))
    end
end)

GM.on('help', function(say) say('SILENCER: right mouse button with the USP or the M4A1. Quieter and it hides you from bots further away, but less exact', 190) end)
