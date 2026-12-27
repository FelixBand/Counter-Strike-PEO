"""Files the app needs that normally come from mod-template/, kept inside the code so a stand-alone build (PyInstaller) needs no data files.

LOADER is mod-template/data/my_map/load-cs.lua, written into every map of a pack. ICON is mod-template/images/icons/icon-hlmod.png (base64).
If you change either file in mod-template, paste the new one here: `python dev-tools/studio.py doctor` says when they differ.
"""
LOADER = r'''-- Counter-Strike map pack loader. The same file for every map: data/<map>/load-cs.lua.
--
-- A map pack is a mod of its own, but the game itself (scripts, sounds, models, shaders) lives in the Counter-Strike mod. When a song
-- of the pack starts, the PACK is the current mod, so this script
--   1. finds the Counter-Strike mod (the mod folder that has scripts/counter-strike.lua),
--   2. keeps this pack reachable as a global mod, and tells the game its name: the map is <pack>/cstrike/maps/<map>.bsp,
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

if game ~= pack then                                       -- (Counter-Strike's own scripts/ folder only loads for its own songs)
    setVar('csPack', pack)                                 -- (engine/raw.lua)
    addLuaScript('scripts/forceSettings')
    addLuaScript('scripts/counter-strike')
end

function onDestroy()
    if game ~= pack then setPropertyFromClass('backend.Mods', 'currentModDirectory', pack) end
end
'''

ICON = (
    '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'
)
