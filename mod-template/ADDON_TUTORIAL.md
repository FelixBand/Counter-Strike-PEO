# Playing your own maps, and sharing them

The game reads the maps of Counter-Strike 1.6 as they are. There is nothing to convert.

> **Supported maps:** GoldSrc maps, the kind Counter-Strike 1.6 and Half-Life 1 use (BSP version 30), and Counter-Strike: Source / HL2 maps
> (VBSP version 19 to 21). See "Counter-Strike: Source and Half-Life 2 maps" below.

## Counter-Strike: Source and Half-Life 2 maps

Put the folder of Half-Life 2 (or just its files) in `Counter-Strike/hl2/`, and the `cstrike` folder of Counter-Strike: Source inside it:

```
Counter-Strike/hl2/                    materials/ models/ maps/ ... (loose), hl2_textures_dir.vpk, hl2_misc_dir.vpk ...
Counter-Strike/hl2/cstrike/            maps/de_dust2.bsp, maps/de_dust2.nav, cstrike_pak_dir.vpk, materials/ ...
Counter-Strike/hl2/hl2/                (also read, if you have the folder of HL2 itself there)
```

The game still needs the `cstrike` or `valve` folder of the 1.6 / Half-Life it is made for next to it. Every map in a `maps` folder of these shows up in
Freeplay as `<name>_source` (so `de_dust2_source` is the one of Counter-Strike: Source, `de_dust2` stays the one of 1.6). What is read:

- **Materials:** the `.vmt` and `.vtf` of the map's own pakfile (every Source map carries the materials it brought), then the loose files of the folders, then the
  VPK archives (version 1 and 2). `patch` materials are followed. DXT1, DXT3, DXT5 and the plain formats; the biggest mip of at most 128 x 128 is used
  (`S.TEXMAX` in `engine/raw/source.lua`). A material that is nowhere gets a texture from the `.wad` files that looks like it (brick, concrete, metal, sand...).
  Alpha-tested materials (fences, grates) have holes, translucent ones (glass) are see-through. Water keeps the `.wad` water.
- **Sky:** `materials/skybox/<skyname>` six sides, else the engine's own.
- **Displacements** (terrain): drawn, as a grid of faces (every second point of a big one), with the light of their corners. The collision of the terrain is the flat brush
  it was made from: it is where the displacement started, not where it ended up.
- **Step sounds:** by `$surfaceprop` of the material (metal, dirt, wood, tile, glass...).
- **Bots:** with the `.nav` of Counter-Strike: Source (versions 6 to 16) beside the map. A Source map without one has no bots, like any map.
- **Entities:** the spawns, buy zones, bomb targets, hostages, doors, buttons and breakables of Source map to the ones of 1.6 (`func_brush` is a wall, or only seen if it is
  "never solid", `func_breakable_surf` a breakable).

Not read: static props and `prop_*` models, ladders (`func_ladder` brushes need a nav mesh to be climbed), decals, the lights of the entities, the HDR lightmaps, compressed
maps of consoles. Maps from CS:GO and newer (version 21 with different lumps) are not tested. `python3 dev-tools/make_source_test_files.py` makes a small test folder of
your own (a VPK, VTF files, a map with a pakfile, a `.nav`) if you want to see where it goes without the files of the real game.

## Just for you

1. Put the `.bsp` in `Counter-Strike/cstrike/maps/`. If it came with a `.nav`, put that beside it: the bots walk with it.
2. If it came with `.wad` files (textures), put them in `Counter-Strike/cstrike/`.
3. Start a Counter-Strike map once. The next time you open **Freeplay**, your map is in the list.

Use lowercase letters, digits and `_` in the name of the map: no spaces, no dots.

## Sharing it: a map pack

A **map pack** is a small Psych Online mod that carries one or more maps. When someone in an online room picks one of them, everybody who
doesn't have the pack yet gets Psych Online's normal "Do you want to download this mod?" prompt. Everyone still needs the
**Counter-Strike** mod itself. The pack can offer to download it for them: see *Installing Counter-Strike for you* below.

This folder is an empty one. To make it yours:

1. **Copy the folder** `mod-template` and give the copy the name of your pack, for example `MyMapPack`. Short, no spaces, no dots.
2. **Put your map in it**, in the same places as in the game: `cstrike/maps/my_map.bsp`, `cstrike/maps/my_map.nav` and
   `cstrike/my_textures.wad`. Only add files that the Counter-Strike mod doesn't have.
3. **Give everything the name of the map** (here `my_map`; not the name of a map that the Counter-Strike mod already has):
   - the folder `data/my_map/`,
   - the file `data/my_map/my_map.json` in it, and `"song": "my_map"` inside that file,
   - the entry in `weeks/srcmod.json`. You may rename that file. One more map = one more entry there and one more `data/<map>/` folder.
