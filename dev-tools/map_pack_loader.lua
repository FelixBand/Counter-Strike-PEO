-- Counter-Strike map pack loader. The same file for every map: dev-tools/bsp2port.py --pack writes it as data/<map>/script.lua.
--
-- A map pack is a mod of its own, but the game itself (scripts, sounds, models, shaders) lives in the Counter-Strike mod. When a song
-- of the pack starts, the PACK is the current mod, so this script
--   1. finds the Counter-Strike mod (the mod folder that has scripts/counter-strike.lua),
--   2. keeps this pack reachable as a global mod, which is how the map's files (maps/<map>/ and images/maps/<map>/) are found,
--   3. makes Counter-Strike the current mod and starts its game script. The map is picked by the song's name.
-- It never reads or writes a file. All it does is change which mod is the current one until the song ends.

local GAME = 'scripts/counter-strike.lua'
local pack = currentModDirectory

local function fail(msg) debugPrint('Map pack "' .. tostring(pack) .. '": ' .. msg, 'RED') end
local function esc(s) return (tostring(s):gsub('\\', '\\\\'):gsub("'", "\\'")) end
local function hasGame(mod) return checkFileExists('mods/' .. mod .. '/' .. GAME, true) end

local game
addHaxeLibrary('Mods', 'backend')
if hasGame('Counter-Strike') then
    game = 'Counter-Strike'
else
    runHaxeCode("game.variables.set('csModList', Mods.getModDirectories().join('|'));")      -- (what the code returns doesn't reach Lua)
    for mod in string.gmatch(tostring(getVar('csModList') or ''), '[^|]+') do
        if hasGame(mod) then game = mod break end
    end
end
if not game then
    fail('the Counter-Strike mod is not installed (no mods/<folder>/' .. GAME .. ').')
    return
end

if game ~= pack then
    runHaxeCode("var g = Mods.getGlobalMods(); if (g.indexOf('" .. esc(pack) .. "') < 0) g.push('" .. esc(pack) .. "');")
    setPropertyFromClass('backend.Mods', 'currentModDirectory', game)
    if getPropertyFromClass('backend.Mods', 'currentModDirectory') ~= game then
        runHaxeCode("Mods.currentModDirectory = '" .. esc(game) .. "';")
    end
    if getPropertyFromClass('backend.Mods', 'currentModDirectory') ~= game then
        fail('could not switch to the Counter-Strike mod.')
        return
    end
end

if not checkFileExists('maps/' .. songPath .. '/world.txt') then
    fail('maps/' .. songPath .. '/world.txt was not found. The song, maps/<name>/ and images/maps/<name>/ must all have the same name.')
end

if game ~= pack then                                       -- (Counter-Strike's own scripts/ folder only loads for its own songs)
    addLuaScript('scripts/forceSettings')
    addLuaScript('scripts/counter-strike')
end

function onDestroy()
    if game ~= pack then setPropertyFromClass('backend.Mods', 'currentModDirectory', pack) end
end
