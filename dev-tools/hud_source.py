"""The HUD pictures of Counter-Strike: Source: digits and icons from its fonts, the photos of its buy menu.

    python dev-tools/hud_source.py "<Counter-Strike Source>/cstrike"

writes Counter-Strike/images/hud_source.png and .xml. (The pictures of the 1.6 HUD need no tool: the mod reads them from its sprites.)

Everything is drawn at DENSITY pixels per pixel of the 1280 x 720 HUD (so it is sharp at 1920 x 1080), under the name of the 1.6 picture
it replaces with S_ in front. mod_textures.txt and clientscheme.res say which letter of which font is what, and how tall.
"""
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

DENSITY = 1.5
UNIT = DENSITY * 720 / 480                                       # Source lays its HUD out on 480 lines

ICONS = {'cross': 'b', 'suit_full': 'a', 'suithelmet_full': 'l', 'stopwatch': 'e', 'dollar': '$', 'plus': '+', 'minus': '-',
         'buyzone': 'c', 'c4': 'j', 'bombticking': 'd', 'defuser': 'f', 'rescue': 'g'}
# the same letter is the outlined picture in Counter-Strike (capital) and the filled one in csd; the last two and the C4 are only in cs
WEAPONS = {'usp': 'a', 'ak47': 'b', 'glock18': 'c', 'tmp': 'd', 'aug': 'e', 'deagle': 'f', 'flashbang': 'g', 'hegrenade': 'h', 'g3sg1': 'i',
           'knife': 'j', 'm3': 'k', 'mac10': 'l', 'p90': 'm', 'scout': 'n', 'sg550': 'o', 'smokegrenade': 'p', 'ump45': 'q', 'awp': 'r',
           'elite': 's', 'famas': 't', 'fiveseven': 'u', 'galil': 'v', 'm4a1': 'w', 'mp5': 'x', 'p228': 'y', 'm249': 'z'}
FULL = {'sg552': 'A', 'xm1014': 'B', 'c4': 'C'}
AMMO = {'M': 'usp mac10 ump45', 'R': 'glock18 elite mp5 tmp', 'U': 'deagle', 'T': 'p228', 'S': 'fiveseven p90', 'J': 'm3 xm1014',
        'N': 'galil famas m4a1 aug sg552 sg550 m249', 'V': 'ak47 scout g3sg1', 'W': 'awp', 'O': 'hegrenade', 'P': 'flashbang', 'Q': 'smokegrenade'}
PHOTOS = {'deagle': 'deserteagle', 'elite': 'elites', 'usp': 'usp45', 'vest': 'kevlar', 'helmet': 'kevlar_helmet', 'defuser': 'defuser',
          'nvg': 'nightvision', 'shield': 'shield'}
PANELS = {'health': (80, 25), 'timer': (98, 25), 'ammo': (142, 25), 'money': (108, 25), 'box': (60, 60), 'bigbox': (108, 80)}


class Pak:                                                       # the files inside cstrike_pak_*.vpk
    def __init__(self, folder):
        self.folder, self.files = folder, {}
        data = self.data = (folder / 'cstrike_pak_dir.vpk').read_bytes()
        _, version, tree = struct.unpack_from('<III', data)
        self.pos = 28 if version == 2 else 12
        self.base = self.pos + tree
        while ext := self.word():
            while path := self.word():
                while name := self.word():
                    _, extra, archive, offset, length, _ = struct.unpack_from('<IHHIIH', data, self.pos)
                    self.pos += 18
                    self.files[f'{path}/{name}.{ext}'] = (data[self.pos:self.pos + extra], archive, offset, length)
                    self.pos += extra

    def word(self):
        end = self.data.index(b'\0', self.pos)
        out, self.pos = self.data[self.pos:end].decode('latin1'), end + 1
        return out

    def read(self, name):
        head, archive, offset, length = self.files[name]
        if archive == 0x7fff:
            return head + self.data[self.base + offset:self.base + offset + length]
        with open(self.folder / f'cstrike_pak_{archive:03d}.vpk', 'rb') as f:
            f.seek(offset)
            return head + f.read(length)


