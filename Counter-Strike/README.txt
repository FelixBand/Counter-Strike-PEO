A Counter-Strike 1.6 port built as a Psych Online mod.

Controls
WASD: move          Shift: walk (silent)      Ctrl: crouch        Space: jump
Mouse: aim          Left click: fire / slash / hold to cook a grenade, release to throw
Right click: AWP scope, or knife stab       R: reload
B: buy menu (during freeze time and the first 20 seconds of a round), then number keys
1-4: primary / pistol / knife / grenades (press again to cycle inside a slot)
Mouse wheel: through everything you carry      Q: last weapon
E: plant / defuse the bomb, or use a hostage (hostage-rescue maps)
Z: scoreboard      Tab: chat (commands below)

Money: $800 to start; +300 per kill (+1500 with the knife); win $3250 (bomb $3500), lose $1400 (+500 per loss in a row).
Weapons: USP, Glock 18, Desert Eagle, M3, MP5, AK-47 (T), M4A1 (CT), AWP, knife, HE / flash / smoke grenades, kevlar + helmet.

Match length: the song no longer decides it. Play forever (default) or set limits (host in online games):
  /mp_maxrounds N   /mp_winlimit N   /mp_timelimit MINUTES   /mp_roundtime SEC   /mp_freezetime SEC   /mp_startmoney N   /endmatch
Test commands: /noclip /god /money N /give <weapon> /kill /pos /restart /bot_stop /sv_cheats 1 (online: host) /models 1 /help

Maps (Freeplay > pick the song): de_dust2 and 21 more, converted from the real BSP files. Bomb maps (de_), hostage rescue (cs_) and
as_oilrig (played as a team deathmatch: the VIP objective is not implemented). Missing textures show as tinted checkers: see
dev-tools/wads_needed.txt for the WAD files that fix them.

Sound is positional: shots, steps, grenades and the bomb pan left/right and fade with distance.

How it renders
Maps are real BSP geometry in an Away3D view (maps/bsp_world.lua). First-person weapons are sprites baked from the GoldSrc view
models. Players are animated billboards with 12 view directions and separate leg and torso layers; /models 1 switches to real 3D
meshes (experimental, needs dev-tools/bake_meshes.py output). See dev-tools/README.md.

Not implemented yet
Bomb carrier drop/pickup, defuse kits, weapon drops, VIP mode, hostage damage, friendly fire.
bl_map.png is still the old raycaster's map data texture (the original "counter-strike" song).
