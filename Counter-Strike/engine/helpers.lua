-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== calls into the host engine ==========================================================================================
-- setProperty reaches into the host engine: the path is looked up by name and the value is boxed, which costs time and makes garbage there too.
-- The HUD sets the same values every frame (in play 95 % of the ~55 calls a frame change nothing), so only a changed value goes through.
-- Only this script's own objects (tags starting cs or bl) are cached, and an object's entries are dropped whenever something other than
-- setProperty can change it: it is made again, resized, ... and the whole cache when the window is resized (the host script that handles
-- that moves and scales csWater, csShade, csWhite, csScope and its bars by itself, so their position and size are never cached).
local rawSetProperty, rawUpdateHitbox, rawGetColorFromHex = setProperty, updateHitbox, getColorFromHex
local propLast, propInfo, tagKeys, tagDirty = {}, {}, {}, {}
local HOST_MOVES = { csWater = true, csShade = true, csWhite = true, csScope = true, csScopeBarT = true, csScopeBarB = true, csScopeBarL = true,
    csScopeBarR = true }
local STEADY = { visible = true, alpha = true, color = true, angle = true }

local function propTag(key)                   -- the object a key belongs to, and whether this key may be cached
    local info = propInfo[key]
    if info == nil then
        local dot = string.find(key, '.', 1, true)
        local tag = dot and string.sub(key, 1, dot - 1) or key
        local lead = string.sub(tag, 1, 2)
        local cache = dot and (lead == 'cs' or lead == 'bl') and not (HOST_MOVES[tag] and not STEADY[string.sub(key, dot + 1)])
        if cache then
            local list = tagKeys[tag]
            if not list then list = {} tagKeys[tag] = list end
            list[#list + 1] = key
        end
        info = { tag, cache or false }
        propInfo[key] = info
    end
    return info[1], info[2]
end

function propCacheForget(tag)                 -- something changed this object behind setProperty's back
    local list = tagKeys[tag]
    if list then for i = 1, #list do propLast[list[i]] = nil end end
    tagDirty[tag] = true
end

function propCacheClear()
    propLast, tagDirty = {}, {}
end

function setProperty(key, value)
    local tag, cache = propTag(key)
    if cache then
        if propLast[key] == value and type(value) ~= 'table' then return end
        propLast[key] = value
    end
    tagDirty[tag] = true
    return rawSetProperty(key, value)
end

function updateHitbox(tag)                    -- only when something moved or resized the object since the last time
    if tagDirty[tag] == false then return end
    tagDirty[tag] = false
    return rawUpdateHitbox(tag)
end

for _, name in ipairs({ 'makeLuaSprite', 'makeGraphic', 'makeLuaText', 'makeAnimatedLuaSprite', 'loadGraphic', 'setGraphicSize', 'scaleObject',
        'screenCenter', 'removeLuaSprite', 'removeLuaText' }) do
    local raw = _G[name]
    if type(raw) == 'function' then
        _G[name] = function(tag, ...)
            if type(tag) == 'string' then propCacheForget(tag) end
            return raw(tag, ...)
        end
    end
end

local colorOf = {}                            -- a colour from its hex text never changes
function getColorFromHex(hex)
    local c = colorOf[hex]
    if c == nil then c = rawGetColorFromHex(hex) colorOf[hex] = c end
    return c
end

-- ===== helpers ==============================================================================================================
function inRoom()
    return type(_G.isRoomConnected) == 'function' and type(_G.getPlayerSelfSID) == 'function' and isRoomConnected()
end

-- small on/off facts about a player that everybody has to see travel as one number at the end of the state message (s.flags)
FLAG = { light = 1, silencer = 2, shield = 4, shieldUp = 8, vip = 16, nvg = 32, hop = 64 }       -- (hop: in the air after a jump)
function flagOn(s, bit) return floor((s.flags or 0) / bit) % 2 == 1 end
function setFlag(s, bit, on) if flagOn(s, bit) ~= (on and true or false) then s.flags = (s.flags or 0) + (on and bit or -bit) end end

function net(payload)
    if RP.rec then RP.tap(meSid, payload) end
    if online and type(_G.sendArena) == 'function' then sendArena(PREFIX .. payload) end
end

-- The shared clock. It does not come from the music: the music is only 4 minutes long and loops/ends, which used to end the match.
-- Every client counts real time and the authority's heartbeat (G, "sentAt") tells everybody else how far off they are.
CLK = { ms = nil, skew = 0 }
function nowMs() return floor((CLK.ms or 0) + CLK.skew) end

function playCsSound(path, volume)
    playFlat(path, volume)
end

-- Directional audio is refreshed while sounds play. Calculate the listener once per frame;
-- map ambient emitters only create an audio voice while the listener is inside their audible radius.
local directionalSounds = {}
local directionalSoundId = 0
local ambientEmitters = {}
local ambientAskedAt, ambientFrameAt, ambientDirect = -1e9, -1e9, false
local audioUpdateParts = {}

local VOICES = 32                                           -- placed sounds at once; your own and the radio are never counted or cut
local soundFrameAt = -1e9

function audioListener()                                    -- the ear: x, y, z and where it looks
    local ear = (camTarget and SPEC.ear()) or me
    return ear.x, ear.y, (ear.jumpZ or 0) + (ear.duck and EYE_DUCK or EYE_STAND), ear.ang or me.ang
end

-- SND_Spatialize: the volume falls in a straight line to nothing at maxDist, left and right go by the angle; walls don't matter
local function directionalAudioMix(x, y, z, maxDist, gain, lx, ly, lz, angle)
    local dx, dy, dz = x - lx, y - ly, (z or lz) - lz
    local d = sqrt(dx * dx + dy * dy + dz * dz)
    if d >= maxDist then return 0, 0, false end
    return (1 - d / maxDist) * (gain or 1), d > 1 and (cos(angle) * dy - sin(angle) * dx) / d or 0, true
end

local function stopVoice(i)
    if type(_G.csSoundStop) == 'function' then csSoundStop(directionalSounds[i].id) end
    table.remove(directionalSounds, i)
end

local function startVoice(path, volume, pan, pitch, record)
    directionalSoundId = directionalSoundId + 1
    record.id, record.path, record.vol, record.pan, record.at = directionalSoundId, path, volume, pan, clock
    RAW.get('sound', path)                                  -- (the original, when it is there: loaded once)
    csSound(record.id, path, volume, pan, pitch or 1)
    directionalSounds[#directionalSounds + 1] = record
end

-- z (optional) is the height of the sound; without it, it is as high as you are
function playAt(path, x, y, maxDist, gain, pitch, z)
    if not me then return end
    local lx, ly, lz, angle = audioListener()
    local volume, pan, inRange = directionalAudioMix(x, y, z, maxDist, gain, lx, ly, lz, angle)
    if not inRange then return end                          -- (not heard at its start: never heard, like the engine)
    if type(_G.csSound) ~= 'function' then
        if type(_G.playSound) == 'function' then playSound(path, volume) end
        return
    end
    local count, weakest = 0, nil
    for i = #directionalSounds, 1, -1 do
        local s = directionalSounds[i]
        if s.x and not s.loop then
            if s.path == path and abs(s.x - x) + abs(s.y - y) < 40 then      -- the same gun (or foot) again: its new sound replaces the old one
                stopVoice(i)
                if weakest then weakest = weakest - 1 end
            else
                count = count + 1
                if not weakest or s.vol < directionalSounds[weakest].vol then weakest = i end
            end
        end
    end
    if count >= VOICES then                                  -- full: the softest one makes room, or this one is not heard
        if directionalSounds[weakest].vol >= volume then return end
        stopVoice(weakest)
    end
    startVoice(path, volume, pan, pitch, { x = x, y = y, z = z, maxDist = maxDist, gain = gain or 1 })
end

-- A sound with no place (your own, a radio line): full volume, centred, any pitch.
function playFlat(path, volume, pitch)
    if type(_G.csSound) ~= 'function' then
        if type(_G.playSound) == 'function' then playSound(path, volume or 1) end
        return
    end
    for i = #directionalSounds, 1, -1 do                    -- (one voice per own sound: the next shot replaces the last one)
        if directionalSounds[i].flat and directionalSounds[i].path == path and not directionalSounds[i].loop then stopVoice(i) end
    end
    startVoice(path, volume or 1, 0, pitch, { flat = volume or 1 })
end

local function removeDirectionalSound(id)
    for i = #directionalSounds, 1, -1 do
        if directionalSounds[i].id == id then
            table.remove(directionalSounds, i)
            return
        end
    end
end

local function startAmbientEmitter(e, lx, ly, lz, angle)
    if e.id or e.failed or type(_G.csLoop) ~= 'function' then return end
    local volume, pan = e.gain, 0
    if e.maxDist then
        local inRange
        volume, pan, inRange = directionalAudioMix(e.x, e.y, e.z, e.maxDist, e.gain, lx, ly, lz, angle)
        if not inRange then return end
    end
    local id = directionalSoundId + 1
    RAW.get('sound', e.path)
    local ok = csLoop(id, e.path, volume, pan, e.pitch, RAW.loops[e.path] or 0)
    if ok == false then
        e.failed = true
        return
    end
    directionalSoundId = id
    e.id = id
    local record = { id = e.id, x = e.x, y = e.y, z = e.z, maxDist = e.maxDist, gain = e.gain, loop = true, at = clock, vol = volume, pan = pan }
    if not e.maxDist then record.flat = e.gain end
    directionalSounds[#directionalSounds + 1] = record
end

-- Ambient emitters are cheap Lua records. Start their audio voice only when audible,
-- and stop it again when the listener leaves the radius (rather than updating a silent voice forever).
local function updateAmbientEmitters(lx, ly, lz, angle)
    for i = 1, #ambientEmitters do
        local e = ambientEmitters[i]
        if e.maxDist then
            local dx, dy, dz = e.x - lx, e.y - ly, (e.z or lz) - lz
            local inRange = dx * dx + dy * dy + dz * dz < e.maxDist * e.maxDist
            if inRange then
                if not e.id then startAmbientEmitter(e, lx, ly, lz, angle) end
            elseif e.id then
                if type(_G.csLoopStop) == 'function' then csLoopStop(e.id) end
                removeDirectionalSound(e.id)
                e.id = nil
            end
        elseif not e.id then
            startAmbientEmitter(e, lx, ly, lz, angle)
        end
    end
end

-- Register a map ambient loop. Positional loops are activated lazily when the listener enters range.
function playLoop(path, x, y, maxDist, gain, pitch, z)
    ambientEmitters[#ambientEmitters + 1] = {
        path = path, x = x, y = y, z = z, maxDist = maxDist, gain = gain or 1, pitch = pitch or 1
    }
end

-- an ambient_generic that something set off: its loop stops, or starts again (on = true: starts). False when there is no such loop.
function toggleLoop(path, x, y, on)
    local found = false
    for _, e in ipairs(ambientEmitters) do
        if e.x == x and e.y == y and string.lower(e.path) == string.lower(path) then
            e.full = e.full or e.gain
            e.gain = (on or e.gain == 0) and e.full or 0
            found = true
        end
    end
    return found
end

function resetAmbientEmitters()
    ambientEmitters = {}
    directionalSounds = {}
    ambientAskedAt, ambientFrameAt, soundFrameAt, ambientDirect = -1e9, -1e9, -1e9, false
    directionalSoundId = 0
end

function ambientAudioReport()
    local registered, playing, failed = #ambientEmitters, 0, 0
    for i = 1, #ambientEmitters do
        local e = ambientEmitters[i]
        if e.id then playing = playing + 1 end
        if e.failed then failed = failed + 1 end
    end
    local mapRows = (BSP and type(BSP.ambients) == 'table') and #BSP.ambients or 0
    local mapName = tostring(_G.songPath or '?')
    local callback = type(_G.csLoop) == 'function' and 'yes' or 'no'
    local directStarted = tonumber(getVar('csAmbientStarted')) or 0
    if directStarted > 0 then playing = directStarted end
    return string.format('ambient %s: %d map rows, %d registered, %d started, %d host failures, csLoop %s',
        mapName, mapRows, registered, playing, failed, callback)
end

function retryAmbientAudio()
    local n = 0
    for i = 1, #ambientEmitters do
        local e = ambientEmitters[i]
        if e.failed then e.failed = nil n = n + 1 end
    end
    return n
end

function updateDirectionalAudio()
    if not me then return end
    local lx, ly, lz, angle = audioListener()
    -- the map's ambient voices: asked a few times a second, and only the ones whose volume or pan moved (the host call is not free);
    -- a voice that is out of range is paused on the host side, so only the audible ones are decoded and mixed
    local t = clock * 1000                                  -- (not nowMs: that one jumps when the host's clock comes in)
    if t - ambientAskedAt > 1000 then ambientAskedAt = t ambientDirect = (tonumber(getVar('csAmbientStarted')) or 0) > 0 end
    if not ambientDirect then
        updateAmbientEmitters(lx, ly, lz, angle)
    elseif t - ambientFrameAt >= 50 and type(_G.csAmbientFrame) == 'function' then
        ambientFrameAt = t
        local count = 0
        for i = 1, #ambientEmitters do
            local e = ambientEmitters[i]
            local volume, pan = e.gain, 0
            if e.maxDist then
                local inRange
                volume, pan, inRange = directionalAudioMix(e.x, e.y, e.z, e.maxDist, e.gain, lx, ly, lz, angle)
                if not inRange then volume, pan = 0, 0 end
            end
            volume, pan = math.floor(volume * 50 + 0.5) / 50, math.floor(pan * 20 + 0.5) / 20
            if volume ~= e.sentVolume or (volume > 0 and pan ~= e.sentPan) then
                e.sentVolume, e.sentPan = volume, pan
                count = count + 1
                audioUpdateParts[count] = i .. ',' .. volume .. ',' .. pan
            end
        end
        if count > 0 then
            csAmbientFrame(table.concat(audioUpdateParts, ';', 1, count))
            for i = count + 1, #audioUpdateParts do audioUpdateParts[i] = nil end
        end
    end
    -- the other voices, 30 times a second: what moved goes to the host, and it answers with the ids that still play
    if #directionalSounds == 0 or t - soundFrameAt < 33 or type(_G.csSoundFrame) ~= 'function' then return end
    soundFrameAt = t
    local count = 0
    for i = 1, #directionalSounds do
        local s = directionalSounds[i]
        if not s.flat then
            local volume, pan = directionalAudioMix(s.x, s.y, s.z, s.maxDist, s.gain, lx, ly, lz, angle)
            volume, pan = floor(volume * 100 + 0.5) / 100, floor(pan * 40 + 0.5) / 40
            if volume ~= s.vol or pan ~= s.pan then
                s.vol, s.pan = volume, pan
                count = count + 1
                audioUpdateParts[count] = s.id .. ',' .. volume .. ',' .. pan
            end
        end
    end
    local alive = csSoundFrame(table.concat(audioUpdateParts, ';', 1, count))
    for i = #directionalSounds, 1, -1 do
        local s = directionalSounds[i]
        local gone
        if type(alive) == 'string' then gone = not string.find(alive, ',' .. s.id .. ',', 1, true) else gone = not s.loop and clock - s.at > 8 end
        if gone then
            table.remove(directionalSounds, i)
            -- A loop should only be removed by range/teardown, but clear its emitter link if the host lost it.
            for j = 1, #ambientEmitters do
                if ambientEmitters[j].id == s.id then ambientEmitters[j].id = nil end
            end
        end
    end
end

function audioVoices() return #directionalSounds end        -- (for tests)

function setText(tag, text)                      -- text rendering is costly: only touch it when it changes
    if V.text[tag] ~= text then
        V.text[tag] = text
        setTextString(tag, text)
    end
end

-- the HUD objects made so far: while a gamemode is being switched (GM.switching) making one again is skipped
MADE = {}
local function again(tag)
    if MADE[tag] and GM.switching then return true end
    MADE[tag] = true
end

function mkRect(tag, x, y, w, h, color, alpha, cam)
    if again(tag) then return end
    makeLuaSprite(tag, '', x, y)
    makeGraphic(tag, w, h, color)
    setObjectCamera(tag, cam or 'other')
    if alpha then setProperty(tag .. '.alpha', alpha) end
    addLuaSprite(tag, true)
end

function mkCircle(tag, r)
    if again(tag) then return end
    makeLuaSprite(tag, '', -500, -500)
    makeGraphic(tag, r * 2, r * 2, 'FFFFFF')
    if type(_G.arenaCircle) == 'function' then arenaCircle(tag, r) end
    setObjectCamera(tag, 'other')
    addLuaSprite(tag, true)
end

function mkText(tag, text, x, y, w, size, color, align)
    if again(tag) then return end
    makeLuaText(tag, text, w, x, y)
    setTextSize(tag, size)
    setTextColor(tag, color or 'FFFFFF')
    setTextAlignment(tag, align or 'left')
    setTextBorder(tag, 1.5, '000000')
    setObjectCamera(tag, 'other')
    -- Psych's makeLuaText() defaults to scrollFactor (0, 0). That skips the
    -- camOther scroll offset, unlike normal sprites, so text drifts when the
    -- expanded camera is offset for a non-16:9 viewport. Match FlxSprites.
    setProperty(tag .. '.scrollFactor.x', 1)
    setProperty(tag .. '.scrollFactor.y', 1)
    addLuaText(tag)
end

function tint(tag, hex) setProperty(tag .. '.color', getColorFromHex(hex)) end

-- the HUD pictures of the original game, all in one sheet (engine/raw/sprites.lua): ICONS[name] = { width, height }
ICONS = {}
for name, w, h in string.gmatch(getTextFromFile('images/cstrike/generated/fx/hud.xml') or '', 'name="([^"]+)" x="%d+" y="%d+" width="(%d+)" height="(%d+)"') do
    ICONS[name] = { tonumber(w), tonumber(h) }
end
function setIcon(tag, name) setProperty(tag .. '.animation.frameName', name) end
-- a white picture of the sheet; it scales from its top left corner, whatever picture it shows
function mkIcon(tag, name, x, y, color, scale)
    if again(tag) then return end
    RAW.share('cstrike/generated/fx/hud')
    makeAnimatedLuaSprite(tag, 'cstrike/generated/fx/hud', x, y, 'sparrow')
    setIcon(tag, name)
    setProperty(tag .. '.scale.x', scale or 1)
    setProperty(tag .. '.scale.y', scale or 1)
    updateHitbox(tag)
    setProperty(tag .. '.origin.x', 0)
    setProperty(tag .. '.origin.y', 0)
    setProperty(tag .. '.offset.x', 0)
    setProperty(tag .. '.offset.y', 0)
    setObjectCamera(tag, 'other')
    if color then tint(tag, color) end
    addLuaSprite(tag, true)
end

function utf8Length(s)                           -- characters in a UTF-8 string
    local n = 0
    for i = 1, #s do if bit.band(s:byte(i), 0xC0) ~= 0x80 then n = n + 1 end end
    return n
end

function teamColor(team) if noTeams() then return COLOR_T end return team == 1 and COLOR_CT or COLOR_T end      -- (everybody is an enemy in a game without teams)
function teamName(team) return team == 1 and 'COUNTER-TERRORISTS' or 'TERRORISTS' end

function shipName(sid)
    if RP.replay and RP.names[sid] then return RP.names[sid] end
    if type(_G.arenaName) == 'function' then
        local ok, n = pcall(arenaName, sid)
        if ok and n then return tostring(n) end
    end
    return tostring(sid)
end

function knownSide(sid)                   -- the side the room says this player picked (nil while we do not know yet)
    if type(_G.arenaSide) == 'function' then
        local ok, bf = pcall(arenaSide, sid)
        if ok and bf ~= nil then
            local ct = bf
            if game.swapped then ct = not bf end            -- the teams have changed sides (TR.swap)
            return ct and 1 or 0
        end
    end
    return nil
end

function sideTeam(sid)             -- BF side = CT (1), opponent side = T (0)
    return knownSide(sid) or 1
end

-- can soldier a see soldier b?
-- CBotManager::IsLineBlockedBySmoke: a bot sees through 80 units of smoke, all clouds on the line together. A cloud counts as a ball of
-- 115 units, until 4 seconds after its grenade is gone.
function smokeBlocks(x1, y1, z1, x2, y2, z2)
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    local len, smoked = sqrt(dx * dx + dy * dy + dz * dz), 0
    if len < 1 then return false end
    for _, sm in ipairs(smokes) do
        if clock - sm.born < 25.1 then
            local cx, cy, cz = sm.x - x1, sm.y - y1, sm.z - z1
            local along = (cx * dx + cy * dy + cz * dz) / len
            local half2 = 115 * 115 - (cx * cx + cy * cy + cz * cz - along * along)
            if half2 > 0 then
                local half = sqrt(half2)
                smoked = smoked + max(0, min(len, along + half) - max(0, along - half))
            end
        end
    end
    return smoked > 0.7 * 115
end

function sees(a, b)
    if a.blind and a.blind > clock then return false end
    local az, bz = a.jumpZ + (a.duck and 30 or 53), b.jumpZ + (b.duck and 24 or 45)
    if #smokes > 0 and smokeBlocks(a.x, a.y, az, b.x, b.y, bz) then return false end
    return (BSP.sight or BSP.los)(a.x, a.y, az, b.x, b.y, bz)   -- glass does not hide you
end

function angDiff(a, b)
    local d = (b - a) % (2 * PI)
    if d > PI then d = d - 2 * PI end
    return d
end

function sortedSids()
    local list = {}
    if online then
        local ok, l = pcall(listPlayers)
        if ok and type(l) == 'table' then for _, sid in ipairs(l) do table.insert(list, sid) end end
    end
    table.sort(list)
    return list
end

-- Park-Miller: small enough to be exact in doubles, so every client rolls the same spread from a seed
function seededRand(seed, i)
    local v = (seed * 7919 + i * 104729 + 12345) % 2147483647
    if v <= 0 then v = v + 2147483646 end
    v = (v * 16807) % 2147483647
    v = (v * 16807) % 2147483647
    return v / 1073741823 - 1       -- -1 .. 1
end

function siteAt(s) return BSP.inSite(s.x, s.y, s.jumpZ) end