def vtf(data):                                                   # the largest picture, it is the last one in the file
    w, h = struct.unpack_from('<HH', data, 16)
    kind = struct.unpack_from('<I', data, 52)[0]
    if kind == 15:
        return Image.frombytes('RGBA', (w, h), data[-w * h:], 'bcn', (3, 'DXT5'))
    if kind == 13:
        return Image.frombytes('RGBA', (w, h), data[-w * h // 2:], 'bcn', (1, 'DXT1'))
    raise SystemExit(f'picture format {kind} is not supported')


def white(alpha):
    out = np.full((*alpha.shape, 4), 255, np.uint8)
    out[..., 3] = alpha
    return out


def cut(alpha):                                                  # without its empty edges
    ys, xs = np.nonzero(alpha > 8)
    return alpha[ys.min():ys.max() + 1, xs.min():xs.max() + 1]


def pictures(cstrike):
    cstrike = Path(cstrike)
    fonts = {}

    def glyph(font, letter, tall):                               # tall: of the whole line, as Windows counts it
        if (font, tall) not in fonts:
            f = ImageFont.truetype(str(cstrike / 'resource' / font), 100)
            fonts[font, tall] = ImageFont.truetype(str(cstrike / 'resource' / font), round(tall * UNIT * 100 / sum(f.getmetrics())))
        f = fonts[font, tall]
        w, pad = int(f.getlength(letter)) + 1, 30
        img = Image.new('L', (w + 2 * pad, sum(f.getmetrics()) + 2 * pad), 0)
        ImageDraw.Draw(img).text((pad, pad), letter, font=f, fill=255)
        return np.asarray(img)

    out = {}
    digits = [glyph('cstrike.ttf', str(i), 28) for i in range(10)]     # all ten in the same box, or they would jump
    ys = np.nonzero(np.max([d.max(axis=1) for d in digits], axis=0) > 8)[0]
    for i, d in enumerate(digits):
        xs = np.nonzero(d.max(axis=0) > 8)[0]
        wide = round(12.25 * UNIT)
        left = (xs[0] + xs[-1] + 1 - wide) // 2
        out['number_%d' % i] = white(d[ys[0]:ys[-1] + 1, left:left + wide])
    for name, letter in ICONS.items():
        out[name] = white(cut(glyph('cstrike.ttf', letter, 28)))
    for name, letter in WEAPONS.items():
        out['w_' + name] = white(cut(glyph('cstrike.ttf', letter.upper(), 60)))
        # (csd has the headshot, a dollar and a shield where the grenades would be)
        out['d_' + name] = white(cut(glyph('cs.ttf' if name in ('flashbang', 'smokegrenade') else 'csd.ttf', letter, 34)))
    for name, letter in FULL.items():
        out['w_' + name] = white(cut(glyph('cs.ttf', letter, 60)))
        if name != 'c4':
            out['d_' + name] = white(cut(glyph('csd.ttf', letter, 34)))
    for name, letter in (('d_skull', 'C'), ('d_headshot', 'D')):
        out[name] = white(cut(glyph('csd.ttf', letter, 34)))
    for letter, names in AMMO.items():
        picture = white(cut(glyph('csd.ttf', letter, 40)))
        for name in names.split():
            out['a_' + name] = picture
    for name, (w, h) in PANELS.items():                          # PaintBackgroundType 2: a box with round corners
        w, h = round(w * UNIT), round(h * UNIT)
        big = Image.new('L', (w * 4, h * 4), 0)
        ImageDraw.Draw(big).rounded_rectangle((0, 0, w * 4 - 1, h * 4 - 1), 8 * UNIT / 2 * 4, fill=255)
        out['panel_' + name] = white(np.asarray(big.resize((w, h), Image.LANCZOS)))
    pak = Pak(cstrike)
    star = np.array(vtf(pak.read('materials/hud/win_panel_mvpstar.vtf')))
    out['star'] = star
    for name in [*WEAPONS, 'sg552', 'xm1014', 'vest', 'helmet', 'defuser', 'nvg', 'shield']:
        path = f'materials/vgui/gfx/vgui/{PHOTOS.get(name, name)}.vtf'
        if path not in pak.files:
            continue                                             # (the knife is not for sale)
        photo = np.array(vtf(pak.read(path)))
        ys, xs = np.nonzero(photo[..., 3] > 8)
        photo = photo[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
        photo[photo[..., 3] == 0] = 0
        out['photo_' + name] = photo
    return {'S_' + name: picture for name, picture in out.items()}


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    want = pictures(Path(sys.argv[1]))
    place, x, y, row = {}, 0, 0, 0                               # shelves, tallest first; weapons with the same ammo share a picture
    for picture in sorted({id(p): p for p in want.values()}.values(), key=lambda p: (-p.shape[0], -p.shape[1])):
        h, w = picture.shape[:2]
        if x + w + 1 > 1024:
            x, y, row = 0, y + row, 0
        place[id(picture)] = (x, y)
        x, row = x + w + 1, max(row, h + 1)
    atlas = np.zeros((y + row, 1024, 4), np.uint8)
    atlas[..., :3] = 255
    xml = ['<TextureAtlas imagePath="hud_source.png">']
    for name, picture in sorted(want.items()):
        (x, y), (h, w) = place[id(picture)], picture.shape[:2]
        atlas[y:y + h, x:x + w] = picture
        xml.append(f'<SubTexture name="{name}" x="{x}" y="{y}" width="{w}" height="{h}"/>')
    out = Path(__file__).resolve().parents[1] / 'Counter-Strike/images'
    Image.fromarray(atlas).save(out / 'hud_source.png', optimize=True)
    (out / 'hud_source.xml').write_text('\n'.join(xml + ['</TextureAtlas>']) + '\n')
    print(out / 'hud_source.png', atlas.shape[1], 'x', atlas.shape[0], len(want), 'pictures')


if __name__ == '__main__':
    main()
