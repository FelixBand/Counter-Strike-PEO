-- This is a Counter-Strike clone made in Psych Online as a cool experiment as to what Psych Online can do.
-- Silent 4 minute "song" = lobby + shared clock; everything FNF is hidden. The world (BSP map, soldiers, weapons) is drawn by the
-- Away3D view of maps/bsp_world.lua; the models are baked from the GoldSrc ones (dev-tools/README.md).
--   BF side = Counter-Terrorists (blue), Opponent side = Terrorists (orange). Alone in a room you get bots.
--
-- Units: 1 tile = 40 px = 40 GoldSrc units, so speeds, ranges and heights below are the real CS numbers.
--
-- Networking (no server code): every player simulates their own character and broadcasts through the built-in "charPlay"
-- message (relayed to everyone WITH the sender's id; swallowed with Function_Stop). Messages (prefix CS5|):
--   S|x|y|yaw|hp|alive|weapon|team|kills|deaths|jumpZ|duck|reloading   own state, 15x/s
--   F|weapon|x|y|yaw|songMs|seed|pitch|spread|eyeZ                     a shot (everybody traces the same hitscan)
--   K|killerSid|weapon|headshot                                        "I died" (the victim decides about hits)
--   P|x|y|songMs   bomb planted          D|   bomb defused
--   G|phase|round|phaseMs|scoreT|scoreCT|winner|reason|planted|plantMs|bx|by|defused   round state from the "authority"
-- The authority is the player with the lowest session id; it decides when rounds start/end and repeats G every 2 s.


-- ===== loader ==============================================================================================================
-- The game is split into modules: engine/ is the GoldSrc/Source side (world, players, view model, chat, replays, frame loop) and
-- gamemodes/counter-strike/ is Counter-Strike on top of it (rules, weapons, economy, rounds, bots, net messages).
-- PEO runs every file in scripts/ in its own Lua state and its own require() would start another one, so the modules are read
-- with getTextFromFile and run here, in THIS state: their top-level names are shared globals (that is how they see each other).
-- Paths are looked up like any mod file (this mod first, then the global mods), so the folders can move to another mod later.
-- Keep this file's name: addons and the map loader start the game through scripts/counter-strike.lua.
local MODULES = {
    'engine/constants',
    'gamemodes/counter-strike/rules',
    'gamemodes/counter-strike/weapons',
    'engine/generated',
    'engine/state',
    'gamemodes/counter-strike/state',
    'engine/helpers',
    'engine/players',
    'gamemodes/counter-strike/economy',
    'gamemodes/counter-strike/grenades',
    'engine/viewmodel',
    'gamemodes/counter-strike/rounds',
    'gamemodes/counter-strike/combat',
    'gamemodes/counter-strike/results',
    'engine/replay',
    'gamemodes/counter-strike/damage',
    'gamemodes/counter-strike/hostages',
    'gamemodes/counter-strike/ai',
    'gamemodes/counter-strike/net',
    'engine/map',
    'engine/water',
    'engine/chat',
    'engine/setup',
    'engine/frame',
}

for _, name in ipairs(MODULES) do
    local path = name .. '.lua'
    local src = getTextFromFile(path)
    if type(src) ~= 'string' or src == '' then
        debugPrint('Counter-Strike: cannot read ' .. path)
        error('missing module ' .. path)
    end
    local chunk, err = loadstring(src, '@' .. path)
    if not chunk then
        debugPrint('Counter-Strike: ' .. tostring(err))
        error(err)
    end
    chunk()
end
