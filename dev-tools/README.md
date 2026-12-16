# GoldSrc asset preparation

These local-only helpers prepare assets from a Counter-Strike 1.6 installation.
They do not bundle game assets; generated models, textures, and OGG files stay
under the repository's existing `cstrike/`, `images/`, and `sounds/` folders.

## Copy the required models

Run from PowerShell:

```powershell
.\dev-tools\prepare_goldsrc_assets.ps1 -SourceCstrikePath 'C:\Games\Counter-Strike\cstrike'
```

The script copies the four view models and the GIGN/Guerilla player models
needed by the project into `cstrike/models/`.

## Convert audio to OGG

Install `ffmpeg` with Vorbis encoding support, then run:

```powershell
.\dev-tools\convert_goldsrc_audio.ps1 -SourceCstrikePath 'C:\Games\Counter-Strike\cstrike'
```

It converts only the weapon, reload, footstep, and jump sounds used by the
project into `sounds/cstrike/`. Missing source files or a failed conversion
are reported as errors.

## Rebuild animated weapon meshes

The exporter requires Blender's Python (`mathutils`) and the GoldSrc MDL
importer's `src` package. Set `GOLDSRC_MDL_IMPORTER` to the importer directory
that contains `src/`, and ensure the base player-mesh manifest exists at
`%TEMP%\goldsrc_mesh_manifest.json` (or set `CS_MESH_MANIFEST` to its path).
Then run the exporter with Blender:

```powershell
$env:GOLDSRC_MDL_IMPORTER = 'C:\path\to\io_scene_goldsrc_mdl'
blender --background --python .\dev-tools\export_goldsrc_weapon_animations.py
```

It samples the original view-model sequences, maps GoldSrc's negative-Y weapon
forward axis into view depth, and writes the packed data to
`images/cstrike/generated/mesh/model_data_v2.png`. Keep the corresponding
weapon clip bounds and model offsets in `data/counter-strike/script.lua` in
sync with the generated manifest.
