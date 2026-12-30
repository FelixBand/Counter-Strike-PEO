# Playing your own maps, and making addons

The game reads the original maps as they are (Counter-Strike 1.6 / Half-Life 1, and Source). There is nothing to convert.

> **The easy way:** run **Port Studio** (`dev-tools/studio.py`, or the built app) and press **Create addon...**. It finds Psych Online's
> `mods` folder by itself, makes the addon there with everything below already set up, and adds your maps for you (**Maps** tab).
> The rest of this page is what it does, for when you want to do it by hand.

> **Supported maps:** GoldSrc maps, the kind Counter-Strike 1.6 and Half-Life 1 use (BSP version 30), and, as a first step,
> Counter-Strike: Source / HL2 maps (VBSP version 19 to 21; put the `.bsp` in `cstrike/maps/` like any other). A Source map is drawn and
> collides, but its materials (VTF/VMT, VPK) are not read yet: every material gets a texture from the `.wad` files that looks like it
> (brick, concrete, metal, sand, wood...), and its lightmaps are resampled to a coarser grid. Not read yet: displacements (terrain is left out),
> static props, ladders, Source `.nav` files and compressed console maps. Maps from CS:GO and newer (version 21 with different lumps) are not tested.

## Just for you

1. Put the `.bsp` in `Counter-Strike/cstrike/maps/`. If it came with a `.nav`, put that beside it: the bots walk with it.
2. If it came with `.wad` files (textures), put them in `Counter-Strike/cstrike/`.
3. Start a Counter-Strike map once. The next time you open **Freeplay**, your map is in the list.

Use lowercase letters, digits and `_` in the name of the map: no spaces, no dots.

## Sharing it: an addon

An **addon** is a small Psych Online mod that adds to the Counter-Strike mod: maps (GoldSrc or Source), models, sounds, scripts,
anything you make. When someone in an online room picks a map or model of one, everybody who
doesn't have the addon yet gets Psych Online's normal "Do you want to download this mod?" prompt. Everyone still needs the
**Counter-Strike** mod itself. The addon can offer to download it for them: see *Installing Counter-Strike for you* below.

