# Making custom map packs

A **map pack** is a small Psych Online mod that carries one or more Counter-Strike 1.6 maps. You make it from an ordinary `.bsp`,
play it, and share it as a download link. When someone in an online room picks one of your maps, everybody who doesn't have the
pack yet gets Psych Online's normal "Do you want to download this mod?" prompt, and then everybody plays the map.

> **Supported maps:** GoldSrc maps, the kind Counter-Strike 1.6 and Half-Life 1 use (BSP version 30). **Source engine maps
> (CS:S, CS:GO, HL2...) cannot be converted**: that is a different file format, with different textures and geometry.

Everyone playing needs the **Counter-Strike** mod installed too. A map pack only contains maps. The game itself stays in
the Counter-Strike mod.

## The easy way: GoldSrc Studio

Run **GoldSrc Studio** (the app, or `python dev-tools/studio.py`). Pick your addon folder (or press **New addon…**), press **Add maps…**,
pick your `.bsp`, press **Convert and install**. It finds the `.nav` and the textures (`.wad` files) by itself, asks only when something is
missing (no `.nav`: convert without bots or pick one; missing textures: point it at the `.wad`; several week files: which one), and adds
the map to the right week file. **Installed maps & sharing** removes maps again and makes the zip for you. Everything below is what it
does for you, and what to do by hand.

---

## 1. What you need

| | |
|---|---|
| The map | `yourmap.bsp` from Counter-Strike 1.6 (`cstrike/maps/`) or downloaded. |
| Its bot navigation (optional) | `yourmap.nav`, next to the `.bsp`. Counter-Strike 1.6 writes one into `cstrike/maps/` when you load the map with bots (`bot_add`). The bots use it to walk. **Without it the map still converts and plays**, just without bots (see "Maps without a `.nav`" below). |
| Its textures | Most maps use textures stored in `.wad` files. The converter tells you which ones it is missing. They are in `cstrike/` and `valve/` (`halflife.wad`, `cs_dust.wad`, ...) or come with the map download. |
| Python 3 | with `pip install numpy pillow`. Optional: `pngquant` on your PATH makes the pack smaller. |

## 2. Make the pack

From a terminal (the window does the same):

```
python dev-tools/studio.py map add yourmap.bsp --mod MyMapPack --name my_map --wad-dir <folder with the .wad files>
```

- `--mod` : your addon's folder (make it first with `python dev-tools/studio.py addon new MyMapPack --parent <Psych Online>/mods`).
  Pick something short without spaces or dots.
- `--wad-dir` : a folder with the `.wad` files (repeat for several). It also looks next to the map and in the Steam game folders.
  `--wad file.wad` names one file.
- `--name` : the map's name. **Lowercase letters, digits and `_` only**, and it must not be the name of a map that already comes
  with the Counter-Strike mod (it refuses those, because the built-in one would always win).
- `--nav other.nav` if the `.nav` isn't beside the `.bsp`, `--no-nav` for a map without bots. `--week file.json` picks the week file
  when the addon has more than one.

Run it again with another `.bsp` and the same `--mod` folder to put more maps in the same addon.

The converter prints the game mode it detected (bomb, hostage or elimination; VIP maps load but have no VIP rules) and, if textures were missing, which WAD to
add. When it finishes you have this folder, a complete Psych Online mod:

```
MyMapPack/
  pack.json                       the mod's name; "runsGlobally": true
  weeks/MyMapPack.json            puts the map in Freeplay and the room's song list
  data/my_map/my_map.json         an empty chart. The "song" is only the way a map gets started
  data/my_map/load-cs.lua         the loader: finds the Counter-Strike mod and starts the game (the same file for every map)
  stages/bl.json                  the blank stage the chart asks for
  maps/my_map/world.txt           collision, spawns, bomb sites, bot navigation
  maps/my_map/mesh.txt            what you see
  images/maps/my_map/             atlas0.png (textures), lightmap.png, radar.png, radar_hi.png
```

## 3. Try it on your own computer

1. Copy the `MyMapPack` folder into Psych Online's `mods/` folder, next to `Counter-Strike`.
2. Start the game, open the **Mods** menu and check that **both** mods are enabled.
3. Go to **Freeplay**. Your map is listed under its name. Start it like any other map.

Bots (when the map has a `.nav`), buying and everything else work as on the built-in maps. To play it online, open a room and choose your map as the song.

**If something is wrong**, the game prints a red message at the top of the screen:

| Message | What to do |
|---|---|
| `the Counter-Strike mod is not installed` | Install the Counter-Strike mod into `mods/` (and enable it). |
| `maps/<name>/world.txt was not found` | The song, `maps/<name>/` and `images/maps/<name>/` must all have exactly the same name. |
| `could not switch to the Counter-Strike mod` | Tell the Counter-Strike mod's author. Your Psych Online build handles mods differently from what this was written for. |
| Black screen, or flat-coloured walls | Convert again and read what the converter says about missing textures: add the WADs it names. |

## 4. Share it so other players get it automatically

1. **Zip the pack.** Zip the `MyMapPack` folder itself, so the zip has the folder at its top (`MyMapPack/pack.json`, `MyMapPack/data/...`).
   Name the zip exactly like the folder: **`MyMapPack.zip`**. Psych Online takes the folder name from the zip, and it has to match
   the name on the host's computer. Don't put the folder inside another `mods/` folder in the zip: Psych Online skips anything
   under `mods/`. Don't put dots or spaces in the name either.
