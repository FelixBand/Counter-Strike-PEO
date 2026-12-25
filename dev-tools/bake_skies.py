#!/usr/bin/env python3
"""Bake the skybox of a map, the way GoldSrc / Xash3D find it.

    python dev-tools/bake_skies.py de_dust2.bsp [--name de_dust2] [--game-dir <cstrike folder>] [--pack mods/MyPack]
    python dev-tools/bake_skies.py --folder <folder with .bsp files>     (every map below it)

What the engine does (xash3d-fwgs: engine/client/dll_int/ref_common.c, R_SetupSky):
  * the worldspawn entity's "skyname" key names the sky; a map without one gets "desert" (the engine default, sv_skyname);
  * the six faces are gfx/env/<skyname>{rt,bk,lf,ft,up,dn}.tga (.bmp too; a "_" before the suffix is also accepted); all six
    must be there, or the engine falls back to "desert";
  * the images are used as they are (no rotation or flipping on the way in).

Writes, into the mod (the Counter-Strike mod, or --pack):
  images/skybox/<skyname><suffix>.png        the six faces (shared by every map that uses that sky)
  maps/<name>/sky.txt                        "<skyname> <half size of the sky cube>"

The game files come from --game-dir, from dev-tools/cstrike (what "Import game files" copies) and from the usual Steam folders.
Needs Pillow.
"""
from __future__ import annotations

import argparse
import math
import re
import sys
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent / 'Counter-Strike'
SUFFIXES = ('rt', 'bk', 'lf', 'ft', 'up', 'dn')          # r_skyBoxSuffix: the order the engine loads them in
DEFAULT_SKY = 'desert'                                   # DEFAULT_SKYBOX_NAME
EXTENSIONS = ('tga', 'bmp')                              # (the engine also reads dds; Pillow cannot)
DELIMITERS = ('', '_')                                   # "no space for HL style, underscore for Q1 style"

STEAM_GUESSES = (
    r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life',
    r'C:\Program Files\Steam\steamapps\common\Half-Life',
    '~/Library/Application Support/Steam/steamapps/common/Half-Life',
    '~/.steam/steam/steamapps/common/Half-Life',
    '~/.local/share/Steam/steamapps/common/Half-Life',
)


class SkyError(Exception):
    pass


def clean_sky_name(name: str) -> str:
    name = re.sub(r'[^a-z0-9_\-]', '', (name or '').strip().lower())
    return name or DEFAULT_SKY


def game_dirs(extra=()):
    """Folders that may hold gfx/env/: the ones given, the imported copy, the cstrike / czero / valve folders of a Steam install."""
    dirs = [Path(d).expanduser() for d in extra if d]
    dirs.append(HERE / 'cstrike')
    for guess in STEAM_GUESSES:
        base = Path(guess).expanduser()
        dirs += [base / 'cstrike', base / 'cstrike_downloads', base / 'czero', base / 'valve']
    return [d for d in dirs if d.is_dir()]


def env_folders(dirs):
    out = []
    for d in dirs:
        for cand in (d / 'gfx' / 'env', d / 'env', d):
            if cand.is_dir() and cand not in out:
                out.append(cand)
                break
    return out


def find_faces(sky: str, folders):
    """{suffix: path} when one folder has all six faces in one format (like CheckSkybox), else None."""
    for folder in folders:
        have = {p.name.lower(): p for p in folder.iterdir() if p.is_file()}
        for ext in EXTENSIONS:
            for delim in DELIMITERS:
                found = {s: have.get(f'{sky}{delim}{s}.{ext}') for s in SUFFIXES}
                if all(found.values()):
                    return found
    return None


def read_skyname(bsp) -> str:
    """worldspawn's "skyname" (the entity list's first entity)."""
    world = bsp.entities[0] if bsp.entities else {}
    return clean_sky_name(world.get('skyname', ''))


def sky_half_size(bsp) -> int:
    """Half the edge of the sky cube. It has to lie behind every wall the player can see: the cube moves with the camera, so the
    farthest any vertex of the map can be from the camera is the diagonal of the map's box (the engine uses its far clip / 2)."""
    mins, maxs = bsp.models[0][0:3], bsp.models[0][3:6]
    diag = math.sqrt(sum((hi - lo) ** 2 for lo, hi in zip(mins, maxs)))
    return int(max(4096, math.ceil(diag * 1.05 / 256) * 256))


def bake_faces(sky: str, faces, out_root: Path, log=print):
    dst = out_root / 'images' / 'skybox'
    dst.mkdir(parents=True, exist_ok=True)
    for suffix, src in faces.items():
        img = Image.open(src).convert('RGB')                 # TGA origin flags are handled by Pillow; sky faces have no alpha
        img.save(dst / f'{sky}{suffix}.png', optimize=True)
    size = Image.open(faces['rt']).size
    log(f'sky "{sky}": 6 faces {size[0]}x{size[1]} -> {dst}')


def bake_sky(bsp, name: str, out_root: Path, game_dir=None, log=print) -> str | None:
    """Bake the sky of an opened Bsp as maps/<name>/sky.txt. Returns the sky used, or None when none could be found
    (the map then keeps the flat sky colour)."""
    folders = env_folders(game_dirs([game_dir] if game_dir else []))
    wanted = read_skyname(bsp)
    used, faces = wanted, find_faces(wanted, folders)
    if faces is None and wanted != DEFAULT_SKY:
        log(f'sky "{wanted}" is missing or incomplete; using "{DEFAULT_SKY}" like the engine does')
        used, faces = DEFAULT_SKY, find_faces(DEFAULT_SKY, folders)
    if faces is None:
        log(f'no sky images for "{wanted}": point --game-dir at your cstrike folder (it has gfx/env/{wanted}rt.tga ...). The map keeps a flat sky colour.')
        return None
    bake_faces(used, faces, out_root, log)
    out = out_root / 'maps' / name
    out.mkdir(parents=True, exist_ok=True)
    (out / 'sky.txt').write_text(f'{used} {sky_half_size(bsp)}\n')
    return used


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('bsp', nargs='?')
    ap.add_argument('--name')
    ap.add_argument('--folder', help='bake every .bsp below this folder')
    ap.add_argument('--game-dir', help='your cstrike (or valve) folder')
    ap.add_argument('--pack', help='write into this mod folder instead of the Counter-Strike mod')
    args = ap.parse_args()
    sys.path.insert(0, str(HERE))
    import bsp2port

    out_root = Path(args.pack).resolve() if args.pack else ROOT
    if args.folder:
        paths = sorted(Path(args.folder).rglob('*.bsp'))
    elif args.bsp:
        paths = [Path(args.bsp)]
    else:
        ap.error('give a .bsp or --folder')
    for path in paths:
        name = bsp2port.clean_name(args.name or path.stem) if len(paths) == 1 else bsp2port.clean_name(path.stem)
        if not (out_root / 'maps' / name).is_dir():
            print(f'{name}: not converted yet, skipped')
            continue
        try:
            bake_sky(bsp2port.Bsp(path), name, out_root, args.game_dir)
        except Exception as e:                               # one bad map must not stop the rest
            print(f'{name}: {e}')


if __name__ == '__main__':
    main()
