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
    s = '\n' .. string.gsub(s, '\r', '')
    local at = 1
    while true do                                            -- "key" "value"; a value can go on over more lines
        local _, from, key = string.find(s, '\n[ \t]*"([^"\n]+)"[ \t]*"', at)
        if not from then break end
        local to = from
        repeat to = string.find(s, '"', to + 1, true) until not to or string.byte(s, to - 1) ~= 92     -- (\" is a quote in the text)
        if not to then break end
        if strings[lower(key)] == nil then
            strings[lower(key)] = string.gsub(string.gsub(string.sub(s, from + 1, to - 1), '\\n', '\n'), '\\"', '"')
        end
        at = to
    end
    return strings
end
-- a text of the game (Cstrike_TitlesTXT_CTs_Win -> "Counter-Terrorists Win!"), else `fallback`
function OG.lang(key, fallback)
    local t = loadStrings()
    return t and t[lower(key)] or fallback
end
-- a message of the game (its titles.txt): OG.title('Game_bomb_drop', '%s1 dropped the bomb', name)
function OG.title(key, fallback, name)
    local text = OG.lang('Cstrike_TitlesTXT_' .. key, fallback)
    return name and (string.gsub(text, '%%s1', function() return name end)) or text
end
-- the price in a text of the buy menu (CStrike_AK47Price = ": $2500"), or nil
function OG.price(key)
    local t = loadStrings()
    local v = t and t[lower(key)]
    return v and tonumber(string.match(v, '%$%s*(%d+)')) or nil
end

-- ===== BotProfile.db ========================================================================================================
-- Who the bots are: Default, then the templates a profile names ("Elite+Shotgun Crusher": Elite, then Shotgun, then its own lines), as in
-- the game's BotProfileManager. A template with WeaponPreference lines replaces the list of what came before ("none" empties it).
-- OG.profiles() -> { { name, skill, aggression, teamwork, react, attackDelay, cost, mask, pitch, skin, prefs = { 'm4a1', ... } }, ... }
-- in the order of the file; skill, aggression and teamwork are 0 .. 1, react and attackDelay seconds, mask the difficulties it suits
-- (1 easy, 2 normal, 4 hard, 8 expert).
local DIFFICULTY = { easy = 1, normal = 2, hard = 4, expert = 8 }
local profiles, byName
local function loadProfiles()
    if profiles ~= nil then return profiles end
    profiles = false
    local list = lines('BotProfile.db')
    if not list then return false end
    local default, templates, out, cur = nil, {}, {}, nil
    for _, l in ipairs(list) do
        local key, value = string.match(l, '^([%w_]+)%s*=%s*(.-)%s*$')
        if cur and key then
            key = lower(key)
            if key == 'weaponpreference' then
                cur.hasPrefs = true
                if lower(value) == 'none' then cur.prefs = {} else cur.prefs[#cur.prefs + 1] = lower(value) end
            else
                cur.attrs[key] = value
            end
        elseif lower(l) == 'end' then
            if cur then
                if cur.kind == 'default' then default = cur
                elseif cur.kind == 'template' then templates[lower(cur.name)] = cur
                else out[#out + 1] = cur end
            end
            cur = nil
        elseif not cur then
            local first, second = string.match(l, '^(%S+)%s*(.*)$')
            if lower(first) == 'default' then cur = { kind = 'default', attrs = {}, prefs = {} }
            elseif lower(first) == 'template' and second ~= '' then cur = { kind = 'template', name = second, attrs = {}, prefs = {} }
            elseif second ~= '' then cur = { kind = 'profile', kinds = first, name = second, attrs = {}, prefs = {} } end
        end
    end
    profiles, byName = {}, {}
    for _, p in ipairs(out) do
        local attrs, prefs = {}, {}
        local function apply(from)
            if not from then return end
            for k, v in pairs(from.attrs) do attrs[k] = v end
            if from.hasPrefs then prefs = {} for i, v in ipairs(from.prefs) do prefs[i] = v end end
        end
        apply(default)
        for kind in string.gmatch(p.kinds, '[^+]+') do apply(templates[lower(kind)]) end
        apply(p)
        local mask = 0
        for part in string.gmatch(attrs.difficulty or 'NORMAL', '[^+]+') do mask = mask + (DIFFICULTY[lower(part)] or 0) end
        local function num(key, fallback) return tonumber(attrs[key]) or fallback end
        local profile = {
            name = p.name, skill = num('skill', 50) / 100, aggression = num('aggression', 50) / 100, teamwork = num('teamwork', 75) / 100,
            react = num('reactiontime', 0.3), attackDelay = num('attackdelay', 0), cost = num('cost', 0), mask = mask > 0 and mask or 2,
            pitch = num('voicepitch', 100), skin = num('skin', 0), prefs = prefs,
        }
        profiles[#profiles + 1] = profile
        byName[lower(p.name)] = profile
    end
    return profiles
end
function OG.profiles() return loadProfiles() or nil end
-- a bot by its name ("Crusher" or "Crusher (Bot)")
function OG.profile(name)
    if not loadProfiles() or type(name) ~= 'string' then return end
    return byName[lower((string.gsub(name, '%s*%(Bot%)%s*$', '')))]
end
-- the profiles that suit a difficulty (0 easy .. 3 expert), in the order of the file
function OG.eligible(difficulty)
    local all = loadProfiles()
    if not all then return end
    local bit, out = ({ [0] = 1, 2, 4, 8 })[difficulty or 1] or 2, {}
    for _, p in ipairs(all) do
        if floor(p.mask / bit) % 2 == 1 then out[#out + 1] = p end
    end
    return #out > 0 and out or all
end
