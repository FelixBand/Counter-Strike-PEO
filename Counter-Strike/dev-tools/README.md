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
