-- (gamemode counter-strike) the announcer, hostage voices, hit, pain and death sounds. The files are baked by dev-tools/bake_sounds.py
-- from cstrike/sound; a sound that is not there is skipped, never an error.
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
    SFX.announce(pick({ 'moveout', 'letsgo', 'locknload' }))
end

-- who won: the bomb going off or being defused and the hostages being rescued come first, then the team that won
function SFX.roundEnd(winner, reason)
    local win = winner == 1 and 'ctwin' or 'terwin'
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
    if has(path) then playAt(path, h.x, h.y, 1200, 1) end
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
    if has(path) then playAt(path, target.x, target.y, 1300, 1) end
end

-- CBasePlayer::DeathSound
function SFX.death(s)
    local path = 'cstrike/player/' .. pick({ 'die1', 'die2', 'die3', 'death6' })
    if not has(path) then return end
    if s == me then playCsSound(path, 0.9) else playAt(path, s.x, s.y, 1400, 1) end
end

-- buying armor
function SFX.armor() if has('cstrike/items/kevlar') then playCsSound('cstrike/items/kevlar', 1) end end

-- ===== radio (CBasePlayer::Radio; the menus are cstrike's radio1-3, here on X, C and V because Z is the scoreboard) ==================
RADIO = {
    { title = 'Radio Commands', { 'Cover Me!', 'ct_coverme' }, { 'You Take the Point.', 'takepoint' }, { 'Hold This Position.', 'position' },
        { 'Regroup Team.', 'regroup' }, { 'Follow Me.', 'followme' }, { 'Taking Fire...Need Assistance!', 'fireassis' } },
    { title = 'Group Radio Commands', { 'Go go go!', 'com_go' }, { 'Team, fall back!', 'fallback' }, { 'Stick together, team.', 'sticktog' },
        { 'Get in position and wait for my go.', 'com_getinpos' }, { 'Storm the Front!', 'stormfront' }, { 'Report in, team.', 'com_reportin' } },
    { title = 'Radio Responses/Reports', { 'Affirmative.', 'ct_affirm' }, { 'Enemy spotted.', 'ct_enemys' }, { 'Need backup.', 'ct_backup' },
        { 'Sector clear.', 'clear' }, { "I'm in position.", 'ct_inpos' }, { 'Reporting in.', 'ct_reportingin' },
        { "Get out of there, it's gonna blow!", 'blow' }, { 'Negative.', 'negative' }, { 'Enemy down.', 'enemydown' } },
}

function SFX.radio(s, page, n)                               -- player s says line n of a page; only his team hears it
    local line = RADIO[page] and RADIO[page][n]
    if not line or not s or not me or s.team ~= me.team then return end
    SFX.announce(line[2])
    say(s.name .. ' (RADIO): ' .. line[1], 190)
end
