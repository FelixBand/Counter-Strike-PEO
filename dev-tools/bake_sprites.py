#!/usr/bin/env python3
"""The GoldSrc sprites (.spr) the effects use, baked into one texture atlas for the 3D view: explosions, steam, the smoke grenade's
gas puffs, the flash glow. And a second atlas with the sprites the maps place (@sprites in world.txt: the glow of lamps, grass, fire).

    python dev-tools/bake_sprites.py <cstrike/sprites> [<valve/sprites>] [<map pack>...]

A sprite is looked for in the first folder, then in the second (HL's own explosions live in valve/sprites). The maps of the map packs beside
this mod are read too; name the folder of a pack that is somewhere else.

Output:
    images/cstrike/generated/fx/sprites.png     all frames of all sprites, one RGBA atlas
    images/cstrike/generated/fx/map_sprites.png, models/fx/map_sprites.txt      the same for the sprites of the maps
    models/fx/sprites.txt                       "<atlas w> <atlas h> <sprite count>", then per sprite
                                                "<name> <mode> <frame count> <width> <height> <type>" (mode 0 blended, 1 additive;
                                                type 0 stands upright, 2 faces the screen)
                                                and one "x y w h" line per frame (pixels in the atlas)

How the colours are made (SPR texture formats, as the Xash3D engine reads them):
    additive (1)     colour = palette[index]; black adds nothing, so the alpha is the brightest channel and a renderer that
                     lacks an additive blend still shows a sane picture
    index alpha (2)  colour = the LAST palette entry for every pixel, alpha = the index (smoke, gas)
    alpha test (3)   index 255 is transparent
    normal (0)       opaque
"""
import struct
import sys
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'

# what the game draws: name -> where it is used
SPRITES = [
    'zerogxplode',      # HE grenade fireball (CS: g_sModelIndexFireball)
    'fexplo',           # the bomb: a bigger fireball
    'steam1',           # smoke that rises after an explosion
    'glow01',           # the flashbang
    'gas_puff_01',      # the smoke grenade
    'black_smoke1',     # dark smoke over the bomb's crater, and one of the puffs that come out of the smoke grenade
    'black_smoke2', 'black_smoke3',     # the other puffs (the game's black_smoke4 is the same picture as black_smoke3)
]
ADDITIVE, INDEXALPHA, ALPHATEST = 1, 2, 3


def read_spr(path):
    d = Path(path).read_bytes()
    magic, ver, typ, fmt, radius, w, h, n, beam, sync = struct.unpack_from('<4siiifiiiif', d, 0)
    if magic != b'IDSP' or ver != 2:
        raise SystemExit(f'{path}: not a version 2 sprite')
    pc = struct.unpack_from('<h', d, 40)[0]
    pal = np.frombuffer(d, np.uint8, pc * 3, 42).reshape(pc, 3)
    off = 42 + pc * 3
    frames = []
    while len(frames) < n:
        group = struct.unpack_from('<i', d, off)[0]
        off += 4
        count = 1
        if group:                                        # a group of frames: a count, the intervals, then the frames
            count = struct.unpack_from('<i', d, off)[0]
            off += 4 + 4 * count
            ox = 0
        for _ in range(count):
            ox, oy, fw, fh = struct.unpack_from('<iiii', d, off)
            off += 16
            idx = np.frombuffer(d, np.uint8, fw * fh, off).reshape(fh, fw)
            off += fw * fh
            frames.append(idx)
    return fmt, typ, pal, frames


def to_rgba(fmt, pal, idx):
    rgb = pal[idx]
    out = np.zeros(idx.shape + (4,), np.uint8)
    if fmt == INDEXALPHA:
        out[..., :3] = pal[-1]
        out[..., 3] = idx
    elif fmt == ADDITIVE:
        out[..., :3] = rgb
        out[..., 3] = rgb.max(axis=-1)
    elif fmt == ALPHATEST:
        out[..., :3] = rgb
        out[..., 3] = np.where(idx == 255, 0, 255)
    else:
        out[..., :3] = rgb
        out[..., 3] = 255
    return out