4. Write the name and a description of your pack in `pack.json`.

```
MyMapPack/
  pack.json                       the mod's name; "runsGlobally": true
  mod_url.txt                     the download link (see below)
  lumod/*.lua                     offers to download the Counter-Strike mod when it is missing; SkinsState.lua is the character-model menu (see below)
  weeks/srcmod.json               puts the maps in Freeplay and in the song list of a room
  data/my_map/my_map.json         an empty chart. The "song" is only the way a map gets started
  data/my_map/load-cs.lua         finds the Counter-Strike mod and starts the game (the same file for every map)
  data/my_map/map.txt             optional: settings of the map (see below)
  stages/bl.json                  the blank stage the chart asks for
  images/icons/                   the pictures in Freeplay
  weapons/ak_rapid.lua            an example of a weapon of your own; delete it if you don't use it
  cstrike/maps/my_map.bsp         the map, with its .nav
```

### Settings of a map

`data/<map>/map.txt` is optional. Each setting is a line that starts with `@`, with its value on the lines under it:

```
@mode
hostage
@gamemode
sandbox
@weapons
weapons/ak_rapid
```

- `@mode`: `bomb`, `hostage`, `vip`, `escape` or `elim`. Without it the game looks at what the map contains.
- `@gamemode`: `counter-strike` (the normal one) or `sandbox`.
- `@weapons`: weapon files that this map adds, one on each line.

### Try it

1. Copy the folder into Psych Online's `mods/` folder, next to `Counter-Strike`.
2. Start the game, open the **Mods** menu and check that **both** mods are enabled.
3. Go to **Freeplay** and start your map like any other. To play it online, open a room and choose it as the song.

If something is wrong, the game prints a red message at the top of the screen:

| Message | What to do |
|---|---|
| `the Counter-Strike mod is not installed` | Install the Counter-Strike mod into `mods/` and enable it. |
| `There is no cstrike/maps/<name>.bsp` | The song, the `data/` folder and the `.bsp` must have exactly the same name. |
| `cstrike/maps/<name>.bsp could not be read` | It is not a GoldSrc map (BSP version 30), or the download is broken. |
| `could not switch to the Counter-Strike mod` | Tell the author of the Counter-Strike mod: your Psych Online build handles mods differently. |

Walls in one flat colour mean that a `.wad` file is missing.

### Share it so that other players get it automatically

1. **Zip the pack.** Zip the folder itself, so that the zip has the folder at its top (`MyMapPack/pack.json`, ...). Name the zip exactly
   like the folder: **`MyMapPack.zip`**. Psych Online takes the folder name from the zip, and it has to match the name on the host's
   computer. Don't put the folder inside another `mods/` folder in the zip: Psych Online skips anything under `mods/`.
2. **Upload it** somewhere with a direct download: a GitHub release, GameBanana, or a Google Drive / MediaFire *file* link. Drive
   *folder* links don't work.
3. **Put the link in `mod_url.txt`** in your pack: one line with the URL, nothing else. Then zip and upload again. The link in the
   **host's** `mod_url.txt` is the one everybody is sent to.

When a host picks one of your maps, players who don't have the pack see the download prompt. (With Psych Online's "disable auto
downloads" switched on they use the room's "Download/Verify" button.)

**Updating a pack:** upload the new zip. Psych Online replaces the whole folder of a mod when it downloads it again, so make your changes
in your own copy, not in the installed one. To make everybody update, run `python dev-tools/bump_version.py path/to/MyMapPack`: it adds
one to the `"GoldSrcVersion"` in the charts, and players whose charts differ from the host's are offered the new version.

## Good to know

- **Maps without a `.nav`** have no bots (`/bot_add` tells you why); everything else works. Counter-Strike 1.6 makes a `.nav` in its
  `cstrike/maps/` when you load the map there with bots.
- **Spawn points:** Counter-Strike's own are used as they are: `info_player_deathmatch` = Terrorist, `info_player_start` =
  Counter-Terrorist (also `info_player_terrorist`, `info_player_counterterrorist`, `info_player_team1/2`). Any other map, for example one
  for Half-Life deathmatch, has all its spawn points shared out between the two teams. A map without any still works: the game looks for
  floor near the middle.
- **What a map is used for** is read from what is in it: bomb targets = bomb defusal, hostages or rescue zones = hostage rescue, the
  spawn points or a buy zone of Counter-Strike = team elimination, anything else = **sandbox**: no rounds, no score, you respawn a moment
  after you die, and buying is free everywhere. You can switch while playing with `/gamemode sandbox` or `/gamemode counter-strike` (the
  host, in an online room).
