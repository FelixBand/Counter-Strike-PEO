#!/usr/bin/env python3
"""The bomb's real models as meshes for the 3D view: the planted C4 (models/w_c4.mdl) and the backpack the bomb lies in when a
Terrorist drops it (models/w_backpack.mdl), and the thrown grenades (models/w_hegrenade.mdl, w_flashbang.mdl, w_smokegrenade.mdl;
a grenade whose file is missing is skipped and the game draws the HE one in its place).

    python dev-tools/bake_bomb.py <path to cstrike/models>

Output (same format as bake_hostages.py, one pose each):
    models/players3d/c4.txt, pack.txt, he.txt, flash.txt, smoke.txt
    images/cstrike/generated/models/c4.png, pack.png, he.png, flash.png, smoke.png
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from goldsrc_mdl import Mdl
import goldsrc_raster as R

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'


def export(src, key):
    m = Mdl(src)
    seq = m.seqs[0]
    bones = m.world(*m.pose(seq, 0))
    tris = [(p, uv, tex) for p, uv, _, tex in R.mesh_triangles(m, bones)]
    texs, offs, y = [], {}, 0
    for t in m.textures:
        offs[id(t)] = y; y += t['h']; texs.append(t)
    W, H = max(t['w'] for t in texs), y
    atlas = np.zeros((H, W, 4), np.uint8)
    for t in texs:
        atlas[offs[id(t)]:offs[id(t)] + t['h'], :t['w']] = t['rgba']
    (ROOT / 'images/cstrike/generated/models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(ROOT / f'images/cstrike/generated/models/{key}.png', optimize=True)
    verts, index, remap = [], [], {}
    for p, uv, tex in tris:
        for k in range(3):
            x, y_, z = p[k]
            u = min(max(uv[k][0], 0), tex['w']) / W
            v = (min(max(uv[k][1], 0), tex['h']) + offs[id(tex)]) / H
            sig = (round(x, 2), round(y_, 2), round(z, 2), round(u, 4), round(v, 4))
            if sig not in remap:
                remap[sig] = len(verts)
                verts.append((x, z, y_, u, v))            # model x forward, y left, z up -> view x, y up, z left
            index.append(remap[sig])
    lines = [f'1 {W} {H}', f'1 {len(verts)} {len(index)}',
             ' '.join(f'{a:.2f} {b:.2f} {c:.2f} {d:.4f} {e:.4f}' for a, b, c, d, e in verts), ' '.join(map(str, index))]
    out = ROOT / f'models/players3d/{key}.txt'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('\n'.join(lines) + '\n')
    zs = [v[1] for v in verts]
    print(out, len(verts), 'verts, height', round(min(zs), 1), 'to', round(max(zs), 1))


if __name__ == '__main__':
    base = Path(sys.argv[1])
    for src, key in (('w_c4', 'c4'), ('w_backpack', 'pack'), ('w_hegrenade', 'he'), ('w_flashbang', 'flash'), ('w_smokegrenade', 'smoke')):
        if (base / (src + '.mdl')).exists():
            export(base / (src + '.mdl'), key)
        else:
            print('skipped', src + '.mdl', '(not found)')