def find(name, folders):
    for f in folders:
        p = Path(f) / (name + '.spr')
        if p.exists():
            return p
    return None


def map_sprites(folders):
    """the names in the @sprites sections of all maps, those of map packs too"""
    names = set()
    for p in [*ROOT.parent.glob('*/maps/*/world.txt'), *(p for f in folders for p in f.glob('maps/*/world.txt'))]:
        inside = False
        for ln in p.read_text().split('\n'):
            if ln.startswith('@'):
                inside = ln == '@sprites'
            elif inside and ln:
                names.add(ln.split()[3])
    return sorted(names)


def main():
    folders = [Path(a) for a in sys.argv[1:]]
    if not folders:
        raise SystemExit(__doc__)
    bake(SPRITES, folders, 'sprites')
    bake(map_sprites(folders), folders, 'map_sprites')


def bake(names, folders, out_name):
    items = []
    for name in names:
        p = find(name, folders)
        if p is None:
            print('skipped', name, '(not found)')
            continue
        fmt, typ, pal, frames = read_spr(p)
        items.append((name, fmt, typ, [to_rgba(fmt, pal, f) for f in frames]))
        if fmt == ADDITIVE and names is not SPRITES:            # (added as it is: the game never blends these)
            for a in items[-1][3]:
                a[..., 3] = 255
    if not items:
        print(out_name, 'has no sprites')
        return
    PAD = 1
    # shelf packing, tallest first, into the narrowest power of two that is not too tall
    cells = [(h + 2 * PAD, w + 2 * PAD, si, fi) for si, (_, _, _, fr) in enumerate(items) for fi, a in enumerate(fr) for h, w in [a.shape[:2]]]
    cells.sort(reverse=True)
    for side in (256, 512, 1024, 2048):
        x = y = rowh = 0
        place = {}
        for h, w, si, fi in cells:
            if x + w > side:
                x, y, rowh = 0, y + rowh, 0
            place[(si, fi)] = (x, y)
            x += w
            rowh = max(rowh, h)
        if y + rowh <= side:
            break
    else:
        raise SystemExit('the sprites do not fit 2048x2048')
    H = 1
    while H < y + rowh:
        H *= 2
    atlas = np.zeros((H, side, 4), np.uint8)
    lines = [f'{side} {H} {len(items)}']
    for si, (name, fmt, typ, frames) in enumerate(items):
        h, w = frames[0].shape[:2]
        lines.append(f'{name} {1 if fmt == ADDITIVE else 0} {len(frames)} {w} {h} {typ}')
        for fi, a in enumerate(frames):
            x, y = place[(si, fi)]
            fh, fw = a.shape[:2]
            atlas[y + PAD:y + PAD + fh, x + PAD:x + PAD + fw] = a
            atlas[y + PAD:y + PAD + fh, x:x + PAD] = a[:, :1]                    # extruded border: no seams when sampled
            atlas[y + PAD:y + PAD + fh, x + PAD + fw:x + 2 * PAD + fw] = a[:, -1:]
            atlas[y:y + PAD, x:x + 2 * PAD + fw] = atlas[y + PAD:y + PAD + 1, x:x + 2 * PAD + fw]
            atlas[y + PAD + fh:y + 2 * PAD + fh, x:x + 2 * PAD + fw] = atlas[y + PAD + fh - 1:y + PAD + fh, x:x + 2 * PAD + fw]
            lines.append(f'{x + PAD} {y + PAD} {fw} {fh}')
        print(f'{name:14s} {"additive" if fmt == ADDITIVE else "blended "}  {len(frames):2d} frames  {w}x{h}')
    out = ROOT / f'images/cstrike/generated/fx/{out_name}.png'
    out.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(out, optimize=True)
    txt = ROOT / f'models/fx/{out_name}.txt'
    txt.parent.mkdir(parents=True, exist_ok=True)
    txt.write_text('\n'.join(lines) + '\n')
    print(out, f'{side}x{H}')
    print(txt)


if __name__ == '__main__':
    main()
