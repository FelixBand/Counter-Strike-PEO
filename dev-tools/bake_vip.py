#!/usr/bin/env python3
"""The VIP of the assassination maps (as_): the real models/player/vip/vip.mdl in the format of the CT and T models.

    CS_MODELS=<path to cstrike/models> python dev-tools/bake_vip.py

Writes models/players3d/vip.txt and images/cstrike/generated/models/vip.png. The game loads them on maps with a VIP only (slot VIP_SLOT of
maps/bsp_world.lua). He carries a USP and a knife and nothing else, so the poses of the other weapons are left out (an empty triangle).
"""
from pathlib import Path

import bake_meshes as M
import bake_blends

CFG = dict(M.B.TEAMS['ct'], model='player/vip/vip')
KEEP_BANK = {0, 1, 2, 3, 4, 20, 21, 28, 29}                     # of the 32 torso poses: pistol standing (5), pistol crouched (2), knife (2)
EMPTY = ['1 3 3', ' '.join(['0 0 0 0 0'] * 3), '0 1 2']


groups = {}                                                     # triangle count (legs, upper body, whole body) -> corner -> vertex number


def corners(meshes, origin, offsets, width, height):
    return [(p[k][0], p[k][2] + origin, p[k][1], uv[k][0] / width, (uv[k][1] + offsets[M.texture_key(tex)]) / height)
            for mesh in meshes for p, uv, _n, tex in mesh for k in range(3)]


def weld(poses, info):
    """Corners are one vertex when they coincide in EVERY pose: all poses of a group then share one triangle list and can be blended."""
    for meshes, origin in poses:
        c = corners(meshes, origin, *info)
        sig = groups.setdefault(len(c), [()] * len(c))
        groups[len(c)] = [a + (tuple(round(v, 1) for v in b[:3]) + tuple(round(v, 4) for v in b[3:]),) for a, b in zip(sig, c)]
    for n, sigs in groups.items():
        number = {}
        groups[n] = [number.setdefault(s, len(number)) for s in sigs]


def encode_pose(meshes, origin, offsets, width, height, layer):
    c = corners(meshes, origin, offsets, width, height)
    idx = groups[len(c)]
    verts = [None] * (max(idx) + 1)
    for i, v in zip(idx, c):
        verts[i] = v
    return [f'{layer} {len(verts)} {len(idx)}',
            ' '.join(f'{a:.2f} {b:.2f} {d:.2f} {e:.4f} {f:.4f}' for a, b, d, e, f in verts),
            ' '.join(map(str, idx))]


def strip(path):
    lines = path.read_text().splitlines()
    n, _, _, samples, first, count, _ = map(int, lines[0].split())
    drop = [M.PITCH_POSES[k] for k in range(count) if k not in KEEP_BANK]
    drop += [n + s * count + k for s in range(samples) for k in range(count) if k not in KEEP_BANK]
    for p in drop:
        lines[1 + p * 3:4 + p * 3] = EMPTY
    seen = {}
    for p in range(n + samples * count):                        # the same triangles again: "=k", see bake_blends.py
        at = 3 + p * 3
        if not lines[at].startswith('='):
            k = seen.setdefault(lines[at], p)
            if k != p:
                lines[at] = f'={k}'
    path.write_text('\n'.join(lines) + '\n')
    print(f'{path.name}: {len(drop)} unused poses emptied, {path.stat().st_size // 1024} KB')


if __name__ == '__main__':
    out = Path(M.ROOT) / 'models/players3d/vip.txt'
    base = M.collect_team('vip', CFG)
    width, height, offsets = M.build_atlas_info('vip', base)
    weld(base, (offsets, width, height))
    M.encode_pose = encode_pose
    M.export('vip', CFG)
    bake_blends.blend_file(out, *bake_blends.PLAYER)
    M.append_pitch_bank('vip', CFG)
    strip(out)
