# Port Studio

`studio.py` sets up the game files, adds maps (GoldSrc or Source) and makes **addons**: a window (PyQt6) for players and people making
addons, and the same functions on the command line. An addon is a small mod for Psych Online that adds to the Counter-Strike mod: maps,
models, sounds, scripts, anything. The game reads the original files as they are (the `cstrike` and `valve` folders, `.bsp` maps), so nothing
is converted.

    pip install PyQt6                                             (the window only; the command line needs nothing)
    python dev-tools/studio.py                                    the window: Start, Maps, Addons, Help
    python dev-tools/studio.py status                             are the cstrike and valve folders there?
    python dev-tools/studio.py import "C:/.../Half-Life"          copy cstrike + valve from an install (DLLs and icons are left out)
    python dev-tools/studio.py map add my_map.bsp [--nav f.nav] [--wad-dir DIR] [--mod DIR]
    python dev-tools/studio.py map list | map remove NAME | map register     (register = every map of cstrike/maps into Freeplay)
    python dev-tools/studio.py where [DIR]                        which mods folder of Psych Online it would use
    python dev-tools/studio.py addon new "My Addon" [--in DIR] | addon zip --mod DIR --url https://... | addon bump --mod DIR

**Create addon** (the button at the top of the window, or `addon new`) makes the addon in Psych Online's `mods` folder with everything set up
(`pack.json`, week file, loader scripts, icon, `cstrike/maps`, a copy of the tutorial). The folder is found by itself (the usual places: next to
the app, Downloads, Desktop, Documents, Games, the drives), and it is remembered. If it is wrong, give it anything near Psych Online: the
`PsychOnline.exe`, its folder, the `mods` folder, a mod inside it, or a folder that holds it (Downloads); a typo with quotes or a dropped
file is fine too. A zip is refused with the way out, and a name like `My cool addon!` becomes the folder `My_cool_addon` (players see the
words). A name that is taken gets `_2`.

