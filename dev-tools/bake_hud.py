#!/usr/bin/env python3
"""The HUD pictures of Counter-Strike 1.6 (digits, status icons, death notices, weapon list, ammo, pain) and of Source, in one sheet.

    python dev-tools/bake_hud.py <cstrike/sprites> [<valve/sprites>] --source "<Counter-Strike Source>/cstrike"

hud.txt and weapon_*.txt say which rectangle of which 640hud*.spr is what; only what the HUD shows is taken. The sprites are additive
greys: brightness becomes alpha on white, so the game can tint them.

Output (a Sparrow atlas, read with makeAnimatedLuaSprite; mkIcon and setIcon in engine/helpers.lua show a picture by its name):
    images/cstrike/generated/fx/hud.png + hud.xml
        number_0 .. 9, buyzone, c4 ...   the names of hud.txt
        d_<weapon>  death notice         w_<weapon>, s_<weapon>  weapon list, normal and picked      a_<weapon>  its ammo
        pain_0 .. 3 (front, right, back, left)                   dot, dot_up, dot_down  the radar marks
        S_<any of these>  the same in Source (hud_source.py)     S_photo_<item>  its buy menu     S_panel_<name>  the boxes behind the numbers
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

import hud_source
from bake_sprites import find, read_spr

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
HUD = ['number_%d' % i for i in range(10)] + ['cross', 'dollar', 'minus', 'plus', 'suit_full', 'suithelmet_full', 'stopwatch', 'divider',
       'buyzone', 'c4', 'defuser', 'rescue', 'escape', 'vipsafety', 'bombticking', 'bombticking1', 'bucket1', 'bucket2', 'bucket3',
       'bucket4', 'bucket5', 'd_skull', 'd_headshot']
WEAPONS = 'usp ak47 m3 awp glock18 deagle mp5 m4a1 knife hegrenade flashbang smokegrenade p228 fiveseven elite xm1014 tmp mac10 ump45 p90 ' \
          'galil famas sg552 aug scout sg550 g3sg1 m249 c4'.split()
DEATH = {'mp5': 'mp5navy', 'hegrenade': 'grenade'}               # where hud.txt calls it something else
WIDTH, PAD = 1024, 1


def table(path):                     # hud.txt / weapon_*.txt: name -> (sprite, x, y, w, h), the 640 rows
    out = {}
    for line in path.read_text(errors='replace').splitlines():
        t = line.split()
        if len(t) >= 7 and t[1] == '640':
            out[t[0]] = (t[2], *map(int, t[3:7]))
    return out


def marks():                         # the 1.6 radar draws these three as rectangles
    dot = np.zeros((8, 8), np.uint8)
    dot[1:7, 1:7] = 255
    up = np.zeros((8, 8), np.uint8)
    up[1:4, 0:8] = 255
    up[4:8, 3:5] = 255
    return {'dot': dot, 'dot_up': up, 'dot_down': up[::-1]}


def main():
    if '--source' not in sys.argv[2:-1]:
        raise SystemExit(__doc__)
    at = sys.argv.index('--source')
    folders = [Path(a) for a in sys.argv[1:at]]
    sheets = {}

    def sheet(name, frame=0):
        if name not in sheets:
            path = find(name, folders)
            if path is None:
                raise SystemExit(f'{name}.spr not found')
            _, _, pal, frames = read_spr(path)
            sheets[name] = [pal[f].max(axis=2) for f in frames]
        return sheets[name][frame]

    hud = table(folders[0] / 'hud.txt')
    want = {n: hud[n] for n in HUD}
    for key in WEAPONS:
        w = table(folders[0] / f'weapon_{DEATH.get(key, key) if key == "mp5" else key}.txt')
        want['w_' + key], want['s_' + key] = w['weapon'], w['weapon_s']
        if 'ammo' in w:
            want['a_' + key] = w['ammo']
        death = hud.get('d_' + DEATH.get(key, key))
        if death:
            want['d_' + key] = death
    pictures = {}                                                # rectangle -> grey picture; weapons with the same ammo share one
    for rect in set(want.values()):
        s, x, y, w, h = rect
        pictures[rect] = sheet(s)[y:y + h, x:x + w]
    for i in range(4):
        want['pain_%d' % i] = ('640_pain', i)
        pictures[('640_pain', i)] = sheet('640_pain', i)
    for name, grey in marks().items():
        want[name], pictures[name] = name, grey
    pictures = {rect: hud_source.white(grey) for rect, grey in pictures.items()}
    same = {}
    for name, picture in hud_source.pictures(sys.argv[at + 1]).items():
        want[name] = same.setdefault(id(picture), name)
        pictures[want[name]] = picture

    place, x, y, row = {}, 0, 0, 0                               # shelves, tallest first
    for rect, picture in sorted(pictures.items(), key=lambda p: (-p[1].shape[0], -p[1].shape[1], str(p[0]))):
        h, w = picture.shape[:2]
        if x + w + PAD > WIDTH:
            x, y, row = 0, y + row, 0
        place[rect] = (x, y)
        x, row = x + w + PAD, max(row, h + PAD)
    atlas = np.zeros((y + row, WIDTH, 4), np.uint8)
    atlas[..., :3] = 255
    for rect, picture in pictures.items():
        x, y = place[rect]
        h, w = picture.shape[:2]
        atlas[y:y + h, x:x + w] = picture
    xml = ['<TextureAtlas imagePath="hud.png">']
    for name in sorted(want):
        h, w = pictures[want[name]].shape[:2]
        x, y = place[want[name]]
        xml.append(f'<SubTexture name="{name}" x="{x}" y="{y}" width="{w}" height="{h}"/>')
    out = ROOT / 'images/cstrike/generated/fx'
    Image.fromarray(atlas).save(out / 'hud.png', optimize=True)
    (out / 'hud.xml').write_text('\n'.join(xml + ['</TextureAtlas>']) + '\n')
    print(out / 'hud.png', atlas.shape[1], 'x', atlas.shape[0], len(want), 'pictures')


if __name__ == '__main__':
    main()
