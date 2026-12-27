-- Counter-Strike: rounds, buying, a bomb, hostages and bots on top of the engine. See engine/gamemode.lua for how a gamemode plugs in.
local dir = 'gamemodes/counter-strike/'
GM.register('counter-strike', {
    title = 'Counter-Strike',
    modules = {
        dir .. 'rules', dir .. 'sounds', dir .. 'weapons', dir .. 'state', dir .. 'economy', dir .. 'original', dir .. 'grenades', dir .. 'rounds', dir .. 'combat',
        dir .. 'results', dir .. 'achievements', dir .. 'damage', dir .. 'hostages', dir .. 'chatter_data', dir .. 'chatter', dir .. 'ai', dir .. 'net', dir .. 'hooks', dir .. 'hud',
        dir .. 'source_look',
        dir .. 'silencer',
        dir .. 'shield',
        dir .. 'teamrules',
        dir .. 'vip',
        dir .. 'escape',
        dir .. 'orders',
        dir .. 'presets',
        dir .. 'scoreboard',
        dir .. 'notices',
        dir .. 'source',
    },
})
