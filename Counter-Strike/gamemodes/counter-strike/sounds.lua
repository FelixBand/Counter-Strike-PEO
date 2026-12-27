-- (gamemode counter-strike) the announcer, hostage voices, hit, pain and death sounds. A sound that
-- is not there is skipped, never an error.
local floor = math.floor

SFX = {}
local later, exists = {}, {}

local function has(path)                                    -- the file exists (asked once)
    if exists[path] == nil then exists[path] = type(_G.checkFileExists) ~= 'function' or checkFileExists('sounds/' .. path .. '.ogg') end
    return exists[path]
end
local function pick(list) return list[getRandomInt(1, #list)] end

function SFX.later(seconds, fn) later[#later + 1] = { clock + seconds, fn } end
function SFX.tick()                                          -- every frame: what was set for later
    if #later == 0 then return end
    for i = #later, 1, -1 do
        local l = later[i]
        if clock >= l[1] then table.remove(later, i) l[2]() end
    end
end
function SFX.clear() later = {} end                          -- a new round: the last one's announcements are forgotten

-- the announcer: the same for everybody, not placed in the map (radio/*.wav)
function SFX.announce(name, volume)
    local path = 'cstrike/radio/' .. name
    if has(path) then playCsSound(path, volume or 1) end
end

-- the whistle at the end of the freeze time: one of the three, like the game ("Alright, let's move out", "Let's go", "Lock and load")
function SFX.roundStart()
    local ct = me and me.team == 1
    if game.mode == 'vip' then SFX.announce(ct and 'vip' or 'locknload')
    elseif game.mode == 'escape' then SFX.announce(ct and 'elim' or 'getout')
    else SFX.announce(pick({ 'moveout', 'letsgo', 'locknload', 'go' })) end
end

-- who won: the bomb going off or being defused and the hostages being rescued come first, then the team that won
function SFX.roundEnd(winner, reason)
    local win = winner == 1 and 'ctwin' or winner == 0 and 'terwin' or 'rounddraw'
    local delay = 0.4
    if reason == 'The bomb detonated' then delay = 1.6
    elseif reason == 'Bomb has been defused' then delay = 2.1                  -- bombdef itself plays at the defusing
    elseif reason == 'All hostages have been rescued' then
        SFX.later(0.2, function() SFX.announce('rescued') end)
        delay = 2.6
    end
    SFX.later(delay, function() SFX.announce(win) end)
end

function SFX.bombPlanted() SFX.later(0.7, function() SFX.announce('bombpl') end) end
function SFX.bombDefused() SFX.later(0.4, function() SFX.announce('bombdef') end) end

-- a hostage starts or stops following somebody ("hostage/hos1-5": "I'm with you", "Let's go")
function SFX.hostage(h)
    local path = 'cstrike/hostage/hos' .. getRandomInt(1, 5)
    if has(path) then playAt(path, h.x, h.y, 1250, 1, nil, h.jumpZ) end
end

-- a bullet hit a player (heard by everybody who sees the shot). CBasePlayer::Pain: a helmet, a head, a vest, or just flesh
function SFX.hit(target, zone, x, y)
    local path
    if zone == 'head' then
        path = target.helmet and 'player/bhit_helmet-1' or 'player/headshot' .. getRandomInt(1, 3)
    elseif (target.armor or 0) > 0 and zone ~= 'legs' then
        path = 'player/bhit_kevlar-1'
    else
        path = 'player/bhit_flesh-' .. getRandomInt(1, 3)
    end
    path = 'cstrike/' .. path
    if has(path) then playAt(path, target.x, target.y, 1250, 1, nil, target.jumpZ) end
end

-- CBasePlayer::DeathSound
function SFX.death(s)
    local path = 'cstrike/player/' .. pick({ 'die1', 'die2', 'die3', 'death6' })
    if not has(path) then return end
    if s == me then playCsSound(path, 0.9) else playAt(path, s.x, s.y, 1250, 1, nil, s.jumpZ) end
end

-- buying armor
function SFX.armor() if has('cstrike/items/kevlar') then playCsSound('cstrike/items/kevlar', 1) end end

-- ===== radio (CBasePlayer::Radio; the menus are cstrike's radio1-3, here on X, C and V because Z is the scoreboard) ==================
RADIO = {
    { title = 'Radio Commands', { 'Cover_me', 'ct_coverme' }, { 'You_take_the_point', 'takepoint' }, { 'Hold_this_position', 'position' },
        { 'Regroup_team', 'regroup' }, { 'Follow_me', 'followme' }, { 'Taking_fire', 'fireassis' } },
    { title = 'Group Radio Commands', { 'Go_go_go', 'com_go' }, { 'Team_fall_back', 'fallback' }, { 'Stick_together_team', 'sticktog' },
        { 'Get_in_position_and_wait', 'com_getinpos' }, { 'Storm_the_front', 'stormfront' }, { 'Report_in_team', 'com_reportin' } },
    { title = 'Radio Responses/Reports', { 'Affirmative', 'ct_affirm' }, { 'Enemy_spotted', 'ct_enemys' }, { 'Need_backup', 'ct_backup' },
        { 'Sector_clear', 'clear' }, { 'In_position', 'ct_inpos' }, { 'Reporting_in', 'ct_reportingin' },
        { 'Get_out_of_there', 'blow' }, { 'Negative', 'negative' }, { 'Enemy_down', 'enemydown' } },
}

for _, page in ipairs(RADIO) do                              -- what is said, in the words of the game
    for _, line in ipairs(page) do line[1] = OG.title(line[1], (string.gsub(line[1], '_', ' '))) end
end

function SFX.radio(s, page, n)                               -- player s says line n of a page; only his team hears it
    if ORD then ORD.hear(s, page, n) end                     -- the bots of his team listen too
    local line = RADIO[page] and RADIO[page][n]
    if not line or not s or not me or s.team ~= me.team then return end
    SFX.announce(line[2])
    say(s.name .. ' (RADIO): ' .. line[1], 190)
end