This folder is an empty one. To make it yours (Port Studio's **Create addon...** does this for you):

1. **Copy the folder** `mod-template` and give the copy the name of your addon, for example `MyAddon`. Short, no spaces, no dots.
2. **Put your map in it**, in the same places as in the game: `cstrike/maps/my_map.bsp`, `cstrike/maps/my_map.nav` and
   `cstrike/my_textures.wad`. Only add files that the Counter-Strike mod doesn't have.
3. **Give everything the name of the map** (here `my_map`; not the name of a map that the Counter-Strike mod already has):
   - the folder `data/my_map/`,
   - the file `data/my_map/my_map.json` in it, and `"song": "my_map"` inside that file,
   - the entry in `weeks/srcmod.json`. You may rename that file. One more map = one more entry there and one more `data/<map>/` folder.
4. Write the name and a description of your addon in `pack.json`.

```
MyAddon/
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

1. **Zip the addon.** Zip the folder itself, so that the zip has the folder at its top (`MyAddon/pack.json`, ...). Name the zip exactly
   like the folder: **`MyAddon.zip`**. Psych Online takes the folder name from the zip, and it has to match the name on the host's
   computer. Don't put the folder inside another `mods/` folder in the zip: Psych Online skips anything under `mods/`.
2. **Upload it** somewhere with a direct download: a GitHub release, GameBanana, or a Google Drive / MediaFire *file* link. Drive
   *folder* links don't work.
3. **Put the link in `mod_url.txt`** in your addon: one line with the URL, nothing else. Then zip and upload again. The link in the
   **host's** `mod_url.txt` is the one everybody is sent to.

When a host picks one of your maps, players who don't have the addon see the download prompt. (With Psych Online's "disable auto
downloads" switched on they use the room's "Download/Verify" button.)

**Updating an addon:** upload the new zip. Psych Online replaces the whole folder of a mod when it downloads it again, so make your changes
in your own copy, not in the installed one. To make everybody update, run `python dev-tools/bump_version.py path/to/MyAddon`: it adds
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
- **Trust:** an addon contains one script for each map, `data/<map>/load-cs.lua`, and it is always the same file as the one here. An addon
  with other `.lua` or `.hx` files, or a different loader, does something extra: only download those from people you trust.
- **An addon is global** (`"runsGlobally": true`): that is how the game finds its files. Anything else you put in it (menu pictures,
  sounds, characters) is visible to every other mod too.
- **Freeplay icon:** put `icon-<name>.png` in `images/icons/` and write `<name>` in the entry of the week file.


## Installing Counter-Strike for you (lumod)

*lumod* is built into Psych Online: a Lua file named after a game state (`lumod/MainMenuState.lua`, `lumod/FreeplayState.lua`,
`lumod/RoomState.lua`) runs together with that state, in the menus and the lobby too, not only in a song. Because `pack.json` says
`"runsGlobally": true`, those files run whichever mod is the current one.

The three files are the same: when no installed mod is called `Counter-Strike`, Psych Online's normal *"Do you want to download this
mod?"* window opens with the link of the Counter-Strike mod, once per session. Yes installs it like any other mod; no leaves things as they are.
Addons made in the Studio get the folder by themselves. Copy a file to another state's name (`FindRoomState.lua`, `OnlineState.lua`...) to ask there too.
It needs a Psych Online that has lumod; in one without it the files do nothing.


## Adding character models (the model menu)

`lumod/SkinsState.lua` replaces Psych Online's skin selector with a character-model selector for Counter-Strike: up/down to choose, Tab (or Q/E) to change tab,
Enter to wear a model, Backspace for the default, Esc to leave. The **Counter-Strike** tab lists the models of the game itself (the only ones that can be worn in
its normal modes) in two columns (Terrorists, Counter-Terrorists; left/right changes side). The **Sandbox** tab lists every model there is, yours included, in
one list: the sandbox has no teams, so there is one choice for everybody.
It does nothing unless the Counter-Strike mod is installed. The same choice is made in-game with `/model <name>`, and other players see it.

The list is built from the files, so adding a model is only adding files:

1. Put the model in your addon as `cstrike/models/player/<name>/<name>.mdl` (the same place as in the real game; it needs the same animations as the
   original `leet.mdl`). The name may only use letters, digits, `_` and `-`.
2. Optional: next to it, `<name>.txt` with two lines, `team T` (or `CT`, or `any`) and `title My Fancy Model`.
3. Or, without a file next to it, list it in your addon's `data/models.txt`, one per line: `name|T|Title` (side is `T`, `CT` or `ANY`).

Counter-Strike scans every installed mod's `cstrike` and `valve` folders at the start of a match and writes what it found to its own
`data/models_found.txt`; the menu reads `data/models.txt` and `data/models_found.txt` of all mods. So a model shows up in the menu after one match with the addon installed.

### Sharing a model with the lobby

Wearing a model of an **addon** in the menu also makes it your Psych Online **skin**, the way a real skin works: everybody in the room is told, and
players who do not have the addon are asked (or, with that option on in their settings, download it by themselves) from the addon's `mod_url.txt`.
So put the download link of your addon in `mod_url.txt` (the Studio's "Download link" box does).

- The skin is a stand-in character, `characters/cs_<model>.json` in your addon: a plain Boyfriend, which is what the lobby shows. The menu writes it
  the first time you wear the model, and the Studio adds the missing ones when it zips an addon. It must be in the zip: without it the others
  would download the addon and still see no skin.
- Your real skin is kept and comes back when you wear a model of the Counter-Strike mod itself (nothing of an addon is worn on either side).
- Models of the Counter-Strike mod and Half-Life's do not touch your skin: everybody has those files.
- The model in the game itself is still sent in the match (`MD|`), so it also works for those who joined before they had the addon.

### The preview next to the list

The menu shows the highlighted model as a picture, from the front. Nobody has to make it: when a match starts, the game draws one for every model it finds
that has none yet (out of the `.mdl` itself: its triangles in the idle pose, with the model's own textures, a few hundredths of a second each) and keeps it as
`images/modelstill/<name>.png` in the Counter-Strike folder. So a modded character is previewed too, from the first match after you install it.
Delete a picture there to have it drawn again (after changing a model, for example). Until the first match the list has no previews yet.
Half-Life's own player models (`valve/models/player`: Gordon, Barney, the scientist...) are listed too; the game moves them with their own animations
(no reload of their own: the aiming pose stands in for it). Models of an addon should have the animations of `leet.mdl` or those of Half-Life's.