2. **Upload it** somewhere with a direct download: a GitHub release, GameBanana, or a Google Drive / MediaFire *file* link
   (Psych Online understands those). Drive *folder* links don't work.
3. **Put the link in `mod_url.txt`** inside your pack folder: a single line with the URL, nothing else. Re-zip and upload again.
   The link in the **host's** `mod_url.txt` is the one everybody is sent to.

Now when a host picks one of your maps in a room, players who don't have the pack see the download prompt. After they accept,
they're in. (Psych Online's "disable auto downloads" option, if somebody turned it on, makes them use the room's
"Download/Verify" button instead.)

**Updating a pack:** upload the new zip. Psych Online replaces a mod's whole folder when it downloads it again, so anything you changed
by hand inside the installed copy is gone: make your changes in your source folder.

*Optional trick, not tested:* Psych Online also downloads the mod of whatever **skin** a player wears. If the same mod folder also
contains a character skin, anyone wearing that skin makes the others fetch the pack ahead of time.

## Maps without a `.nav`, and maps that are not Counter-Strike maps

This port is a GoldSrc engine port with Counter-Strike running on top of it, so a map does not have to be a CS map.

- **No `.nav`:** the converter says so and carries on. The map has no bots (`/bot_add` tells you why) and everything else works:
  movement, ladders, doors, breakables, weapons, buying, bomb and hostage objectives, online play. The radar is drawn from the floor
  geometry instead of the nav mesh. A lone player on such a map does not wait for an opponent; a round only ends when everybody is dead
  (or by the bomb / hostage objective, if the map has one). Add `--nav yourmap.nav` and reconvert (`--world-only` is enough) to get bots.
- **Spawn points:** Counter-Strike's own entities are used as they are: `info_player_deathmatch` = Terrorist, `info_player_start` =
  Counter-Terrorist (also `info_player_terrorist`, `info_player_counterterrorist`, `info_player_team1/2`). A map that has a proper set
  of both is treated as a CS map. Any other map (a Half-Life deathmatch map, a mod with its own entity names like `info_player_coop`
  or `info_player_teamspawn`) has all of its spawn points shared out between the two teams. A map with no spawn entity at all still
  works: the game looks for floor near the middle of the map and spawns you there.
- **What the map is used for** is read from the entities: bomb targets = bomb defusal, hostages / rescue zones = hostage rescue, a
  CS-style set of spawns or a buy zone = team elimination, anything else = **sandbox**: no rounds, no score, you respawn a moment after
  you die, you can buy anywhere for free and there are plenty of commands (`/help`). You choose it yourself in GoldSrc Studio: under
  the map list, "Use this map as" (or `--use bomb|hostage|vip|elim|sandbox|gamemode:<id>` on the command line), and for a map that is
  already installed, "Use as" on the Installed tab (`studio.py map use my_map sandbox`). A map can only be used as an objective it
  contains (a bomb defusal map needs bomb sites); elimination and sandbox work on any map. Players can also switch while playing with
  `/gamemode sandbox` or `/gamemode counter-strike` (the host, in an online room).

## 5. What the converter handles

Works: collision and movement, the textures with baked lighting, sky colour, bomb sites, hostages and rescue zones, buy
zones, ladders, doors, elevators and buttons, breakable glass, grates and crates, and the bots (with a `.nav`).

Not supported yet: moving trains and platforms other than doors and elevators, pushable crates (they are solid), scripted
sequences (`multi_manager` and trigger chains), `env_*` effects, custom sounds and models, skybox pictures (the sky is one flat
colour) and water physics.

## 6. Good to know

- **Trust.** A pack contains one script, `data/<map>/load-cs.lua`, and it runs on every player's computer inside Psych Online's
  script sandbox, like any other mod's. For packs from the converter it is **always the same file**
  (`dev-tools/map_pack_loader.lua`). A pack with any other `.lua` or `.hx` file in it, or a different loader, is doing
  something extra: only download those from people you trust.
- **Your pack is global.** `pack.json` says `"runsGlobally": true`, which is how the game finds the map's files while it
  runs the Counter-Strike mod. Anything else you put in the pack (menu pictures, sounds, characters) is visible to every other mod too.
- **A map from the Counter-Strike mod as a pack:** copy `maps/<name>/`, `images/maps/<name>/`, `data/<name>/` into a new
  folder, add `pack.json`, `stages/bl.json`, a week file and `data/<name>/load-cs.lua` from `dev-tools/map_pack_loader.lua`.
  Converting the original `.bsp` into the addon with GoldSrc Studio does all of that for you.
- **Freeplay icon:** the converter uses the default face. To use your own, add `images/icons/icon-<name>.png` to the pack
  and put `<name>` in `weeks/<pack>.json` where it says `"face"`.
- **Size:** a typical map pack is 1 to 10 MB.

## Forcing an update (`GoldSrcVersion`)

Every chart carries a `"GoldSrcVersion"` number. When the host's charts and a player's charts differ, Psych Online offers that player a
verify/repair of the mod, which updates it. To make everyone update after you change something, run
`python dev-tools/bump_chart_version.py` (adds one in every chart of the repository), or point it at your addon folder:
`python dev-tools/bump_chart_version.py path/to/MyAddon`. Maps converted with `bsp2port.py` get the current number automatically.
