-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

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

-- Directional audio: the sound is panned left/right by where it is relative to where we look, quieter with distance and a bit duller
-- behind us. The CS sounds are mono, which is what lets the engine pan them. csSound is set up in onCreate (falls back to playSound).
function playAt(path, x, y, maxDist, gain, pitch)
    if not me then return end
    local lx, ly = me.x, me.y
    local d = sqrt((lx - x) ^ 2 + (ly - y) ^ 2)
    if d >= maxDist then return end
    local volume = max(0.08, 1 - d / maxDist) * (gain or 1)
    local pan = 0
    if d > 24 then
        local ux, uy = (x - lx) / d, (y - ly) / d
        local a = (camTargetAng and camTargetAng() or me.ang)
        pan = max(-1, min(1, (-sin(a) * ux + cos(a) * uy) * 0.95))       -- "right" of the view direction, y points down
        local ahead = cos(a) * ux + sin(a) * uy
        if ahead < 0 then volume = volume * (1 + ahead * 0.28) end
    end
    if type(_G.csSound) == 'function' then csSound(path, volume, pan, pitch or 1) else playCsSound(path, volume) end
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
