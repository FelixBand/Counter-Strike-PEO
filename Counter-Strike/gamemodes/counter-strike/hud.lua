-- the HUD, in the look of Counter-Strike: Source or of 1.6 (cl_hud), with the game's own digits and icons (mkIcon, engine/helpers.lua).
-- A sprite only changes when its value does. The numbers of the Source look are those of its hudlayout.res, which counts in 480ths of the screen.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local GREEN, RED = '00A000', 'FF1010'
local S                                                     -- 1.6: 1 = the size of the sheet's pictures (a digit is 20 x 25)
local K                                                     -- Source: 1 = its own size
local U, SHARP                                              -- one 480th of the screen; its pictures are drawn at 1.5 times their size
local function sizes()                                      -- (not while this file loads: whether this is a phone is known later)
    S, K = TOUCH and 0.9 or 1.2, TOUCH and 0.86 or 1
    U, SHARP = 1.5 * K, K / 1.5
end
local SRC, D = true, 0                                      -- the Source look is on; the width of a digit
local OLD_COLORS = { HUD_COLOR, COLOR_T, COLOR_CT }
local DIGITS = {}
for i = 0, 9 do DIGITS[i] = 'number_' .. i end

local function show(tag, on) setProperty(tag .. '.visible', on) end
local function put(tag, x, y)                               -- x, y from the corner of the window
    setProperty(tag .. '.x', x + CS_SCREEN_ORIGIN_X)
    setProperty(tag .. '.y', y + CS_SCREEN_ORIGIN_Y)
