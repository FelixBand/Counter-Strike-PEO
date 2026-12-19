# Asset tools

These read assets from your own Counter-Strike 1.6 installation.

## 1. Copy the models (PowerShell)

```powershell
.\dev-tools\prepare_goldsrc_assets.ps1 -SourceCstrikePath 'C:\Games\Counter-Strike\cstrike'
```

## 2. Bake sprites

```
pip install numpy pillow
python dev-tools/bake_assets.py
```

No Blender needed. The baker writes:

- `images/cstrike/generated/view/` - first-person frames
- `images/cstrike/generated/players/ct.png`, `t.png` - third-person poses
- `images/cstrike/generated/fx/muzzle.png`
- the block between the `GENERATED` markers in `data/counter-strike/script.lua`
  (don't edit that block by hand)

`pngquant` on PATH is optional and makes the atlases much smaller. `ffmpeg` on
PATH is needed for new sounds, read from `cstrike/sound/weapons/`. Existing
`.ogg` files are left alone.

## Converting the other sounds (PowerShell)

```powershell
.\dev-tools\convert_goldsrc_audio.ps1 -SourceCstrikePath 'C:\Games\Counter-Strike\cstrike'
```

## Converting maps

    python dev-tools/bsp2port.py de_dust2.bsp --wad cs_dust.wad --wad halflife.wad [--nav de_dust2.nav]
    python dev-tools/convert_all.py <folder with .bsp/.nav> <folder with .wad> [map names]

`convert_all.py` converts every BSP below a folder with every WAD in another and writes `wads_needed.txt`. The game mode is read from
the map's entities: bomb sites (de_), hostages + rescue zones (cs_), otherwise elimination (as_oilrig).

## Weapons and players

`bake_assets.py` rebakes view-model and player atlases (resumable: finished weapons are cached as `v_*.json`, `--force` redoes them).
Weapon ids in `script.lua` follow the order of `WEAPONS` in that file. Third-person pose classes: 0 pistol, 1 rifle, 2 shotgun,
3 sniper, 4 knife, 5 grenade; poses 52-61 are the two death animations, 62-65 the knife and grenade poses.

## 3D player models (groundwork)

    python dev-tools/bake_meshes.py

Writes every pose the billboards use as a small indexed mesh (`models/players3d/*.txt`, one skin atlas per team). In game `/models 1`
loads them: one shared Away3D geometry per pose, swapped on a soldier's two meshes (legs, body) when the pose changes. About 500
triangles per pose, so ten players cost ~20 draw calls and no skinning. 

## Hostage models

    python dev-tools/bake_hostages.py <cstrike>/models/hostage.mdl

Bakes the real hostage model (two skins, so hostages alternate between them) into `models/players3d/h0.txt`, `h1.txt` and
`images/cstrike/generated/models/h0.png`, `h1.png`: 18 poses (crouching while waiting, standing idle, walking). Hostages are only
drawn as 3D models; if the files are missing the old player billboard is used. `hostage01-08.mdl` are animation data and not needed.
