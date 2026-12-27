-- (engine) Logic that comes out of the original game's own text files instead of the code: cstrike/autobuy.txt and rebuy.txt (what the autobuy
-- and rebuy commands buy), resource/cstrike_english.txt (the prices of the buy menu, the titles of the round ends). Everything here answers
-- nil when the folders are not in the mod (see engine/raw.lua): the code that asks then keeps its own numbers. Names are globals (OG), as in
-- the other engine modules.
local floor, byte, char, sub, lower, concat = math.floor, string.byte, string.char, string.sub, string.lower, table.concat
OG = { cache = {} }

local function utf8(c)                                      -- a code point as UTF-8
    if c < 128 then return char(c) end
    if c < 2048 then return char(192 + floor(c / 64), 128 + c % 64) end
    return char(224 + floor(c / 4096), 128 + floor(c / 64) % 64, 128 + c % 64)
end
local function utf16(s)                                     -- "Unicode text, UTF-16LE" (the resource files) -> UTF-8
    local out, n = {}, 0
    for i = 3, #s - 1, 2 do                                 -- (from 3: the two bytes of the byte order mark are skipped)
        local a, b = byte(s, i, i + 1)
        local c = a + b * 256
        if c >= 55296 and c < 57344 then c = 63 end         -- (a surrogate: one question mark is enough here)
        n = n + 1
        out[n] = utf8(c)
    end
    return concat(out)
end

-- the text of a file of cstrike (else valve), or nil. Never errors.
function OG.read(file)
    if OG.cache[file] ~= nil then return OG.cache[file] or nil end
    local text = false
    if RAW and RAW.on and RAW.find and RAW.read then
        local ok, got = pcall(function()
            local path = RAW.find(file)
            if not path then return nil end
            local s = RAW.read(path)
            if byte(s, 1) == 255 and byte(s, 2) == 254 then s = utf16(s) end
            return s
        end)
        if ok and type(got) == 'string' then text = got end
    end
    OG.cache[file] = text
    return text or nil
end

-- the lines of a file that are not empty and do not start with //
local function lines(file)
    local s = OG.read(file)
    if not s then return end
    local out = {}
    for line in string.gmatch(s, '[^\r\n]+') do
        line = string.gsub(string.gsub(line, '//.*$', ''), '^%s+', '')
        line = string.gsub(line, '%s+$', '')
        if line ~= '' then out[#out + 1] = line end
    end
    return out
end

-- ===== autobuy.txt, rebuy.txt ===============================================================================================
-- "m4a1\nak47\n..." -> 'm4a1 ak47 ...' (names as the original's console knows them: presets.lua turns them into the ones of ours)
function OG.autobuy()
    local list = lines('autobuy.txt')
    if not list or #list == 0 then return end
    local out = {}
    for _, l in ipairs(list) do out[#out + 1] = lower(string.match(l, '%S+')) end
    return concat(out, ' ')
end
-- the categories of equipment, in the order that rebuy buys them: { 'primaryweapon', 'primaryammo', ... }
function OG.rebuy()
    local list = lines('rebuy.txt')
    if not list or #list == 0 then return end
    local out = {}
    for _, l in ipairs(list) do out[#out + 1] = lower(string.match(l, '%S+')) end
    return out
end

-- ===== resource/cstrike_english.txt =========================================================================================
local strings
local function loadStrings()
    if strings ~= nil then return strings end
    strings = false
    local s = OG.read('resource/cstrike_english.txt')
    if not s then return false end
    strings = {}
    for line in string.gmatch(s, '[^\r\n]+') do
        local key, value = string.match(line, '^%s*"([^"]+)"%s*"(.*)"%s*$')
        if key then
            value = string.gsub(string.gsub(value, '\\n', '\n'), '\\"', '"')
            if strings[lower(key)] == nil then strings[lower(key)] = value end
        end
    end
    return strings
end
-- a text of the game (Cstrike_TitlesTXT_CTs_Win -> "Counter-Terrorists Win!"), else `fallback`
function OG.lang(key, fallback)
    local t = loadStrings()
    return t and t[lower(key)] or fallback
end
-- the price in a text of the buy menu (CStrike_AK47Price = ": $2500"), or nil
function OG.price(key)
    local t = loadStrings()
    local v = t and t[lower(key)]
    return v and tonumber(string.match(v, '%$%s*(%d+)')) or nil
end
