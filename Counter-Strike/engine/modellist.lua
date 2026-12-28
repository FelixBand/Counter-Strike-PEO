-- (engine) The list of the player models there are (engine/models.lua says what they are for): the eight of the game and the ones found in the files.
-- Loaded before engine/raw, which makes the bodies of them (engine/raw/players.lua). Nothing here looks at a file before modelsScan() is called.
local KNOWN = {
    { 'terror', 't', 'Phoenix Connexion' }, { 'leet', 't', 'Elite Crew' }, { 'arctic', 't', 'Arctic Avengers' }, { 'guerilla', 't', 'Guerilla Warfare' },
    { 'urban', 'ct', 'Seal Team 6' }, { 'gsg9', 'ct', 'GSG-9' }, { 'sas', 'ct', 'SAS' }, { 'gign', 'ct', 'GIGN' },
}
local ALIAS = { phoenix = 'terror', connexion = 'terror', elite = 'leet', crew = 'leet', avengers = 'arctic', seal = 'urban', sealteam6 = 'urban',
    seal6 = 'urban', gsg = 'gsg9', ['gsg-9'] = 'gsg9', warfare = 'guerilla' }
MODEL_TEAM = { t = 0, ct = 1 }
MODEL_DEFAULT = { [0] = 'guerilla', [1] = 'gign' }           -- what somebody wears who chose nothing (there is no "default body" besides these)
MODEL_STOCK = { terror = true, leet = true, arctic = true, guerilla = true, militia = true, urban = true, gsg9 = true, sas = true, gign = true, spetsnaz = true }
                                                             -- the models of Counter-Strike itself (militia and spetsnaz come with the HD models): the bots wear these

MODELS = { [0] = {}, [1] = {} }                              -- the names for each side, once modelsScan() ran
MODEL_TITLE = {}
local sideOf = {}                                            -- name -> 't' | 'ct' | 'any'
local names = {}                                             -- all of them, in order
local scanned = false

local function add(name, side, title)
    if sideOf[name] then return end
    sideOf[name], MODEL_TITLE[name] = side, title or name
    names[#names + 1] = name
    for team, key in pairs({ [0] = 't', [1] = 'ct' }) do
        if side == 'any' or side == key then MODELS[team][#MODELS[team] + 1] = name end
    end
end
-- looks at the files once (the eight of the game are always there): called when the list is needed
function modelsScan()
    if scanned then return end
    scanned = true
    for _, m in ipairs(KNOWN) do add(m[1], m[2], m[3]) end
    local ok, found = pcall(function() return RAW and RAW.on and RAW.models() or {} end)
    local lines = {}
    for _, m in ipairs(ok and found or {}) do
        add(m.name, m.side, m.title)
        lines[#lines + 1] = m.name .. '|' .. m.side .. '|' .. m.title
    end
    -- what the menu reads: kept in the folder of this mod
    local text = '# found in the files of the game; written by the game, do not edit (put your own in data/models.txt)\n' .. table.concat(lines, '\n') .. '\n'
    if #lines > 0 and type(rawget(_G, 'saveFile')) == 'function' then pcall(saveFile, RAW.dir .. 'data/models_found.txt', text, true) end
end
-- may it be worn in the gamemode that is on? The models of the game itself always; Half-Life's and those of addon packs only where the gamemode says anyModel
function modelUsable(name) return MODEL_STOCK[name] == true or (GM ~= nil and GM.cur ~= nil and GM.cur.anyModel == true) end
function modelNames() modelsScan() return names end
function modelSide(name) modelsScan() return sideOf[name] end
function modelAllowed(name, team)
    local side = sideOf[name]
    return side == 'any' or (side ~= nil and MODEL_TEAM[side] == team)
end


-- the name of a model out of what somebody typed: 'Leet', 'seal team 6', 'gsg-9' ... nil when there is none
function modelByName(text)
    modelsScan()
    text = string.lower(tostring(text or '')):gsub('^%s+', ''):gsub('%s+$', '')
    local short = text:gsub('%s+', '')
    if sideOf[text] then return text end
    if sideOf[short] then return short end
    return ALIAS[text] or ALIAS[short]
end

