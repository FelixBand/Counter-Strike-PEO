A Counter-Strike 1.6 port built as a Psych Online mod.

Controls
WASD: move        Shift: walk (silent)      Ctrl: crouch
Space: jump       Mouse: aim                Left click: fire
Right click: AWP scope                      R: reload
E: plant / defuse
1-4: USP, AK-47, M3, AWP                    Q: last weapon
Z: scoreboard (Tab also works offline)

Bot commands (enter in chat)
/bot_add [count] [ct|t]    Add bots to the less-populated team by default
/bot_kick [ct|t|all]       Remove bots
/bot_stop [0|1]            Toggle bot movement, or set it explicitly
/bot_status                Show the current bot roster

Only the multiplayer host can change bots. The total bot limit is 16.

Everyone in an online match needs the same version of the mod.

How it renders
The map is raycast in shaders/cs3d_v3.frag. First-person weapons are sprites
baked from the GoldSrc view models with the original camera placement. Players
are animated billboards with 12 view directions and separate leg and torso
layers. See dev-tools/README.md to rebuild them.

Not implemented yet
Knife, grenades, buy menu, money, player aim pitch, GoldSrc BSP maps.
bl_map.png is still the raycaster's map data texture.
