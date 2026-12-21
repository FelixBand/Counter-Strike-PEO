#!/usr/bin/env python3
"""Bake GoldSrc player meshes, including the original Counter-Strike pitch blend.

Run from this directory's parent with: python dev-tools/bake_meshes.py
The standard 174 poses remain first in each model file. Pitch variants follow
in a compact bank for the 28 standing/crouched aim, shoot, and reload poses,
plus the four knife/grenade poses. The runtime samples this bank by pitch.
"""
import hashlib
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bake_assets as B

ROOT = B.OUT.parents[2] if hasattr(B, 'OUT') else Path('.')
PITCH_MIN = -15.0
PITCH_MAX = 15.0
PITCH_SAMPLES = 25
PITCH_POSES = list(range(24, 52)) + list(range(62, 66))
collected = []
ATLAS_INFO = {}


def texture_key(tex):
    digest = hashlib.sha1(tex['rgba'].tobytes()).hexdigest()
    return (tex['name'], int(tex['w']), int(tex['h']), digest)


def fake_render(meshes, origin_z, ss=2, zoom=1.0):
    collected.append(([list(m) for m in meshes], origin_z))
    return [None] * B.DIRS

B.render_cells = fake_render


def collect_team(key, cfg, pitch=None):
    collected.clear()
    B.PITCH_BAKE_DEGREES = 0.0 if pitch is None else float(pitch)
    try:
        B.bake_team(key, cfg)
    except Exception as exc:
        if not collected:
            raise RuntimeError(
                f"{key}: bake_assets.bake_team failed before exporting any geometry; "
                f"check the model inputs and traceback below ({type(exc).__name__}: {exc})"
            ) from exc
        # bake_team reaches its normal sprite-atlas assembly after all geometry
        # has been captured; that final image assembly is intentionally skipped.
        print(f"  {key}: stopped after capturing {len(collected)} poses: {type(exc).__name__}: {exc}")
    return list(collected)


def build_atlas_info(key, poses):
    tex_by_key = {}
    for meshes, _ in poses:
        for mesh in meshes:
            for _, _, _, tex in mesh:
                k = texture_key(tex)
                tex_by_key.setdefault(k, tex)
    if not tex_by_key:
        raise RuntimeError(f'{key}: no model textures were captured')
    width = max(int(t['w']) for t in tex_by_key.values())
    offsets, y = {}, 0
    for k, tex in tex_by_key.items():
        offsets[k] = y
        y += int(tex['h'])
    atlas = np.zeros((y, width, 4), np.uint8)
    for k, tex in tex_by_key.items():
        yy = offsets[k]
        atlas[yy:yy + int(tex['h']), :int(tex['w'])] = tex['rgba']
    (ROOT / 'images/cstrike/generated/models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(ROOT / f'images/cstrike/generated/models/{key}.png', optimize=True)
    return width, y, offsets


def encode_pose(meshes, origin, offsets, width, height, layer):
    verts, indices, remap = [], [], {}
    for mesh in meshes:
        for p, uv, _normal, tex in mesh:
            off = offsets.get(texture_key(tex))
            if off is None:
                raise RuntimeError(f"pitch bake found a texture not in the base atlas: {tex['name']}")
            ids = []
            for k in range(3):
                x, y_model, z = p[k]
                u = uv[k][0] / width
                v = (uv[k][1] + off) / height
                sig = (round(x, 1), round(y_model, 1), round(z, 1), round(u, 4), round(v, 4))
                if sig not in remap:
                    remap[sig] = len(verts)
                    verts.append((x, z + origin, y_model, u, v))
                ids.append(remap[sig])
            indices.extend(ids)
    return [f'{layer} {len(verts)} {len(indices)}',
            ' '.join(f'{a:.2f} {b:.2f} {c:.2f} {d:.4f} {e:.4f}' for a, b, c, d, e in verts),
            ' '.join(map(str, indices))]


def export(key, cfg):
    poses = collect_team(key, cfg)
    if len(poses) != 66:
        raise RuntimeError(f'{key}: expected 66 base poses, captured {len(poses)}')
    print(key, len(poses), 'base poses')
    width, height, offsets = build_atlas_info(key, poses)
    lines = [f'{len(poses)} {width} {height}']
    for i, (meshes, origin) in enumerate(poses):
        lines.extend(encode_pose(meshes, origin, offsets, width, height, 0 if i < 24 else 1))
    out = ROOT / f'models/players3d/{key}.txt'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('\n'.join(lines) + '\n')
    tris = sum(sum(len(m) for m in c[0]) for c in poses)
    print(f'  {out} {out.stat().st_size // 1024} KB, avg {tris // len(poses)} triangles per pose')
    ATLAS_INFO[key] = (width, height, offsets)


def append_pitch_bank(key, cfg):
    width, height, offsets = ATLAS_INFO[key]
    out = ROOT / f'models/players3d/{key}.txt'
    lines = out.read_text().splitlines()
    head = lines[0].split()
    if len(head) != 3 or int(head[0]) != 174:
        raise RuntimeError(f'{out}: expected the 174-pose file produced by bake_blends.py')
    if PITCH_SAMPLES < 2 or len(PITCH_POSES) != 32:
        raise RuntimeError('invalid pitch bank configuration')
    bank_lines = []
    samples = np.linspace(PITCH_MIN, PITCH_MAX, PITCH_SAMPLES)
    for sample_no, degrees in enumerate(samples):
        poses = collect_team(key, cfg, float(degrees))
        torso = [(meshes, origin) for meshes, origin in poses if len(meshes) == 2]
        if len(torso) != len(PITCH_POSES):
            raise RuntimeError(f'{key} pitch {degrees:+.2f}: expected {len(PITCH_POSES)} torso poses, captured {len(torso)}')
        for meshes, origin in torso:
            bank_lines.extend(encode_pose(meshes, origin, offsets, width, height, 1))
        print(f'  {key}: pitch sample {sample_no + 1}/{PITCH_SAMPLES} ({degrees:+.2f} degrees)')
    lines[0] = ' '.join(head + [str(PITCH_SAMPLES), '24', str(len(PITCH_POSES)), '1'])   # the 7th field: no guns baked in
    out.write_text('\n'.join(lines + bank_lines) + '\n')
    print(f'  {out}: appended {PITCH_SAMPLES * len(PITCH_POSES)} GoldSrc pitch meshes')


if __name__ == '__main__':
    B.PITCH_BAKE_DEGREES = 0.0
    B.BAKE_GUNS = False                      # the weapons are separate meshes now (bake_weapons.py)
    for key, cfg in B.TEAMS.items():
        export(key, cfg)
    import bake_blends
    bake_blends.main(Path(__file__).resolve().parents[1])
    for key, cfg in B.TEAMS.items():
        append_pitch_bank(key, cfg)
