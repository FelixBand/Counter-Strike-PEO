-- (gamemode counter-strike) the bots' radio chatter, ported from ReGameDLL_CS (cs_bot_chatter.cpp): BotStatement / BotChatterInterface.
-- A bot does not just play a sound when something happens: it queues a "statement" (a few phrases and some contexts), the statements of the
-- whole team are spoken one at a time (the earliest first), a statement that waited too long is dropped, one that says what a teammate
-- already said is dropped, and a bot that dies cuts itself off with a "Pain" line. The lines are those of
-- BotChatter.db; the voice of a bot is the pitch of its BotProfile.db profile. The host decides what the bots say and tells
-- the teammates with a 'V' message (bot, line, pitch): bot lines are heard by the own team only, not placed in the map.
-- Left out: the radio verbosity "radio", the memes that change what a bot does (help me, follow me, ...) and the sniper / commander lines.
local floor, min, max, sqrt, cos, sin, abs = math.floor, math.min, math.max, math.sqrt, math.cos, math.sin, math.abs

CH = { verbosity = 'normal' }                     -- normal / minimal / off  (/bot_chatter)
local FILES, P, ready = nil, {}, nil
local teams = { [0] = {}, [1] = {} }              -- per team: silence (time of the last line), placeTimes, plan / encourage timers
local liveStart, roundOver = 0, false
local COUNT_MANY = 4
local heard = {}                                  -- sound files known to exist

local function rnd(a, b) return a + (b - a) * getRandomFloat(0, 1) end
local function chance(p) return getRandomFloat(0, 1) < p end
local function d2(ax, ay, bx, by) return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

-- ---------- the phrases --------------------------------------------------------------------------------------------------------
local function hasFile(path)
    if heard[path] == nil then heard[path] = type(_G.checkFileExists) ~= 'function' or checkFileExists('sounds/' .. path .. '.ogg') end
    return heard[path]
end

