-- Sandbox: the Counter-Strike world and weapons without the Counter-Strike game. No rounds, no scores, no timer, no bomb:
-- you respawn a moment after you die, the buy menu works anywhere and costs nothing, and a lot of commands from Counter-Strike,
-- GoldSrc and Garry's Mod let you change the rules while you play (type /help, or /cvarlist for the settings).
--
-- For now it is built on the shooter code in gamemodes/counter-strike/ (weapons, shooting, damage, bots, grenades), and replaces
-- the round rules, which are the part that makes Counter-Strike a game. That code moves into the engine later.
-- A map picks this mode with "@gamemode" and the line "sandbox" in its data/<map>/map.txt.
local cs = 'gamemodes/counter-strike/'
local dir = 'gamemodes/sandbox/'
GM.register('sandbox', {
    title = 'Sandbox',
    noTeams = true,                   -- no Terrorists and Counter-Terrorists: everybody is on his own (engine/players.lua: allied, hostile)
    anyModel = true,                  -- every character model there is can be worn (in Counter-Strike only the ones of the game)
    modules = {
        cs .. 'rules', cs .. 'sounds', cs .. 'weapons', cs .. 'state', cs .. 'economy', cs .. 'grenades', cs .. 'rounds', cs .. 'combat',
        cs .. 'results', cs .. 'achievements', cs .. 'damage', cs .. 'hostages', cs .. 'ai', cs .. 'net', cs .. 'hooks', cs .. 'hud',
        cs .. 'source_look',
        cs .. 'silencer',
        cs .. 'shield',
        cs .. 'presets',
        cs .. 'scoreboard',
        cs .. 'notices',
        dir .. 'rules', dir .. 'hooks', dir .. 'commands',
    },
})
