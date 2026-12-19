#!/usr/bin/env python3
"""Real 3D player models: the same poses as the billboard atlases, but as meshes.

    python dev-tools/bake_meshes.py

Every pose that bake_assets.py renders into the sprite atlas (24 leg poses, 42 torso/aim/shoot/reload/death poses) is written as a
small indexed triangle list in the coordinates the 3D view uses. The game keeps ONE shared Away3D geometry per pose and swaps it on
a soldier's meshes when the pose changes, so animation costs nothing beyond a pointer swap, and 10 players are about 20 draw
calls. Skeletal animation on the GPU is deliberately not used: the game never needs a pose that is not in this set.

Output (all optional - the game falls back to billboards without them):
    models/players3d/{t,ct}.txt                      line 1: "poses atlasW atlasH", then per pose: "layer nVerts nIdx",
                                                     verts "x y z u v ...", indices "a b c ..."  (layer 0 legs, 1 body)
    images/cstrike/generated/models/{t,ct}.png       one atlas of the model's skin textures

Turn it on in game with /models 1.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bake_assets as B

ROOT = B.OUT.parents[2] if hasattr(B, 'OUT') else Path('.')
collected = []

def fake_render(meshes, origin_z, ss=2, zoom=1.0):
    collected.append(([list(m) for m in meshes], origin_z))
    return [None] * B.DIRS
B.render_cells = fake_render

def export(key, cfg):
    collected.clear()
    try:
        B.bake_team(key, cfg)
    except Exception:
        pass                                            # it fails after the loops, assembling cells that do not exist
    print(key, len(collected), 'poses')
    texnames, tex_y, H, W = {}, 0, 0, 0
    for tris, _ in collected:                            # first pass: which textures, how big
        for mesh in tris:
            for p, uv, n, tex in mesh:
                if id(tex) not in texnames:
                    texnames[id(tex)] = (tex, 0)
    tex_list = [t for t, _ in texnames.values()]
    W = max(t['w'] for t in tex_list)
    offs, y = {}, 0
    for t in tex_list:
        offs[id(t)] = y
        y += t['h']
    H = y
    atlas = np.zeros((H, W, 4), np.uint8)
    for t in tex_list:
        atlas[offs[id(t)]:offs[id(t)] + t['h'], :t['w']] = t['rgba']
    (ROOT / 'images/cstrike/generated/models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(ROOT / f'images/cstrike/generated/models/{key}.png', optimize=True)
    lines = [f'{len(collected)} {W} {H}']
    for i, (meshes, origin) in enumerate(collected):
        verts, index, remap = [], [], {}
        for mesh in meshes:
            for p, uv, n, tex in mesh:
                ids = []
                for k in range(3):
                    x, y_, z = p[k]
                    u = uv[k][0] / W
                    v = (uv[k][1] + offs[id(tex)]) / H
                    sig = (round(x, 1), round(y_, 1), round(z, 1), round(u, 4), round(v, 4))
                    if sig not in remap:
                        remap[sig] = len(verts)
                        verts.append((x, z + origin, y_, u, v))   # model x forward, y left, z up -> view x, y up, z left
                    ids.append(remap[sig])
                index += ids
        lines.append(f'{0 if i < 24 else 1} {len(verts)} {len(index)}')
        lines.append(' '.join(f'{a:.2f} {b:.2f} {c:.2f} {d:.4f} {e:.4f}' for a, b, c, d, e in verts))
        lines.append(' '.join(map(str, index)))
    out = ROOT / f'models/players3d/{key}.txt'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('\n'.join(lines) + '\n')
    tris = sum(len(c[0]) and sum(len(m) for m in c[0]) for c in collected)
    print(f'  {out} {out.stat().st_size // 1024} KB, avg {tris // max(1, len(collected))} triangles per pose')

if __name__ == '__main__':
    for key, cfg in B.TEAMS.items():
        export(key, cfg)
    import bake_blends                                   # in-between poses for smooth animation
    bake_blends.main(Path(__file__).resolve().parents[1])
