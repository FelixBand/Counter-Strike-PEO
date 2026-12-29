-- the scoreboard
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
-- Hold Z. Each team is two texts (names, and the numbers in columns), made the first time it opens and only filled while it is open.
-- cl_scoreboard 1: the teams next to each other, as in Source; 0: above each other, as in 1.6.
cvar('cl_scoreboard', 1, { own = true, help = 'the score table (hold Z): 0 = as in 1.6, 1 = as in Source' })
local GOLD = 'FFB000'
local COLORS = { [0] = { [0] = 'FF4040', 'F05A5A' }, { [0] = '99CCFF', '96C8FF' } }                  -- [team][style]
local COLUMNS = '%-7s%6s%7s%8s'
local PARTS = { 'BG', 'Me', 'Fill0', 'Fill1', 'Title', 'Map', 'Names', 'Wait' }
for t = 0, 1 do for _, p in ipairs({ 'Head', 'Col', 'Names', 'Stats' }) do PARTS[#PARTS + 1] = p .. t end end
local pings, pingAt, nextFill, open = {}, 0, 0, false

local function show(on)
    for _, p in ipairs(PARTS) do setProperty('csSb' .. p .. '.visible', on) end
end
local function make()
    mkRect('csSbBG', 0, 0, 4, 4, '000000', 0.75)
    for t = 0, 1 do mkRect('csSbFill' .. t, 0, 0, 4, 4, 'FFFFFF') end
    mkRect('csSbMe', 0, 0, 4, 4, 'FFFFFF', 0.18)
    mkText('csSbTitle', '', 0, 0, 0, 20, GOLD)
    mkText('csSbMap', '', 0, 0, 0, 14, GOLD)
    mkText('csSbNames', '', 0, 0, 0, 14, GOLD)
    mkText('csSbWait', '', 0, 0, 0, 14, 'D0D0D0')
    for t = 0, 1 do
        for _, p in ipairs({ 'Head', 'Col', 'Names', 'Stats' }) do mkText('csSb' .. p .. t, '', 0, 0, 0, 16, 'FFFFFF') end
    end
end
local function put(tag, x, y)
    setProperty(tag .. '.x', x + CS_SCREEN_ORIGIN_X)
    setProperty(tag .. '.y', y + CS_SCREEN_ORIGIN_Y)
end
local function box(tag, x, y, w, h)
    put(tag, x, y)
    setGraphicSize(tag, max(1, floor(w)), max(1, floor(h)))
    updateHitbox(tag)
end
local styled = {}                                           -- (the size and colour each text has: setting them again draws it again)
local function text(tag, size, hex, str)
    if styled[tag] ~= size .. hex then
        styled[tag] = size .. hex
        setTextSize(tag, size)
        setTextColor(tag, hex)
    end
    setText(tag, str)
end
local function cut(name, room)                              -- the first characters that fit (a name may be UTF-8)
    if utf8Length(name) <= room then return name end
    local out = ''
    for ch in string.gmatch(name, '[%z\1-\127\194-\244][\128-\191]*') do
        room = room - 1
        if room < 1 then break end
        out = out .. ch
    end
    return out .. '.'
end

-- what a player of my team, or a spectator, may know about somebody
local function mark(s)
    if not s.alive then return 'DEAD' end
    if flagOn(s, FLAG.vip) then return 'VIP' end
    local side = me.team
    if side == 0 and bomb.carrier == s.sid then return 'BOMB' end
    if side == 1 and s.kit and s.team == 1 then return 'DEFUSE' end
    return ''
end
local function latency(s)
    if s.isBot then return 'BOT' end
    return online and pings[s.sid] and tostring(pings[s.sid]) or ''
end

local function fill()
    if online and clock >= pingAt and type(_G.arenaPings) == 'function' then
        pingAt = clock + 1
        local ok, list = pcall(arenaPings)
        if ok and type(list) == 'string' then for sid, ms in string.gmatch(list, '([^=;]+)=(%-?%d+)') do pings[sid] = ms end end
    end
    local waiting = ''
    if online and game.phase == PH_WAIT and not RP.replay and type(_G.arenaWaitingPlayers) == 'function' then
        local ok, rows = pcall(arenaWaitingPlayers)
        if ok and type(rows) == 'string' then waiting = rows end
    end

    local W, H, source = CS_SCREEN_W, CS_SCREEN_H, CV.cl_scoreboard == 1
    local ffa = noTeams()                                   -- no teams (the sandbox): one table with everybody
    local teams = { [0] = {}, {} }
    for _, s in ipairs(order) do table.insert(teams[not ffa and s.team == 1 and 1 or 0], s) end
    for t = 0, 1 do table.sort(teams[t], function(a, b) if a.kills ~= b.kills then return a.kills > b.kills end return a.deaths < b.deaths end) end
    local scores = { [0] = game.scoreT, game.scoreCT }
    local rows = source and max(#teams[0], #teams[1]) or #teams[0] + #teams[1] + 5

    -- between the radar and the death notices, or (Source, wider) under them; the end of a match writes its result under the table
    local top, bottom = source and 190 or TOUCH and 76 or 56, H - 145
    local size = max(10, min(source and 16 or 18, floor((bottom - top - 100) / max(1, rows) / 1.25)))
    local w = min(source and 1000 or 640, W - 40)
    local x, y = (W - w) / 2, top + 10
    text('csSbTitle', 20, GOLD, GM.cur.title .. '   ' .. tostring(_G.songPath or ''))
    text('csSbMap', 14, GOLD, game.mode == 'sandbox' and '' or 'Round ' .. max(1, game.round) .. (CFG.maxRounds > 0 and ' of ' .. CFG.maxRounds or ''))
    put('csSbTitle', x + 14, y)
    put('csSbMap', x + w - 14 - getProperty('csSbMap.width'), y + 6)
    y = y + 36

    local first = not source and scores[0] > scores[1] and 0 or 1                -- 1.6 puts the better team on top
    local meShown = false
    local low = y
    for n = 0, ffa and 0 or 1 do
        local t = ffa and 0 or n == 0 and first or 1 - first
        local list, color = teams[t], ffa and GOLD or COLORS[t][source and 1 or 0]
        local bx, bw = x + 14, w - 28
        if source and not ffa then
            bw = (w - 52) / 2
            bx = x + 14 + n * (bw + 24)
        end
        local names, stats, living, sum, count = {}, {}, 0, 0, 0
        for i, s in ipairs(list) do
            stats[i] = string.format(COLUMNS, mark(s), floor(s.kills), floor(s.deaths), latency(s))
            if s.alive then living = living + 1 end
            local ms = tonumber(latency(s))
            if ms then sum, count = sum + ms, count + 1 end
        end
        local head, col, tagN, tagS = 'csSbHead' .. t, 'csSbCol' .. t, 'csSbNames' .. t, 'csSbStats' .. t
        local average = count > 0 and tostring(floor(sum / count)) or ''
        local label = ffa and 'Players' or t == 1 and 'Counter-Terrorists' or 'Terrorists'
        if source then
            text(head, 20, color, ffa and label or string.format('%s  %d', label, scores[t]))
            text(col, size, 'D8DCDF', string.format(COLUMNS, living .. '/' .. #list, 'Score', 'Deaths', 'Ping'))
        else
            text(head, size, color, string.format('%s   -   %d %s', label, #list, #list == 1 and 'player' or 'players'))
            text(col, size, color, string.format(COLUMNS, '', game.mode == 'sandbox' and '' or scores[t], '', average))
        end
        local cw = getProperty(col .. '.width')
        local letter = max(1, cw / 28)
        local room = max(4, floor((bw - cw) / letter) - 1)
        for i, s in ipairs(list) do names[i] = cut(s.name, room) end
        local numbers = bx + bw - cw
        if source then
            box('csSbFill' .. t, bx - 4, y, bw + 8, 30)
            setProperty('csSbFill' .. t .. '.alpha', 0.12)
            put(head, bx, y + 3)
            put(col, numbers, y + 34)
            y = y + 34 + size * 1.25 + 4
        else
            if n == 0 then                                   -- the names of the columns, above both teams
                text('csSbNames', size, GOLD, string.format(COLUMNS, '', 'Score', 'Deaths', 'Latency'))
                put('csSbNames', numbers, y - 4)
                y = y + size + 4
            end
            put(head, bx, y)
            put(col, numbers, y)
            y = y + size * 1.25 + 4
            box('csSbFill' .. t, bx, y, bw, 2)
            setProperty('csSbFill' .. t .. '.alpha', 0.8)
            y = y + 5
        end
        tint('csSbFill' .. t, color)
        text(tagN, size, color, table.concat(names, '\n'))
        text(tagS, size, color, table.concat(stats, '\n'))
        put(tagN, bx, y)
        put(tagS, numbers, y)
        local tall = #list > 0 and getProperty(tagN .. '.height') or 0
        for i, s in ipairs(list) do
            if s == me then
                meShown = true
                local row = (tall - 4) / #list
                box('csSbMe', bx - 4, y + 2 + (i - 1) * row, bw + 8, row)
            end
        end
        if source then
            low = max(low, y + tall)
            y = top + 46
        else
            y = y + tall + 12
            low = y
        end
    end
    setProperty('csSbMe.visible', meShown)
    if ffa then for _, p in ipairs({ 'Head', 'Col', 'Names', 'Stats' }) do setProperty('csSb' .. p .. '1.visible', false) end end
    setProperty('csSbFill1.visible', not ffa)
    setProperty('csSbNames.visible', not source)
    setText('csSbWait', waiting)
    put('csSbWait', x + 14, low + 4)
    if waiting ~= '' then low = low + 4 + getProperty('csSbWait.height') end
    box('csSbBG', x, top, w, low - top + 10)
end

GM.on('hud', function()
    local want = down('Z') or game.phase == PH_MATCH
    if want ~= open then
        open, nextFill = want, 0
        if want and not MADE.csSbBG then make() end
        show(want)
    end
    if want and clock >= nextFill then
        nextFill = clock + 0.5
        fill()
    end
end)
GM.on('shutdown', function() if open then show(false) end end)
