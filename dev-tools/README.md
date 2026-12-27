# GoldSrc Studio

`studio.py` is the one tool for everything here: a window for people making addons, and the same functions on the command line for
development. The other scripts in this folder (`bsp2port.py`, `bake_*.py`...) are its parts; you can still run them directly.

    python dev-tools/studio.py                                    the window
    python dev-tools/studio.py map add my_map.bsp --mod mods/MyAddon [--nav f.nav | --no-nav] [--wad-dir DIR]
    python dev-tools/studio.py map list | map remove NAME
    python dev-tools/studio.py addon new MyAddon --parent mods/   | addon zip --mod mods/MyAddon --url https://...
    python dev-tools/studio.py task list                          import-assets, bake-all, make-radars, convert-folder ...
    python dev-tools/studio.py doctor                             what is installed

Needs `pip install numpy pillow` (and tkinter for the window: on Debian/Ubuntu `sudo apt install python3-tk`). With no `--mod` the
Counter-Strike mod next to dev-tools is used. **First setup for the model bakers:** `task run import-assets --param cstrike=<your
Counter-Strike 1.6 cstrike folder>` (replaces the old PowerShell scripts), then `task run bake-all`.

The app finds the map's `.nav` next to the `.bsp` (the window asks what to do when there is none: convert without bots, or pick one),
looks for the `.wad` texture files beside the map and in the usual Steam folders, finds the mod's week file (asks which when there are
several), and writes the map, the chart, the loader and the Freeplay entry. `studio.py` exits 0 when fine, 1 on an error, 2 when it needs
an answer it cannot ask for.

**Stand-alone app for players:** `python dev-tools/build_app.py` (needs `pip install pyinstaller`) makes a Windows exe / macOS app / Linux
binary, on whichever system you run it. PyInstaller does not cross-compile, so build on each system (a GitHub Actions matrix does this).

---

# The original game files, without converting

Put the `cstrike` and/or `valve` folder of your own Counter-Strike 1.6 in the folder of the mod, next to `maps`, `images` and `scripts`:

    mods/Counter-Strike/cstrike/maps/de_dust2.bsp
    mods/Counter-Strike/cstrike/cstrike.wad
    mods/Counter-Strike/valve/halflife.wad

The game then reads them as they are, and nothing has to be converted. `.gitignore` keeps both folders out of the repository.

- **An original file wins over its converted one.** What is not there, or is broken, comes from the converted files as before, so one folder
  alone works too. Without the folders nothing changes.
- **Your own maps:** `cstrike/maps/<name>.bsp`, with its `.wad` files in `cstrike`. A new map shows up in Freeplay after any map was started once.
  Bots need a `<name>.nav` next to it.
- **Still converted:** `hud.png`, `scope.png` and the stereo sounds.

The code is `engine/raw.lua` (finding and reading files, pictures, sounds) with one file per kind in `engine/raw/`. A part that fails turns itself
off, and says so on the screen: its files then come converted. `RAW.finish()` closes the files and drops the big tables when the map stands.

**Rules from the original text files** (`engine/original.lua`, global `OG`): `autobuy.txt` and `rebuy.txt` (what `/autobuy` and `/rebuy` buy, and in what
order), the prices of the buy menu and the round-end titles of `resource/cstrike_english.txt`. Without the `cstrike` folder `OG` answers nil and the
code keeps its own numbers, so nothing changes for a mod that ships converted files only.

**Bots from `BotProfile.db`**: a bot's name picks its profile (Default, then its templates, then its own lines, like the game's profile manager):
skill, aggression, teamwork, reaction time and `WeaponPreference` (what it tries to buy first). The host picks bot ids whose name is a profile of
the current `/bot_difficulty`, once per game. `/bot_profiles 0` (host) brings the old random bots back.

---

# Asset tools

These read assets from your own Counter-Strike 1.6 installation.

## Code layout (engine / gamemode)