- **Trust:** a pack contains one script for each map, `data/<map>/load-cs.lua`, and it is always the same file as the one here. A pack
  with other `.lua` or `.hx` files, or a different loader, does something extra: only download those from people you trust.
- **A pack is global** (`"runsGlobally": true`): that is how the game finds its files. Anything else you put in it (menu pictures,
  sounds, characters) is visible to every other mod too.
- **Freeplay icon:** put `icon-<name>.png` in `images/icons/` and write `<name>` in the entry of the week file.


## Installing Counter-Strike for you (lumod)

*lumod* is built into Psych Online: a Lua file named after a game state (`lumod/MainMenuState.lua`, `lumod/FreeplayState.lua`,
`lumod/RoomState.lua`) runs together with that state, in the menus and the lobby too, not only in a song. Because `pack.json` says
`"runsGlobally": true`, those files run whichever mod is the current one.

The three files are the same: when no installed mod is called `Counter-Strike`, Psych Online's normal *"Do you want to download this
mod?"* window opens with the link of the Counter-Strike mod, once per session. Yes installs it like any other mod; no leaves things as they are.
Packs made in the Studio get the folder by themselves. Copy a file to another state's name (`FindRoomState.lua`, `OnlineState.lua`...) to ask there too.
It needs a Psych Online that has lumod; in one without it the files do nothing.


## Adding character models (the model menu)

`lumod/SkinsState.lua` replaces Psych Online's skin selector with a character-model selector for Counter-Strike: up/down to choose, Tab (or Q/E) to change tab,
Enter to wear a model, Backspace for the default, Esc to leave. The **Counter-Strike** tab lists the models of the game itself (the only ones that can be worn in
its normal modes) in two columns (Terrorists, Counter-Terrorists; left/right changes side). The **Sandbox** tab lists every model there is, yours included, in
one list: the sandbox has no teams, so there is one choice for everybody.
It does nothing unless the Counter-Strike mod is installed. The same choice is made in-game with `/model <name>`, and other players see it.

The list is built from the files, so adding a model is only adding files:

1. Put the model in your pack as `cstrike/models/player/<name>/<name>.mdl` (the same place as in the real game; it needs the same animations as the
   original `leet.mdl`). The name may only use letters, digits, `_` and `-`.
2. Optional: next to it, `<name>.txt` with two lines, `team T` (or `CT`, or `any`) and `title My Fancy Model`.
3. Or, without a file next to it, list it in your pack's `data/models.txt`, one per line: `name|T|Title` (side is `T`, `CT` or `ANY`).

Counter-Strike scans every installed mod's `cstrike` and `valve` folders at the start of a match and writes what it found to its own
`data/models_found.txt`; the menu reads `data/models.txt` and `data/models_found.txt` of all mods. So a model shows up in the menu after one match with the pack installed.

### Sharing a model with the lobby

Wearing a model of a **pack** in the menu also makes it your Psych Online **skin**, the way a real skin works: everybody in the room is told, and
players who do not have the pack are asked (or, with that option on in their settings, download it by themselves) from the pack's `mod_url.txt`.
So put the download link of your pack in `mod_url.txt` (the Studio's "Download link" box does).

- The skin is a stand-in character, `characters/cs_<model>.json` in your pack: a plain Boyfriend, which is what the lobby shows. The menu writes it
  the first time you wear the model, and the Studio adds the missing ones when it zips a pack. It must be in the zip: without it the others
  would download the pack and still see no skin.
- Your real skin is kept and comes back when you wear a model of the Counter-Strike mod itself (nothing of a pack is worn on either side).
- Models of the Counter-Strike mod and Half-Life's do not touch your skin: everybody has those files.
- The model in the game itself is still sent in the match (`MD|`), so it also works for those who joined before they had the pack.

### The preview next to the list

The menu shows the highlighted model as a picture, from the front. Nobody has to make it: when a match starts, the game draws one for every model it finds
that has none yet (out of the `.mdl` itself: its triangles in the idle pose, with the model's own textures, a few hundredths of a second each) and keeps it as
`images/modelstill/<name>.png` in the Counter-Strike folder. So a modded character is previewed too, from the first match after you install it.
Delete a picture there to have it drawn again (after changing a model, for example). Until the first match the list has no previews yet.
Half-Life's own player models (`valve/models/player`: Gordon, Barney, the scientist...) are listed too; the game moves them with their own animations
(no reload of their own: the aiming pose stands in for it). Models of a pack should have the animations of `leet.mdl` or those of Half-Life's.
