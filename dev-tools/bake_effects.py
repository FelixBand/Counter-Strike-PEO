#!/usr/bin/env python3
"""The small effects of the 3D view (engine/fx.lua) in one picture: decals (bullet holes, broken glass, blood, scorch marks), wall puffs,
blood spray, sparks, the glow of dynamic lights, the ejected shells, and the flashlight icon of the HUD.

    python dev-tools/bake_effects.py <cstrike folder>          (Half-Life's own files are read from the valve folder beside it)

Reads decals.wad, sprites/*.spr and models/*shell*.mdl. The light glow and the spark streaks are drawn here: the engine makes those itself.

Output:
    images/cstrike/generated/fx/effects.png     all tiles, one RGBA picture, 512 wide
    images/cstrike/generated/fx/flashlight.png  empty lamp, full lamp (each 32x32) and the beam (16x32), side by side
    models/fx/effects.txt                       "<width> <height>", then "<tile name> x y w h" lines; a "shell <name>" line is followed by its
                                                corners "x y z u v" (renderer axes, Y is up), three per triangle
"""
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bake_sprites import find, read_spr, to_rgba
from bake_viewmodels import pack
from goldsrc_mdl import Mdl

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
SHELLS = {'pistol': 'pshell', 'rifle': 'rshell', 'big': 'rshell_big', 'shotgun': 'shotgunshell'}
DECALS = ['shot1', 'shot2', 'shot3', 'shot4', 'shot5', 'break1', 'break2', 'break3', 'bproof1', 'blood1', 'blood2', 'blood3', 'blood4',
          'blood5', 'blood6', 'scorch1', 'scorch2', 'smscorch1', 'smscorch2']


def wad_decals(path):
    """{name: RGBA}. A decal texture has one colour, the last of its palette; the index of a pixel is how opaque it is."""
    b = path.read_bytes()
    magic, count, table = struct.unpack_from('<4sii', b)
    if magic != b'WAD3':
        raise SystemExit(f'{path}: not a WAD3 file')
    out = {}
    for i in range(count):
        off, _, _, _, _, _, name = struct.unpack_from('<iiibbh16s', b, table + i * 32)
        name = name.split(b'\0')[0].decode('latin1').lower().lstrip('{')
        if name in DECALS:
            w, h, mip = struct.unpack_from('<III', b, off + 16)
            pal = off + 40 + w * h * 85 // 64 + 2
            a = np.zeros((h, w, 4), np.uint8)
            a[..., :3] = np.frombuffer(b, np.uint8, 3, pal + 765)
            a[..., 3] = np.frombuffer(b, np.uint8, w * h, off + mip).reshape(h, w)
            out[name] = a
    return out