`Counter-Strike/scripts/counter-strike.lua` is only a loader (keep its name: addons start the game through it). It reads the engine
modules with `getTextFromFile` and runs them in ONE Lua state, in the order of its `MODULES` table; their top-level names are shared
globals, which is how they see each other (PEO's own `require` would start a new state). Write top-level names without `local`
(a `local` is private to its file).

- `engine/` is the GoldSrc/Source side: constants, state, helpers, players, first-person view model, replays, net entry point, map
  loading, chat and commands, setup and the frame loop. `engine/generated.lua` is rewritten by `bake_assets.py`.
- `gamemodes/<id>/` is a game on top. `init.lua` registers it and lists its `modules`; `hooks.lua` plugs into the engine.
  `gamemodes/counter-strike/` is Counter-Strike: rules, weapons, economy, grenades, rounds, combat, damage, hostages, bot AI, net
  messages.

`engine/gamemode.lua` describes the gamemode API and lists every hook (`GM.call('afterMe', dt)` etc.). A map picks its gamemode with a
`@gamemode` section (then the id on the next line) in `world.txt`; the default is `counter-strike`. A mod can bring its own
`gamemodes/<id>/` folder. Still shared with Counter-Strike, to be separated later: the network state (`sendState`, `authoritySid`,
bots) and the weapon table.

### Weapons

The weapons of a gamemode are one list (`gamemodes/counter-strike/weapons.lua`); the position in it is the weapon's id. A map can
bring more: add a `@weapons` section to its `world.txt` (one path per line, e.g. `weapons/ak_rapid`) and ship `weapons/<name>.lua`
files that return a weapon table. `base = 'ak47'` copies what you leave out and reuses that weapon's models and animations
(`view = 'ak47'` borrows only the models); `buy = 'Rifles'` puts it in the buy menu. A broken file is reported in the log and skipped.
`CS-Addon-template/weapons/ak_rapid.lua` is an example, `engine/weapons.lua` lists the fields. Custom view models need baking and are
not supported yet.

## 2. Bake the animation data

```
pip install numpy pillow
python dev-tools/bake_assets.py
```

No Blender needed. The baker writes:

- `images/cstrike/generated/fx/muzzle.png` (three pictures of each of the two muzzle flash sprites; which one, how big and where is in `VIEW_DATA`)
- the sounds the weapon animations name
- the block between the `GENERATED` markers in `engine/generated.lua` (the first-person clip table `VIEW_DATA` and `LEG_DZ`;
  don't edit that block by hand)

The players and weapons are 3D meshes, baked by the tools below.

`ffmpeg` on
PATH is needed for new sounds, read from `cstrike/sound/weapons/`. Existing
`.ogg` files are left alone.

## Converting maps

    python dev-tools/bsp2port.py de_dust2.bsp --wad cs_dust.wad --wad halflife.wad [--nav de_dust2.nav]
    python dev-tools/studio.py task run convert-folder --param folder=<maps> --param wads=<wad folder>

The `convert-folder` task converts every BSP below a folder. The game mode is read from
the map's entities: bomb sites (de_), hostages + rescue zones (cs_), otherwise elimination (as_oilrig) or, for a map that is not a CS map at all, sandbox.

Which bomb site is A is taken from, in turn: the nav places inside the site, `SITE_A` in `bsp2port.py`, a `{siteA` / `{siteB` sign
near it, the name of the target it blows up, the letters already in `world.txt`, and only then the order of the brushes. The converter
says so when it is a guess; swap the two letters under `@sites` then, that is kept.

When two WADs hold a texture with the same name, the WADs the map itself names win, and of those the one named last. The order on the
command line only matters for WADs the map does not name.
The `.nav` is optional: without it the map converts without bots and the radar is drawn from the floor geometry. Spawns: `info_player_deathmatch` = T, `info_player_start` = CT; maps without a proper set of both have their spawn points split between the teams (see `MAP_PACKS.md`).

## Sky boxes

A map's sky is the six images `gfx/env/<skyname>{rt,bk,lf,ft,up,dn}.tga` of your Counter-Strike install, named by the worldspawn's
`skyname` (a map without one gets `desert`, like the engine; a sky with a missing face falls back to `desert` too). `bsp2port.py`
bakes it while converting a map. For maps that are already converted:

    python dev-tools/bake_skies.py --folder <folder with the .bsp files> --game-dir <your cstrike folder>

(or the "Bake sky boxes" task in GoldSrc Studio). It writes `images/skybox/<sky><suffix>.png` and `maps/<name>/sky.txt`
(`<sky> <half edge of the sky cube>`); a map without `sky.txt` keeps the flat sky colour. The game draws the six faces as a cube that
follows the camera and never turns (xash3d-fwgs `gl_warp.c` / `ref_skybox.c`), so it shows only through the map's `sky` faces and has no parallax.

## Weapons and players

`bake_assets.py` rebakes view-model and player atlases (resumable: finished weapons are cached as `v_*.json`, `--force` redoes them).
Weapon ids in `script.lua` follow the order of `WEAPONS` in that file. Third-person pose classes: 0 pistol, 1 rifle, 2 shotgun,
3 sniper, 4 knife, 5 grenade; poses 52-61 are the two death animations, 62-65 the knife and grenade poses.

### Sandbox gamemode

`gamemodes/sandbox/` is Counter-Strike without the game: no rounds, scores, timer or bomb. You respawn a couple of seconds after you
die, the buy menu opens anywhere and is free, bots are added with `/bot_add`, and the rules are console variables you change while
playing. Pick it for a map by adding to its `world.txt`:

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

What a map is used for is chosen when you convert it: GoldSrc Studio has "Use this map as" under the map list, and the command line has
`studio.py map add my.bsp --use sandbox` (`auto` by default, `bomb`, `hostage`, `vip`, `escape`, `elim`, `sandbox`, or `gamemode:<id>`). An installed
map can be changed without converting it again: `studio.py map use my_map elim` or "Use as" on the Installed tab. Studio writes the
`@gamemode` and `@mode` sections of `world.txt` (and an `@uses` line listing what the map can be: an objective needs its entities).
`auto` follows the entities, and a map with no Counter-Strike objectives or spawns becomes a sandbox; a hand-edited `@gamemode` or
`@weapons` section survives converting the map again.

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
- **Loading.** Maps and models are text that the game's script engine parses: `models/players3d/t.txt` and `ct.txt` are about 19-20 MB each
  and are parsed on every map load; a map's `mesh.txt` is 1-7 MB; each first-person weapon model (1-3 MB) is parsed the first time that
  weapon is used. The console log shows how long each step took (`3D models t: ok 18 [12.3 s, 19.5 MB]`).

## 3D player models (groundwork)

    python dev-tools/bake_meshes.py

Writes every pose of a team as a small indexed mesh (`models/players3d/*.txt`, one skin atlas per team). In game there is one shared
Away3D geometry per pose, swapped on a soldier's two meshes (legs, body) when the pose changes. About 500
triangles per pose, so ten players cost ~20 draw calls and no skinning. 

## 3D weapons (first and third person)

    python dev-tools/bake_weapons.py            # p_weapons, hand matrices, first-person view models
    python dev-tools/bake_weapons.py --strip    # also cut the guns that are still baked into models/players3d/{t,ct}.txt
    python dev-tools/bake_viewmodels.py [usp ak47 ...]   # only the first-person models

Set `CS_MODELS=/path/to/cstrike/models` if the MDLs are not in `cstrike/models` of the mod folder.

**Third person.** The torso meshes no longer contain a gun (they used to have one per pose class, so an M4A1 showed an AK-47). Every
`p_*.mdl` is baked in the space of the player's right hand (`models/weapons3d/p_weapons.txt`, one atlas `p_weapons.png`), and
`models/weapons3d/hands_{t,ct}.txt` holds where the hand is for each of the 32 torso poses and each of the 25 pitch samples. The renderer
(`w3Body` in `maps/bsp_world.lua`) parents the weapon mesh of the soldier's weapon id to the torso mesh. The weapon id is the weapons
table index - 1 (stab counts as the knife), so adding a weapon means adding it to `WEAPONS` in `bake_assets.py` too. `--strip` checks
that every gun vertex it removes sits where the new weapon will be (the 0.1 unit tolerance is the vertex merging of `bake_meshes.py`).
`bake_meshes.py` writes gun-less torsos; the 7th number in the header of a player file marks that.

**First person.** `bake_viewmodels.py` writes `models/weapons3d/v_<key>.txt` and the atlas `v3d_<key>.png`. A GoldSrc vertex has one bone, but
about a third of the triangles join different bones, so the mesh cannot be cut into rigid pieces; instead the final vertex positions of
each animation frame are baked and the game copies one row into the vertex buffer per frame (no skinning at runtime). The frames are
those of `bake_assets.clip_frames` (the clips of `VIEW`, the same `first`/`count` as `VIEW_DATA`), which `updateViewModel` plays. The mesh
sits at the eye and is scaled by 0.5, with the lens' near plane lowered to 1 while a 3D weapon is shown (so it does not poke through walls).

**Silencers and the shield.** The USP, the M4A1 and the nine `shield/v_shield_*.mdl` have many more frames, so their files hold a matrix per
bone and frame instead of every vertex (fifth number in the first line = bones; `vmSkin` in `maps/bsp_world.lua` works a frame out the first
time it is shown). The clips without the silencer are the `off` table of `VIEW_DATA`; where the gun moves exactly as it does with it they share
the frames. The last line lists the vertices of the silencer, which are pulled into one point to hide it. `bake_weapons.py` also adds three
models after those of the weapons in `p_weapons.txt` (USP and M4A1 without silencer, the shield on the floor) and writes the
Counter-Terrorist upper bodies with the shield (`models/players3d/ct_shield.txt`, `hands_shield.txt`): 8 stances (`SHIELD.pose` in
`shield.lua`) standing and crouched, 5 pitches each. It needs `shield/v_shield_*.mdl`,
`shield/p_shield_usp.mdl` and `w_shield.mdl` next to the other models.

## Smooth animation (in-between poses)

    python dev-tools/bake_blends.py

The models only have 6-8 keyframes per stride, so `bake_blends.py` appends linearly blended poses after the keyframes in
`models/players3d/{t,ct,h0,h1}.txt` (3-5 per keyframe pair for the walk, crouch-walk and run cycles, both death animations and the
hostage cycles). The in-between poses reuse their keyframe's triangle list (`=N` instead of the index list). `script.lua` (`BL.*`)
then picks the pose nearest to the exact phase of the cycle every frame, so a stride is 24-48 steps instead of 6-8 and costs nothing
extra at runtime (still just a geometry swap). `bake_meshes.py` and `bake_hostages.py` run it for you. The pose layout in the script
and in `bake_blends.py` must stay in sync. Without the extra poses the game falls back to the keyframes on its own.

## Circular minimap

    python dev-tools/make_radars.py

The minimap is a circle that scrolls and turns with you (`shaders/radar.frag`, `updateRadar` in script.lua). It zooms out while you run
and eases back in when you stop. It samples `images/maps/<map>/radar_hi.png`, a 4x copy of `radar.png` that this script draws from the
nav rectangles (or, for maps without a nav mesh, the `@radar` floor rectangles) in each `world.txt` (`bsp2port.py` writes it for new conversions too). Without that file, or without the shader, the old
fixed radar picture is used.

## Hostage models

    python dev-tools/bake_hostages.py <cstrike>/models/hostage.mdl

Bakes the real hostage model (two skins, so hostages alternate between them) into `models/players3d/h0.txt`, `h1.txt` and
`images/cstrike/generated/models/h0.png`, `h1.png`: 28 poses (crouching while waiting, standing idle, walking, dying, flinching). Hostages are only
drawn as 3D models. `hostage01-08.mdl` are animation data and not needed.

## The VIP, safety zones and escape zones

    CS_MODELS=<cstrike>/models python dev-tools/bake_vip.py

Bakes the real `player/vip/vip.mdl` into `models/players3d/vip.txt` and `images/cstrike/generated/models/vip.png`, in the format of the
CT and T models. The game loads it only on maps whose `@mode` is `vip`.

`bsp2port.py` writes three sections for assassination (`as_`) and escape (`es_`) maps, only when the map has the entities:

| section | from | row |
|---|---|---|
| `@vipzone` | `func_vip_safetyzone` | box `x0 y0 z0 x1 y1 z1`: the VIP wins the round in one |
| `@vipstart` | `info_vip_start` | `x y z yaw`: where the VIP spawns (the first row counts) |
| `@escapezone` | `func_escapezone` | box: every terrorist has to reach one |

A map converted before has none of them: its VIP then only has to survive. Convert it again, or add the lines by hand.

## The bomb (C4)

The C4 is an item like in the game. It is weapon 30 (`W_C4`, slot 5, key 5), one Terrorist carries it, and it is planted by holding the
trigger with it out (`CC4::PrimaryAttack`): on a bomb site and on the ground, the check repeats every 0.3 s, the bomb is down after 3 s
(a little over, as in the game), letting go or leaving the site or the ground cancels it, and you cannot move while arming. G throws
it, as does dying: the backpack leaves at 400 units/s like a `MOVETYPE_TOSS` entity, stops where it first touches the floor, and only
then can a living Terrorist pick it up by standing on it (so the thrower does not get it back). A Terrorist who lives to the next round
keeps it. The planted bomb follows `CGrenade::C4Think` (beep waves `c4_beep1`..`5`, the first after 0.5 s, a new wave after fuse / 4 s
and 10 % sooner each time, a beep every 1.4 s, heard 1000 / attenuation units away), the blast is 500 damage over 1750 units (500 * 3.5)
with the damage falling off linearly and walls stopping it, and defusing takes 10 s, or 5 s with a Defuse Kit ($200, Counter-Terrorists).

The first-person C4 (`v_c4.mdl`), the one in the hand of other players (`p_c4.mdl`) and the bomb's clips (idle, draw, place, arm) are baked like
every weapon, so after pulling this change run the weapon bakers once:

    python dev-tools/bake_assets.py       # VIEW_DATA gets the C4 clips (Bake animation data)
    python dev-tools/bake_weapons.py      # v_c4 and p_c4 (Bake weapon models)

Until then the bomb works, you just do not see it in the hand.

## Breakables (glass, vent grates, crates)

`func_breakable` follows `CBreakable` of the GameDLL: bullets, knife and explosions hurt it, a shot goes on through it once it breaks,
and every break plays the material's bust sound and throws `TE_BREAKMODEL` debris exactly like the engine's `R_BreakModel`
(a shard per 12x12 units of surface, at most 100, random spin and speed, slow gravity, bounce, rest on the floor, fade out after 2.5
to 3.5 s; glass shards half transparent). Also from the game: the shard sound on every hit that does not break it, spawnflag 2 (breaks
when run into) and 4 (breaks when stood on, after 0.1 s), grenades shatter anything see-through they touch, `explosion directed`
and `explodemagnitude` (an exploding crate), and every bot within 1100 units hears a break. Bots shoot or knife a breakable that is in
their way, and see through glass like in the game (`ignore_glass`); unbreakable glass still blocks sight.

Glass is drawn see-through: `bsp2port.py` gives every brush entity with rendermode 2 (texture) and a renderamt below 255 the
mesh kind 3 (the translucent water path), one with rendermode 5 (additive: light rays) the kind 4, which is added to what is behind it, and the breakables row of world.txt carries that alpha, so **re-convert a map to get its
glass transparent** (maps converted before show it opaque, and treat material 0 breakables as glass for bots).

    python dev-tools/bake_gibs.py [Half-Life or cstrike folder]

Bakes `*gibs.mdl` into `models/gibs/<name>gibs.txt` + `images/cstrike/generated/models/gib_<name>.png` and converts `sound/debris/*.wav`
to `sounds/cstrike/debris/*.ogg` (needs ffmpeg). The dev app does it in "Bake break debris" (Import game files copies the sounds).
Without the models plain coloured shards fly instead; without the sounds a break is silent.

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
- **Navigation helpers** in `maps/bsp_world.lua`: `routes` (alternative routes by penalising used areas), `holdSpot` (a place with a
  view of a point), `coverSpot`, `siteSpots`, `randomSpot`, `pathDist`, and `markBad` (a stuck bot makes routes avoid that area).
- **The bomb is an item**: one Terrorist carries it (picked at round start), `G` drops it, a dead carrier drops it where he died, any
  Terrorist (bots too) picks it up by walking over it, and only the carrier can plant. Bots pick up and re-plant a dropped bomb.
- **Ladders**: `func_ladder` brushes are exported into `maps/<map>/world.txt` (`@ladders`, written by `bsp2port.py`; `--world-only`
  regenerates just that file). CS 1.6 nav files carry no ladders, so each ladder is joined to the nav areas at its two ends and
  bots path over it. Each row ends with the head nodes of the brush's own trees (point, standing, ducked), so a player touches
  the real brush and not its box; a file without them uses the box. Players go where they look and press, strafing works too, and Space
  pushes them off. Bots climb straight up or down. Ladders whose top has no standable spot are for players only.

- **Doors, buttons, triggers**: `func_door` (sliding, incl. elevators with angle -1/-2) and `func_door_rotating` (swinging about their
  `origin`) are no longer baked into the static map. `mesh.txt` tags their geometry with a door id (4th header field, vertices relative to
  the door's origin) and `world.txt` gets `@doors` (hull heads, pivot, travel, speed, wait, flags, sweep and rest boxes, name/target) and
  `@usables` (`func_button` and `trigger_multiple/once` that lead to a door). `--mesh-only` rewrites just those two files and keeps the
  atlases. In game: doors without a name open when touched, `use only` doors and buttons open with E, named doors are opened by their
  button/trigger, `wait` closes them (-1 stays open), a door that hits somebody reverses, elevators carry whoever stands on them, bots
  use buttons when they get stuck. Every client simulates the doors itself; E presses go over the network (`O|U|...`) and the host sends a
  snapshot every 2 s (`O|S|...`) to correct drift. Not done: door sounds, shoot-to-open doors, `multi_manager` chains (de_torn's pillar).
- **Crates, fans, the eagle**: `@movers` has a row per `func_pushable`, `func_rotating` (vertical axis) and flying `func_tracktrain`, with ids that
  go on after the doors' and the same kind of mesh tag; `@paths` has the corners of the round a train flies. `engine/movers.lua` moves them:
  crates by whoever walks into them (the host's `KM` message settles where they are), the other two by the shared clock. A pushable that
  starts inside the world can't move in the original either (the stools of cs_havana) and stays a wall. Entities the first conversions left
  out (fans, trains, pendulums, belts, levers) get their textures on one extra atlas page at the end, so the older pages stay as they are.
- **What else the triggers do**: `@logic` holds the rest of the map's entity chains, one per row (the row types are explained at
  `logic_rows` in `bsp2port.py`): triggers and buttons that lead to sounds (birds, thunder, "Seems to be locked."), `multi_manager` /
  `trigger_relay` / `trigger_auto` chains, security cameras (`trigger_camera` behind a button), `env_explosion` and what the bomb site fires
  when the bomb goes off, `trigger_hurt`, `env_spark`, and the damage and lock sounds of doors. Chains that end in something this port does
  not switch (lights, sprites, `func_wall`) are left out, and so are `func_pushable`, `func_rotating` and `func_tracktrain`: they are
  drawn as fixed parts of the map.
- **Bots are the host's**: `/bot_add [n] [ct|t]`, `/bot_kick [ct|t|all]`, `/bot_stop [0|1]`, `/bot_status`, `/bot_difficulty 0-3`,
  `/bot_info`. The room's host simulates them and sends snapshots, shots, grenades and deaths to everybody else.
- Known limits: no VIP logic, hostages cannot be shot.

## Bomb models

    python dev-tools/bake_bomb.py <cstrike>/models

Bakes `w_c4.mdl` (the planted bomb) and `w_backpack.mdl` (the bomb lying on the ground) into `models/players3d/c4.txt`, `pack.txt` and
`images/cstrike/generated/models/c4.png`, `pack.png`. Without them no bomb is drawn.
`w_hegrenade.mdl`, `w_flashbang.mdl` and `w_smokegrenade.mdl` are baked the same way (`he.txt`, `flash.txt`, `smoke.txt`) and are what a thrown
grenade looks like; one that is missing is skipped (the smoke grenade then uses the HE model, a missing HE model leaves the flat square).

## Effect sprites

    python dev-tools/bake_sprites.py <cstrike>/sprites [<valve>/sprites] [<map pack>...]

Packs the `.spr` files the effects use (HE fireball `zerogxplode`, bomb fireball `fexplo`, `steam1`, the smoke grenade's `gas_puff_01`, the flash
`glow01`, `black_smoke1` to `3`) into `images/cstrike/generated/fx/sprites.png` and `models/fx/sprites.txt`. Without them the explosions and smoke are drawn as flat
coloured squares. Which sprite is drawn by which effect is in `maps/bsp_world.lua` (`W.blast`, `W.smoke`, `W.bombBlast`); the Studio task
"Bake effect sprites and HUD pictures" does the same after "Import game files".

The same run packs the sprites the maps place themselves (`env_glow`, `env_sprite`) into `map_sprites.png` and `map_sprites.txt`. They
come from `@sprites` in every `world.txt` (x y z sprite rendermode renderamt r g b scale framerate renderfx) and are drawn by
`engine/lights.lua`. `@clear` lists the brushes a glow shines through (glass, fences, wire). Run it again after converting a map with new
sprites; `--graphics-only` adds both sections to a map that is already converted.

## HUD pictures

    python dev-tools/bake_hud.py <cstrike>/sprites [<valve>/sprites] [--source "<Counter-Strike Source>/cstrike"]

Cuts the digits, the icons on the left, the death notice, weapon list and ammo icons, the pain marks and the radar dots out of the `640hud*.spr`
files (`hud.txt` and `weapon_*.txt` say where they are) into `images/cstrike/generated/fx/hud.png` and `hud.xml`. They are white, so that the
game can colour them. `--source` adds the look of Counter-Strike: Source (`hud_source.py`, names with `S_` in front). `mkIcon(tag, name, x, y, color, scale)` and `setIcon(tag, name)` in `engine/helpers.lua` show one; `ICONS[name]` is its size.
A weapon of a map pack uses the icons of the weapon it looks like. A module adds an icon to the left side with `table.insert(STATUS_ICONS, ...)`
(`gamemodes/counter-strike/hud.lua`).

## Bullet holes, blood, shells and lights

    python dev-tools/bake_effects.py <cstrike>

Packs what `engine/fx.lua` draws into `images/cstrike/generated/fx/effects.png` and `models/fx/effects.txt`: the decals of `decals.wad`
(`{shot`, `{break`, `{bproof`, `{blood`, `{scorch`), the wall puff, the blood spray, sparks and round light spots in eight strengths (fading is
picking a weaker one, so nothing has to be blended by the script), and the triangles of the four `*shell.mdl` models. `flashlight.png` is the HUD
icon. A line of `effects.txt` is `name x y w h`, or `shell name` followed by a line of corners `x y z u v`. Everything that uses the sheet is one
mesh per kind (decals, lights, puffs) with a fixed number of quads. Without the two files the game runs without these effects. The Studio task
"Bake decals, puffs and shells" does the same after "Import game files".

## Textures and lightmaps (format 2)

A map's images are no longer baked per face. `images/maps/<map>/atlas*.png` holds every texture the map uses **once** (with a wrapped
border) plus small baked tiles for cut-out textures (`{` fences and grates), and `lightmap.png` holds the BSP lightmaps, one texel each.
Faces that repeat a texture are cut along the repeat lines instead, so the texture is not copied. In game every lit face is drawn twice
with identical triangles: the texture times 1.75 (the overbright), then the lightmap multiplied over it. `/lightmap 0` turns the second
layer off. `mesh.txt` stores `x y z u v lu lv` per vertex. A mesh header is `page vertices indices door kind alpha`, with kind 0 plain,
1 lit, 2 water, 3 glass, 4 light rays. A mesh whose texture moves has six more numbers: columns, frames, frames of the other series,
pictures a second, and the width and height of a frame on the page (0 frames: the texture slides). A button adds the corner of its
brush (x y z). A `!` water mesh is one 64-texel cell (frames -1) and adds eight numbers: where the cell lies on the page (x y w h) and
the quarter turn the wave is at on its left, right, top and bottom side. Moving textures have pages of their own after the others. Maps converted before this change
(format 1, 13 floats per vertex) still load. Use `--graphics-only` to redo just the images and `mesh.txt` of a map whose `world.txt`
you have edited by hand, e.g. `python dev-tools/bsp2port.py de_dust.bsp --wad cs_dust.wad --graphics-only`.

## Breakables (func_breakable)

Vent grates, window glass and crates are `func_breakable` brushes. The converter writes each one that bullets can break (not "unbreakable glass") into `@breakables` in `world.txt` (model row in `@models`, health, material, flags, id) and tags its mesh faces `1000 + id` in `mesh.txt`. The game damages them with bullets, the knife and HE grenades, hides the mesh and drops the collision when one breaks, and puts them all back each round. The ones only a trigger or the bomb breaks ("only trigger") come last in the list; bullets don't hurt them, a `break <name> <id>` row in `@logic` does. Those with the same name share one mesh tag, which is then the row's 9th column. `--graphics-only` adds the section to an existing `world.txt` (it refuses if that file's `@models` differ from the BSP).

## Surface materials (`maps/<map>/materials.txt`)

What a wall or floor is made of decides the footsteps, the sound of a bullet in it, and how much of the bullet comes out at the other side
(`engine/materials.lua`: `MAT.at` for the floor under a point, `MAT.hit` for a trace result, the `impact` hook for every bullet in a wall).
Every conversion writes the file: one line per face that is not concrete, the letter (and the door id, whose faces are relative to the
door's origin) and the corners in whole units; a flat box along the axes is only two corners. The letters come from the texture names and
the game's `sound/materials.txt`: found by itself when the `.bsp` is in the `maps` folder of the game, else give it with `--materials`.
Without it the names are guessed (about three in four right). To add the file to a map that is already converted, or to redo only that:

    python dev-tools/bsp2port.py <game>/cstrike/maps/de_nuke.bsp --materials-only

A map without the file works: everything is concrete, as before. de_dust, de_dust2 and de_storm really are all concrete in the original
too (their textures are not in Valve's list), so their files are empty.

## Map packs (`--pack`)

`python dev-tools/bsp2port.py my.bsp --wad ... --name my_map --pack MyMapPack` writes the map into a mod folder of its own instead of this
mod. `map_pack_loader.lua` is copied into it as `data/<map>/script.lua`: a pack's song starts with the pack as the current mod, so the loader
finds this mod, keeps the pack reachable as a global mod, makes this mod current and starts `scripts/counter-strike.lua`.
See `MAP_PACKS.md` for the player-facing guide. Without `--pack`, `add_song` now writes an empty chart itself (it used to copy
`data/counter-strike/counter-strike.json` and write a `script.lua`, both gone since the scripts/ change).

## Water

`func_water` brushes and water leaves of the world are real water, ported from `pm_shared.c` (PM_CheckWater, PM_WaterMove, PM_CheckWaterJump,
the swimming part of PM_Jump) and `CBasePlayer::WaterMove` (12 seconds of air, then 3-4-5 damage a second, given back when you breathe).
`bsp2port.py` writes them as `@water` in `world.txt` (head node of the brush's drawing tree, contents, the fog colour and density kept
in the palette of the water texture, and a box). Water faces that lie against a wall, the floor or other water are left out of the mesh
(they only z-fought with what they lay on), and surfaces whose entity has `rendermode` 2 or 5 become `kind 2` meshes, drawn blended with the
entity's `renderamt`. To add water to an already converted map without redoing its textures, run `python dev-tools/bsp2port.py map.bsp
--graphics-only` with the WADs (it patches `@water` into `world.txt`); the mesh needs that run too, for the culling and the translucency.
The sounds (`pl_wade1-4`, `pl_swim1-4`, `pl_slosh1-4`) are converted by `bake_assets.py` from `cstrike/sound/player`.
The texture of `!` water waves (`w3Camera` shears each cell). Not done: the wave of the surface itself (WaveHeight), moving water (func_water that rises or falls), currents, slime and lava damage.

## Sounds

    python dev-tools/bake_sounds.py [<cstrike>/sound]        (ffmpeg on PATH)

Converts the WAVs of the game to `sounds/cstrike/<folder>/*.ogg` (mono; every folder, so the map ambience too, plus `sounds/cstrike/loops.txt`, the list of looping WAVs the map ambients play; the Half-Life `common`, `doors` and `buttons` come from a second run with `valve/sound`): `weapons`, `player` (steps of every surface, ladder, pain, death, hits), `radio`
(the announcer), `hostage`, `items`. What the game plays and when is in `gamemodes/counter-strike/sounds.lua`; a missing file is skipped. The folder
`radio/bot` (the bots' voice lines, 1100 files) is only converted with `--bots`. The Studio does the same with "Convert game sounds".

**How they sound.** `engine/helpers.lua` mixes like GoldSrc: the volume falls in a straight line with the distance (up and down counts too)
and left/right is the angle. 32 sounds with a place play at once; one more takes the voice of the quietest. Your own ones never make room.

**Rooms.** `bsp2port.py` writes the `env_sound` entities as `@rooms` in `world.txt` (`x y z radius type`, GoldSrc's room types 0-28).
Few Counter-Strike maps have them: `cs_siege` is full of them. `python dev-tools/bake_ambients.py` adds the section to maps you converted
earlier. `engine/reverb.lua` plays the echo with OpenAL's reverb, `/room_off 1` switches it off (for yourself).

## Achievements

`make_achievements.py` builds the Counter-Strike: Source achievements for Psych Online's achievement system from one catalog
(the `CATALOG` calls at the top of the script): `Counter-Strike/data/achievements.json`, the icons in
`Counter-Strike/images/achievements/` and `Counter-Strike/ACHIEVEMENTS.md` (what is done, what is TODO and why, what could not be
verified). The tracking code is `gamemodes/counter-strike/achievements.lua`. To add one: add a line to the catalog, run the script, and
call `ACH.unlock('<id>')` (or `ACH.add('<id>', n)` for a counter with `max=`) where it happens. Icons that exist are never overwritten, so
you can drop your own 150x150 PNGs in; `--force-icons` redraws the placeholders.

### Why a map took ~30 s to load, and the lazy pose loading

`models/players3d/t.txt` and `ct.txt` (about 20 MB each) hold ONE model per team (the guerilla and the urban skin), baked as a vertex mesh for every
animation pose: 174 base poses plus a "pitch bank" of 25 aim angles x 32 torso poses = 800 meshes. The bank is 90 % of the numbers. The old loader turned
every pose into a mesh in an interpreted script (about 1.5 million vertices) at load. `w3ModelsLoad` in `maps/bsp_world.lua` now only splits the
file into lines and builds a pose's mesh the first time a soldier shows it (`geoAt`), so the cost moves to a ~1 ms parse per pose actually used.
To shrink the files themselves (the next step) the bake would need skeletal animation or a smaller pitch bank; see bake_meshes.py.
