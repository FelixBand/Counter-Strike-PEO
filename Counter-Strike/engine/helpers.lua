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

function net(payload)
    if RP.rec then RP.tap(meSid, payload) end
    if online and type(_G.sendArena) == 'function' then sendArena(PREFIX .. payload) end
end

-- The shared clock. It does not come from the music: the music is only 4 minutes long and loops/ends, which used to end the match.
-- Every client counts real time and the authority's heartbeat (G, "sentAt") tells everybody else how far off they are.
CLK = { ms = nil, skew = 0 }
function nowMs() return floor((CLK.ms or 0) + CLK.skew) end

function playCsSound(path, volume)
    if type(_G.playSound) == 'function' then playSound(path, volume or 1) end
end

-- Directional audio is recalculated while each sound is playing, so turning or moving does not leave a long sound
-- fixed at the stereo position it had when it started. The sounds are mono, which lets the engine pan them.
local directionalSounds = {}
local directionalSoundId = 0

local function directionalAudioMix(x, y, maxDist, gain, angle)
    -- the ears are where the camera is: a dead player hears from the player he is watching, not from his own body
    local ear = (camTarget and camTarget()) or me
    local dx, dy = x - ear.x, y - ear.y
    local d = sqrt(dx * dx + dy * dy)
    if d >= maxDist then return 0, 0, false end

    local volume = max(0.08, 1 - d / maxDist) * (gain or 1)
    local pan = 0
    if d > 24 then
        local ux, uy = dx / d, dy / d
        local a = angle or (camTargetAng and camTargetAng() or me.ang)
        pan = max(-1, min(1, (-sin(a) * ux + cos(a) * uy) * 0.95))
        local ahead = cos(a) * ux + sin(a) * uy
        if ahead < 0 then volume = volume * (1 + ahead * 0.28) end
    end
    return volume, pan, true
end

function playAt(path, x, y, maxDist, gain, pitch)
    if not me then return end
    local volume, pan, inRange = directionalAudioMix(x, y, maxDist, gain)
    if not inRange then return end
    if type(_G.csSound) == 'function' then
        -- Generate the ID in Lua instead of relying on a host callback return value.
        directionalSoundId = directionalSoundId + 1
        local id = directionalSoundId
        csSound(id, path, volume, pan, pitch or 1)
        directionalSounds[#directionalSounds + 1] = { id = id, x = x, y = y, maxDist = maxDist, gain = gain or 1 }
    else
        playCsSound(path, volume)
    end
end

-- a sound with no place (a radio line): full volume, centred, any pitch. It goes through the same csSound / csSoundFrame pair, so the
-- host callback also forgets it when it ends.
function playFlat(path, volume, pitch)
    if type(_G.csSound) ~= 'function' then playCsSound(path, volume or 1) return end
    directionalSoundId = directionalSoundId + 1
    local id = directionalSoundId
    csSound(id, path, volume or 1, 0, pitch or 1)
    directionalSounds[#directionalSounds + 1] = { id = id, flat = volume or 1 }
end

-- a looping sound at a place (maxDist nil: everywhere); it never ends, only its volume follows the listener
function playLoop(path, x, y, maxDist, gain, pitch)
    if type(_G.csLoop) ~= 'function' then return end
    directionalSoundId = directionalSoundId + 1
    local id = directionalSoundId
    if maxDist then
        local volume, pan = directionalAudioMix(x, y, maxDist, gain)
        csLoop(id, path, volume, pan, pitch or 1)
        directionalSounds[#directionalSounds + 1] = { id = id, x = x, y = y, maxDist = maxDist, gain = gain or 1 }
    else
        csLoop(id, path, gain or 1, 0, pitch or 1)
        directionalSounds[#directionalSounds + 1] = { id = id, flat = gain or 1 }
    end
end

function updateDirectionalAudio()
    if #directionalSounds == 0 or not me or type(_G.csSoundFrame) ~= 'function' then return end
    local angle = camTargetAng and camTargetAng() or me.ang
    local updates = {}
    for i = 1, #directionalSounds do
        local s = directionalSounds[i]
        local volume, pan = s.flat or 0, 0
        if not s.flat then volume, pan = directionalAudioMix(s.x, s.y, s.maxDist, s.gain, angle) end
        updates[#updates + 1] = tostring(s.id) .. ',' .. tostring(volume) .. ',' .. tostring(pan)
    end

    local finished = csSoundFrame(table.concat(updates, ';'))
    if type(finished) ~= 'string' or finished == '' then return end
    local ended = {}
    for id in string.gmatch(finished, '[^,]+') do
        local number = tonumber(id)
        if number then ended[number] = true end
    end
    for i = #directionalSounds, 1, -1 do
        if ended[directionalSounds[i].id] then table.remove(directionalSounds, i) end
    end
end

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
function utf8Length(s)                           -- characters in a UTF-8 string
    local n = 0
    for i = 1, #s do if bit.band(s:byte(i), 0xC0) ~= 0x80 then n = n + 1 end end
    return n
end

function teamColor(team) return team == 1 and COLOR_CT or COLOR_T end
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
        if ok and bf ~= nil then return bf and 1 or 0 end
    end
    return nil
end

function sideTeam(sid)             -- BF side = CT (1), opponent side = T (0)
    return knownSide(sid) or 1
end

-- can soldier a see soldier b?
function smokeBlocks(x1, y1, x2, y2)             -- a smoke cloud (radius ~120) on the line between the two
    for _, sm in ipairs(smokes) do
        if clock < sm.untilT then
            local dx, dy = x2 - x1, y2 - y1
            local l2 = dx * dx + dy * dy
            local t = l2 > 0 and max(0, min(1, ((sm.x - x1) * dx + (sm.y - y1) * dy) / l2)) or 0
            local px, py = x1 + dx * t, y1 + dy * t
            if (sm.x - px) ^ 2 + (sm.y - py) ^ 2 < 115 * 115 then return true end
        end
    end
    return false
end

function sees(a, b)
    if a.blind and a.blind > clock then return false end
    if #smokes > 0 and smokeBlocks(a.x, a.y, b.x, b.y) then return false end
    return (BSP.sight or BSP.los)(a.x, a.y, a.jumpZ + (a.duck and 30 or 53), b.x, b.y, b.jumpZ + (b.duck and 24 or 45))   -- glass does not hide you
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
