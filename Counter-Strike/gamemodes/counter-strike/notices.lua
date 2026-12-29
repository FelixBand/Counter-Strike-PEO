-- death notices with weapon icons
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
-- CHudDeathNotice: who, with what, whom. A fixed pool of rows; they are only laid out when one comes or goes.
local ROWS, H = 5, 26
local TALL = 32                                             -- Source: a row (no box behind it, and the filled pictures of its own font)
local rows = {}                                             -- the shown ones, the oldest first: { slot, untilT, icon, head, own, suicide }
local SCALE = 1.4
local function picture(tag, name)                           -- returns how wide it is
    local k = SCALE
    if CV.cl_hud == 1 and ICONS['S_' .. name] then name = 'S_' .. name k = 1 / 1.5 end
    setIcon(tag, name)
    setProperty(tag .. '.scale.x', k)
    setProperty(tag .. '.scale.y', k)
    return ICONS[name][1] * k, ICONS[name][2] * k
end

local function put(tag, x, y)
    setProperty(tag .. '.visible', true)
    setProperty(tag .. '.x', x + CS_SCREEN_ORIGIN_X)
    setProperty(tag .. '.y', y + CS_SCREEN_ORIGIN_Y)
end
local function box(tag, x, y, w, h)
    put(tag, x, y)
    setGraphicSize(tag, floor(w), floor(h))
    updateHitbox(tag)
end

local function layout()
    local src = CV.cl_hud == 1
    local tall = src and TALL or H + 2
    for i, r in ipairs(rows) do
        local n, y, x = r.slot, 16 + (i - 1) * tall, CS_SCREEN_W - 26
        local mid = y + H / 2
        local right = x + 6
        x = x - getProperty('csKnV' .. n .. '.width')
        put('csKnV' .. n, x, y + 2)
        if r.head then
            local w, h = picture('csKnH' .. n, 'd_headshot')
            x = x - w - 4
            put('csKnH' .. n, x, mid - h / 2)
        end
        local w, h = picture('csKnI' .. n, r.icon)
        x = x - w - (src and 10 or 6)
        put('csKnI' .. n, x, mid - h / 2)
        if not r.suicide then
            x = x - getProperty('csKnK' .. n .. '.width') - (src and 10 or 6)
            put('csKnK' .. n, x, y + 2)
        end
        x = x - 6
        box('csKnB' .. n, x, y, right - x, H)
        setProperty('csKnB' .. n .. '.visible', not src)
        if r.own then box('csKnO' .. n, x - 2, y - 2, right - x + 4, H + 4) end
        setProperty('csKnO' .. n .. '.visible', r.own and not src)
    end
    if MADE.csFeed then setProperty('csFeed.y', 16 + #rows * tall + CS_SCREEN_ORIGIN_Y) end          -- the other messages go under them
end

local function hide(n)
    for _, part in ipairs({ 'O', 'B', 'K', 'I', 'H', 'V' }) do setProperty('csKn' .. part .. n .. '.visible', false) end
end

GM.on('createHud', function()
    for n = 1, ROWS do
        mkRect('csKnO' .. n, 0, 0, 4, 4, 'D01010')          -- the outline of your own kills: a red box behind a black one
        mkRect('csKnB' .. n, 0, 0, 4, 4, '000000')
        mkText('csKnK' .. n, '', 0, 0, 0, 17, 'FFFFFF')
        mkIcon('csKnI' .. n, 'd_skull', 0, 0, nil, SCALE)
        mkIcon('csKnH' .. n, 'd_headshot', 0, 0, nil, SCALE)
        mkText('csKnV' .. n, '', 0, 0, 0, 17, 'FFFFFF')
        hide(n)
    end
    rows = {}
end)
GM.on('resize', function() if MADE.csKnV1 then layout() end end)
GM.on('look', layout)

function deathNotice(killer, victim, wIdx, headshot)
    if not MADE.csKnV1 then return end
    local n
    if #rows == ROWS then n = table.remove(rows, 1).slot
    else
        local used = {}
        for _, r in ipairs(rows) do used[r.slot] = true end
        n = 1
        while used[n] do n = n + 1 end
    end
    hide(n)
    local suicide = not killer or killer == victim          -- (also the world and the bomb: a skull and his name)
    local r = { slot = n, untilT = clock + 6, head = headshot and not suicide, suicide = suicide, own = killer == me and not suicide }
    r.icon = not suicide and weaponIcon('d_', wIdx) or 'd_skull'
    rows[#rows + 1] = r
    setText('csKnV' .. n, victim.name)
    setTextColor('csKnV' .. n, teamColor(victim.team))
    if not suicide then
        setText('csKnK' .. n, killer.name or '?')
        setTextColor('csKnK' .. n, teamColor(killer.team))
    end
    local color = not suicide and not noTeams() and killer.team == victim.team and '0AF00A' or 'FF5000'
    tint('csKnI' .. n, color)
    tint('csKnH' .. n, color)
    setProperty('csKnB' .. n .. '.alpha', r.own and 1 or 0.4)
    layout()
end

GM.on('hudSlow', function()
    if rows[1] and rows[1].untilT < clock then
        hide(table.remove(rows, 1).slot)
        layout()
    end
    for _, h in ipairs(hosts) do                            -- "a hostage has been rescued"
        if h.state == 2 and h.noticed == false then centerMsg('A hostage has been rescued!') end
        h.noticed = h.state == 2
    end
end)
