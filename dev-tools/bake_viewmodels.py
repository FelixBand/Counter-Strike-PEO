#!/usr/bin/env python3
"""Bake the first-person weapons as real 3D models (called by bake_weapons.py, or run it alone).

    python dev-tools/bake_viewmodels.py [usp ak47 ...]

For every v_*.mdl this writes
  models/weapons3d/v_<key>.txt                 the geometry and one row of vertex positions per animation frame
  images/cstrike/generated/models/v3d_<key>.png  the textures of the model packed into one atlas (v3d_shield.png for all that are held with it)

A GoldSrc vertex belongs to exactly ONE bone, but a triangle can join vertices of different bones (about a third of a view model's triangles
do, e.g. at the wrist), so the mesh cannot be split into rigid per-bone pieces without tearing.  Instead the finished vertex positions of
every animation frame are baked, so the renderer only has to copy one row into the vertex buffer (no skinning at runtime).

The frames are those of bake_assets.clip_frames (the clips of bake_assets.VIEW): frame number = the first frame of the clip + k, as in VIEW_DATA of the script.

Positions are in camera space:  X = model y (right), Y = model z - 1 (up, V_CalcRefdef draws the model one unit low),
Z = model x (forward), quantized to 1/100 unit.  The renderer has no lighting, so the baked per-vertex
shading is dropped (the material is tinted a little darker instead).

File layout:
  line 1   nsrc nv ni nf                  source vertices, mesh vertices, indices, frames
  line 2   nv * "s u v"                   per mesh vertex: index of its source vertex, texture coordinates in the atlas (0..1)
  line 3   ni indices
  line 4.. nf rows of nsrc * 3 integers   (X Y Z) * 100

The weapons with a silencer and the ones held with the shield have many more frames, so their files keep the bones instead of the finished
positions (a tenth of the size); the game works the positions of a frame out when it is first shown:
  line 1   nsrc nv ni nf nb               nb = number of bones
  line 4   nsrc * "bone x y z"            source vertices in the space of their bone, (x y z) * 100
  line 5.. nf rows of nb * 12 integers    a 3x4 matrix per bone: the rotation * 10000 row by row, then the translation * 100
  last     indices of the source vertices of the silencer, or -
"""
import hashlib
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bake_assets as B
from goldsrc_mdl import Mdl

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
OUTW = ROOT / 'models/weapons3d'
Q = 100.0


def pack(textures, width=1024, pad=2):
    order = sorted(textures, key=lambda k: -textures[k].shape[0])
    x = y = shelf = 0
    pos = {}
    for k in order:
        h, w = textures[k].shape[:2]
        if x + w + pad > width: x, y, shelf = 0, y + shelf + pad, 0
        pos[k] = (x, y); x += w + pad; shelf = max(shelf, h)
    atlas = np.zeros((y + shelf, width, 4), np.uint8)
    for k, (px, py) in pos.items():
        h, w = textures[k].shape[:2]
        atlas[py:py + h, px:px + w] = textures[k]
        # bleed the border so bilinear filtering never picks up the neighbour
        atlas[py:py + h, px + w:px + w + 1] = textures[k][:, -1:]
        atlas[py + h:py + h + 1, px:px + w] = textures[k][-1:, :]
    return atlas, pos


def texture_key(tex):
    return hashlib.sha1(tex['rgba'].tobytes()).hexdigest() + tex['name']