def tinted(alpha, rgb):
    """The renderer draws the puffs blended, not additive: a light colour with the brightness of the sprite as its opacity looks the same."""
    out = np.zeros(alpha.shape + (4,), np.uint8)
    out[..., :3], out[..., 3] = rgb, np.clip(alpha, 0, 255)
    return out


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    base = Path(sys.argv[1])
    valve = base.parent / 'valve'
    # "Import game files" of the Studio copies the sprites into folders of their own
    folders = [base / 'sprites', valve / 'sprites', base / 'sprites_cs', base / 'sprites_valve']

    def frames(name):
        p = find(name, folders)
        if p is None:
            raise SystemExit(f'{name}.spr not found')
        fmt, _, pal, fr = read_spr(p)
        return [to_rgba(fmt, pal, f) for f in fr]

    tiles = {}
    for name, a in wad_decals(base / 'decals.wad').items():
        tiles[name] = a
    c = (np.arange(32) + 0.5) / 16 - 1
    fall = np.clip(1 - np.sqrt(c[None, :] ** 2 + c[:, None] ** 2), 0, 1)[..., None]         # a dynamic light loses brightness in a straight line
    for name, rgb in (('white', (255, 255, 255)), ('muzzle', (255, 214, 150)), ('fire', (255, 176, 70))):
        for k in range(1, 9):                                                              # eight steps: a light fades by taking another tile
            a = np.full((32, 32, 4), 255, np.uint8)
            a[..., :3] = fall * np.array(rgb) * k / 8
            tiles[f'{name}{k}'] = a
    for name, rgb, thick, spr in (('stone', (232, 230, 224), 0.30, 'wall_puff1'), ('wood', (214, 160, 100), 0.42, 'wall_puff3'),
                                  ('dust', (216, 212, 204), 0.20, 'wall_puff2')):          # the colours the game gives them, by what the wall is made of
        for k, a in enumerate(frames(spr)[::3], 1):
            small = Image.fromarray(a[..., 3]).resize((36, 36), Image.BILINEAR)
            tiles[f'{name}{k}'] = tinted(np.asarray(small, np.float32) * thick, rgb)
    for name, spr, step in (('spray', 'bloodspray', 2), ('blot', 'blood', 3)):
        for k, a in enumerate(frames(spr)[::step], 1):
            lum = a[..., :3].max(axis=-1, keepdims=True) / 255
            t = np.zeros_like(a)
            t[..., :3], t[..., 3] = lum * np.array((150, 8, 6)) + np.array((26, 0, 0)), a[..., 3]
            tiles[f'{name}{k}'] = t
    x, y = np.meshgrid((np.arange(32) + 0.5) / 32, np.abs((np.arange(8) + 0.5) / 4 - 1))
    for k, rgb in enumerate(((255, 250, 214), (255, 224, 130), (255, 170, 60), (190, 88, 24)), 1):    # a streak, cooling down
        tiles[f'spark{k}'] = tinted(255 * np.clip(1.25 - y * (1.4 + 2 * (1 - x)), 0, 1) * np.clip(x * 1.6, 0, 1), rgb)
    tiles['speck'] = tinted(np.full((4, 4), 200.0), (60, 56, 50))

    shells = {}
    for name, file in SHELLS.items():
        p = next((f for f in (base / 'models' / f'{file}.mdl', valve / 'models' / f'{file}.mdl') if f.exists()), None)
        if p is None:
            print('skipped', file + '.mdl', '(not found)')
            continue
        m = Mdl(str(p))
        bones = m.world(*m.pose(m.seqs[0], 0))
        md = m.bodyparts[0][1][0]
        world = np.array([bones[b][:, :3] @ v + bones[b][:, 3] for v, b in zip(md['verts'], md['vbone'])])
        world -= (world.min(0) + world.max(0)) / 2                                          # it tumbles around its middle
        corners = []
        for skinref, tris in md['meshes']:
            tex = m.texture_for(skinref)
            tiles['skin_' + tex['name']] = tex['rgba']
            corners += [('skin_' + tex['name'], world[v], s, t) for tri in tris for v, _, s, t in tri]
        shells[name] = corners

    for t in tiles.values():
        t[..., :3][t[..., 3] == 0] = t[..., :3][t[..., 3] > 0].mean(0) if (t[..., 3] > 0).any() else 0      # no dark fringe when it is filtered
    atlas, pos = pack(tiles, width=512)
    H = 1
    while H < atlas.shape[0]:
        H *= 2
    sheet = np.zeros((H, 512, 4), np.uint8)
    sheet[:atlas.shape[0]] = atlas
    lines = [f'512 {H}'] + [f'{n} {x} {y} {tiles[n].shape[1]} {tiles[n].shape[0]}' for n, (x, y) in pos.items() if not n.startswith('skin_')]
    for name, corners in shells.items():
        lines.append(f'shell {name}')
        lines.append(' '.join('%.2f %.2f %.2f %.5f %.5f' % (v[0], v[2], v[1], (pos[tex][0] + s) / 512, (pos[tex][1] + t) / H) for tex, v, s, t in corners))
    out = ROOT / 'images/cstrike/generated/fx'
    out.mkdir(parents=True, exist_ok=True)
    Image.fromarray(sheet).save(out / 'effects.png', optimize=True)
    (ROOT / 'models/fx').mkdir(parents=True, exist_ok=True)
    (ROOT / 'models/fx/effects.txt').write_text('\n'.join(lines) + '\n')

    hud = frames('640hud7')[0]                                                             # flash_empty, flash_full, flash_beam of sprites/hud.txt
    icon = np.concatenate([hud[25:57, 112:144], hud[25:57, 160:192], hud[25:57, 144:160]], axis=1)
    icon[..., :3] = 255                                                                    # the game colours it
    Image.fromarray(icon).save(out / 'flashlight.png', optimize=True)
    print(f'{len(tiles)} tiles on 512x{H}, {len(shells)} shells: ' + ', '.join(f'{n} {len(c) // 3} triangles' for n, c in shells.items()))


if __name__ == '__main__':
    main()
