-- the Source look (cl_hud 1) beyond the numbers of hud.lua: the panel at the end of a round, the item in the buy menu, the bars of a spectator
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local function put(tag, x, y)
    setProperty(tag .. '.x', x + CS_SCREEN_ORIGIN_X)
    setProperty(tag .. '.y', y + CS_SCREEN_ORIGIN_Y)
end
local function box(tag, x, y, w, h)
    put(tag, x, y)
    setGraphicSize(tag, floor(w), floor(h))
    updateHitbox(tag)
end
local function show(on, ...)
    for _, tag in ipairs({ ... }) do setProperty(tag .. '.visible', on) end
end

-- ===== the end of a round ===== who won, why, and who did the most for it
local WIN_W, winOpen, bestAt = 330, false, nil
local function showWin(on)
    winOpen, bestAt = on, on and clock + 0.4 or nil         -- (the others' last frags are still on their way)
    show(on, 'csWinBG', 'csWinT', 'csWinR')
    show(false, 'csWinBG2', 'csWinStar', 'csWinM')
end
function winPanel(winner, reason)                           -- true: it is on the screen, no banner needed
    if CV.cl_hud ~= 1 or not MADE.csWinBG or game.mode == 'sandbox' then return false end
    local drawn = winner ~= 0 and winner ~= 1
    setText('csWinT', drawn and 'Round Draw' or winner == 1 and 'Counter-Terrorists Win' or 'Terrorists Win')
    setTextColor('csWinT', drawn and 'FFFFFF' or teamColor(winner))
    setText('csWinR', reason or '')
    showWin(true)
    return true
end
local function mostValuable()
    local winner = game.winner
    if winner ~= 0 and winner ~= 1 then return end
    if game.reason == 'The bomb detonated' and ships[bomb.planter] then return ships[bomb.planter], 'planting the bomb' end
    if bomb.defused and ships[bomb.defuser] then return ships[bomb.defuser], 'defusing the bomb' end
    local best, most
    for _, s in ipairs(order) do
        local n = s.kills - (s.killsAt or s.kills)
        if s.team == winner and n > (most or 0) then best, most = s, n end
    end
    return best, 'most eliminations'
end
GM.on('roundStart', function() for _, s in ipairs(order) do s.killsAt = s.kills end end)

-- ===== the item in the buy menu ===== a photo and what there is to know about it
local CALIBER = { ['338'] = '.338 LAPUA MAGNUM', ['357sig'] = '.357 SIG', ['45acp'] = '.45 ACP', ['50ae'] = '.50 ACTION EXPRESS', ['556'] = '5.56 NATO',
    ['556box'] = '5.56 NATO', ['57mm'] = '5.7 x 28 MM', ['762'] = '7.62 NATO', ['9mm'] = '9 MM PARABELLUM', buckshot = '12 GAUGE' }
local ABOUT = {
    kevlar = { 'vest', 'Protects your body against\nbullets and explosions.' },
    helmet = { 'helmet', 'Protects your body and your head\nagainst bullets and explosions.' },
    defuser = { 'defuser', 'Defuses the bomb twice as fast:\nin 5 seconds.' },
    nvg = { 'nvg', 'Lets you see in the dark.\nN switches it on and off.' },
    shield = { 'shield', 'Stops bullets from the front. You can\nonly hold a pistol, a knife or a grenade.' },
    hegrenade = { nil, 'Explodes and hurts everybody near it.' },
    flashbang = { nil, 'Blinds everybody who looks at it.' },
    smokegrenade = { nil, 'A cloud of smoke nobody sees through.' },
}
local INFO_W, itemShown = 300, nil
local function describe(id, price)
    local w = weapons[id]
    local about = ABOUT[w and w.key or id]
    local lines = { price and price > 0 and 'PRICE:  $' .. price or nil }
    if w and w.kind == nil then
        lines[#lines + 1] = 'CALIBER:  ' .. (CALIBER[w.ammo or w.bullet] or CALIBER['556'])
        lines[#lines + 1] = 'CLIP CAPACITY:  ' .. w.mag .. ' ROUNDS'
        lines[#lines + 1] = string.format('RATE OF FIRE:  %d RPM', floor(60 / w.cycle + 0.5))
        lines[#lines + 1] = 'DAMAGE:  ' .. w.damage .. ((w.pellets or 1) > 1 and ' x ' .. w.pellets or '')
        lines[#lines + 1] = 'RUNNING SPEED:  ' .. floor((w.speed or 250) / 250 * 100 + 0.5) .. ' %'
    elseif about then lines[#lines + 1] = '\n' .. about[2] end
    local key = about and about[1] or (weaponIcon('w_', id) or ''):sub(3)
    return 'S_photo_' .. key, table.concat(lines, '\n')
end
local function showItem(item)                               -- { id, name, price } of buyOptions, or nil
    local id = item and item.id
    if id == itemShown then return end
    itemShown = id
    show(id ~= nil, 'csBuyIBG', 'csBuyIN', 'csBuyII')
    show(false, 'csBuyIP')
    if not id then return end
    local x, y = BUY.x + BUY.w + 6 - CS_SCREEN_ORIGIN_X, BUY.y - CS_SCREEN_ORIGIN_Y       -- (the menu does not move with the window)
    local photo, text = describe(id, item.price)
    local size = ICONS[photo]
    if not size then photo, size = nil, { 0, 0 } end
    local k = min(1.15, 268 / max(1, size[1]))
    if photo then
        setIcon('csBuyIP', photo)
        setProperty('csBuyIP.scale.x', k)
        setProperty('csBuyIP.scale.y', k)
        put('csBuyIP', x + (INFO_W - size[1] * k) / 2, y + 112 - size[2] * k / 2)
        show(true, 'csBuyIP')
    end
    setText('csBuyIN', item.name)
    put('csBuyIN', x + 14, y + 10)
    setText('csBuyII', text)
    put('csBuyII', x + 14, y + 190)
    box('csBuyIBG', x, y, INFO_W, 204 + getProperty('csBuyII.height'))
end

-- ===== making and placing =====
local function place()
    if not MADE.csWinBG then return end
    setProperty('csBuyBG.alpha', CV.cl_hud == 1 and 0.77 or 0.55)
    local W, H = CS_SCREEN_W, CS_SCREEN_H
    local x, y = (W - WIN_W) / 2, H * 0.6
    box('csWinBG', x, y, WIN_W, 58)
    put('csWinT', x, y + 4)
    put('csWinR', x, y + 34)
    box('csWinBG2', x, y + 62, WIN_W, 32)
    put('csWinStar', x + 8, y + 66)
    put('csWinM', x + 40, y + 69)
    -- a spectator sees his player's name between two bars (on a phone they would lie under the buttons)
    local bars = CV.cl_hud == 1 and not TOUCH
    box('csSpecTop', 0, 0, W, 78)
    if bars then
        box('csSpecBG', 0, H - 84, W, 84)
        put('csSpecName', W / 2 - 210, H - 78)
        put('csSpecInfo', W / 2 - 210, H - 53)
        put('csSpecHelp', W / 2 - 210, H - 27)
    elseif not TOUCH then
        box('csSpecBG', W / 2 - 230, H - 174, 460, 78)
        put('csSpecName', W / 2 - 210, H - 167)
        put('csSpecInfo', W / 2 - 210, H - 140)
        put('csSpecHelp', W / 2 - 210, H - 114)
    end
    for _, tag in ipairs({ 'csSpecName', 'csSpecInfo' }) do setTextAlignment(tag, bars and 'center' or 'left') end
end
GM.on('createHud', function()
    mkRect('csWinBG', 0, 0, 4, 4, '303030', 0.75)
    mkRect('csWinBG2', 0, 0, 4, 4, '303030', 0.75)
    mkText('csWinT', '', 0, 0, WIN_W, 24, 'FFFFFF', 'center')
    mkText('csWinR', '', 0, 0, WIN_W, 14, 'CCCCCC', 'center')
    mkIcon('csWinStar', 'S_star', 0, 0, nil, 24 / ICONS.S_star[1])
    mkText('csWinM', '', 0, 0, WIN_W - 48, 14, 'CCCCCC')
    mkRect('csBuyIBG', 0, 0, 4, 4, '000000', 0.77)
    mkIcon('csBuyIP', 'S_photo_ak47', 0, 0)
    mkText('csBuyIN', '', 0, 0, INFO_W - 28, 20, 'FFB000')
    mkText('csBuyII', '', 0, 0, INFO_W - 28, 14, 'FFB000')
    itemShown = false
    showItem(nil)
    showWin(false)
    place()
end)
GM.on('resize', place)
GM.on('look', function() place() showWin(false) end)

GM.on('hud', function()
    if winOpen then
        if game.phase ~= PH_OVER then showWin(false)
        elseif bestAt and clock > bestAt then
            bestAt = nil
            local s, why = mostValuable()
            if s then
                setText('csWinM', 'MVP: ' .. s.name .. ' for ' .. why)
                show(true, 'csWinBG2', 'csWinStar', 'csWinM')
            end
        end
    end
    showItem(CV.cl_hud == 1 and not TOUCH and V.buy ~= nil and V.buy ~= 0 and not V.radio and V.buyItem or nil)
    local spec = V.specMode and CV.cl_hud == 1 and not TOUCH or false
    show(spec, 'csSpecTop')
    show(not spec, 'csHint')
end)
GM.on('shutdown', function() showItem(nil) showWin(false) show(false, 'csSpecTop') show(true, 'csHint') end)
