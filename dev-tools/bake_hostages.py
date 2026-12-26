#!/usr/bin/env python3
"""Hostage 3D models (the real models/hostage.mdl) as meshes for the 3D view.

    python dev-tools/bake_hostages.py <path to cstrike/models/hostage.mdl>

hostage.mdl is a single model with two skin families; hostage01-08.mdl next to it are only animation data and are not needed.
Output, in the same format bake_meshes.py writes for the players:
    models/players3d/h0.txt, h1.txt                  one file per skin
    images/cstrike/generated/models/h0.png, h1.png   the skin textures
Poses (single layer): 0-5 crouching and waiting, 6-9 standing idle, 10-17 walking, 18-23 dying, 24-27 flinching.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from goldsrc_mdl import Mdl
import goldsrc_raster as R

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
POSES = [('crouch_idle', 6), ('idle1', 4), ('walk', 8), ('dieforward1', 6), ('flinch', 4)]


def pose_triangles(m, seqname, k, count):
    seq = m.seq(seqname)
    frame = (k * (seq['frames'] - 1) / (count - 1) if seqname.startswith('die') else k * seq['frames'] / count)     # (dying ends on its last frame)
    bones = m.world(*m.pose(seq, frame))
    pelvis = next(i for i, b in enumerate(m.bones) if b[0].endswith('Pelvis'))
    root = bones[pelvis][:2, 3].copy()                    # keep every pose centred on the entity
    bones = [b - np.array([[0, 0, 0, root[0]], [0, 0, 0, root[1]], [0, 0, 0, 0]]) for b in bones]
    for p, uv, _, tex in R.mesh_triangles(m, bones):
        yield p, uv, tex


def export(src, family, key):
    m = Mdl(src)
    m.skin = tuple(int(v) for v in m.skin_families[family])
    poses = []
    for seqname, count in POSES:
        for k in range(count):
            poses.append(list(pose_triangles(m, seqname, k, count)))
    texs, offs, y = [], {}, 0
    for t in m.textures:
        offs[id(t)] = y; y += t['h']; texs.append(t)
    W, H = max(t['w'] for t in texs), y
    atlas = np.zeros((H, W, 4), np.uint8)
    for t in texs:
        atlas[offs[id(t)]:offs[id(t)] + t['h'], :t['w']] = t['rgba']
    (ROOT / 'images/cstrike/generated/models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(ROOT / f'images/cstrike/generated/models/{key}.png', optimize=True)
    lines = [f'{len(poses)} {W} {H}']
    for tris in poses:
        verts, index, remap = [], [], {}
        for p, uv, tex in tris:
            for k in range(3):
                x, y_, z = p[k]
                u = min(max(uv[k][0], 0), tex['w']) / W
                v = (min(max(uv[k][1], 0), tex['h']) + offs[id(tex)]) / H
                sig = (round(x, 1), round(y_, 1), round(z, 1), round(u, 4), round(v, 4))
                if sig not in remap:
                    remap[sig] = len(verts)
                    verts.append((x, z, y_, u, v))        # model x forward, y left, z up -> view x, y up, z left (feet at 0)
                index.append(remap[sig])
        lines.append(f'1 {len(verts)} {len(index)}')
        lines.append(' '.join(f'{a:.2f} {b:.2f} {c:.2f} {d:.4f} {e:.4f}' for a, b, c, d, e in verts))
        lines.append(' '.join(map(str, index)))
    out = ROOT / f'models/players3d/{key}.txt'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('\n'.join(lines) + '\n')
    print(out, len(poses), 'poses,', out.stat().st_size // 1024, 'KB')


if __name__ == '__main__':
    src = sys.argv[1]
    for fam in range(2):
        export(src, fam, f'h{fam}')
    import bake_blends                                   # in-between poses for smooth animation
    for fam in range(2):
        bake_blends.blend_file(ROOT / f'models/players3d/h{fam}.txt', *bake_blends.HOSTAGE)