-- BotPhraseManager::Initialize: the "Place" and "Chatter" blocks of BotChatter.db, with their Place / Count / Important lines and the names of their
-- .wav files. sp: { name, place, count } (place: nil any, false undefined, or a name; count: nil any, or 1-4 where 4 is "many")
local function init()
    if ready ~= nil then return ready end
    ready = false
    local text = OG.read('BotChatter.db')
    if not text then debugPrint('bots: no BotChatter.db in cstrike, they say nothing') return false end
    local seen, p, place, count = {}, nil, nil, nil
    FILES = {}
    for line in string.gmatch(text, '[^\r\n]+') do
        local word, value = string.match(string.gsub(line, '//.*', ''), '^%s*(%S+)%s*(%S*)')
        local low = string.lower(word or '')
        if not p then
            if low == 'place' or low == 'chatter' then
                p, place, count = { name = value, place = low == 'place', sp = {}, idx = 1, placeCrit = nil, countCrit = 65535 }, nil, nil
                P[value] = p
            end
        elseif low == 'end' then p = nil
        elseif low == 'important' then p.important = true
        elseif low == 'place' then
            place = value
            if string.lower(value) == 'any' then place = nil elseif string.lower(value) == 'undefined' then place = false end
        elseif low == 'count' then count = string.lower(value) == 'many' and COUNT_MANY or tonumber(value)
        elseif word and low ~= 'radio' then
            local name = string.gsub(string.gsub(low, '^.*[/\\]', ''), '%.wav$', '')
            if not seen[name] then seen[name], FILES[#FILES + 1] = true, name end
            if hasFile('cstrike/radio/bot/' .. name) then p.sp[#p.sp + 1] = { name, place, count } end
        end
    end
    table.sort(FILES)                                       -- (a line goes over the net as its number in this list)
    for i, name in ipairs(FILES) do FILES[name] = i end
    ready = P.Pain ~= nil and P.AgreeWithPlan ~= nil
    return ready
end

local lengths = {}
local function length(name)                                 -- how long a line takes (s); 1 when that cannot be told, as in the game
    if not lengths[name] then
        local ok, got = pcall(RAW.seconds, 'cstrike/radio/bot/' .. name)
        lengths[name] = ok and got or 1
    end
    return lengths[name]
end

local function shuffle(l)
    for i = #l, 2, -1 do
        local j = getRandomInt(1, i)
        l[i], l[j] = l[j], l[i]
    end
end

-- BotPhrase::GetSpeakable: the next line that fits the place and the number of enemies asked for
local function speakable(p)
    local n = #p.sp
    if n == 0 then return nil end
    local cc = min(p.countCrit, COUNT_MANY)
    for _ = 1, n do
        local s = p.sp[p.idx]
        p.idx = p.idx % n + 1
        if (p.placeCrit == nil or s[2] == nil or s[2] == p.placeCrit) and (s[3] == nil or s[3] == cc) then
            return FILES[s[1]], length(s[1])
        end
    end
    return nil
end

-- ---------- the team ---------------------------------------------------------------------------------------------------------------
local function silence(team) return clock - (teams[team].silence or -1e9) end
local function friendsRemaining(b)
    local n = 0
    for _, s in ipairs(order) do if s.alive and s.team == b.team and s ~= b then n = n + 1 end end
    return n
end
local function enemiesRemaining(b)
    local n = 0
    for _, s in ipairs(order) do if s.alive and s.team ~= b.team then n = n + 1 end end
    return n
end
local function placeOf(x, y, z)
    if BSP and BSP.placeAt then return BSP.placeAt(x, y, z) end
end

-- ---------- hearing ----------------------------------------------------------------------------------------------------------------

-- a line of a bot of `team`: everybody on that team hears it, at the pitch of the speaker, whatever the distance (CBasePlayer::Radio)
local talking = {}                                  -- sid -> { untilT, team }: the "who is talking" box
function CH.hear(team, fileIdx, pitch, sid)
    if not me or me.team ~= team or not FILES then return end
    local f = FILES[fileIdx]
    if not f then return end
    local path = 'cstrike/radio/bot/' .. f
    if not hasFile(path) then return end
    if sid then talking[sid] = { untilT = clock + length(f) / ((pitch or 100) / 100) + 0.15, team = team, t = clock } end
    playFlat(path, 1, (pitch or 100) / 100)
end

local function emit(b, fileIdx)
    local pitch = b.ch and b.ch.pitch or 100
    teams[b.team].silence = clock
    CH.hear(b.team, fileIdx, pitch, b.sid)
    if sends and sends() then net(string.format('V|%s|%d|%d', b.sid, fileIdx, pitch)) end
end

-- ---------- BotStatement ------------------------------------------------------------------------------------------------------------
local function newStatement(b, typ, lifetime)
    return { b = b, typ = typ, ts = clock, start = clock, expire = clock + lifetime, speakTs = 0, speaking = false, nextTime = 0,
        index = -1, items = {}, conds = {}, place = nil, subject = nil, meme = nil }
end
local function addPhrase(st, name) local p = P[name] if p and #st.items < 4 then st.items[#st.items + 1] = { p = p } end end
local function addCtx(st, c) if #st.items < 4 then st.items[#st.items + 1] = { c = c } end end
local function addCond(st, c) if #st.conds < 4 then st.conds[#st.conds + 1] = c end end
local function sayWhere(st, place)                       -- SayWhere: a place that has a phrase
    if place and P[place] and P[place].place then
        st.place = place
        addPhrase(st, place)
    end
end
local function firstPlace(st)                            -- GetPlace
    if st.place then return st.place end
    for _, it in ipairs(st.items) do if it.p and it.p.place then return it.p.name end end
end

local function isImportant(st)
    for _, it in ipairs(st.items) do
        if it.c == 'enemies' then return true end
        if it.p and it.p.important then return true end
    end
    return false
end

local function isValid(st)
    for _, c in ipairs(st.conds) do
        if c == 'combat' and not st.b.ch.attacking then return false end
        if c == 'remaining' and enemiesRemaining(st.b) <= 0 then return false end
    end
    return true
end

local function isObsolete(st)
    if roundOver and st.typ ~= 'emote' then return true end
    return clock > st.expire
end

-- BotStatement::IsRedundant: "say" repeats what this one already says
local function isRedundant(st, say)
    local t = say.typ
    if t == 'plan' or t == 'help' or t == 'critical' or t == 'ack' then return false end
    if st.typ ~= t then return false end
    if not st.place and not st.subject and not say.place and not say.subject then return true end   -- (both have no place and no subject)
    local a, c = firstPlace(st), firstPlace(say)
    if a and c and a == c then return true end
    if st.subject and say.subject and st.subject == say.subject then return true end
    return false
end

-- BotStatement::Convert: two bots announce the same plan: the second one agrees instead
local function convert(st, friend)
    if st.typ ~= 'plan' or friend.typ ~= 'plan' then return end
    local mine, theirs = st.items[1], friend.items[1]
    if not (mine and theirs and mine.p and theirs.p) or mine.p.name == 'AgreeWithPlan' then return end
    if mine.p ~= theirs.p then return end
    if firstPlace(st) == firstPlace(friend) then
        st.items[1] = { p = P.AgreeWithPlan }
        st.start = clock + rnd(0.5, 1)
    else
        st.start = clock + rnd(3, 4)
    end
end

local memes
-- BotStatement::Update: false when the statement is finished
local function stUpdate(st)
    local b = st.b
    local c = b.ch
    if friendsRemaining(b) == 0 and st.typ ~= 'emote' then return false end
    if not st.speaking then st.speaking, st.speakTs = true, clock end
    local cur = st.items[st.index + 1]
    if st.index >= 0 and cur and cur.c == 'accumulate' then
        if c.nearbyEnemy > 3 or clock - st.speakTs > 2 then st.nextTime = 0 end
    end
    if clock <= st.nextTime then return true end
    st.index = st.index + 1
    if st.index >= #st.items then
        if st.meme then memes(st) end
        return false
    end
    local it = st.items[st.index + 1]
    local phrase
    if it.c then
        local e, f = c.nearbyEnemy, c.nearbyFriend
        if it.c == 'enemies' then
            if e - 1 > f then phrase = P.Help
            elseif e > 1 then phrase = P.EnemySpotted phrase.countCrit = e end
        elseif it.c == 'remaining' then
            local n = enemiesRemaining(b)
            phrase = P[({ [0] = 'NoEnemiesLeft', 'OneEnemyLeft', 'TwoEnemiesLeft', 'ThreeEnemiesLeft' })[n] or '']
        elseif it.c == 'short' then st.nextTime = clock + rnd(0.1, 0.5) return true
        elseif it.c == 'long' then st.nextTime = clock + rnd(1, 2) return true
        elseif it.c == 'accumulate' then st.nextTime = 99999999.9 return true end
    else
        phrase = it.p
    end
    if not phrase then st.nextTime = 0 return true end
    phrase.placeCrit = st.place or false                    -- no place: UNDEFINED
    local idx, dur = speakable(phrase)
    local sayIt = true
    if phrase.place then                                   -- the same place is not named twice within 20 s
        local pt = teams[b.team].placeTimes
        if clock - (pt[phrase.name] or -1e9) < 20 then sayIt = false else pt[phrase.name] = clock end
    end
    if not idx then st.nextTime = 0 return true end
    if sayIt then emit(b, idx) else dur = 0 end
    st.nextTime = clock + dur + 0.1
    return true
end

-- ---------- BotChatterInterface -----------------------------------------------------------------------------------------------------
local function chat(b)
    local c = b.ch
    if not c then
        c = { list = {}, watch = {}, nearbyEnemy = 0, nearbyFriend = 0, pitch = 100, attacking = false, nextSense = 0,
            gs = {}, timers = {} }
        b.ch = c
    end
    return c
end

local function verbosityOk(st)
    if CH.verbosity == 'off' then return false end
    if CH.verbosity == 'minimal' and not isImportant(st) then return false end
    return true
end

local function addStatement(st, mustAdd)
    local b = st.b
    local c = chat(b)
    if not verbosityOk(st) then return end
    if not b.alive and not mustAdd then return end
    if #st.items == 0 then return end
    for _, o in ipairs(c.list) do if isRedundant(o, st) then return end end
    local at = #c.list
    while at > 0 and c.list[at].start > st.start do at = at - 1 end         -- sorted by start time
    table.insert(c.list, at + 1, st)
end

local function say(b, name, lifetime, delay)               -- Say: one phrase
    local st = newStatement(b, 'intention', lifetime or 3)
    addPhrase(st, name)
    if delay and delay > 0 then st.start = clock + delay end
    addStatement(st)
end

local function interval(c, key, secs)                       -- a timer that lets something through once per `secs`
    local t = c.timers
    if clock - (t[key] or -1e9) < secs then return false end
    t[key] = clock
    return true
end

local function teamInterval(team, key, secs)
    local t = teams[team]
    if clock - (t[key] or -1e9) < secs then return false end
    t[key] = clock
    return true
end

local function outnumbered(b)
    local c = b.ch
    return c.nearbyEnemy - 1 > c.nearbyFriend
end

-- the Say functions
function CH.enemySpotted(b)
    local st = newStatement(b, 'visible', 10)
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    addCtx(st, 'accumulate')
    addCtx(st, 'enemies')
    addCond(st, 'combat')
    addStatement(st)
end

function CH.needBackup(b)
    local c = chat(b)
    if not interval(c, 'needBackup', 10) then return false end
    if friendsRemaining(b) == 0 then CH.scared(b) return true end
    local st = newStatement(b, 'help', 10)
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    addPhrase(st, 'Help')
    addStatement(st)
    return true
end

function CH.pinnedDown(b)
    local c = chat(b)
    if not interval(c, 'needBackup', 10) then return end
    local st = newStatement(b, 'help', 10)
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    addPhrase(st, 'PinnedDown')
    addCond(st, 'combat')
    addStatement(st)
end

function CH.scared(b)
    local c = chat(b)
    if not interval(c, 'scared', 10) then return end
    local st = newStatement(b, 'emote', 1)
    addPhrase(st, 'ScaredEmote')
    addCond(st, 'combat')
    addStatement(st)
end

function CH.heardNoise(b)
    if roundOver then return end
    local c = chat(b)
    if not interval(c, 'heardNoise', 20) then return end
    if not chance(0.33) then return end
    local st = newStatement(b, 'information', 5)
    addPhrase(st, 'HeardNoise')
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    addStatement(st)
end

function CH.lostEnemy(b) say(b, 'LostEnemy', 3) end

function CH.killedMyEnemy(b, victim)
    if b.ch.nearbyEnemy <= 1 then return end
    local st = newStatement(b, 'action', 3)
    st.subject = victim
    addPhrase(st, 'KilledMyEnemy')
    addStatement(st)
end

function CH.enemiesRemaining(b)
    if b.ch.nearbyEnemy > 1 then return end
    local st = newStatement(b, 'remaining', 5)
    addCtx(st, 'remaining')
    addCond(st, 'remaining')
    st.start = clock + rnd(2, 4)
    addStatement(st)
end

function CH.affirmative(b) local st = newStatement(b, 'ack', 3) addPhrase(st, 'Affirmative') addStatement(st) end

function CH.negative(b) local st = newStatement(b, 'ack', 3) addPhrase(st, 'Negative') addStatement(st) end

function CH.goingToPlant(b)
    if roundOver then return end
    local c = chat(b)
    if not interval(c, 'plan', 10) then return end
    local st = newStatement(b, 'critical', 10)
    addPhrase(st, 'GoingToPlantBomb')
    addStatement(st)
end

function CH.plantingBomb(b)
    local st = newStatement(b, 'critical', 10)
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    addPhrase(st, 'PlantingBomb')
    addStatement(st)
end

function CH.defusing(b) say(b, 'DefusingBomb', 3) end

local function information(b, phrase, life, place, subject)
    local st = newStatement(b, 'information', life)
    if place then sayWhere(st, place) end
    addPhrase(st, phrase)
    st.subject = subject
    return st
end

-- the game state of the bot: what it knows about the bomb ("moving" with a bomber, "loose", or nothing)
local function updateBomber(b, x, y) local g = b.ch.gs g.state, g.x, g.y = 'moving', x, y end
local function updateLoose(b, x, y) local g = b.ch.gs g.state, g.x, g.y = 'loose', x, y end

function CH.spottedBomber(b, bomber)
    local g = chat(b).gs
    if g.state == 'moving' and g.x and d2(g.x, g.y, bomber.x, bomber.y) < 1000 then return end
    updateBomber(b, bomber.x, bomber.y)
    local st = information(b, 'SpottedBomber', 10, placeOf(bomber.x, bomber.y, bomber.jumpZ), bomber.sid)
    st.meme = { kind = 'bombstatus', state = 'moving', x = bomber.x, y = bomber.y }
    addStatement(st)
end

function CH.spottedLooseBomb(b, x, y, z)
    if roundOver then return end
    local c = chat(b)
    if c.gs.state == 'loose' then return end
    updateLoose(b, x, y)
    if not interval(c, 'looseBomb', 10) then return end
    local st = information(b, 'SpottedLooseBomb', 10, placeOf(x, y, z))
    st.meme = { kind = 'bombstatus', state = 'loose', x = x, y = y }
    addStatement(st)
end

function CH.theyPickedUpTheBomb(b, x, y)
    local c = chat(b)
    if c.gs.state ~= 'loose' then return end
    updateBomber(b, x, y)
    addStatement(information(b, 'TheyPickedUpTheBomb', 10))
end

function CH.requestBombLocation(b)
    local c = chat(b)
    if c.timers.whereBomb then return end
    c.timers.whereBomb = true
    local st = newStatement(b, 'request', 10)
    addPhrase(st, 'WhereIsTheBomb')
    st.meme = { kind = 'wherebomb' }
    addStatement(st)
end

function CH.foundPlantedBomb(b)
    local st = newStatement(b, 'information', 3)
    addPhrase(st, 'PlantedBombPlace')
    st.place = placeOf(bomb.x, bomb.y, bomb.z)
    addStatement(st)
end

function CH.barelyDefused(b) say(b, 'BarelyDefused', 3) end

function CH.reportIn(b)
    local st = newStatement(b, 'request', 10)
    addPhrase(st, 'RequestReport')
    st.meme = { kind = 'reportin' }
    addStatement(st)
end

-- ReportingIn: where we are and what we do
function CH.reportingIn(b)
    local c = chat(b)
    local st = newStatement(b, 'report', 10)
    sayWhere(st, placeOf(b.x, b.y, b.jumpZ))
    local t = b.ai and b.ai.task
    local k = t and t.kind
    if k == 'plant' then addPhrase(st, 'GoingToPlantBomb')
    elseif k == 'defuse' then addPhrase(st, 'DefusingBomb')
    elseif k == 'lead' then addPhrase(st, 'EscortingHostages')
    elseif b.chRole == 'guard' and b.team == 0 then addPhrase(st, 'GuardingHostages')
    elseif b.chRole == 'zone' and b.team == 0 then addPhrase(st, 'GuardingHostageEscapeZone') end
    if c.attacking then
        addPhrase(st, outnumbered(b) and 'Help' or 'InCombat')
    else
        st.start = clock + 2
        if c.timers.killedAt and clock - c.timers.killedAt < 10 then addPhrase(st, 'EnemyDown')
        elseif c.lastSawEnemy and clock - c.lastSawEnemy < 30 then addPhrase(st, 'EnemySpotted')
        else addPhrase(st, 'Clear') end
    end
    addStatement(st)
end

function CH.killedFriend(b)
    local st = newStatement(b, 'killedFriend', 2)
    addPhrase(st, 'KilledFriend')
    st.start = clock + rnd(0.5, 1)
    addStatement(st)
end

function CH.friendlyFire(b)
    local st = newStatement(b, 'friendlyFire', 1)
    addPhrase(st, 'FriendlyFire')
    st.start = clock + rnd(0.3, 0.5)
    addStatement(st)
end

function CH.celebrateWin(b)
    local st = newStatement(b, 'emote', 15)
    st.start = clock + rnd(2, 5)
    local elapsed = clock - liveStart
    local noFriends = friendsRemaining(b) == 0
    if noFriends then
        if elapsed < 45 then addPhrase(st, 'WonRoundQuickly')
        elseif chance(0.333) then addPhrase(st, 'LastManStanding') end
    else
        if elapsed < 45 then if chance(0.333) then addPhrase(st, 'WonRoundQuickly') end
        elseif chance(0.1) then addPhrase(st, 'WonRound') end
    end
    addStatement(st, true)
end

local function announcePlan(b, phrase, place)
    if roundOver then return end
    local st = newStatement(b, 'plan', 10)
    sayWhere(st, place)
    addPhrase(st, phrase)
    st.start = liveStart + rnd(2, 3)
    addStatement(st)
end

function CH.guardingHostages(b, isPlan)
    if roundOver then return end
    if not interval(chat(b), 'planInterval', 20) then return end
    if isPlan then announcePlan(b, 'GoingToGuardHostages', placeOf(b.x, b.y, b.jumpZ)) else say(b, 'GuardingHostages') end
end

function CH.guardingEscapeZone(b, isPlan)
    if roundOver then return end
    if not interval(chat(b), 'planInterval', 20) then return end
    if isPlan then announcePlan(b, 'GoingToGuardHostageEscapeZone', placeOf(b.x, b.y, b.jumpZ)) else say(b, 'GuardingHostageEscapeZone') end
end

function CH.escortingHostages(b)
    if not interval(chat(b), 'escort', 10) then return end
    local st = newStatement(b, 'plan', 5)
    addPhrase(st, 'EscortingHostages')
    addStatement(st)
end

function CH.hostagesBeingTaken(b)
    if roundOver then return end
    local st = newStatement(b, 'information', 3)
    addPhrase(st, 'HostagesBeingTaken')
    addStatement(st)
end

function CH.hostagesTaken(b)
    local st = newStatement(b, 'information', 3)
    addPhrase(st, 'HostagesTaken')
    addStatement(st)
end

-- ---------- memes: what a statement tells the teammates when it is finished ---------------------------------------------------------
memes = function(st)
    local m, from = st.meme, st.b
    for _, r in ipairs(order) do
        if r ~= from and r.isBot and r.alive and r.team == from.team then
            local rc = chat(r)
            if m.kind == 'reportin' then CH.reportingIn(r)
            elseif m.kind == 'wherebomb' then if rc.gs.plantedKnown then CH.foundPlantedBomb(r) end
            elseif m.kind == 'bombstatus' then
                if m.state == 'moving' then updateBomber(r, m.x, m.y) else updateLoose(r, m.x, m.y) end
            end
        end
    end
end

-- ---------- the interface's own update --------------------------------------------------------------------------------------------------
local function reset(b)                                      -- BotChatterInterface::Reset: everything but the round end
    local c = chat(b)
    local keep = {}
    for _, st in ipairs(c.list) do if st.typ == 'roundEnd' then keep[#keep + 1] = st end end
    c.list = keep
    c.timers, c.gs = {}, {}
    c.seeing, c.reported = false, false
    c.lastSawEnemy = nil
end

local function activeStatement(team)                         -- the one that is being said, else the earliest that is due (GetActiveStatement)
    local earliest, early = nil, 1e18
    for _, s in ipairs(order) do
        if s.isBot and s.team == team and s.ch then
            for _, st in ipairs(s.ch.list) do
                if st.speaking then return st end
                if st.start < early then early = st.ts earliest = st end              -- (the original compares the start and keeps the timestamp)
            end
        end
    end
    if earliest and earliest.start > clock then return nil end
    return earliest
end

local function reportEnemies(b)
    local c = b.ch
    if c.nearbyEnemy == 0 then
        c.seeing, c.reported = false, false
    elseif not c.seeing then
        c.seeing, c.sawFirstAt = true, clock
    end
    if c.seeing and not c.reported then
        if outnumbered(b) and CH.needBackup(b) then
            c.reported = true
            return
        end
        CH.enemySpotted(b)
        c.reported = true
    end
end

local function interfaceUpdate(b)
    local c = b.ch
    reportEnemies(b)
    local friends = friendsRemaining(b)
    if friends > 0 and c.nearbyFriend ~= friends and enemiesRemaining(b) > 0 and silence(b.team) > 30 then
        CH.reportIn(b)
    end
    local say_ = activeStatement(b.team)
    if say_ and say_.b == b then
        if not stUpdate(say_) then
            for i, st in ipairs(c.list) do if st == say_ then table.remove(c.list, i) break end end
        end
    end
    local friendSay = activeStatement(b.team)
    if friendSay and friendSay.b == b then friendSay = nil end
    local i = 1
    while i <= #c.list do
        local st = c.list[i]
        local drop = false
        if not isValid(st) then drop = true
        elseif st.speaking then drop = false
        elseif isObsolete(st) then drop = true
        elseif friendSay then
            convert(st, friendSay)
            if isRedundant(friendSay, st) then drop = true end
        end
        if drop then table.remove(c.list, i) else i = i + 1 end
    end
end

-- ---------- senses ----------------------------------------------------------------------------------------------------------------------
local function sense(b)
    local c = b.ch
    local fx, fy = cos(b.ang), sin(b.ang)
    for _, s in ipairs(order) do
        if s ~= b and s.alive and s.x > -400 then
            local w = c.watch[s.sid]
            if not w then w = { friend = -1e9, enemy = -1e9 } c.watch[s.sid] = w end
            local d = d2(s.x, s.y, b.x, b.y)
            if s.team == b.team then
                if d < 3500 and sees(b, s) then w.friend = clock end
            elseif not (s == me and CHEATS and CHEATS.notarget) and d < 3000 then
                local dot = (fx * (s.x - b.x) + fy * (s.y - b.y)) / max(d, 1)
                if (dot > 0.7 or d < 200) and sees(b, s) then w.enemy = clock end
            end
        end
    end
    local ne, nf = 0, 0
    for _, s in ipairs(order) do
        local w = c.watch[s.sid]
        if w and s.alive then
            if clock - w.friend < 3 then nf = nf + 1 end
            if clock - w.enemy < 3 then ne = ne + 1 end
        end
    end
    c.nearbyEnemy, c.nearbyFriend = min(ne, enemiesRemaining(b)), min(nf, friendsRemaining(b))
    if ne > 0 then c.lastSawEnemy = clock end
    -- the bomb
    if game.mode == 'bomb' and not bomb.planted then
        if b.team == 1 then
            local carrier = bomb.carrier and ships[bomb.carrier]
            if carrier and carrier.alive and carrier.team == 0 then
                local w = c.watch[carrier.sid]
                if w and clock - w.enemy < 0.3 then CH.spottedBomber(b, carrier) end
            elseif bomb.dropped and bomb.dropped.ground then
                local d = bomb.dropped
                if d2(d.x, d.y, b.x, b.y) < 1500 and BSP.los(b.x, b.y, b.jumpZ + 53, d.x, d.y, d.z + 8) then
                    CH.spottedLooseBomb(b, d.x, d.y, d.z)
                end
            end
        end
    end
end

local function planted(b)                                    -- a CT near the planted bomb knows where it is (it hears the beeps)
    local c = b.ch
    if bomb.planted and b.team == 1 and not c.gs.plantedKnown and d2(b.x, b.y, bomb.x, bomb.y) < 1500 then
        c.gs.plantedKnown = true
    end
end

-- the box at the bottom right: the names of the teammates whose radio line is playing
function CH.hud()
    local list = {}
    for sid, e in pairs(talking) do
        if e.untilT < clock then talking[sid] = nil else list[#list + 1] = { sid = sid, e = e } end
    end
    table.sort(list, function(a, b) return a.e.t < b.e.t end)
    local sig = {}
    for i = 1, min(4, #list) do sig[i] = list[i].sid end
    sig = table.concat(sig, ',')
    if sig == CH.hudSig then return end                       -- nothing changed: no call to the host (this runs every frame)
    CH.hudSig = sig
    for i = 1, 4 do
        local it = list[i]
        local s = it and ships[it.sid]
        setText('csVoice' .. i, s and s.name or '')
        setProperty('csVoiceBG' .. i .. '.alpha', s and 0.55 or 0)
        setProperty('csVoiceBar' .. i .. '.alpha', s and 1 or 0)
        if s then s.radioUntil = it.e.untilT tint('csVoiceBar' .. i, teamColor(it.e.team)) end      -- (his dot on the radar blinks)
    end
end

-- ---------- the frame (host) ---------------------------------------------------------------------------------------------------------------
function CH.tick(dt)
    if not init() or not isBotAuthority() then return end
    if game.phase ~= PH_LIVE and game.phase ~= PH_OVER then return end
    local turns = 1 + floor(#order * dt / 0.3)                 -- looking around is a row of traces: spread over the frames, not all bots in one
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.ai and b.team then
            local c = chat(b)
            if clock >= c.nextSense and turns > 0 then
                c.nextSense, turns = clock + 0.3, turns - 1
                sense(b)
                planted(b)
                local a = b.ai
                c.attacking = a.engaged ~= nil
                if (b.blind or 0) > clock and not c.blindSaid then c.blindSaid = true say(b, 'Blinded', 3) end
                if (b.blind or 0) <= clock then c.blindSaid = false end
                if game.phase == PH_LIVE then
                    if c.attacking then                                           -- AttackState: pinned down, or afraid of the odds
                        c.attackSince = c.attackSince or clock
                        c.pinnedAt = c.pinnedAt or (clock + rnd(7, 10))
                        if clock > c.pinnedAt then CH.pinnedDown(b) c.pinnedAt = clock + rnd(7, 10)
                        elseif outnumbered(b) then
                            if c.coward == nil then c.coward = rnd(0, 100) > 100 * (b.aggr or 0.5) end
                            if c.coward or (c.nearbyEnemy - 1 - c.nearbyFriend >= 2 and (b.aggr or 0.5) < 1) then CH.scared(b) end
                        end
                    else
                        c.attackSince, c.pinnedAt, c.coward = nil, nil, nil
                    end
                    if b.team == 0 and bomb.carrier == b.sid and not bomb.planted and not c.timers.carrierSaid
                            and clock - liveStart > 2 and friendsRemaining(b) > 0 then
                        c.timers.carrierSaid = true
                        CH.goingToPlant(b)
                    end
                    if b.team == 1 and bomb.planted and not c.timers.asked and not c.gs.plantedKnown then
                        c.timers.asked = true
                        CH.requestBombLocation(b)
                    end
                    if b.team == 1 and bomb.planted and c.gs.plantedKnown and not c.timers.found then
                        c.timers.found = true
                        CH.foundPlantedBomb(b)
                    end
                end
            end
            interfaceUpdate(b)
        end
    end
end

-- ---------- events (host) --------------------------------------------------------------------------------------------------------------------
local function botOn() return init() and isBotAuthority() end

function CH.profile(b)                                      -- a voice: a random profile of the difficulty gives the pitch
    if not init() then return end
    local c = chat(b)
    local list = OG.eligible(AI and AI.difficulty or 1)
    local p = OG.profile(b.name) or list and list[getRandomInt(1, #list)]                  -- the voice of the name the bot has
    if p then c.pitch, c.profile = p.pitch, p.name end
end

function CH.newRound()
    if not botOn() then return end
    roundOver = false
    for _, p in pairs(P) do shuffle(p.sp) p.idx, p.placeCrit = 1, nil end
    for t = 0, 1 do teams[t] = { silence = clock - 60 + 0, placeTimes = {} } end
    local left = (game.phaseMs + CFG.freeze * 1000 - nowMs()) / 1000
    liveStart = clock + max(0, left)
    for _, b in ipairs(order) do
        if b.isBot then
            chat(b)
            b.ch.list = {}
            reset(b)
            b.ch.watch, b.ch.nearbyEnemy, b.ch.nearbyFriend, b.ch.attacking = {}, 0, 0, false
            b.ch.nextSense = clock + rnd(0, 0.3)               -- (spread over the interval: the line-of-sight checks do not all land in one frame)
            b.chRole = nil
        end
    end
end

function CH.plans()                                          -- called when the AI has planned the round: the CT who defend a bombsite, T who guard hostages
    if not botOn() then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.ch then
            if game.mode == 'bomb' and b.team == 1 then
                local tm = AI.team[1]
                local r = tm and tm.region and tm.region[b]
                if r == 'A' or r == 'B' then announcePlan(b, 'GoingToDefendBombsite', nil) end
            elseif game.mode == 'hostage' and b.team == 0 then
                if b.chRole == 'guard' then CH.guardingHostages(b, true)
                elseif b.chRole == 'zone' then CH.guardingEscapeZone(b, true) end
            end
        end
    end
end

function CH.onLive()
    if not botOn() then return end
    liveStart = clock
    roundOver = false
end

function CH.roundEnd(winner)
    if not botOn() then return end
    roundOver = true
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == winner and b.ch then
            CH.celebrateWin(b)
        end
    end
end

function CH.onKill(killer, victim, wIdx)                    -- host: once per kill (OnPlayerDeath of every bot, cs_bot_event.cpp)
    if not botOn() then return end
    if victim.isBot and victim.ch then
        local c = victim.ch
        local talking = false
        for _, st in ipairs(c.list) do if st.speaking then talking = true end end
        if talking and (CH.verbosity == 'minimal' or CH.verbosity == 'normal') then
            local p = P.Pain                                  -- CCSBot::Killed: a bark of pain, then silence
            p.placeCrit = nil
            local idx = speakable(p)
            if idx then emit(victim, idx) end
        end
        reset(victim)
    end
    if not killer or killer == victim or killer.team == victim.team then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == killer.team and b.ch then
            if b.ch.nearbyEnemy <= 1 then
                CH.enemiesRemaining(b)
                if b ~= killer and sees(b, victim) then
                    local fx, fy = cos(b.ang), sin(b.ang)
                    local d = max(d2(victim.x, victim.y, b.x, b.y), 1)
                    if (fx * (victim.x - b.x) + fy * (victim.y - b.y)) / d > 0.7 then
                        if killer.isBot then
                            if chance(0.4) then say(b, 'NiceShot', 3, rnd(2, 3)) end
                        else
                            say(b, 'NiceShotSir', 3, rnd(2, 3))
                        end
                    end
                end
            end
        end
    end
end

function CH.bombDefused(timeLeft)
    if not botOn() or timeLeft >= 2 then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == 1 and b.ch and b.ai and b.ai.task and b.ai.task.kind == 'defuse' then CH.barelyDefused(b) return end
    end
end

function CH.bombPickedUp(s)
    if not botOn() then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == 1 and b.ch and b.ch.gs.state == 'loose' and d2(b.x, b.y, s.x, s.y) < 1500 then
            CH.theyPickedUpTheBomb(b, s.x, s.y)
        end
    end
end

function CH.hostageUsed(h, sid)
    if not botOn() then return end
    local user = ships[sid]
    if not user or user.team ~= 1 then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == 0 and b.ch and d2(b.x, b.y, h.x, h.y) < 1000 then
            CH.hostagesBeingTaken(b)
            return
        end
    end
end

function CH.hostagesGone()
    if not botOn() then return end
    for _, b in ipairs(order) do
        if b.isBot and b.alive and b.team == 0 and b.ch then CH.hostagesTaken(b) return end
    end
end

function CH.setVerbosity(v)
    CH.verbosity = v
    if v == 'off' then
        for _, b in ipairs(order) do if b.ch then b.ch.list = {} end end
    end
end
