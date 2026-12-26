#!/usr/bin/env python3
"""In-between poses for the 3D character models, so animations are not limited to the handful of keyframes the MDLs were baked at.

    python dev-tools/bake_blends.py

The renderer swaps one shared geometry per pose, which costs nothing, but it also means a walk cycle is only 6-8 frames per stride.
This appends linearly blended poses after the keyframes in models/players3d/{t,ct,h0,h1}.txt:  for every adjacent pair of keyframes
in a cycle, S-1 extra poses (t = 1/S ... (S-1)/S).  Poses of one cycle share their vertex order and indices (checked here), and the
extra poses write their index list as "=N" (same as pose N) so the files stay small.  Re-running is safe: it first cuts the file back
to its keyframes.  bake_meshes.py and bake_hostages.py call this at the end.

The layout MUST match BLEND in scripts/counter-strike.lua: after the keyframes, chain after chain, pair after pair,
step after step.   index = base + sum(earlier chains: pairs * (S-1)) + pair * (S-1) + (step - 1)
"""
import sys
from pathlib import Path

# (first keyframe, count, steps per keyframe, wraps around)
PLAYER = (66, [(4, 8, 4, True), (12, 6, 6, True), (18, 6, 6, True), (52, 5, 4, False), (57, 5, 4, False)])
HOSTAGE = (28, [(0, 6, 4, True), (6, 4, 4, True), (10, 8, 4, True), (18, 6, 4, False)])
FILES = {'t': PLAYER, 'ct': PLAYER, 'h0': HOSTAGE, 'h1': HOSTAGE}


def blend_file(path, base, chains):
    lines = path.read_text().split('\n')
    if lines and lines[-1] == '':
        lines.pop()
    head = lines[0].split()
    poses = []
    for i in range(base):
        meta = lines[1 + i * 3].split()
        poses.append((meta, [float(v) for v in lines[2 + i * 3].split()], lines[3 + i * 3]))
    out = [' '.join([str(base)] + head[1:])]
    for meta, _, _ in poses:
        pass
    body = []
    for i, (meta, verts, idx) in enumerate(poses):
        body += [' '.join(meta), lines[2 + i * 3], idx]
    extra = 0
    for first, count, steps, wrap in chains:
        for i in range(count if wrap else count - 1):
            a = first + i
            b = first + (i + 1) % count if wrap else a + 1
            (ma, va, ia), (mb, vb, ib) = poses[a], poses[b]
            if ma[1] != mb[1] or ia != ib:
                raise SystemExit(f'{path.name}: poses {a} and {b} have different topology, cannot blend')
            for s in range(1, steps):
                t = s / steps
                nv = len(va) // 5
                v = []
                for k in range(nv):
                    o = k * 5
                    for c in range(3):
                        v.append(va[o + c] + (vb[o + c] - va[o + c]) * t)
                    v += [va[o + 3], va[o + 4]]
                body += [' '.join(ma), ' '.join(f'{x:.2f}' if n % 5 < 3 else f'{x:.4f}' for n, x in enumerate(v)), f'={a}']
                extra += 1
    out[0] = ' '.join([str(base + extra)] + head[1:])
    path.write_text('\n'.join(out + body) + '\n')
    return extra


def main(root):
    for key, (base, chains) in FILES.items():
        p = root / f'models/players3d/{key}.txt'
        if p.exists():
            n = blend_file(p, base, chains)
            print(f'{p.name}: +{n} in-between poses, {p.stat().st_size // 1024} KB')


if __name__ == '__main__':
    main(Path(__file__).resolve().parents[1] / 'Counter-Strike')
