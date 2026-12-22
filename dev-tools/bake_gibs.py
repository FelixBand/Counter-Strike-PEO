#!/usr/bin/env python3
"""Bake the break debris (models/*gibs.mdl) and import the debris sounds from your own Half-Life / Counter-Strike install.

    python dev-tools/bake_gibs.py [Half-Life or cstrike folder]     (default: the files Import game files copied into dev-tools/cstrike)

Needs numpy, Pillow and (for the sounds) ffmpeg on the PATH.  Writes
  Counter-Strike/models/gibs/<name>gibs.txt              line 1 count, then per shard: "x y z u v"*  and  indices
  Counter-Strike/images/cstrike/generated/models/gib_<name>.png
  Counter-Strike/sounds/cstrike/debris/*.ogg
"""
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bake_viewmodels import pack
from goldsrc_mdl import Mdl

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
NAMES = ['glass', 'wood', 'metalplate', 'flesh', 'cinder', 'ceiling', 'computer', 'rock']


def folders(base, sub):
    """cstrike first, then valve (most gibs are Half-Life's own)."""
    for d in (base, base / 'cstrike', base.parent / 'cstrike', base / 'cstrike_downloads', base / 'valve', base.parent / 'valve'):
        if (d / sub).is_dir():
            yield d / sub


def bake(name, path):
    m = Mdl(str(path))
    bones = m.world(*m.pose(m.seqs[0], 0))
    textures, shards = {}, []
    for md in (md for _, models in m.bodyparts for md in models):
        if not md['meshes']:
            continue
        world = np.array([bones[b][:, :3] @ v + bones[b][:, 3] for v, b in zip(md['verts'], md['vbone'])])
        corners = []
        for skinref, tris in md['meshes']:
            tex = m.texture_for(skinref)
            textures[tex['name']] = tex['rgba']
            corners += [(tex, c) for tri in tris for c in tri]
        shards.append((world, corners))
    atlas, pos = pack(textures, width=max(256, max(t.shape[1] for t in textures.values()) + 4))
    H, W = atlas.shape[:2]
    lines = [str(len(shards))]
    for world, corners in shards:
        verts = []
        for tex, (v, _, s, t) in corners:
            x, y, z = world[v]
            px, py = pos[tex['name']]
            verts.append('%.2f %.2f %.2f %.5f %.5f' % (x, z, y, (px + s) / W, (py + t) / H))   # renderer: Y is up
        lines.append(' '.join(verts))
        lines.append(' '.join(map(str, range(len(corners)))))
    out = ROOT / 'models/gibs'
    out.mkdir(parents=True, exist_ok=True)
    (out / f'{name}gibs.txt').write_text('\n'.join(lines) + '\n')
    img = ROOT / f'images/cstrike/generated/models/gib_{name}.png'
    img.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(img)
    print(f'{name}: {len(shards)} shards from {path}')


def sounds(base):
    ffmpeg = shutil.which('ffmpeg')
    if not ffmpeg:
        print('ffmpeg not found: sounds skipped')
        return
    out = ROOT / 'sounds/cstrike/debris'
    out.mkdir(parents=True, exist_ok=True)
    done = set()
    for folder in folders(base, 'sound/debris'):
        for f in folder.glob('*.wav'):
            stem = f.stem.lower()
            if stem in done or not stem.startswith(('glass', 'wood', 'metal', 'flesh', 'concrete', 'bust')):
                continue
            subprocess.run([ffmpeg, '-y', '-loglevel', 'error', '-i', str(f), '-c:a', 'libvorbis', '-q:a', '4',
                            str(out / f'{stem}.ogg')], check=True)
            done.add(stem)
    print(f'{len(done)} sounds')


if __name__ == '__main__':
    if len(sys.argv) > 2:
        sys.exit(__doc__)
    base = Path(sys.argv[1]) if len(sys.argv) == 2 else Path(__file__).resolve().parent / 'cstrike'
    for name in NAMES:
        found = next((d / f'{name}gibs.mdl' for d in folders(base, 'models') if (d / f'{name}gibs.mdl').exists()), None)
        if found:
            bake(name, found)
        else:
            print(f'{name}gibs.mdl not found (plain shards are used instead)')
    sounds(base)