Adding a map copies the `.bsp`, its `.nav` (bots) and the `.wad` files it asks for into the mod's `cstrike` folder, writes its chart
`data/<map>/<map>.json` (plus `load-cs.lua` in an addon) and its line in the week file (`weeks/cstrike-maps.json`, or the addon's own), so it is in
Freeplay at once. The game does the same when a map starts (`engine/raw/custom.lua`); Studio only does it ahead of time. Without `--mod` the
Counter-Strike mod next to `dev-tools` is used. `studio_core.py` is the logic with no window in it.

**Stand-alone app** (build on each system you want it for; PyInstaller does not cross-compile). No data files to bundle: `studio_assets.py` holds
the addon loader and icon (`doctor` says when it differs from `mod-template/data/my_map/load-cs.lua`):

    pip install PyQt6 pyinstaller
    cd dev-tools
    pyinstaller --noconfirm --windowed --name PortStudio studio.py          (output: dev-tools/dist/PortStudio/)

Put the app in Psych Online's folder (or next to the `Counter-Strike` folder), or just run it anywhere: it looks for Psych Online itself.

# How the mod works

There is nothing to convert or bake. The game reads the files of Counter-Strike 1.6 as they are, while it runs.

## The original game files

Put the `cstrike` and `valve` folders of Counter-Strike 1.6 in the folder of the mod, next to `images` and `scripts`:

    mods/Counter-Strike/cstrike/maps/de_dust2.bsp
    mods/Counter-Strike/cstrike/cstrike.wad
    mods/Counter-Strike/valve/halflife.wad

`cstrike` goes first, then `valve`, whatever the capitals of a name. Without the folders the game starts no map and says so.

| from the game | what it becomes |
|---|---|
| `maps/<map>.bsp` | walls, textures, lightmaps, collision, doors, lifts, crates, triggers, water, ladders, zones, sounds in the map |
| `maps/<map>.nav` | where the bots can walk, the names of places, the letters of the bomb sites. Without it: no bots |
| `*.wad` | the textures a map keeps outside its `.bsp`, bullet holes and blood (`decals.wad`) |
| `overviews/<map>.txt`, `.bmp` | the minimap. Without it: drawn from the floors |
| `gfx/env/*.tga` | the sky |
| `models/**.mdl` | players, hostages, weapons in both views, shells, debris, grenades, the bomb |
| `sprites/*.spr`, `hud.txt`, `weapon_*.txt` | the HUD, explosions, smoke, glows, the scope |
| `sound/**.wav`, `sound/materials.txt` | every sound, and what a floor or wall is made of |
| `resource/cstrike_english.txt` | prices, round-end lines and other texts |
| `autobuy.txt`, `rebuy.txt`, `BotProfile.db`, `BotChatter.db` | what they are in the game |

The code is `engine/raw.lua` (finding and reading files, pictures, sounds) with one file per kind in `engine/raw/`: `bsp`, `world`, `mesh`, `mdl`,
`players`, `viewmodels`, `sprites`, `sounds`, `custom`. The game asks for a thing by a key, `RAW.get('text', 'maps/de_dust2/mesh.txt')`, and gets it out
of the original files; there are no files with those names. A part that fails says so on the screen and the game goes on without it.
`RAW.finish()` closes the files and drops the big tables when the map stands. `engine/original.lua` (global `OG`) reads the text files.

**No `sound` folder?** `sounds/cstrike/` holds the same sounds as `.ogg` and is used for what `cstrike/sound` and `valve/sound` do not have. With both
of those in place, `sounds/cstrike` can be deleted.

**What the mod draws itself**, because 1.6 has no picture of it: `images/hud_source.png` (the look of Counter-Strike: Source, `hud_source.py`),
`images/props.png` (`bake_props.py`), the achievements (`make_achievements.py`) and the icons of Freeplay.

## Your own maps

Put `<name>.bsp` in `cstrike/maps`, its `.nav` next to it and its `.wad` files in `cstrike`. It shows up in Freeplay after any map was started once
(`engine/raw/custom.lua` writes an empty chart and `weeks/cstrike-maps.json`). To share a map as a mod that downloads by itself, see
`mod-template/ADDON_TUTORIAL.md`.

What a map is played as follows from its entities. An optional `data/<map>/map.txt`, written by hand, says otherwise:

    @gamemode
    sandbox
    @mode
    elim
    @weapons
    weapons/ak_rapid

`@mode` is `bomb`, `hostage`, `vip`, `escape` or `elim`; `@gamemode` the id of a gamemode; `@weapons` extra weapons, one path per line.

Which bomb site is A is taken from, in turn: the places in the `.nav`, a `{siteA` / `{siteB` sign near it, the name of the target it blows up, and only
then the order of the brushes.

## Code layout (engine / gamemode)

`Counter-Strike/scripts/counter-strike.lua` is only a loader (keep its name: addons start the game through it). It reads the engine
modules with `getTextFromFile` and runs them in ONE Lua state, in the order of its `MODULES` table; their top-level names are shared
globals, which is how they see each other (PEO's own `require` would start a new state). Write top-level names without `local`
(a `local` is private to its file).

- `engine/` is the GoldSrc/Source side: constants, state, helpers, players, first-person view model, replays, net entry point, map
  loading, chat and commands, setup and the frame loop. `engine/bsp_world.lua` draws the map and everybody in it.
- `gamemodes/<id>/` is a game on top. `init.lua` registers it and lists its `modules`; `hooks.lua` plugs into the engine.
  `gamemodes/counter-strike/` is Counter-Strike: rules, weapons, economy, grenades, rounds, combat, damage, hostages, bot AI, net
  messages.

`engine/gamemode.lua` describes the gamemode API and lists every hook (`GM.call('afterMe', dt)` etc.). A map picks its gamemode with a
`@gamemode` section (then the id on the next line) in `data/<map>/map.txt`; the default is `counter-strike`. A mod can bring its own
`gamemodes/<id>/` folder. Still shared with Counter-Strike, to be separated later: the network state (`sendState`, `authoritySid`,
bots) and the weapon table.

### Weapons

The weapons of a gamemode are one list (`gamemodes/counter-strike/weapons.lua`); the position in it is the weapon's id. A map can
bring more: add a `@weapons` section to its `data/<map>/map.txt` (one path per line, e.g. `weapons/ak_rapid`) and ship `weapons/<name>.lua`
files that return a weapon table. `base = 'ak47'` copies what you leave out and reuses that weapon's models and animations
(`view = 'ak47'` borrows only the models); `buy = 'Rifles'` puts it in the buy menu. A broken file is reported in the log and skipped.
`mod-template/weapons/ak_rapid.lua` is an example, `engine/weapons.lua` lists the fields. A model of its own is not
supported yet.

## Sandbox gamemode

`gamemodes/sandbox/` is Counter-Strike without the game: no rounds, scores, timer or bomb. You respawn a couple of seconds after you
die, the buy menu opens anywhere and is free, bots are added with `/bot_add`, and the rules are console variables you change while
playing. Pick it for a map in its `data/<map>/map.txt`:

    @gamemode
    sandbox

Today it is built on the shooter code in `gamemodes/counter-strike/` (weapons, shooting, damage, bots, grenades) and replaces only the
round rules: `gamemodes/sandbox/rules.lua` (the cvars and the rule overrides), `hooks.lua` (respawns, endless money/ammo, host tick) and
`commands.lua`. The overrides use three small seams in the Counter-Strike code that any gamemode can replace: `buyAllowed()`,
`teamAllows(want, team)` and `canHurt(team, owner, target, isNade)`.

Commands (type `/help` in the game; `/cvarlist` lists every setting with its value). Online, the host's settings apply to the whole
room, and commands that change you need `sv_cheats 1` (the sandbox turns it on by default):

- You: `give <weapon|all>`, `impulse 101`, `ammo`, `armor N`, `helmet 0|1`, `health N`, `heal`, `respawn` (`respawn all` for the host),
  `setpos X Y Z [YAW]` / `tp`, `savepos` / `loadpos`, `noclip`, `god`, `notarget`, `fov N`, `cl_showpos 0|1`, `kill`, `status`, `echo`.
- Movement (GoldSrc names): `sv_gravity`, `sv_friction`, `sv_accelerate`, `sv_airaccelerate`, `sv_stopspeed`, `sv_maxspeed`, plus
  `sb_speed` (a multiplier), `sb_jump` and `sb_aircap`. `host_timescale` speeds the game up or slows it down.
- Rules: `mp_friendlyfire`, `sv_infinite_ammo 0|1|2`, `sb_money`, `sb_buyanywhere`, `sb_respawn SEC` (`-1` = never on your own),
  `sb_armor`. `sb_defaults` puts everything back.
- Bots: `bot_add`, `bot_kick`, `bot_kill`, `bot_stop`, `bot_difficulty`, `bot_dont_shoot`, `bot_knives_only`, `bot_pistols_only`,
  `bot_quota N` (keep N bots, -1 = off), `bot_defer_to_human` (bots leave the bomb and the hostages to humans).
- World: `cleanup` (grenades, smoke, tracers, props gone, doors shut), `restart`.
- Props (host): `prop box|barrel|explosive`, `prop_remove` (the one you look at) or `prop_remove all`. They slide, fall and tumble when
  somebody shoots them, blows something up next to them or walks against them. 24 at most, 8 moving at once (`engine/props.lua`). In the other
  gamemodes the host switches them on with `sv_props 1`; there they are back in their place every round. Their picture is drawn by
  `python dev-tools/bake_props.py`.

In the game, `/gamemode <id>` switches while playing (`/gamemode` alone shows the current one): the host's choice for the whole room,
everything of the new gamemode is loaded fresh and the match starts over on the same map (bots are replaced by the new gamemode's, scores
reset). A gamemode can tidy up in a `shutdown` hook; sandbox puts the speeds, cvars and cheats back. The host re-sends the gamemode every
few seconds, so players who join later follow.

A new gamemode can start the same way: copy `gamemodes/sandbox/`, keep the module list, and change the rules.

## Performance notes

- **No garbage in hot paths.** Lua's garbage collector pauses the game when it runs, and it runs when the heap has doubled, so anything that
  builds tables every frame shows up as a stutter every few seconds. `BSP.trace` (movement, bots' line of sight, shots: ~2,400 calls a
  second) used to build two tables per call (about 2 MB of garbage a second, a collection every ~6-9 s); it now hands out the result from a
  ring of 32 tables. **A trace result is only valid until 32 more traces: read what you need from it straight away, do not store it.**
- **Loading.** A map is read from its `.bsp` in about a second. The roughly 1000 poses of a body are not worked out while loading: each one is made
  the first time somebody shows it. A first-person model is read when the map loads, one weapon a frame.

## Models

`engine/raw/mdl.lua` reads an `.mdl` (bones, animations, skins). Every pose of a player is a small mesh in the video memory; the game swaps the mesh of a
soldier's legs and body when the pose changes, so ten players cost about 20 draw calls and no skinning. Between the keyframes there are 3 to 5
in-between poses (`BL` in `engine/players.lua`), so a stride has 24 to 48 steps.

**In the hand of others.** Every `p_*.mdl` is put in the space of the right hand; `engine/raw/players.lua` works out where that hand is in each of the 32
torso poses and 25 pitches, and `w3Body` in `engine/bsp_world.lua` hangs the weapon there. The weapon id is the index in the weapons table - 1.

**First person.** A vertex has one bone, but about a third of the triangles join different bones, so a view model cannot be cut into rigid pieces. The
vertices of a frame are worked out on the processor when it is shown, and mixed with the next one. `RAW.VIEWS` in `engine/raw/viewmodels.lua` lists the
model and the clips of each weapon; the clips without the silencer are its `off` table.

## Circular minimap

The minimap is a circle that scrolls and turns with you (`shaders/radar.frag`, `updateRadar`). It zooms out while you run and eases back in when you stop.
Its picture is the map's own from `overviews/`, else one drawn from the nav areas or the floors (`engine/raw/world.lua`).

## The VIP, safety zones and escape zones

| section of `RAW.world(map)` | from | row |
|---|---|---|
| `vipzone` | `func_vip_safetyzone` | box `x0 y0 z0 x1 y1 z1`: the VIP wins the round in one |
| `vipstart` | `info_vip_start` | `x y z yaw`: where the VIP spawns (the first row counts) |
| `escapezone` | `func_escapezone` | box: every terrorist has to reach one |

## The bomb (C4)

The C4 is an item like in the game. It is weapon 30 (`W_C4`, slot 5, key 5), one Terrorist carries it, and it is planted by holding the
trigger with it out (`CC4::PrimaryAttack`): on a bomb site and on the ground, the check repeats every 0.3 s, the bomb is down after 3 s
(a little over, as in the game), letting go or leaving the site or the ground cancels it, and you cannot move while arming. G throws
it, as does dying: the backpack leaves at 400 units/s like a `MOVETYPE_TOSS` entity, stops where it first touches the floor, and only
then can a living Terrorist pick it up by standing on it (so the thrower does not get it back). A Terrorist who lives to the next round
keeps it. The planted bomb follows `CGrenade::C4Think` (beep waves `c4_beep1`..`5`, the first after 0.5 s, a new wave after fuse / 4 s
and 10 % sooner each time, a beep every 1.4 s, heard 1000 / attenuation units away), the blast is 500 damage over 1750 units (500 * 3.5)
with the damage falling off linearly and walls stopping it, and defusing takes 10 s, or 5 s with a Defuse Kit ($200, Counter-Terrorists).

## Doors, movers and triggers

- **Doors and buttons**: `func_door` (lifts too) and `func_door_rotating` have meshes of their own, tagged with a door id. Doors without a name open when
  touched, "use only" doors and buttons with E, named doors by their button or trigger; `wait` closes them (-1 stays open), a door that hits somebody
  turns back, lifts carry who stands on them. Every player's game moves the doors itself; E goes over the network (`O|U|...`) and the host sends a
  snapshot every 2 s (`O|S|...`).
- **Crates, fans, flying things** (`engine/movers.lua`): `func_pushable` by whoever walks into it (the host's `KM` message settles where it is),
  `func_rotating` and `func_tracktrain` by the shared clock.
- **The rest of the triggers**: `multi_manager`, `trigger_relay`, `trigger_auto`, cameras, explosions, `trigger_hurt`, sparks, sounds.
  `logicRows` in `engine/raw/world.lua` reads them from the map.

## Breakables (glass, vent grates, crates)

`func_breakable` follows `CBreakable` of the GameDLL: bullets, knife and explosions hurt it, a shot goes on through it once it breaks,
and every break plays the material's bust sound and throws `TE_BREAKMODEL` debris exactly like the engine's `R_BreakModel`
(a shard per 12x12 units of surface, at most 100, random spin and speed, slow gravity, bounce, rest on the floor, fade out after 2.5
to 3.5 s; glass shards half transparent). Also from the game: the shard sound on every hit that does not break it, spawnflag 2 (breaks
when run into) and 4 (breaks when stood on, after 0.1 s), grenades shatter anything see-through they touch, `explosion directed`
and `explodemagnitude` (an exploding crate), and every bot within 1100 units hears a break. Bots shoot or knife a breakable that is in
their way, and see through glass like in the game (`ignore_glass`); unbreakable glass still blocks sight.

A brush with rendermode 2 (texture) and a renderamt below 255 is drawn see-through, one with rendermode 5 (additive: light rays) is added to what is
behind it. Those only a trigger or the bomb breaks come last in the list; a `break` row of the map's logic does it.

## Bot AI (gamemodes/counter-strike/ai.lua)

One global table `AI`.

- **Team plans** (`AI.newRound`, rerolled every round): Terrorists on bomb maps rush / execute (stage, then go together, flashes first) /
  split / default (map control, then execute) with a carrier, escorts and sometimes a lurker; Counter-Terrorists spread over A, B and
  mid with distinct hold spots, rotate on contact, and retake together (stage, smoke + flash, one defuser, the rest cover).
  Hostage maps: Terrorists guard / ambush / cover the rescue zone / hunt and chase a taken hostage; Counter-Terrorists rush or sweep,
  with one rescuer per hostage and escorts. Other modes: hold or hunt.
- **Tasks** (`AI.runTask`): route, goto, hold, wait, plant, defuse, hostage, lead, escort, roam. Plans only hand out tasks; the team
  brain (`AI.tick`, 4x a second) releases staged groups, replaces a dead carrier or defuser and reacts to the bomb going down.
- **The queue** (`AI.later`, `AI.routeFor`): anything that searches routes or looks for places waits there, one job or one search a frame,
  also during freeze time. `routeFor(from, x, y, z, n, fn, bot)` calls `fn(bot, routes)` when they are ready; `AI.head` sends everybody
  straight to the goal until then. A new round drops what is left. `BSP.routes` runs in a coroutine for this: nothing in it may call the game.
- **VIP and escape maps**: `planGuards` (a column sweeps the way, then the VIP follows), `planBlock` (guard the zone, wait along the way,
  one goes hunting), `planEscape`.
- **Radio orders** (`orders.lua`): what a human says on the radio menu becomes a task for a few bots near him, with an answer.
- **Senses**: field of view, `AI.noise` (hooked into gunfire, running footsteps, grenades, plant and defuse), radio sharing.
- **Combat** (`AI.fight`): reaction time, aim error, burst control, counter-strafing, pistol swap, retreat to cover, all scaled by
  the bot's skill; `/bot_difficulty 0-3`.
- **Navigation helpers** in `engine/bsp_world.lua`: `routes` (alternative routes by penalising used areas), `holdSpot` (a place with a
  view of a point), `coverSpot`, `siteSpots`, `randomSpot`, `pathDist`, and `markBad` (a stuck bot makes routes avoid that area).
- **The bomb is an item**: one Terrorist carries it (picked at round start), `G` drops it, a dead carrier drops it where he died, any
  Terrorist (bots too) picks it up by walking over it, and only the carrier can plant. Bots pick up and re-plant a dropped bomb.
- **Ladders**: nav files carry no ladders, so each `func_ladder` is joined to the nav areas at its two ends and bots path over it. Ladders whose top has
  no room to stand are for players only.
- **Profiles** (`BotProfile.db`): a bot's name picks its profile (Default, then its templates, then its own lines): skill, aggression, teamwork, reaction
  time and what it tries to buy first. `/bot_profiles 0` (host) gives random bots instead.
- **Bots are the host's**: `/bot_add [n] [ct|t]`, `/bot_kick [ct|t|all]`, `/bot_stop [0|1]`, `/bot_status`, `/bot_difficulty 0-3`,
  `/bot_info`. The room's host simulates them and sends snapshots, shots, grenades and deaths to everybody else.

## Sprites and HUD

`engine/raw/sprites.lua` makes one sheet for the explosions and smoke, one for the glows and sprites a map places itself (drawn by `engine/lights.lua`),
one for bullet holes, blood and shells (`engine/fx.lua`) and the HUD: digits, icons, death notices, weapon list and pain marks, cut out of `640hud*.spr` as
`hud.txt` and `weapon_*.txt` say, with the ones of `images/hud_source.png` (names with `S_` in front) under them. `mkIcon(tag, name, x, y, color, scale)`
and `setIcon(tag, name)` in `engine/helpers.lua` show one. A module adds an icon to the left side with `table.insert(STATUS_ICONS, ...)`.

## Textures and lightmaps

`engine/raw/mesh.lua` puts every texture of a map once on a page, with a wrapped border; faces that repeat it are cut along the repeat lines. The lightmaps
have a page of their own, in full colour. Every lit face is drawn twice: the texture times 1.75, then the lightmap multiplied over it (`/lightmap 0` turns
that off). A mesh header is `page vertices indices door kind alpha`, with kind 0 plain, 1 lit, 2 water, 3 glass, 4 light rays; a mesh whose texture moves
has more numbers after it (see the top of the file).

## Surface materials

What a wall or floor is made of decides the footsteps, the sound of a bullet in it, and how much of the bullet comes out at the other side
(`engine/materials.lua`: `MAT.at` for the floor under a point, `MAT.hit` for a trace result, the `impact` hook for every bullet in a wall). The letters come
from the texture names and `sound/materials.txt`; without that file they are guessed from the names. de_dust, de_dust2 and de_storm really are all
concrete in the original too.

## Water

`func_water` and the water of the world follow `pm_shared.c` (PM_CheckWater, PM_WaterMove, PM_CheckWaterJump, the swimming part of PM_Jump) and
`CBasePlayer::WaterMove` (12 seconds of air, then 3-4-5 damage a second, given back when you breathe). The fog colour and density come from the palette of
the water texture. Not done: the wave of the surface itself (WaveHeight), moving water, currents, slime and lava damage.

## Sounds

What the game plays and when is in `gamemodes/counter-strike/sounds.lua`; a missing file is skipped.

**How they sound.** `engine/helpers.lua` mixes like GoldSrc: the volume falls in a straight line with the distance (up and down counts too)
and left/right is the angle. 32 sounds with a place play at once; one more takes the voice of the quietest. Your own ones never make room.

**Rooms.** The `env_sound` entities of a map (GoldSrc's room types 0-28).
Few Counter-Strike maps have them: `cs_siege` is full of them. `engine/reverb.lua` plays the echo with OpenAL's reverb, `/room_off 1` switches it off (for yourself).

## Achievements

`make_achievements.py` builds the Counter-Strike: Source achievements for Psych Online's achievement system from one catalog
(the `CATALOG` calls at the top of the script): `Counter-Strike/data/achievements.json`, the icons in
`Counter-Strike/images/achievements/` and `Counter-Strike/ACHIEVEMENTS.md` (what is done, what is TODO and why, what could not be
verified). The tracking code is `gamemodes/counter-strike/achievements.lua`. To add one: add a line to the catalog, run the script, and
call `ACH.unlock('<id>')` (or `ACH.add('<id>', n)` for a counter with `max=`) where it happens. Icons that exist are never overwritten, so
you can drop your own 150x150 PNGs in; `--force-icons` redraws the placeholders.

## Forcing an update

`python dev-tools/bump_version.py` adds one to the `GoldSrcVersion` in every chart. Psych Online then offers everybody else the new version.