end
-- every picture of this file: { name, scale (1.6), k (Source), hud (has the HUD's colour), mid (its middle stays at this height), w, h }
local made = {}
local function draw(tag)
    local m = made[tag]
    local name, k = m.name, m.scale
    if SRC and ICONS['S_' .. name] then name, k = 'S_' .. name, SHARP * m.k end
    m.w, m.h = ICONS[name][1] * k, ICONS[name][2] * k
    setIcon(tag, name)
    setProperty(tag .. '.scale.x', k)
    setProperty(tag .. '.scale.y', k)
    if m.mid then setProperty(tag .. '.y', m.mid - m.h / 2 + CS_SCREEN_ORIGIN_Y) end
end
local function pic(tag, name)
    local m = made[tag]
    if m.name ~= name then m.name = name draw(tag) end
end
local function middle(tag, x, y)                            -- y: of its middle, whatever picture it shows
    made[tag].mid = y
    put(tag, x, y - made[tag].h / 2)
end
local function icon(tag, name, color, scale, k)
    mkIcon(tag, name, -500, -500, color, scale or S)
    made[tag] = { name = name, scale = scale or S, k = k or 1, hud = color == HUD_COLOR }
    show(tag, false)
end
-- colour of a tag, only when it changes
local colors = {}
local function paint(tag, hex)
    if colors[tag] ~= hex then colors[tag] = hex tint(tag, hex) end
end

-- the weapon's picture of one kind ('d_', 'w_', 's_', 'a_'); a map pack's weapon borrows that of the weapon it looks like
function weaponIcon(kind, id)
    local w = weapons[id == W_STAB and W_KNIFE or id]
    if not w then return nil end
    local name = kind .. tostring(w.key)
    if ICONS[name] then return name end
    w = weapons[viewOf(id)]
    name = kind .. tostring(w and w.key)
    return ICONS[name] and name or nil
end

-- ===== numbers =====
local nums = {}
local function mkNumber(name, digits, pad)
    local g = { n = digits, pad = pad or 1, x = 0, y = 0, tags = {} }
    for i = 1, digits do
        g.tags[i] = 'csN' .. name .. i
        icon(g.tags[i], 'number_0', HUD_COLOR)
    end
    nums[name] = g
end
-- shows v (nil: nothing); g.x is the right edge (g.fromLeft: the left one). Returns the left edge of the first digit.
local function setNumber(name, v, color)
    local g = nums[name]
    if v then v = max(0, min(10 ^ g.n - 1, floor(v))) end
    color = color or HUD_COLOR
    if g.v == v and g.color == color and not g.moved then return g.left end
    g.v, g.color, g.moved, g.left = v, color, false, g.x
    local rest, shown, right = v or 0, 0, g.x
    if g.fromLeft and v then
        local digits = 1
        while v >= 10 ^ digits do digits = digits + 1 end
        right = g.x + digits * D
    end
    for i = g.n, 1, -1 do
        local tag = g.tags[i]
        local on = v ~= nil and (rest > 0 or shown < g.pad)
        show(tag, on)
        if on then
            shown = shown + 1
            g.left = right - shown * D
            pic(tag, DIGITS[rest % 10])
            put(tag, g.left, g.y)
            paint(tag, color)
            rest = floor(rest / 10)
        end
    end
    return g.left
end
local function moveNumber(name, x, y, fromLeft)
    local g = nums[name]
    g.x, g.y, g.moved, g.fromLeft = x, y, true, fromLeft
end

-- ===== messages =====
function centerMsg(text) V.center, V.centerUntil = text, clock + 4 end           -- in the middle of the screen, as "The bomb has been planted!"

-- a short lesson, once per match (the original's hint messages)
local layout, style
cvar('cl_hud', 1, { own = true, changed = function() if MADE.csCenter then style() layout() GM.call('look') end end,
    help = 'the look of the screen: 1 = Counter-Strike: Source, 0 = Counter-Strike 1.6' })
cvar('cl_autohelp', 1, { own = true, help = '1 = short hints while you play' })
GM.on('help', function(say) say('SCREEN: /cl_hud 0|1 (1.6 or Source)  /cl_scoreboard 0|1  /cl_autohelp 0|1  /cl_crosshair_size 0-3  /cl_crosshair_color 0-4  /cl_crosshair_translucent 0|1  /cl_dynamiccrosshair 0|1', 42) end)
local told = {}
local function placeHint(text)
    if text then setText('csTutor', text) end
    local w, h = getProperty('csTutor.width'), getProperty('csTutor.height')
    local x, y = (CS_SCREEN_W - w) / 2, TOUCH and 130 or CS_SCREEN_H - 172
    put('csTutor', x, y)
    put('csTutorBG', x - 14, y - 8)
    setGraphicSize('csTutorBG', floor(w + 28), floor(h + 16))
    updateHitbox('csTutorBG')
end
local function hint(id, text)
    if CV.cl_autohelp == 0 or told[id] or clock < (V.tutorUntil or 0) then return end
    told[id], V.tutorUntil = true, clock + 6
    placeHint(text)
end

-- ===== icons on the left ===== { picture, function -> colour, flashing } (nil: not shown). A module may add its own before the HUD is made.
STATUS_ICONS = {
    { 'buyzone', function() return V.canBuy and GREEN end },
    { 'c4', function()
        if bomb.carrier ~= me.sid then return end
        if game.phase == PH_LIVE and siteAt(me) then return RED, true end
        return GREEN
    end },
    { 'defuser', function() return me.kit and GREEN end },
    { 'rescue', function() return game.mode == 'hostage' and BSP.inRescue(me.x, me.y, me.jumpZ, 0) and GREEN end },
}

-- ===== pickups ===== what you just got, on the right, the newest at the bottom
local PICKS = 4
local picks = {}
local function layPicks()
    for i = 1, PICKS do
        local p = picks[i]
        show('csPick' .. i, p ~= nil)
        setText('csPickT' .. i, p and p.count and tostring(p.count) or '')
        if p then
            local right, y = CS_SCREEN_W - (TOUCH and 250 or 28), CS_SCREEN_H - 320 - (#picks - i) * 42
            pic('csPick' .. i, p.icon)
            local m = made['csPick' .. i]
            middle('csPick' .. i, right - m.w, y + 18)
            put('csPickT' .. i, right - m.w - 66, y + 8)
        end
    end
end
local function pickup(name, count)
    if not name or not ICONS[name] or not MADE.csPick1 then return end
    if #picks == PICKS then table.remove(picks, 1) end
    picks[#picks + 1] = { icon = name, count = count, untilT = clock + 4 }
    layPicks()
end

-- these run for everybody; the HUD only wants to know about me
local giveOne, buyRounds, wound, radioLine = giveWeapon, buyAmmo, hurt, SFX.radio
function giveWeapon(s, id)
    local ok = giveOne(s, id)
    if ok and s == me then pickup(weaponIcon('w_', id)) end
    return ok
end
function buyAmmo(slot, all)
    local id = botHasSlot(me, slot)
    local before = id and ammo[id].reserve
    local ok, why = buyRounds(slot, all)
    if ok then pickup(weaponIcon('a_', id), ammo[id].reserve - before) end
    return ok, why
end
function SFX.radio(s, page, n)
    if s and me and s.team == me.team then s.radioUntil = clock + 2.4 end       -- (his dot on the radar blinks)
    return radioLine(s, page, n)
end

-- ===== where it hurts ===== CHudHealth::CalcDamageDirection: 1 front, 2 right, 3 behind, 4 left
local pain = { 0, 0, 0, 0 }
function hurt(s, amount, armorMod, zone, killerSid, wIdx)
    local before = s.hp
    wound(s, amount, armorMod, zone, killerSid, wIdx)
    if s ~= me or s.hp >= before then return end
    local from = ships[killerSid]
    local dx, dy = from and from.x - me.x or 0, from and from.y - me.y or 0
    local far = sqrt(dx * dx + dy * dy)
    if far <= 50 then for i = 1, 4 do pain[i] = 1 end return end                     -- (yourself, a fall, or right on top of you)
    local front, right = (dx * cos(me.ang) + dy * sin(me.ang)) / far, (dy * cos(me.ang) - dx * sin(me.ang)) / far
    if front > 0.3 then pain[1] = max(pain[1], front) elseif front < -0.3 then pain[3] = max(pain[3], -front) end
    if right > 0.3 then pain[2] = max(pain[2], right) elseif right < -0.3 then pain[4] = max(pain[4], -right) end
end

-- ===== the weapon list ===== at the top for a moment after a switch (phones have the tiles)
local LIST = 4
local function showList(on)
    for b = 1, 5 do show('csBucket' .. b, on and not SRC) end
    if on then return end
    for i = 1, LIST do show('csList' .. i, false) end
    for i = 1, 4 + LIST do show('csSlot' .. i, false) end
    for b = 1, 5 do show('csSlotN' .. b, false) end
    show('csSlotT', false)
end
-- Source's: a row of boxes in the middle, the slot in use a big one with the others of that slot under it
local function openBoxes()
    local owned, slot, n, shown = ownedList(me), weapons[me.weapon].slot, 0, 0
    local x, small, wide, high, gap = CS_SCREEN_W / 2 - 285, 90, 162, 120, 12
    showList(false)
    local function box(x, y, w, h, alpha)
        n = n + 1
        if n > 4 + LIST then return end
        local tag, size = 'csSlot' .. n, ICONS.S_panel_bigbox
        put(tag, x, y)
        setProperty(tag .. '.scale.x', w / size[1])
        setProperty(tag .. '.scale.y', h / size[2])
        setProperty(tag .. '.alpha', alpha)
        show(tag, true)
    end
    local function gun(id, x, y, h, most)                   -- its picture, as large as fits
        local name = weaponIcon('w_', id)
        if not name or shown == LIST then return end
        shown = shown + 1
        local tag, size = 'csList' .. shown, ICONS['S_' .. name] or ICONS[name]
        made[tag].name, made[tag].k = name, min(most, h / size[2] * 1.5)
        draw(tag)
        middle(tag, x + (wide - made[tag].w) / 2, y)
        show(tag, true)
    end
    for b = 1, 5 do
        local any, y = false, 44
        for _, id in ipairs(owned) do any = any or weapons[id].slot == b end
        put('csSlotN' .. b, x + 7, y + 5)
        setProperty('csSlotN' .. b .. '.alpha', any and 1 or 0.35)
        show('csSlotN' .. b, true)
        if b ~= slot then box(x, y, small, small, 0.31)
        else
            box(x, y, wide, high, 0.75)
            gun(me.weapon, x, y + 58, 62, 1.35)
            setText('csSlotT', weapons[me.weapon].name)
            put('csSlotT', x, y + high - 24)
            show('csSlotT', true)
            y = y + high + 8
            for _, id in ipairs(owned) do
                if weapons[id].slot == b and id ~= me.weapon and shown < LIST then
                    box(x, y, wide, 72, 0.31)
                    gun(id, x, y + 36, 54, 1.1)
                    y = y + 80
                end
            end
        end
        x = x + (b == slot and wide or small) + gap
    end
end
local function openList()
    V.listUntil = clock + 1.5
    if SRC then openBoxes() return end
    local x, slot, y = MM_X - CS_SCREEN_ORIGIN_X + V.radarD + 20, weapons[me.weapon].slot, 42
    local owned = ownedList(me)
    showList(false)
    for b = 1, 5 do
        local tag, n = 'csBucket' .. b, 0
        put(tag, x, y)
        for _, id in ipairs(owned) do
            if weapons[id].slot == b then
                n = n + 1
                local pic = b == slot and n <= LIST and weaponIcon(id == me.weapon and 's_' or 'w_', id)
                if pic then
                    made['csList' .. n].name, made['csList' .. n].mid = pic, nil
                    draw('csList' .. n)
                    put('csList' .. n, x, y + 24 + (n - 1) * 48)
                    show('csList' .. n, true)
                end
            end
        end
        setProperty(tag .. '.alpha', n > 0 and 1 or 0.35)
        x = x + (b == slot and 175 or 25)
    end
    showList(true)
end

-- ===== making and placing =====
local BOXES = { 'Health', 'Armor', 'Ammo', 'Money', 'Timer' }      -- Source: the dark box behind each number
local function showBox(name, on) show('csBox' .. name, SRC and on) end
function style()                                            -- the pictures, sizes and colours of the chosen look
    SRC = CV.cl_hud == 1
    D = SRC and ICONS.S_number_0[1] * SHARP or 20 * S
    HUD_COLOR, COLOR_T, COLOR_CT = 'FFB000', 'FF4040', '99CCFF'
    if not SRC then HUD_COLOR, COLOR_T, COLOR_CT = OLD_COLORS[1], OLD_COLORS[2], OLD_COLORS[3] end
    for tag, m in pairs(made) do
        m.mid = nil
        draw(tag)
        if m.hud then paint(tag, HUD_COLOR) end
    end
    if not SRC then for _, name in ipairs(BOXES) do showBox(name, false) end end
    setProperty('csTutorBG.visible', false)
    setTextColor('csTutor', SRC and 'FFFFFF' or 'FFD060')
    showList(false)
end

local P = {}                                                -- the places that do not depend on a value
local function placeTimer()
    local W, y = CS_SCREEN_W, P.timerY
    if not SRC then
        moveNumber('Min', W / 2 + 6, y)
        moveNumber('Sec', W / 2 + 14 + 2 * D, y)
        put('csColon1', W / 2 + 8, y + 7 * S)
        put('csColon2', W / 2 + 8, y + 16 * S)
        put('csTick', W / 2 - 16 * S, y - 4)
        return
    end
    if P.timerTop then y = 34 end                           -- (dead: in the bar at the top)
    local x, mid, digit = W / 2 - 49 * U, y + 12.5 * U, made.csNMin1.h / 2
    put('csBoxTimer', x, y)
    middle('csWatch', x + 8 * U, mid)
    moveNumber('Min', x + 42 * U + D, mid - digit)
    moveNumber('Sec', x + 42 * U + 3 * D + 10 * K, mid - digit)
    put('csColon1', x + 42 * U + D + 3 * K, mid - 7 * K)
    put('csColon2', x + 42 * U + D + 3 * K, mid + 3 * K)
    middle('csTick', W / 2 - made.csTick.w / 2, mid)
end
local function sourceNumbers(W, H)
    local top, digit = TOUCH and H - 112 or H - 66, made.csNHealth1.h / 2
    local health, armor, ammo, money = 12, 222, W - 235, W - 184
    if TOUCH then                                           -- both thumbs cover the lower corners: the numbers go to the middle, the rest to the top
        health, money = W / 2 - 151 * U - 6, 24
        armor = health + 80 * U + 6
        ammo = armor + 80 * U + 6
    end
    local mid = top + 12.5 * U
    put('csBoxHealth', health, top)
    middle('csCross', health + 8 * U, mid)
    moveNumber('Health', health + 35 * U, mid - digit, true)
    put('csBoxArmor', armor, top)
    middle('csSuit', armor + 8 * U, mid)
    moveNumber('Armor', armor + 34 * U, mid - digit, true)
    put('csBoxAmmo', ammo, top)
    moveNumber('Clip', ammo + 8 * U, mid - digit, true)
    middle('csDivider', ammo + 53 * U, mid)
    moveNumber('Reserve', ammo + 63 * U, mid - digit, true)
    middle('csAmmoIcon', ammo + 110 * U, mid)
    P.timerY, P.moneyX = TOUCH and 38 or top, money + 9 * U
    P.moneyY = TOUCH and 240 or top - 52
    put('csBoxMoney', money, P.moneyY)
    P.moneyY = P.moneyY + 12.5 * U
    moveNumber('Money', money + 100 * U, P.moneyY - digit)
    P.changeY = P.moneyY + (TOUCH and 30 or -34)
    moveNumber('Change', money + 100 * U, P.changeY - digit)
end
local function oldNumbers(W, H)
    local I = 24 * S                                        -- an icon
    local y = H - 25 * S - 28
    local health, armor, clip = 24, 190, W - 28 - I - 6 * D - 22
    if TOUCH then                                           -- both thumbs cover the lower corners: the numbers go to the middle, the rest to the top
        y = H - 108
        armor = W / 2 - 60 - I - 3 * D
        health, clip = armor - I - 3 * D - 20, W / 2 - 30
    end
    P.timerY = TOUCH and 38 or y
    put('csCross', health, y)
    moveNumber('Health', health + I + 4 + 3 * D, y)
    put('csSuit', armor, y)
    moveNumber('Armor', armor + I + 4 + 3 * D, y)
    moveNumber('Clip', clip + 3 * D, y)
    put('csDivider', clip + 3 * D + 6, y - 6 * S)
    moveNumber('Reserve', clip + 6 * D + 14, y)
    put('csAmmoIcon', clip + 6 * D + 22, y)
    local moneyX = TOUCH and 24 + 6 * D or W - 28
    P.moneyY = TOUCH and 240 or y - 40
    P.changeY = P.moneyY + (TOUCH and 28 or -36)
    moveNumber('Money', moneyX, P.moneyY)
    moveNumber('Change', moneyX, P.changeY)
end
function layout()
    local W, H = CS_SCREEN_W, CS_SCREEN_H
    if SRC then sourceNumbers(W, H) else oldNumbers(W, H) end
    placeTimer()
    placeHint()
    put('csCenter', (W - VIEW_W) / 2, H / 2 - 70)
    -- the middle is where the crosshair is, whatever the shape of the window
    put('csPain1', W / 2 - 64, H / 2 - 150)
    put('csPain2', W / 2 + 102, H / 2 - 64)
    put('csPain3', W / 2 - 64, H / 2 + 102)
    put('csPain4', W / 2 - 150, H / 2 - 64)
    if not TOUCH and MADE.csVoiceBG1 then for i = 1, 4 do                            -- who is talking (hooks.lua makes them): under the pickups
        put('csVoiceBG' .. i, W - 250, H - 150 - i * 30)
        put('csVoiceBar' .. i, W - 250, H - 150 - i * 30)
        put('csVoice' .. i, W - 238, H - 147 - i * 30)
    end end
    layPicks()
    V.moneyLeft, V.minuteLeft = nil, nil                    -- (place the $ and the clock again)
end

GM.on('createHud', function()
    sizes()
    colors, made, told, picks, V.tutorUntil, V.center = {}, {}, {}, {}, nil, nil
    for i, name in ipairs(BOXES) do
        icon('csBox' .. name, 'S_panel_' .. ({ 'health', 'health', 'ammo', 'money', 'timer' })[i], '000000', SHARP)
        setProperty('csBox' .. name .. '.alpha', 0.38)
    end
    for i = 1, 4 + LIST do mkIcon('csSlot' .. i, 'S_panel_bigbox', -500, -500, '000000') end
    mkNumber('Health', 3) mkNumber('Armor', 3) mkNumber('Clip', 3) mkNumber('Reserve', 3)
    mkNumber('Money', 5) mkNumber('Change', 5) mkNumber('Min', 2) mkNumber('Sec', 2, 2)
    for tag, name in pairs({ csCross = 'cross', csSuit = 'suit_full', csDivider = 'divider', csAmmoIcon = 'a_usp', csDollar = 'dollar',
        csSign = 'plus', csWatch = 'stopwatch', csTick = 'bombticking' }) do icon(tag, name, HUD_COLOR) end
    for i = 1, 2 do mkRect('csColon' .. i, -500, -500, 4, 4, HUD_COLOR) show('csColon' .. i, false) end
    for i, e in ipairs(STATUS_ICONS) do icon('csStatus' .. i, e[1], nil, nil, 1.3) end
    for i = 1, 4 do icon('csPain' .. i, 'pain_' .. (i - 1), 'FF0000', 1) end
    for b = 1, 5 do icon('csBucket' .. b, 'bucket' .. b, HUD_COLOR, 1) end
    for i = 1, LIST do icon('csList' .. i, 'w_knife', HUD_COLOR, 1) end
    for b = 1, 5 do mkText('csSlotN' .. b, tostring(b), -500, -500, 30, 14, 'FFDC00') end
    mkText('csSlotT', '', -500, -500, 162, 14, 'FFDC00', 'center')
    for i = 1, PICKS do
        icon('csPick' .. i, 'w_knife', HUD_COLOR, 0.8)
        mkText('csPickT' .. i, '', -500, -500, 60, 18, HUD_COLOR, 'right')
    end
    mkText('csCenter', '', 0, 290, VIEW_W, 20, HUD_COLOR, 'center')
    mkRect('csTutorBG', 0, 0, 4, 4, '000000', 0.45)
    mkText('csTutor', '', 0, 540, 0, 17, 'FFD060', 'center')
    for i = 1, HOST.SLOTS do mkIcon('csMMH' .. i, 'dot', -500, -500, 'FFFF60') show('csMMH' .. i, false) end
    mkIcon('csMMB', 'dot', -500, -500, 'FF3030') show('csMMB', false)
    style()
    layout()
end)
GM.on('resize', function() if MADE.csCenter then layout() end end)
GM.on('shutdown', function() for i = 1, #STATUS_ICONS do show('csStatus' .. i, false) end end)

-- ===== every frame: only compares numbers =====
GM.on('hud', function(dt, t)
    local alive = me.alive and game.phase ~= PH_MATCH
    local hp, red = alive and max(0, me.hp) or nil, me.hp <= 25
    setNumber('Health', hp, red and RED or nil)
    show('csCross', alive)
    showBox('Health', alive)
    showBox('Armor', alive)
    paint('csCross', red and RED or HUD_COLOR)
    setNumber('Armor', alive and me.armor or nil)
    show('csSuit', alive)
    pic('csSuit', me.helmet and me.armor > 0 and 'suithelmet_full' or 'suit_full')

    local w, a = weapons[me.weapon], ammo[me.weapon]
    local gun = alive and w.kind == nil
    local nade = alive and w.kind == 'nade'
    setNumber('Clip', gun and a.clip or nil)
    setNumber('Reserve', gun and a.reserve or nade and a.clip or nil)
    show('csDivider', gun)
    show('csAmmoIcon', gun or nade)
    showBox('Ammo', gun or nade)
    if V.ammoIconOf ~= me.weapon then
        V.ammoIconOf = me.weapon
        pic('csAmmoIcon', weaponIcon('a_', me.weapon) or 'a_usp')
    end

    -- money, and for three seconds what came or went
    local rich = alive and not (GM.id == 'sandbox' and SB.money ~= 0)
    if rich and V.hudMoney and V.hudMoney ~= me.money then V.moneyDiff, V.moneyAt = me.money - V.hudMoney, clock end
    V.hudMoney = rich and me.money or nil
    local left = setNumber('Money', rich and me.money or nil)
    show('csDollar', rich)
    showBox('Money', rich)
    if left ~= V.moneyLeft then
        V.moneyLeft = left
        if SRC then middle('csDollar', P.moneyX, P.moneyY) else put('csDollar', left - 20 * S, P.moneyY) end
    end
    local diff = rich and V.moneyAt and clock - V.moneyAt < 3 and V.moneyDiff or nil
    local color = diff and diff < 0 and RED or GREEN
    left = setNumber('Change', diff and abs(diff) or nil, color)
    show('csSign', diff ~= nil)
    if diff then
        pic('csSign', diff < 0 and 'minus' or 'plus')
        paint('csSign', color)
        if SRC then middle('csSign', P.moneyX, P.changeY) else put('csSign', left - 20 * S, P.changeY) end
    end

    -- the clock; a planted bomb takes its place
    local secs, planted = nil, false
    if game.phase == PH_FREEZE then secs = ceil((game.phaseMs + CFG.freeze * 1000 - t) / 1000)
    elseif game.phase == PH_LIVE and game.mode ~= 'sandbox' then
        planted = bomb.planted and not bomb.defused
        if not planted and not isPractice(#teamMembers(0), #teamMembers(1)) then secs = floor((game.phaseMs + CFG.round * 1000 - t) / 1000) end
    end
    if game.mode == 'sandbox' then secs = nil end
    if secs then secs = max(0, secs) end
    local up = SRC and V.specMode and not TOUCH or false
    if up ~= P.timerTop then P.timerTop = up placeTimer() V.minuteLeft = nil end
    color = SRC and secs and secs < 30 and game.phase == PH_LIVE and clock % 1 < 0.5 and RED or HUD_COLOR
    left = setNumber('Min', secs and secs / 60 or nil, color)
    setNumber('Sec', secs and secs % 60 or nil, color)
    showBox('Timer', secs ~= nil and not up)
    show('csWatch', secs ~= nil)
    show('csColon1', secs ~= nil)
    show('csColon2', secs ~= nil)
    if left ~= V.minuteLeft then V.minuteLeft = left if not SRC then put('csWatch', left - 30 * S, P.timerY) end end
    show('csTick', planted and clock % 1 < 0.6)
    if planted then paint('csTick', RED) end

    for i = 1, 4 do
        local p = pain[i]
        if p > 0 then
            p = max(0, p - dt * 1.2)
            pain[i] = p
            setProperty('csPain' .. i .. '.alpha', p)
        end
        show('csPain' .. i, p > 0)
    end
end)

-- ===== ten times a second =====
GM.on('hudSlow', function()
    local alive = me.alive and game.phase ~= PH_MATCH
    -- the icons on the left, out of the way of an open menu
    local y = CS_SCREEN_H / 2
    local menu = V.buy ~= nil or V.radio ~= nil
    for i, e in ipairs(STATUS_ICONS) do
        local color, flash
        if alive and not menu then color, flash = e[2]() end
        show('csStatus' .. i, color and not (flash and clock % 0.6 < 0.3) or false)
        if color then
            paint('csStatus' .. i, color)
            put('csStatus' .. i, SRC and 24 or 8, y)
            y = y + (SRC and made['csStatus' .. i].h + 14 or 32 * S + 5)
        end
    end

    if picks[1] and picks[1].untilT < clock then table.remove(picks, 1) layPicks() end

    if V.listOf ~= me.weapon then
        if V.listOf and alive and not TOUCH and V.radarD then openList() end
        V.listOf = me.weapon
    end
    if V.listUntil and (clock > V.listUntil or not alive or V.buy) then V.listUntil = nil showList(false) end

    local a = ammo[me.weapon]
    if V.modeOf == me.weapon and V.modeWas ~= a.burstMode then
        centerMsg(a.burstMode and OG.title('Switch_To_BurstFire', 'Switched to Burst-Fire mode')
            or weapons[me.weapon].auto and OG.title('Switch_To_FullAuto', 'Switched to automatic') or OG.title('Switch_To_SemiAuto', 'Switched to semi-automatic'))
    end
    V.modeOf, V.modeWas = me.weapon, a.burstMode
    setText('csCenter', V.center and clock < V.centerUntil and V.center or '')

    local lesson = clock <= (V.tutorUntil or 0)
    if not lesson then setText('csTutor', '') end
    show('csTutorBG', SRC and lesson)
    if not alive or menu or RP.replay then return end
    if bomb.carrier == me.sid then
        hint('bomb', byInput('You have the bomb! Take it to a bomb site (5: take it out)\nor drop it for another Terrorist (G).',
            'You have the bomb! Take it to a bomb site\nor drop it for another Terrorist (DROP).'))
    end
    if V.canBuy and game.phase ~= PH_WAIT then hint('buy', byInput('Press B to buy weapons and equipment, F1 to buy a set at once.', 'Tap BUY for weapons and equipment.')) end
    if game.phase ~= PH_LIVE then return end
    if weapons[me.weapon].kind == nil and a.clip == 0 and a.reserve == 0 then
        hint('ammo', OG.title('Hint_out_of_ammo', 'You are out of ammunition.\nReturn to a buy zone to purchase more.'))
    end
    if game.mode == 'hostage' then
        if me.team == 0 then hint('hostT', OG.title('Hint_prevent_hostage_rescue', 'Prevent the Counter-Terrorists from\nrescuing the hostages!'))
        elseif BSP.inRescue(me.x, me.y, me.jumpZ, 0) then hint('rescue', OG.title('Hint_hostage_rescue_zone', 'You are in a hostage rescue zone.\nFind the hostages and bring them here!')) end
        for _, h in ipairs(hosts) do
            if h.state == 1 and h.leader == me.sid then hint('lead', OG.title('Hint_lead_hostage_to_rescue_point', 'Lead the hostage to the rescue point!')) end
        end
    end
    if me.kills > 0 then hint('kill', OG.title('Hint_win_round_by_killing_enemy', 'You killed an Enemy!\nWin the round by eliminating the opposing force.')) end
end)

-- ===== radar ===== what the original's shows of a player: higher or lower than you, the bomb, the VIP, who is on the radio
local COLOR_NUMBER = {}
local function radarColor(hex)
    local c = COLOR_NUMBER[hex]
    if not c then c = getColorFromHex(hex) COLOR_NUMBER[hex] = c end
    return c
end
GM.on('radar', function(place)
    local ct = camTarget()
    for _, s in ipairs(order) do
        local up = s.jumpZ - ct.jumpZ
        setIcon(s.dot, up > 100 and 'dot_up' or up < -100 and 'dot_down' or 'dot')
        setProperty(s.dot .. '.color', radarColor(flagOn(s, FLAG.vip) and 'FFFF40' or ct.team == 0 and bomb.carrier == s.sid and 'FF3030' or teamColor(s.team)))
        if clock < (s.radioUntil or 0) and clock % 0.4 < 0.2 then setProperty(s.dot .. '.alpha', 0) end
    end
    -- the Terrorists see their bomb, the Counter-Terrorists the hostages
    local b = ct.team == 0 and (bomb.planted and not bomb.defused and bomb or bomb.dropped)
    show('csMMB', b and clock % 0.8 < 0.5 or false)
    if b then place('csMMB', b.x, b.y, 4, 2) end
    for i = 1, HOST.SLOTS do
        local h = ct.team == 1 and hosts[i]
        local on = h and h.state < 2 or false
        show('csMMH' .. i, on)
        if on then place('csMMH' .. i, h.x, h.y, 4, 2) end
    end
end)