def bake(key):
    m = B.view_model(key)
    side = -1 if key.startswith('shield_') else 1        # (built right-handed: not mirrored, and the triangles face the other way)
    clips = B.clip_frames(m, key)
    # ---- topology: every (bodypart, vertex) used by a triangle is a source vertex
    src_of, src_list = {}, []
    textures, tex_key = {}, {}
    tri_data = []                                        # (skinref texture key, [(bodypart, vertex index, s, t)] * 3)
    for bp, (_, models) in enumerate(m.bodyparts):
        md = models[0]
        if not len(md['verts']): continue
        for skinref, tris in md['meshes']:
            tex = m.texture_for(skinref)
            tk = texture_key(tex)
            textures.setdefault(tk, tex['rgba'])
            for t in tris:
                tri = []
                for c in (0, 1, 2)[::side]:
                    vi = int(t[c, 0])
                    if (bp, vi) not in src_of:
                        src_of[(bp, vi)] = len(src_list); src_list.append((bp, vi))
                    tri.append((src_of[(bp, vi)], int(t[c, 2]), int(t[c, 3])))
                tri_data.append((tk, tri))
    if side < 0:                                         # the shield, the gloves and all the weapons held with it: one atlas for the lot
        for k in B.VIEW_KEYS:
            if k.startswith('shield_'): textures.update({texture_key(t): t['rgba'] for t in B.view_model(k).textures})
        textures = dict(sorted(textures.items()))
    atlas, pos = pack(textures)
    H, W = atlas.shape[:2]
    verts, remap, idx = [], {}, []
    for tk, tri in tri_data:
        ox, oy = pos[tk]
        th, tw = textures[tk].shape[:2]
        for s, u, v in tri:
            u = min(max(u, 0), tw - 1) + 0.5          # clamp like the sprite rasterizer
            v = min(max(v, 0), th - 1) + 0.5
            sig = (s, tk, round(u, 1), round(v, 1))
            if sig not in remap:
                remap[sig] = len(verts)
                verts.append((s, (u + ox) / W, (v + oy) / H))
            idx.append(remap[sig])
    # ---- one row per frame
    by_bp = {}
    for (bp, vi), n in src_of.items():
        by_bp.setdefault(bp, ([], []))
        by_bp[bp][0].append(n); by_bp[bp][1].append(vi)
    by_bp = {bp: (np.array(a), np.array(b)) for bp, (a, b) in by_bp.items()}
    rows = []
    compact = side < 0 or key in B.SILENCER
    bone_of = [int(m.bodyparts[bp][1][0]['vbone'][vi]) for bp, vi in src_list]
    used = sorted(set(bone_of))
    for action, first, count, seq in clips + [c[:4] for c in B.off_clips(m, key) if c[4]]:
        for k in range(count):
            frame = k * (seq['frames'] - 1) / max(count - 1, 1)
            bones = np.array(m.world(*m.pose(seq, frame)))
            if compact:
                r = np.stack([bones[used, 1] * side, bones[used, 2], bones[used, 0]], 1)      # to camera space, as below
                r[:, 1, 3] -= 1.0
                rows.append(' '.join(str(int(round(v))) for b in r for v in [*(b[:, :3] * 10000).reshape(-1), *(b[:, 3] * Q)]))
                continue
            pts = np.zeros((len(src_list), 3))
            for bp, (ns, vis) in by_bp.items():
                md = m.bodyparts[bp][1][0]
                bb = bones[md['vbone'][vis]]
                pts[ns] = np.einsum('nij,nj->ni', bb[:, :, :3], md['verts'][vis]) + bb[:, :, 3]
            cam = np.stack([pts[:, 1], pts[:, 2] - 1.0, pts[:, 0]], 1)
            rows.append(' '.join(str(int(round(c * Q))) for c in cam.reshape(-1)))
    OUTW.mkdir(parents=True, exist_ok=True)
    (B.OUT / 'models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(B.OUT / 'models' / f"v3d_{'shield' if side < 0 else key}.png", optimize=True)
    lines = [f'{len(src_list)} {len(verts)} {len(idx)} {len(rows)}' + (f' {len(used)}' if compact else ''),
             ' '.join(f'{s} {u:.5f} {v:.5f}' for s, u, v in verts),
             ' '.join(map(str, idx))]
    if compact:
        local = [m.bodyparts[bp][1][0]['verts'][vi] for bp, vi in src_list]
        lines.append(' '.join(f'{used.index(b)} ' + ' '.join(str(int(round(c * Q))) for c in p) for b, p in zip(bone_of, local)))
    lines += rows
    if compact:
        lines.append(' '.join(str(i) for i, b in enumerate(bone_of) if m.bones[b][0] == B.SILENCER.get(key)) or '-')
    (OUTW / f'v_{key}.txt').write_text('\n'.join(lines) + '\n')
    size = (OUTW / f'v_{key}.txt').stat().st_size // 1024
    print(f'  v_{key}: {len(src_list)} source vertices, {len(verts)} mesh vertices, {len(idx) // 3} triangles, {len(rows)} frames, {size} KB, atlas {W}x{H}')


def main(keys=None):
    if sys.argv[0].endswith('bake_viewmodels.py') and len(sys.argv) > 1:
        keys = [a for a in sys.argv[1:] if not a.startswith('-')]
    for key in keys or B.VIEW_KEYS:
        bake(key)


if __name__ == '__main__':
    import os
    if os.environ.get('CS_MODELS'): B.MODELS = Path(os.environ['CS_MODELS'])
    main()
