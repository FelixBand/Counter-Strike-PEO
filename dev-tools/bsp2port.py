#!/usr/bin/env python3
"""Turn a GoldSrc (CS 1.6) .bsp into a map for this port.

    python dev-tools/bsp2port.py de_dust2.bsp --wad cs_dust.wad --wad halflife.wad

The .nav file next to the .bsp (or --nav) is what the bots walk on; without one the map is converted anyway and works without bots. Needs numpy and Pillow; pngquant is optional.
Writes maps/<name>/, images/maps/<name>/, data/<name>/, songs/<name>/ and adds the map to weeks/cs.json.

    python dev-tools/bsp2port.py my_map.bsp --wad ... --name my_map --pack mods/MyMapPack

writes the same files into a map pack of its own instead (a separate mod folder: pack.json, weeks/, data/, songs/, maps/, images/ and the
small loader script that starts this port's game script). See MAP_PACKS.md.

Port coordinates: x = bsp x + ox, y = oy - bsp y (so y grows "down", like the rest of the script), z = bsp z.
"""
import argparse, json, math, re, shutil, struct, subprocess, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'                 # this mod (templates are read from here)
OUT = ROOT                                                 # where the map is written: this mod, or a map pack (--pack)
HERE = Path(__file__).resolve().parent                     # the loader script, icons... that come with the tools


def _fail(msg):
    raise ConvertError(msg)


class ConvertError(Exception):
    """Something the person converting can fix (a wrong file, a name that is taken...). The message says what."""


LOG = print                                                # convert() points this at the caller's log (the GUI's log pane, say)

SKY_COLOR = (150, 176, 205)
INVISIBLE = {'aaatrigger', 'clip', 'null', 'origin', 'hint', 'skip', 'bevel'}
SOLID_ENTS = {'func_wall', 'func_breakable', 'func_door', 'func_door_rotating', 'func_button', 'func_pushable'}
DOOR_ENTS = {'func_door', 'func_door_rotating'}
DRAWN_ENTS = SOLID_ENTS | {'func_illusionary', 'func_water'}
EXTRA_ENTS = {'func_rotating', 'func_tracktrain', 'func_pendulum', 'func_rot_button', 'func_conveyor'}      # drawn from a texture page of their own
BRK_BASE = 1000                                            # mesh tag of breakable n is BRK_BASE + n (doors use 1 .. n)
FALLBACK = {'black': (0, 0, 0), 'white': (235, 232, 215)}


class Bsp:
    def __init__(self, path):
        self.d = d = Path(path).read_bytes()
        if struct.unpack_from('<i', d)[0] != 30:
            _fail(f'{path} is not a GoldSrc (version 30) BSP')
        self.lumps = [struct.unpack_from('<ii', d, 4 + 8 * i) for i in range(15)]
        ent = self.raw(0).decode('latin1')
        self.entities = [dict(re.findall(r'"([^"]*)"\s+"([^"]*)"', b)) for b in re.findall(r'\{(.*?)\}', ent, re.S)]
        self.planes = [struct.unpack_from('<4f', self.raw(1), o) for o in range(0, self.lumps[1][1], 20)]
        self.verts = np.frombuffer(self.raw(3), '<f4').reshape(-1, 3).astype(float)
        self.nodes = [struct.unpack_from('<i2h', self.raw(5), o) for o in range(0, self.lumps[5][1], 24)]
        self.texinfo = [struct.unpack_from('<8f2i', self.raw(6), o) for o in range(0, self.lumps[6][1], 40)]
        self.faces = [struct.unpack_from('<HHiHH4Bi', self.raw(7), o) for o in range(0, self.lumps[7][1], 20)]
        self.light = np.frombuffer(self.raw(8), np.uint8)
        self.clip = [struct.unpack_from('<i2h', self.raw(9), o) for o in range(0, self.lumps[9][1], 8)]
        self.leafs = [struct.unpack_from('<i', self.raw(10), o)[0] for o in range(0, self.lumps[10][1], 28)]
        self.edges = np.frombuffer(self.raw(12), '<u2').reshape(-1, 2)
        self.surfedges = np.frombuffer(self.raw(13), '<i4')
        # mins(3) maxs(3) origin(3) headnode(4) visleafs firstface numfaces
        self.models = [struct.unpack_from('<9f7i', self.raw(14), o) for o in range(0, self.lumps[14][1], 64)]

    def raw(self, i):
        o, n = self.lumps[i]
        return self.d[o:o + n]

    def face_points(self, f):
        first, count = f[2], f[3]
        return np.array([self.verts[self.edges[e][0] if e >= 0 else self.edges[-e][1]]
                         for e in self.surfedges[first:first + count]])


WATER_FOG = {}      # water texture name -> (r, g, b, density), kept in the palette of the texture (Xash3D: image.fogParams)


def decode_miptex(buf, off):
    name, w, h, m0 = struct.unpack_from('<16s3I', buf, off)
    name = name.split(b'\0')[0].decode('latin1').lower()
    if not m0:
        return name, None
    idx = np.frombuffer(buf, np.uint8, w * h, off + m0).reshape(h, w)
    m3 = struct.unpack_from('<4I', buf, off + 24)[3]
    pal = np.frombuffer(buf, np.uint8, 768, off + m3 + (w // 8) * (h // 8) + 2).reshape(256, 3)
    if name.startswith('!') or name.startswith('water'):          # the fog colour is palette entry 3, its density the red of entry 4
        WATER_FOG[name] = (int(pal[3][0]), int(pal[3][1]), int(pal[3][2]), int(pal[4][0]))
    rgba = np.dstack([pal[idx], np.full((h, w), 255, np.uint8)])
    if name.startswith('{'):
        rgba[idx == 255] = 0
    return name, rgba


def read_wad(path):
    d = Path(path).read_bytes()
    magic, n, diroff = struct.unpack_from('<4sii', d)
    if magic != b'WAD3':
        _fail(f'{path} is not a WAD3 file')
    out = {}
    for i in range(n):
        pos, _, _, kind = struct.unpack_from('<3iB', d, diroff + 32 * i)
        if kind == 0x43:
            name, rgba = decode_miptex(d, pos)
            if rgba is not None:
                out[name] = rgba
    return out


def load_textures(bsp, wads):
    lump = bsp.raw(2)
    n = struct.unpack_from('<i', lump)[0]
    wadtex = {}
    own = wad_names(bsp.entities[0].get('wad', '')) if bsp.entities else []
    # two WADs can hold different pictures under one name: the ones the map names win, the last named first (as in the engine)
    for w in sorted(wads, key=lambda w: own.index(Path(w).name.lower()) if Path(w).name.lower() in own else -1):
        wadtex.update(read_wad(w))
    textures, missing = [], []
    for off in struct.unpack_from(f'<{n}i', lump, 4):
        name, rgba = decode_miptex(lump, off)
        _, w, h, _ = struct.unpack_from('<16s3I', lump, off)
        if rgba is None:
            rgba = wadtex.get(name)
        if rgba is None:
            if name not in INVISIBLE and name != 'sky':
                if name not in FALLBACK:
                    missing.append(name)
                col = FALLBACK.get(name, (255, 236, 190) if 'lgt' in name or 'light' in name else (128, 116, 96))
                if name in FALLBACK or 'lgt' in name or 'light' in name:
                    rgba = np.zeros((h, w, 4), np.uint8)
                    rgba[:] = (*col, 255)
                else:                                              # a tinted checker, so a missing WAD is obvious but playable
                    hs = sum(ord(c) * (i + 3) for i, c in enumerate(name))
                    base = np.array([(hs * 37) % 90 + 70, (hs * 17) % 90 + 70, (hs * 71) % 90 + 70])
                    yy, xx = np.mgrid[0:h, 0:w]
                    chk = (((yy // 16) + (xx // 16)) % 2)[..., None]
                    rgba = np.zeros((h, w, 4), np.uint8)
                    rgba[..., :3] = np.where(chk == 1, base * 0.8, base).astype(np.uint8)
                    rgba[..., 3] = 255
                if name[:1] == '{':                              # masked textures keep their cut-out as solid when missing
                    rgba[..., 3] = 255
        textures.append((name, rgba))
    return textures, missing


# ----- lightmapped texture atlas -----------------------------------------------------------------------------------------
class Face:
    def __init__(self, bsp, f, textures):
        self.pts = bsp.face_points(f)
        ti = bsp.texinfo[f[4]]
        self.vec = np.array([ti[0:4], ti[4:8]])
        self.name, self.tex = textures[ti[8]]
        self.st = self.pts @ self.vec[:, :3].T + self.vec[:, 3]
        self.cell = self.tex.shape[1::-1] if self.tex is not None else (1, 1)
        if self.name.startswith(WATER_NAMES):
            self.st -= self.vec[:, 3]                          # (EmitWaterPolys knows no texture offset)
            self.cell = water_cell(self)[0]
        lo, hi = self.st.min(0), self.st.max(0)
        self.lmin = np.floor(lo / 16).astype(int)
        self.lsize = np.ceil(hi / 16).astype(int) - self.lmin + 1
        self.lofs = f[9]
        self.styles = f[5:9]
        self.lo, self.span = lo, np.maximum(hi - lo, 1)

    def size(self, density):
        return np.ceil(self.span * density).astype(int) + 3      # a 1 px border all round, against seams


def pack(sizes, side):
    """shelf packer into pages of side x side; returns (page, x, y) per size and the number of pages (None, 99 if one is too big)"""
    order = sorted(range(len(sizes)), key=lambda i: (-sizes[i][1], -sizes[i][0]))
    out, page, x, y, shelf = [None] * len(sizes), 0, 0, 0, 0
    for i in order:
        w, h = sizes[i]
        if w > side or h > side:
            return None, 99
        if x + w > side:
            x, y, shelf = 0, y + shelf, 0
        if y + h > side:
            page, x, y, shelf = page + 1, 0, 0, 0
        out[i] = (page, x, y)
        x, shelf = x + w, max(shelf, h)
    return out, page + 1


def best_side(sizes, choices, max_pages):
    """the page size that holds everything with the fewest pages and pixels"""
    best = None
    for side in choices:
        places, pages = pack(sizes, side)
        cost = pages * (side * side + 1_000_000)               # a page is also a draw call
        if places is not None and pages <= max_pages and (best is None or cost < best[0]):
            best = (cost, side, places, pages)
    return best


def bake_face(bsp, face, density):
    w, h = face.size(density)
    s = face.lo[0] + (np.arange(w) - 1 + 0.5) / density
    t = face.lo[1] + (np.arange(h) - 1 + 0.5) / density
    s, t = np.meshgrid(s, t)
    tex = face.tex
    th, tw = tex.shape[:2]
    u, v = (s - 0.5) % tw, (t - 0.5) % th                        # bilinear, tiled
    u0, v0 = u.astype(int) % tw, v.astype(int) % th
    fu, fv = (u % 1)[..., None], (v % 1)[..., None]
    u1, v1 = (u0 + 1) % tw, (v0 + 1) % th
    col = (tex[v0, u0] * (1 - fu) * (1 - fv) + tex[v0, u1] * fu * (1 - fv) +
           tex[v1, u0] * (1 - fu) * fv + tex[v1, u1] * fu * fv)
    lw, lh = face.lsize
    if face.lofs >= 0 and face.styles[0] != 255 and face.lofs + lw * lh * 3 <= len(bsp.light):   # some maps ship broken lightmaps: fullbright
        lm = bsp.light[face.lofs:face.lofs + lw * lh * 3].reshape(lh, lw, 3).astype(float)
        x = np.clip(s / 16 - face.lmin[0], 0, lw - 1)
        y = np.clip(t / 16 - face.lmin[1], 0, lh - 1)
        x0, y0 = x.astype(int), y.astype(int)
        x1, y1 = np.minimum(x0 + 1, lw - 1), np.minimum(y0 + 1, lh - 1)
        fx, fy = (x - x0)[..., None], (y - y0)[..., None]
        lit = (lm[y0, x0] * (1 - fx) * (1 - fy) + lm[y0, x1] * fx * (1 - fy) +
               lm[y1, x0] * (1 - fx) * fy + lm[y1, x1] * fx * fy)
        # GoldSrc overbrights and gamma-corrects its lightmaps
        col[..., :3] *= (np.power(lit / 255.0, 0.8) * 1.75)
    return np.clip(col, 0, 255).astype(np.uint8)


PAD = 2                                                        # texels of wrapped texture around each atlas entry (seams)
LM_GAMMA, OVERBRIGHT = 0.8, 1.75                               # the game multiplies lit faces by OVERBRIGHT (see w3Init)


def has_lightmap(bsp, f):
    lw, lh = f.lsize
    return f.lofs >= 0 and f.styles[0] != 255 and f.lofs + lw * lh * 3 <= len(bsp.light)   # some maps ship broken lightmaps


def clip_poly(poly, col, value, keep_high):
    """Sutherland-Hodgman against one s or t line; rows are x y z s t"""
    out = []
    n = len(poly)
    for i in range(n):
        a, b = poly[i], poly[(i + 1) % n]
        da, db = (a[col] - value) * (1 if keep_high else -1), (b[col] - value) * (1 if keep_high else -1)
        if da >= 0:
            out.append(a)
        if (da >= 0) != (db >= 0):
            k = da / (da - db)
            out.append(a + (b - a) * k)
    return out


def tile_cells(face):
    """the face cut along its texture's repeat lines: [(kx, ky, polygon rows x y z s t)], each polygon inside one texture repeat (of water: one cell)"""
    tw, th = face.cell
    poly = np.hstack([face.pts, face.st])
    smin, tmin = face.st.min(0)
    smax, tmax = face.st.max(0)
    kx0, ky0 = int(math.floor(smin / tw + 1e-9)), int(math.floor(tmin / th + 1e-9))
    kx1, ky1 = max(kx0, int(math.ceil(smax / tw - 1e-9)) - 1), max(ky0, int(math.ceil(tmax / th - 1e-9)) - 1)
    if kx0 == kx1 and ky0 == ky1:
        return [(kx0, ky0, list(poly))]
    cells = []
    for kx in range(kx0, kx1 + 1):
        col = clip_poly(list(poly), 3, kx * tw, True) if kx > kx0 else list(poly)
        col = clip_poly(col, 3, (kx + 1) * tw, False) if kx < kx1 and len(col) > 2 else col
        for ky in range(ky0, ky1 + 1):
            if len(col) < 3:
                break
            cell = clip_poly(col, 4, ky * th, True) if ky > ky0 else col
            cell = clip_poly(cell, 4, (ky + 1) * th, False) if ky < ky1 and len(cell) > 2 else cell
            if len(cell) >= 3:
                c = np.array(cell)
                if np.ptp(c[:, 3]) + np.ptp(c[:, 4]) > 1e-3:
                    cells.append((kx, ky, cell))
    return cells


# ----- textures that move ------------------------------------------------------------------------------------------------
WATER_NAMES = ('!', 'water', 'laser')                          # the textures the engine draws as water


def water_cell(face):
    """How the engine draws water (EmitWaterPolys): every texture repeats after 64 texels whatever its size, the surface is cut every 64 units,
    and only the corners of those cells wave: s += 8 sin(t / 8 + time), t += 8 sin(s / 8 + time). So inside a cell the picture is only sheared.
    Returns the size of a cell in texels and the step of the wave from one cell to the next, in quarter turns, for s and t.
    shortcut: cells of whole quarters of a repeat and steps of whole quarter turns, so that 4 x 4 sorts of cells (meshes) are enough. A cell is at least one
    repeat of the texture: the barrels of de_torn took 94 meshes otherwise, and hitches."""
    scale = np.linalg.norm(face.vec[:, :3], axis=1)
    return tuple(16 * min(16, max(4, round(4 * v))) for v in scale), tuple(round(8 * max(v, 1) * 2 / math.pi) % 4 or 1 for v in scale)


def water_picture(tex, span):
    """span texels (64 = one repeat) of a water texture, with the 8 texels the waves can reach on every side"""
    h, w = tex.shape[:2]
    return tex[np.arange(-(h // 8), (span[1] + 8) * h // 64) % h][:, np.arange(-(w // 8), (span[0] + 8) * w // 64) % w]


def moving_texture(face, by_name, conveyor=0, button=None):
    """How a face's texture moves: (key, pictures, columns, frames, frames of the other series, rate), or None when it stands still.
       +0 .. +9 / +a .. +j   10 pictures a second, all in step; a button that has been pressed shows the other series
       ! water laser         water waves (its picture is made later, see water_cell)
       a conveyor            slides; its texture is there twice, side by side (0 frames, rate = textures a second)"""
    name = face.name
    if conveyor and name.startswith('scroll'):
        return ('scroll', name), [np.hstack([face.tex, face.tex])], 1, 0, 0, conveyor / face.tex.shape[1]
    if name.startswith(WATER_NAMES):
        return ('warp', name), None, 1, -1, 0, 0
    if name.startswith('+') and len(name) > 2:
        series = [[by_name[c + name[2:]] for c in ('+' + d for d in digits) if c + name[2:] in by_name] for digits in ('0123456789', 'abcdefghij')]
        if name[1] not in '0123456789':
            series.reverse()
        if not button:
            series[1] = []
        frames = series[0] + series[1]
        if len(frames) > 1 and all(f.shape == face.tex.shape for f in frames):
            return ('frames', name[2:], name[1] in '0123456789', bool(series[1])), frames, min(len(frames), max(1, 2048 // (face.tex.shape[1] + 2 * PAD))), len(series[0]), len(series[1]), 10
    return None


TILE_TABLE = np.random.RandomState(0).randint(0, 0x8000, (20, 20))       # (the engine fills its own at every start)


def random_tile(face, by_name):
    """-0 .. -9: every face shows one of the pictures (R_TextureAnimation: a random table by the place of the face on the texture)."""
    n = 0
    while f'-{n}{face.name[2:]}' in by_name:
        n += 1
    x, y = ((face.lmin * 16 + (np.array(face.cell) << 16)) // face.cell) % 20
    return f'-{TILE_TABLE[x][y] % n}{face.name[2:]}' if n > 1 else face.name


def build_mesh(bsp, textures, ox, oy, max_pages):
    """Geometry plus two kinds of images, none of them per-face copies of the textures:
       * the texture atlas: every texture the map uses once (with a wrapped border), and small baked tiles for the masked
         (cut-out) textures, which can't take a second layer;
       * one lightmap page: the map's lightmaps, a texel each, with their gamma applied. The game draws every lit face twice,
         the texture times OVERBRIGHT and then the lightmap multiplied over it (the same triangles, so the depth matches)."""
    drawn = [(0, 0)]                                           # (model, door id; 0 = part of the static map)
    door_of = {int(e['model'][1:]): n for n, e in door_entities(bsp)}
    door_of.update({int(e['model'][1:]): tag for _, e, tag in breakable_entities(bsp)})
    door_of.update({int(e['model'][1:]): n for n, e, _ in mover_entities(bsp)})
    for e in bsp.entities:
        m = e.get('model', '')
        if m.startswith('*') and e.get('classname') in DRAWN_ENTS or is_conveyor(e):
            drawn.append((int(m[1:]), door_of.get(int(m[1:]), 0)))
    conveyors = {int(e['model'][1:]): to_float(e.get('speed')) for e in bsp.entities if is_conveyor(e)}
    buttons = {int(e['model'][1:]) for e in bsp.entities if e.get('classname') in ('func_button', 'func_rot_button') and e.get('model', '').startswith('*')}
    additive, by_name = render_models(bsp, (5,), 256), dict(reversed(textures))
    faces, fdoor, sky, falpha, ftrans, fwater, fmove = [], [], [], [], [], [], []
    water, buried_faces, trans = water_models(bsp), 0, render_models(bsp, (2,))
    for model, door in drawn:
        first, num = bsp.models[model][14], bsp.models[model][15]
        for f in bsp.faces[first:first + num]:
            name = textures[bsp.texinfo[f[4]][8]][0]
            if name in INVISIBLE:
                continue
            if model in water and buried(bsp, f, model, water):
                buried_faces += 1
                continue
            if name == 'sky':
                if not door:
                    sky.append(bsp.face_points(f))
                continue
            face = Face(bsp, f, textures)
            if model in additive and not (face.tex[..., :3] * (face.tex[..., 3:] > 0)).any():     # black (or cut out): adds nothing
                continue
            faces.append(face)
            fdoor.append(door)
            at = tuple(round(v, 2) for v in (bsp.models[model][0] + ox, oy - bsp.models[model][4], bsp.models[model][2])) if model in buttons else None
            fmove.append((moving_texture(face, by_name, conveyors.get(model, 0), at), at))
            alpha = water[model][1] if model in water else 255                              # blended water surface
            if model in trans:                                                             # glass and other see-through brush entities
                alpha = trans[model]
            if model in additive:                                                          # light rays: added to what is behind them
                alpha = additive[model]
            falpha.append(alpha)
            ftrans.append(4 if model in additive else 3 if model in trans else 0)
            fwater.append((model, face_out(bsp, f)) if model in water else None)

    masked = [f.tex.shape[2] == 4 and bool(f.tex[..., 3].min() < 255) for f in faces]
    lit = [has_lightmap(bsp, f) and not (move and move[0][0] in ('scroll', 'warp')) for f, (move, _) in zip(faces, fmove)]

    # ---- the texture atlas
    uniq = {}
    for f, m, (move, _) in zip(faces, masked, fmove):
        if not m and not (move and move[0][0] == 'scroll'):
            uniq.setdefault(id(f.tex), f.tex)
    keys = list(uniq)
    entries = [(uniq[k].shape[1] + 2 * PAD, uniq[k].shape[0] + 2 * PAD) for k in keys]
    dens = {}
    for i, (f, m) in enumerate(zip(faces, masked)):
        if m:
            dens[i] = min(1.0, 1000.0 / max(f.span.max(), 1.0))
            entries.append(tuple(f.size(dens[i])))
    best = best_side(entries, (1024, 2048, 4096), max_pages)
    if best is None:
        _fail('the textures do not fit the texture pages; raise --pages')
    _, side, places, pages = best
    heights = [0] * pages
    for (w, h), (pg, x, y) in zip(entries, places):
        heights[pg] = max(heights[pg], y + h)
    heights = [min(side, (h + 3) // 4 * 4) for h in heights]
    atlases = [np.zeros((h, side, 4), np.uint8) for h in heights]
    where = {}
    for k, (pg, x, y) in zip(keys, places):
        t = uniq[k]
        atlases[pg][y:y + t.shape[0] + 2 * PAD, x:x + t.shape[1] + 2 * PAD] = np.pad(t, ((PAD, PAD), (PAD, PAD), (0, 0)), mode='wrap')
        where[k] = (pg, x + PAD, y + PAD)
    baked = {}
    for (i, d), (pg, x, y) in zip(dens.items(), places[len(keys):]):
        tile = bake_face(bsp, faces[i], d)
        atlases[pg][y:y + tile.shape[0], x:x + tile.shape[1]] = tile
        baked[i] = (pg, x, y, d)

    # ---- the lightmap page
    lmx = {}
    lm_entries = [(f.lsize[0] + 2, f.lsize[1] + 2) for f, l, m in zip(faces, lit, masked) if l and not m]
    lm_ids = [i for i, (l, m) in enumerate(zip(lit, masked)) if l and not m]
    lmpage = None
    if lm_entries:
        best = best_side(lm_entries, (512, 1024, 2048, 4096), 1)
        if best is None:
            _fail('the lightmaps do not fit one page')
        _, lside, lplaces, _ = best
        lheight = min(lside, (max(y + h for (w, h), (_, x, y) in zip(lm_entries, lplaces)) + 3) // 4 * 4)
        lmpage = np.zeros((lheight, lside, 3), np.uint8)
        for i, (w, h), (_, x, y) in zip(lm_ids, lm_entries, lplaces):
            f = faces[i]
            lw, lh = f.lsize
            raw = bsp.light[f.lofs:f.lofs + lw * lh * 3].reshape(lh, lw, 3).astype(float)
            tile = np.clip(np.power(raw / 255.0, LM_GAMMA) * 255 + 0.5, 0, 255).astype(np.uint8)
            lmpage[y:y + h, x:x + w] = np.pad(tile, ((1, 1), (1, 1), (0, 0)), mode='edge')
            lmx[i] = (x, y)
        lmsize = (lside, lheight)

    # ---- the textures that move, and the other pictures of the random tiles, on pages after all the others
    turning = [e for e in bsp.entities if e.get('classname') in EXTRA_ENTS and e.get('model', '').startswith('*') and not is_conveyor(e)]
    strips, spans = {}, {}                                     # key -> [pictures, columns]; water: the texels its picture must hold
    for f, m, (move, _) in zip(faces, masked, fmove):
        if move and not m:
            strips.setdefault(move[0], move[1:3])
        elif f.name.startswith('-') and not m:
            other = random_tile(f, by_name)
            if other != f.name and by_name[other].shape == f.tex.shape:
                strips.setdefault(('tile', other), ([by_name[other]], 1))
        if move and move[0][0] == 'warp':
            need = [c + max(k * c % 64 for k in range(4)) for c in f.cell]
            spans[move[0]] = np.maximum(spans.get(move[0], 0), need)
            strips[move[0]] = ([water_picture(f.tex, spans[move[0]])], 1)
    strip_at, strip_pages = {}, []
    for keys2 in ([k for k in strips if k[0] != 'warp'], [k for k in strips if k[0] == 'warp']):       # (water apart: a page of few colours)
        if not keys2:
            continue
        cells2 = {k: (strips[k][0][0].shape[1] + 2 * PAD, strips[k][0][0].shape[0] + 2 * PAD) for k in keys2}
        while True:
            sizes = [(cells2[k][0] * strips[k][1], cells2[k][1] * math.ceil(len(strips[k][0]) / strips[k][1])) for k in keys2]
            best = best_side(sizes, (64, 128, 256, 512, 1024, 2048, 4096), 1)
            still = [(w * h, k) for k, (w, h) in zip(keys2, sizes) if k[0] != 'scroll']            # (a conveyor's texture is on no other page)
            if best or not still:
                break
            _, k = max(still, key=lambda e: e[0])
            LOG(f'  the moving textures do not fit one texture page: {k[1]} stands still')
            keys2.remove(k)
        if not keys2:
            continue
        _, pside, pplaces, _ = best or _fail('the moving textures do not fit one texture page')
        ph = min(pside, (max(y + h for (w, h), (_, x, y) in zip(sizes, pplaces)) + 3) // 4 * 4)
        page = np.zeros((ph, pside, 4), np.uint8)
        for k, (_, x, y) in zip(keys2, pplaces):
            (cw, ch), (pictures, cols) = cells2[k], strips[k]
            for i, t in enumerate(pictures):
                px, py = x + i % cols * cw, y + i // cols * ch
                page[py:py + ch, px:px + cw] = np.pad(t, ((PAD, PAD), (PAD, PAD), (0, 0)), mode='wrap')
            strip_at[k] = (len(atlases) + (1 if turning else 0) + len(strip_pages), x + PAD, y + PAD, pside, ph, cw, ch)
        strip_pages.append(page)

    buffers = {}                                               # (kind, page, door, alpha, move) -> [(vertices, indices)] chunks

    def add(kind, page, door, verts, alpha=0, move=()):        # verts: x y z u v lu lv, a convex polygon fan
        chunks = buffers.setdefault((kind, page, door, alpha, move), [])
        if not chunks or len(chunks[-1][0]) // 7 + len(verts) > 20000:
            chunks.append(([], []))
        v, idx = chunks[-1]
        base = len(v) // 7
        for row in verts:
            v.extend(row)
        for k in range(1, len(verts) - 1):
            idx.extend((base, base + k, base + k + 1))

    seen_water = set()                                         # a water surface comes twice (once from each side): only one is drawn
    for i, (face, door, fa, ft) in enumerate(zip(faces, fdoor, falpha, ftrans)):
        sx, sy = (0, 0) if 0 < door < BRK_BASE else (ox, oy)   # a door's vertices are relative to its origin (see @doors); a breakable's are not

        def pos(p):                                            # world space for the renderer: X = port x, Y = up, Z = -port y
            return [round(float(p[0] + sx), 2), round(float(p[2]), 2), round(float(p[1] - sy), 2)]

        if i in baked:
            pg, x, y, d = baked[i]
            H = atlases[pg].shape[0]
            rows = []
            for p, st in zip(face.pts, face.st):
                u = (x + 1 + (st[0] - face.lo[0]) * d) / side
                v = (y + 1 + (st[1] - face.lo[1]) * d) / H
                rows.append(pos(p) + [round(u, 5), round(v, 5), 0, 0])
            add(4 if ft == 4 else 0, pg, door, rows, fa if ft == 4 else 0)
            continue
        pg, x, y = where.get(id(face.tex), (0, 0, 0))
        H, W = atlases[pg].shape[0], side
        th, tw = face.tex.shape[:2]
        (move, at), moves = fmove[i], ()
        if move and move[0] in strip_at:
            pg, x, y, W, H, cw, ch = strip_at[move[0]]
            _, _, cols, n, alt, rate = move
            moves = (cols, n, alt, round(rate, 4), round((cw if n else tw) / W, 6), round(ch / H, 6)) + (at if alt else ())
        if face.name.startswith('-'):
            tile = ('tile', random_tile(face, by_name))
            if tile in strip_at:
                pg, x, y, W, H, _, _ = strip_at[tile]
        ps, pt, warp = 1, 1, bool(moves) and move[0][0] == 'warp'
        if face.name.startswith(WATER_NAMES):                  # (pixels per texel; how the wave steps from cell to cell)
            ps, pt, (ms, mt) = tw / 64, th / 64, water_cell(face)[1]
            face.cell = face.cell if warp else (64, 64)
        cs, ct = face.cell
        cells = tile_cells(face)
        if fwater[i]:
            cells = [(kx, ky, piece) for kx, ky, poly in cells for piece in cull_water_poly(bsp, poly, fwater[i][1], fwater[i][0], water)]
            kept = []
            for kx, ky, piece in cells:
                key = frozenset(tuple(np.round(np.array(r[:3]) * 2).astype(int)) for r in piece)
                if key not in seen_water:
                    seen_water.add(key)
                    kept.append((kx, ky, piece))
            cells = kept
        for kx, ky, poly in cells:
            rows = []
            x0, y0 = x, y
            if warp:                                           # its place on the page, and the quarter turn the wave is at on its four sides
                x0, y0 = x + tw // 8 + kx * cs % 64 * ps, y + th // 8 + ky * ct % 64 * pt
                moves = (0, -1, 0, 0) + tuple(round(q, 6) for q in (8 * ps / W, 8 * pt / H, x0 / W, y0 / H, cs * ps / W, ct * pt / H)) + (
                    kx * ms % 4, (kx + 1) * ms % 4, ky * mt % 4, (ky + 1) * mt % 4)
            for r in poly:
                u = (x0 + (r[3] - kx * cs) * ps) / W
                v = (y0 + (r[4] - ky * ct) * pt) / H
                if i in lmx:
                    lx, ly = lmx[i]
                    lu = (lx + 1 + (r[3] / 16 - face.lmin[0]) + 0.5) / lmsize[0]
                    lv = (ly + 1 + (r[4] / 16 - face.lmin[1]) + 0.5) / lmsize[1]
                else:
                    lu = lv = 0
                rows.append(pos(r[:3]) + [round(u, 5), round(v, 5), round(lu, 4), round(lv, 4)])
            if fa < 255 or ft == 4:
                add(ft or 2, pg, door, rows, fa, moves)     # kind 2: translucent water, 3: glass, 4: light rays (none lightmapped), a material per alpha
            else:
                add(1 if i in lmx else 0, pg, door, rows, 0, moves)

    # ---- brushes that turn or fly, and a few small ones: a last page with a baked tile per face (texture x light)
    extra = []
    for e in turning:
        model = int(e['model'][1:])
        first, num = bsp.models[model][14:16]
        for f in bsp.faces[first:first + num]:
            if textures[bsp.texinfo[f[4]][8]][0] not in INVISIBLE | {'sky'}:
                face = Face(bsp, f, textures)
                if model in additive:                          # (light that is added has no lightmap)
                    face.lofs = -1
                extra.append((face, model, door_of.get(model, 0), vec3(e.get('origin')), min(1.0, 500.0 / max(face.span.max(), 1.0))))
    if turning and not extra:
        atlases.append(np.zeros((4, 64, 4), np.uint8))         # (the pages after this one are already numbered)
    if extra:
        sizes = [tuple(face.size(d)) for face, _, _, _, d in extra]
        _, eside, eplaces, _ = best_side(sizes, (64, 128, 256, 512, 1024, 2048), 1) or _fail('the moving brushes do not fit one texture page')
        eh = min(eside, (max(y + h for (w, h), (_, x, y) in zip(sizes, eplaces)) + 3) // 4 * 4)
        atlases.append(np.zeros((eh, eside, 4), np.uint8))
        for (face, model, door, at, d), (_, x, y) in zip(extra, eplaces):
            tile = bake_face(bsp, face, d)
            atlases[-1][y:y + tile.shape[0], x:x + tile.shape[1]] = tile
            sx, sy, sz = (0, 0, 0) if door else (at[0] + ox, at[1] - oy, at[2])          # (the ones that move are placed by the game, like doors)
            add(4 if model in additive else 3 if model in trans else 0, len(atlases) - 1, door, [
                [round(float(p[0] + sx), 2), round(float(p[2] + sz), 2), round(float(p[1] + sy), 2), round((x + 1 + (st[0] - face.lo[0]) * d) / eside, 5),
                 round((y + 1 + (st[1] - face.lo[1]) * d) / eh, 5), 0, 0] for p, st in zip(face.pts, face.st)], additive.get(model, trans.get(model, 0)))
    atlases += strip_pages
    sky_chunks = [([], [])]
    for pts in sky:
        v, idx = sky_chunks[-1]
        base = len(v) // 7
        for p in pts:
            v.extend(pos_row(p, ox, oy) + [0, 0, 0, 0])
        for k in range(1, len(pts) - 1):
            idx.extend((base, base + k, base + k + 1))
    chunks = sorted(buffers.items(), key=lambda kv: (kv[0][2], kv[0][0], kv[0][1], kv[0][3:]))
    if water:
        LOG(f'  {len(water)} water volume(s): {buried_faces} faces left out (against walls or other water), {sum(1 for a in falpha if a < 255)} translucent')
    LOG(f'  {len(faces)} faces, texture page(s) {side}x{heights}, lightmap {"%dx%d" % lmsize if lmpage is not None else "none"}')
    return atlases, lmpage, chunks, sky_chunks


def num(x):
    """shortest text for a coordinate (mesh.txt is the biggest file of a map)"""
    t = ('%.6f' % x).rstrip('0').rstrip('.')
    return '0' if t in ('', '-0') else t


def pos_row(p, ox, oy):
    return [round(float(p[0] + ox), 2), round(float(p[2]), 2), round(float(p[1] - oy), 2)]


# ----- navigation mesh ----------------------------------------------------------------------------------------------------
def read_nav(path):
    d = Path(path).read_bytes()
    pos = 0

    def get(fmt):
        nonlocal pos
        v = struct.unpack_from('<' + fmt, d, pos)
        pos += struct.calcsize('<' + fmt)
        return v if len(v) > 1 else v[0]

    if get('I') != 0xFEEDFACE:
        _fail(f'{path} is not a nav mesh')
    version = get('I')
    if version != 5:
        _fail(f'nav version {version} is not supported (CS 1.6 writes version 5)')
    get('I')
    places = []
    for _ in range(get('H')):
        n = get('H')
        places.append(d[pos:pos + n].split(b'\0')[0].decode())
        pos += n
    areas = []
    for _ in range(get('I')):
        aid, attr = get('IB')
        x0, y0, z0, x1, y1, z1, nez, swz = get('8f')
        links = []
        for _dir in range(4):
            links += [get('I') for _ in range(get('I'))]
        for _ in range(get('B')):                # hiding spots
            get('I3fB')
        for _ in range(get('B')):                # approach areas
            get('IIBIB')
        for _ in range(get('I')):                # encounter paths
            get('IBIB')
            for _ in range(get('B')):
                get('IB')
        place = get('H')
        areas.append(dict(id=aid, attr=attr, lo=(x0, y0, z0), hi=(x1, y1, z1), nez=nez, swz=swz, links=links,
                          place=places[place - 1] if place else ''))
    return areas


# ----- the data the Lua script reads -------------------------------------------------------------------------------------
def num(v):
    return f'{v:.6g}' if isinstance(v, float) else str(v)


def buy_zone_rows(bsp, ox, oy):
    """func_buyzone brushes as (team, x0, y0, z0, x1, y1, z1) in port space; team -1 both, 0 T, 1 CT."""
    rows = []
    for e in bsp.entities:
        m = e.get('model', '')
        if e.get('classname') != 'func_buyzone' or not m.startswith('*'):
            continue
        x0, y0, z0, x1, y1, z1 = bsp.models[int(m[1:])][:6]
        team = {'1': 0, '2': 1}.get(e.get('team', '0').strip(), -1)
        rows.append((team, round(x0 + ox, 2), round(oy - y1, 2), round(z0, 2), round(x1 + ox, 2), round(oy - y0, 2), round(z1, 2)))
    return rows


def model_contents(bsp, model, x, y, z):
    """The contents (-1 empty, -2 solid, -3 water...) of a point in BSP space, walking the drawing tree of a model."""
    num = bsp.models[model][9]
    while num >= 0:
        p, front, back = bsp.nodes[num]
        nx, ny, nz, d = bsp.planes[p]
        num = front if nx * x + ny * y + nz * z - d >= 0 else back
    return bsp.leafs[-1 - num]


def point_contents(bsp, x, y, z):
    """The contents of a point in BSP space in the world model."""
    return model_contents(bsp, 0, x, y, z)


def is_conveyor(e):
    """a func_conveyor whose texture slides ("scroll...", the game gives its speed to the engine)"""
    return e.get('classname') == 'func_conveyor' and e.get('model', '').startswith('*') and to_float(e.get('speed')) != 0


def to_float(v):
    try:
        return float(v or 0)
    except ValueError:
        return 0.0


def render_models(bsp, modes=(2, 5), below=255):
    """{model: alpha 0-254} of the brush entities drawn see-through: rendermode 2 (texture: glass, windows) or 5 (additive: light rays)
    with a renderamt below 255. func_water has its own rule, water_models."""
    out = {}
    for e in bsp.entities:
        m = e.get('model', '')
        if not m.startswith('*') or e.get('classname') not in DRAWN_ENTS | EXTRA_ENTS or e.get('classname') == 'func_water':
            continue
        try:
            mode, amt = int(e.get('rendermode', '0')), int(float(e.get('renderamt', '255')))
        except ValueError:
            continue
        if mode in modes and amt < below:
            out[int(m[1:])] = max(0, amt)
    return out


def water_models(bsp):
    """func_water brushes: {model: (contents, alpha 0-255)}. In the game a func_water with a negative skin is a volume of that
    contents (-3 water, -4 slime, -5 lava) that does not block anything (a skin of 0 makes it a plain door). The surface is drawn
    with the entity's renderamt when its rendermode blends (2 texture, 5 additive), otherwise opaque (the world's sv_wateralpha is 1)."""
    out = {}
    for e in bsp.entities:
        m = e.get('model', '')
        if e.get('classname') != 'func_water' or not m.startswith('*'):
            continue
        try:
            skin = int(float(e.get('skin', '0')))
        except ValueError:
            skin = 0
        if skin >= 0:
            continue
        try:
            mode, amt = int(e.get('rendermode', '0')), int(float(e.get('renderamt', '255')))
        except ValueError:
            mode, amt = 0, 255
        out[int(m[1:])] = (skin, max(0, min(255, amt)) if mode in (2, 5) else 255)
    return out


def water_rows(bsp, ox, oy):
    """@water: one row per volume: head node of its drawing tree, contents, the fog (r g b density) of its first water texture and the
    box around it (port space), so the game only walks the tree of a volume the point is near."""
    names = [struct.unpack_from('<16s', bsp.raw(2), off)[0].split(b'\0')[0].decode('latin1').lower()
             for off in struct.unpack_from(f'<{struct.unpack_from("<i", bsp.raw(2))[0]}i', bsp.raw(2), 4)]
    rows = []
    for model, (skin, _) in sorted(water_models(bsp).items()):
        first, num = bsp.models[model][14], bsp.models[model][15]
        fog = (0, 0, 0, 0)
        for f in bsp.faces[first:first + num]:
            nm = names[bsp.texinfo[f[4]][8]]
            if nm in WATER_FOG:
                fog = WATER_FOG[nm]
                break
        x0, y0, z0, x1, y1, z1 = bsp.models[model][:6]
        rows.append((bsp.models[model][9], skin, *fog, round(x0 + ox, 2), round(oy - y1, 2), round(z0, 2), round(x1 + ox, 2), round(oy - y0, 2), round(z1, 2)))
    return rows


def covered(bsp, p, n, model, volumes):
    """Is the point p of a face of water brush `model` (n: the way the face looks out of the brush) up against a wall or the floor,
    or against the water of another brush? Then it is never seen from outside and only z-fights with what it lies on."""
    q = p + n * 2.0
    if model_contents(bsp, 0, *q) == -2:
        return True
    return any(m != model and model_contents(bsp, m, *q) != -1 for m in volumes)


def face_out(bsp, f):
    nx, ny, nz, _ = bsp.planes[f[0]]
    return np.array([-nx, -ny, -nz]) if f[1] else np.array([nx, ny, nz])      # the face looks out of the brush


def buried(bsp, f, model, volumes):
    """A whole face of a water brush that is covered (see covered)."""
    pts = bsp.face_points(f)
    n = face_out(bsp, f)
    c = pts.mean(0)
    return all(covered(bsp, p, n, model, volumes) for p in [c] + [c + (p - c) * 0.8 for p in pts[:8]])


def grid_pieces(poly, step):
    """A polygon (rows x y z s t) cut along a grid of `step` texture units, so a face that is only partly covered can be kept in part."""
    c = np.array(poly)
    s0, t0 = np.floor(c[:, 3:5].min(0) / step).astype(int)
    s1, t1 = np.ceil(c[:, 3:5].max(0) / step).astype(int)
    out = []
    for i in range(s0, max(s1, s0 + 1)):
        col = clip_poly(list(poly), 3, i * step, True) if i > s0 else list(poly)
        col = clip_poly(col, 3, (i + 1) * step, False) if i < s1 - 1 and len(col) > 2 else col
        for k in range(t0, max(t1, t0 + 1)):
            if len(col) < 3:
                break
            cell = clip_poly(col, 4, k * step, True) if k > t0 else col
            cell = clip_poly(cell, 4, (k + 1) * step, False) if k < t1 - 1 and len(cell) > 2 else cell
            if len(cell) >= 3:
                out.append(cell)
    return out


def cull_water_poly(bsp, poly, n, model, volumes):
    """The parts of a polygon of a water brush that can be seen. A polygon that lies half against another brush's water (two brushes
    side by side, one smaller) is cut into cells and only the covered cells go, so no wall of water is left standing in the water."""
    pts = np.array([r[:3] for r in poly])
    c = pts.mean(0)
    if model_contents(bsp, model, *(c + n * 2.0)) != -1:       # the compiler writes every face of a water brush twice, once looking
        return []                                              # into the brush; the copy looking out is the one drawn (both sides)
    flags = [covered(bsp, p, n, model, volumes) for p in [c] + [c + (p - c) * 0.9 for p in pts[:8]]]
    if all(flags):
        return []
    if not any(flags):
        return [poly]
    span = np.ptp(np.array(poly)[:, 3:5], axis=0)
    step = 32 if span[0] * span[1] < 4000 * 32 * 32 else 64
    return [cell for cell in grid_pieces(poly, step)
            if not covered(bsp, np.array(cell)[:, :3].mean(0), n, model, volumes)]


def ladder_rows(bsp, areas, ox, oy):
    """ladder_boxes plus the ladder's own collision trees (hull 0, standing, ducked; heads into @nodes and @clip): a ladder may stand at an
    angle, and then its box reaches through the walls beside it."""
    heads = [bsp.models[int(e['model'][1:])] for e in bsp.entities if e.get('classname') == 'func_ladder' and e.get('model', '').startswith('*')]
    return [(*row, m[9], m[10], m[12]) for row, m in zip(ladder_boxes(bsp, areas, ox, oy), heads)]


def ladder_boxes(bsp, areas, ox, oy):
    """func_ladder brushes as (x0, y0, z0, x1, y1, z1, axis, side, bottom area, top area), port space. The ladder is a thin
    slab; axis is the direction (0 = x, 1 = y) it is thin in and side (+1 / -1) the side you climb it from. The nav mesh of
    CS 1.6 (version 5) carries no ladder data, so the two areas it joins are found from the geometry."""
    info = []
    for a in areas:
        (x0, y0, z0), (x1, y1, z1) = a['lo'], a['hi']
        info.append((x0 + ox, oy - y1, x1 + ox, oy - y0, (z0 + a['nez'] + a['swz'] + z1) / 4))

    def contains(i, x, y, slack):
        a = info[i]
        return a[0] - slack <= x <= a[2] + slack and a[1] - slack <= y <= a[3] + slack

    rows = []
    for e in bsp.entities:
        m = e.get('model', '')
        if e.get('classname') != 'func_ladder' or not m.startswith('*'):
            continue
        x0, y0, z0, x1, y1, z1 = bsp.models[int(m[1:])][:6]
        x0, y0, x1, y1 = x0 + ox, oy - y1, x1 + ox, oy - y0
        ax = 0 if (x1 - x0) < (y1 - y0) else 1
        thin = (x1 - x0, y1 - y0)[ax]
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        best = None
        for side in (1, -1):
            fx = cx + (side * (thin / 2 + 22) if ax == 0 else 0)
            fy = cy + (side * (thin / 2 + 22) if ax == 1 else 0)
            for i, a in enumerate(info):
                if contains(i, fx, fy, 16) and z0 - 70 <= a[4] <= z0 + 60:
                    score = abs(a[4] - z0)
                    if best is None or score < best[0]:
                        best = (score, side, i)
        if not areas:                                              # no nav mesh: players still climb it; only bots need the two areas
            side = 1
            for sd in (1, -1):
                fx = cx + (sd * (thin / 2 + 22) if ax == 0 else 0)
                fy = cy + (sd * (thin / 2 + 22) if ax == 1 else 0)
                # bsp space for the probe: port x = bx + ox, port y = oy - by
                if point_contents(bsp, fx - ox, oy - fy, z0 + 40) == -1:
                    side = sd
                    break
            rows.append((round(x0, 2), round(y0, 2), round(z0, 2), round(x1, 2), round(y1, 2), round(z1, 2), ax, side, 0, 0))
            continue
        if not best:
            # A ladder can be valid even when no nav polygon touches its foot (common on
            # train cars and narrow props). Keep it for player physics; bot areas are optional.
            side = 1
            for sd in (1, -1):
                fx = cx + (sd * (thin / 2 + 22) if ax == 0 else 0)
                fy = cy + (sd * (thin / 2 + 22) if ax == 1 else 0)
                if point_contents(bsp, fx - ox, oy - fy, z0 + 40) == -1:
                    side = sd
                    break
            rows.append((round(x0, 2), round(y0, 2), round(z0, 2), round(x1, 2), round(y1, 2), round(z1, 2), ax, side, 0, 0))
            continue
        _, side, bot = best
        top, td = None, 1e9
        for i, a in enumerate(info):
            if i == bot or not (z1 - 55 <= a[4] <= z1 + 100):
                continue
            px, py = min(max(cx, a[0]), a[2]), min(max(cy, a[1]), a[3])          # the closest point of the area to the ladder
            d = math.hypot(px - cx, py - cy)
            if d < td and d <= 170:
                top, td = i, d
        # Missing a top nav polygon must not remove a perfectly usable player ladder.
        # A zero top index simply means bots have no nav link for this ladder.
        rows.append((round(x0, 2), round(y0, 2), round(z0, 2), round(x1, 2), round(y1, 2), round(z1, 2), ax, side,
                     bot + 1, (top + 1) if top is not None else 0))
    return rows


def door_entities(bsp):
    """[(door id, entity)]: every func_door / func_door_rotating with a brush model; ids start at 1, in entity order."""
    out = []
    for e in bsp.entities:
        if e.get('classname') in DOOR_ENTS and e.get('model', '').startswith('*'):
            out.append((len(out) + 1, e))
    return out


def breakable_entities(bsp):
    """[(n, entity, mesh tag)]: every func_breakable that can break (not "unbreakable glass"); n starts at 1. The ones only a trigger or
    the bomb breaks come last; those with the same name go together, so they share a mesh tag (fewer meshes to draw)."""
    out, late, tags = [], [], {}
    for e in bsp.entities:
        if e.get('classname') == 'func_breakable' and e.get('model', '').startswith('*') and e.get('material') != '7':
            (late if int(float(e.get('spawnflags', 0) or 0)) & 1 else out).append(e)
    n = len(out)
    out = [(i + 1, e, BRK_BASE + i + 1) for i, e in enumerate(out)]
    for i, e in enumerate(e for e in late if e.get('targetname')):      # (one without a name never breaks: a wall)
        out.append((n + i + 1, e, tags.setdefault(e['targetname'], BRK_BASE + n + i + 1)))
    return out


def crate_stuck(bsp, e):
    """Can this func_pushable never move? It moves as a crouched body laid in its lowest corner, and one that starts in the world stays
    there (the stools of cs_havana: three of their legs belong to the map)."""
    at = [bsp.models[int(e['model'][1:])][k] + float(o) + h for k, (o, h) in enumerate(zip(e.get('origin', '0 0 0').split(), (16, 16, 19)))]
    num = bsp.models[0][12]
    while num >= 0:
        p, front, back = bsp.clip[num]
        nx, ny, nz, d = bsp.planes[p]
        num = front if nx * at[0] + ny * at[1] + nz * at[2] - d >= 0 else back
    return num == -2


def mover_entities(bsp):
    """[(id, entity, kind)]: the brushes that move and are no doors; the ids go on after the doors'. kind 1: func_pushable (not a stuck one). 2: func_rotating
    about the vertical axis. 3: a func_tracktrain nobody can touch (a bird on its round).
    shortcut: fans about another axis stand still, and a train you can ride is not there; do those when a map needs them."""
    kinds, n = {'func_pushable': 1, 'func_rotating': 2, 'func_tracktrain': 3}, len(door_entities(bsp))
    out = []
    for e in bsp.entities:
        kind, flags = kinds.get(e.get('classname')), int(float(e.get('spawnflags', 0) or 0))
        if kind and e.get('model', '').startswith('*') and not (kind == 2 and flags & 12) and not (kind == 3 and not flags & 8) \
                and not (kind == 1 and crate_stuck(bsp, e)):
            out.append((n + len(out) + 1, e, kind))
    return out


def solid_rows(bsp, ox, oy):
    """@models: the world, then every solid brush entity that doesn't move. Returns (rows, model number -> 1-based row)."""
    def box(m):
        x0, y0, z0, x1, y1, z1 = bsp.models[m][:6]
        return (x0 + ox, oy - y1, z0, x1 + ox, oy - y0, z1)
    rows, rowno = [(*bsp.models[0][9:13], *box(0))], {}
    for e in bsp.entities:
        m, cls = e.get('model', ''), e.get('classname', '')
        if m.startswith('*') and cls in SOLID_ENTS and cls not in DOOR_ENTS:
            rows.append((*bsp.models[int(m[1:])][9:13], *box(int(m[1:]))))
            rowno[int(m[1:])] = len(rows)
    return rows, rowno


def breakable_rows(bsp, ox, oy):
    """@breakables. Row: model row (in @models) health material flags id alpha directed magnitude (mesh tag, when it isn't 1000 + id). alpha is the renderamt (255 unless
    it is drawn see-through), directed 1 when the shards fly relative to the attack (explosion "directed"), magnitude the explosion it
    makes (explodemagnitude)."""
    rows, rowno = solid_rows(bsp, ox, oy)
    trans = render_models(bsp)
    out = []
    for n, e, tag in breakable_entities(bsp):
        alpha = trans.get(int(e["model"][1:]), 255)
        directed = 1 if str(e.get('explosion', '')).lower() == 'directed' else 0
        out.append((rowno[int(e['model'][1:])], max(1.0, float(e.get('health', 1) or 1)), int(e.get('material', 0) or 0),
                    int(float(e.get('spawnflags', 0) or 0)), n, alpha, directed, int(float(e.get('explodemagnitude', 0) or 0)))
                   + ((tag,) if tag != BRK_BASE + n else ()))
    return out


def mover_rows(bsp, ox, oy):
    """@movers and @paths. A mover: id kind (see mover_entities) h0 h1 h2 h3 px py pz (its origin) ox oy (the shift planes were given) x0 y0 z0 x1 y1 z1
    (its box) speed row health material. speed: kind 1 the fastest it slides, 2 degrees a second, 3 units a second. row: its place in @models,
    0 = not there. health: 0 = it can't be broken. A path row: id x y z target, the corners of a train's round (target goes off there, or -)."""
    rows, paths, rowno = [], [], solid_rows(bsp, ox, oy)[1]
    tracks = {e['targetname']: e for e in bsp.entities if e.get('classname') == 'path_track' and e.get('targetname')}
    for n, e, kind in mover_entities(bsp):
        i, num = int(e['model'][1:]), lambda k, d=0.0: float(e.get(k) or d)
        (x, y, z), flags = vec3(e.get('origin')), int(num('spawnflags'))
        x0, y0, z0, x1, y1, z1 = bsp.models[i][:6]
        speed = 400 - min(num('friction'), 399) if kind == 1 else num('speed')
        if kind == 2:
            speed = 0 if not flags & 1 else -speed if flags & 2 else speed         # (one that waits for a trigger stands still)
            r = max(math.hypot(a, b) for a in (x0, x1) for b in (y0, y1))
            x0, y0, x1, y1 = -r, -r, r, r
        at, seen = e.get('target'), []
        while kind == 3 and at in tracks and at not in seen:
            seen.append(at)
            t = tracks[at]
            tx, ty, tz = vec3(t.get('origin'))
            fire = t.get('message')                                # (it rides 4 units above the track)
            paths.append((n, round(tx + ox, 2), round(oy - ty, 2), round(tz + num('height', 4), 2), 'n_' + re.sub(r'\s+', '_', fire) if fire else '-'))
            at = t.get('target')
        rows.append((n, kind, *bsp.models[i][9:13], round(x + ox, 2), round(oy - y, 2), round(z, 2), round(ox, 2), round(oy, 2),
                     *(round(v, 2) for v in (x0 + x + ox, oy - y1 - y, z0 + z, x1 + x + ox, oy - y0 - y, z1 + z)), speed, rowno.get(i, 0),
                     max(1.0, num('health', 1)) if kind == 1 and flags & 128 else 0, int(num('material'))))
    return rows, paths


def patch_section(name, rows, path):
    """Put a section into an existing world.txt, leaving everything else in it (hand edits) alone."""
    if not path.exists():
        return 'no world.txt to patch'
    out, skip = [], False
    for ln in path.read_text().split('\n'):
        if ln.startswith('@'):
            skip = ln == f'@{name}'
            if ln == '@meta':
                out.append(f'@{name}')
                out.extend(' '.join(num(v) for v in r) for r in rows)
        if not skip:
            out.append(ln)
    path.write_text('\n'.join(out))
    return f'{len(rows)} rows of @{name} written to world.txt'


def patch_breakables(bsp, ox, oy, path):
    """Put @breakables into an existing world.txt, leaving everything else in it (hand edits) alone."""
    if not path.exists():
        return 'no world.txt to patch'
    rows, _ = solid_rows(bsp, ox, oy)
    lines = path.read_text().split('\n')
    cur, have = None, []
    for ln in lines:
        if ln.startswith('@'):
            cur = ln
        elif cur == '@models' and ln:
            have.append(ln)
    if have != [' '.join(num(v) for v in (h0, h1, h2, h3, *b)) for h0, h1, h2, h3, *b in rows]:
        return 'world.txt does not match this BSP (the @models differ): breakables NOT patched, run without --graphics-only'
    out, skip = [], False
    for ln in lines:
        if ln.startswith('@'):
            skip = ln == '@breakables'
            if ln == '@meta':
                out.append('@breakables')
                out.extend(' '.join(num(v) for v in r) for r in breakable_rows(bsp, ox, oy))
        if not skip:
            out.append(ln)
    path.write_text('\n'.join(out))
    return f'{len(breakable_rows(bsp, ox, oy))} breakables written to world.txt'


# materials.txt lists textures by name; without that file a name's first matching part decides (order matters: "metalcrate" is metal)
MATERIAL_WORDS = [('V', 'duct vent'), ('G', 'grate grill flrgrt'), ('Y', 'glass window'), ('P', 'comp monitor'), ('N', 'snow'),
                  ('M', 'metal steel iron galv pipe fence chain ladder rail truck tank barrel locker'),
                  ('W', 'wood plank crate crt door_w'), ('T', 'tile lino'), ('D', 'dirt mud gravel grass')]


def load_materials(bsp_path, path=None):
    """{texture name: letter} out of the game's sound/materials.txt ("TYPE NAME" lines): the one given, else the one of the game folder the
    .bsp is in, else None (then the names are guessed)."""
    game = Path(bsp_path).resolve().parent.parent
    found = [Path(path)] if path else [f for f in (game / 'sound/materials.txt', game.parent / 'valve/sound/materials.txt') if f.exists()]
    if not found:
        return None
    if not found[0].exists():
        _fail(f'No materials list at {found[0]}.')
    out = {}
    for line in found[0].read_text(encoding='latin1').splitlines():
        t = line.split('//')[0].split()
        if len(t) >= 2 and len(t[0]) == 1 and t[0].isalpha():
            out.setdefault(t[1].lower()[:12], t[0].upper())        # like the game: only the first 12 characters count
    return out


def material_of(name, table):
    """The material letter of a texture: C (concrete) unless it is known to be something else."""
    n = name.lower()
    n = n[2:] if n[:1] in ('-', '+') else n                        # -0 random tiling, +0 animated
    n = n[1:] if n[:1] in ('{', '!', '~', ' ') else n
    if table is not None:
        m = table.get(n[:12], 'C')
        return m if m in 'MDVGTSWPYFN' else 'C'                    # X (grass) has no sounds of its own in the game: concrete
    return next((m for m, words in MATERIAL_WORDS if any(w in n for w in words.split())), 'C')


def material_rows(bsp, table, ox, oy):
    """maps/<name>/materials.txt: every solid face that isn't concrete, a line each: the letter (+ the id of the door or mover, the points are then relative
    to its origin, as in mesh.txt), then x y z of its corners in whole units. A flat box along the axes is only its two corners."""
    lump = bsp.raw(2)
    names = [decode_miptex(lump, o)[0] for o in struct.unpack_from(f'<{struct.unpack_from("<i", lump)[0]}i', lump, 4)]
    mats = [None if n in INVISIBLE or n == 'sky' or n[:1] == '!' else material_of(n, table) for n in names]
    doors = {int(e['model'][1:]): n for n, e, *_ in door_entities(bsp) + mover_entities(bsp)}
    models = [0] + [int(e['model'][1:]) for e in bsp.entities if e.get('model', '').startswith('*') and e.get('classname') in SOLID_ENTS]
    rows = []
    for m in models:
        door = doors.get(m, 0)
        first, num = bsp.models[m][14:16]
        for f in bsp.faces[first:first + num]:
            mat = mats[bsp.texinfo[f[4]][8]]
            if mat in (None, 'C'):
                continue
            pts = [(round(x + (0 if door else ox)), round((0 if door else oy) - y), round(z)) for x, y, z in bsp.face_points(f).tolist()]
            pts = [p for i, p in enumerate(pts) if p != pts[i - 1]]
            lo, hi = [min(c) for c in zip(*pts)], [max(c) for c in zip(*pts)]
            if len(pts) < 3 or sum(a == b for a, b in zip(lo, hi)) > 1:
                continue                                           # thinner than a unit
            if all(all(c in (a, b) for c, a, b in zip(p, lo, hi)) for p in pts) and any(a == b for a, b in zip(lo, hi)) and len(set(pts)) == 4:
                pts = [lo, hi]
            rows.append(mat + str(door or '') + ' ' + ' '.join(str(c) for p in pts for c in p))
    return sorted(set(rows))


def write_materials(bsp, bsp_path, path, ox, oy, materials=None):
    table = load_materials(bsp_path, materials)
    rows = material_rows(bsp, table, ox, oy)
    path.write_text('\n'.join(rows) + '\n')
    how = 'from the materials list of the game' if table is not None else 'guessed from the texture names: no sound/materials.txt found'
    LOG(f'materials.txt: {len(rows)} faces that are not concrete ({how})')


def vec3(s, default=(0.0, 0.0, 0.0)):
    try:
        v = [float(t) for t in s.split()]
        return tuple(v) if len(v) == 3 else default
    except (AttributeError, ValueError):
        return default


def door_rows(bsp, ox, oy):
    """@doors. kind 0 slides, 1 swings about its origin (yaw), 2 stays put (a rotator about another axis, never triggered here).
    Row: kind h0 h1 h2 h3 | px py pz (where the model's origin is, port space) | ox oy (the shift planes were given) |
    mx my mz (displacement when open, slides) | turn (degrees swung, sign from BACKWARDS) | speed wait flags |
    box x0 y0 z0 x1 y1 z1 (everything the door ever sweeps through, port space) | box again, door closed | name target (n_x, or - for none)."""
    rows = []
    for n, e in door_entities(bsp):
        i = int(e['model'][1:])
        mdl = bsp.models[i]
        lx0, ly0, lz0, lx1, ly1, lz1 = mdl[:6]
        Ob = vec3(e.get('origin'))
        flags = int(float(e.get('spawnflags', 0) or 0))
        speed = float(e.get('speed', 100) or 100)
        wait = float(e.get('wait', 4) or 4) if e.get('wait', '') not in ('', None) else 4.0
        lip = float(e.get('lip', 0) or 0)
        px, py, pz = Ob[0] + ox, oy - Ob[1], Ob[2]
        # sweep box in port space with the door at rest
        bx0, bx1 = lx0 + Ob[0] + ox, lx1 + Ob[0] + ox
        by0, by1 = oy - (ly1 + Ob[1]), oy - (ly0 + Ob[1])
        bz0, bz1 = lz0 + Ob[2], lz1 + Ob[2]
        rest = (bx0, by0, bz0, bx1, by1, bz1)
        kind, mv, turn = 0, (0.0, 0.0, 0.0), 0.0
        if e['classname'] == 'func_door':
            ang = vec3(e.get('angles')) if e.get('angles') else (0.0, float(e.get('angle', 0) or 0), 0.0)
            if ang[1] == -1:
                d = (0.0, 0.0, 1.0)
            elif ang[1] == -2:
                d = (0.0, 0.0, -1.0)
            else:
                p, y = math.radians(ang[0]), math.radians(ang[1])
                d = (math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), -math.sin(p))
            size = (lx1 - lx0 - 2, ly1 - ly0 - 2, lz1 - lz0 - 2)
            dist = abs(d[0] * size[0]) + abs(d[1] * size[1]) + abs(d[2] * size[2]) - lip
            dist = max(0.0, min(dist, 4096.0))
            mv = (d[0] * dist, -d[1] * dist, d[2] * dist)           # port space: y is mirrored
            bx0, bx1 = min(bx0, bx0 + mv[0]), max(bx1, bx1 + mv[0])
            by0, by1 = min(by0, by0 + mv[1]), max(by1, by1 + mv[1])
            bz0, bz1 = min(bz0, bz0 + mv[2]), max(bz1, bz1 + mv[2])
        else:
            if flags & (64 | 128):
                kind = 2                                           # rotates about x or z (de_torn's falling pillar): stays closed
            else:
                kind = 1
                turn = float(e.get('distance', 90) or 90) * (-1 if flags & 2 else 1)
            r = max(math.hypot(a - px, b - py) for a in (bx0, bx1) for b in (by0, by1))
            bx0, bx1, by0, by1 = px - r, px + r, py - r, py + r
        name = e.get('targetname')
        target = e.get('target')
        rows.append((kind, *mdl[9:13], round(px, 2), round(py, 2), round(pz, 2), round(ox, 2), round(oy, 2),
                     *(round(v, 3) for v in mv), round(turn, 3), speed, wait, flags,
                     round(bx0, 2), round(by0, 2), round(bz0, 2), round(bx1, 2), round(by1, 2), round(bz1, 2),
                     *(round(v, 2) for v in rest),
                     'n_' + re.sub(r'\s+', '_', name) if name else '-', 'n_' + re.sub(r'\s+', '_', target) if target else '-',
                     int(float(e.get('movesnd', 0) or 0)), int(float(e.get('stopsnd', 0) or 0))))     # doors/doormove<n>, doors/doorstop<n>
    return rows


def use_rows(bsp, ox, oy, door_names):
    """@usables: things the player or a body can set off. kind 1 = button (use / touch), 2 = trigger volume.
    Row: kind x0 y0 z0 x1 y1 z1 flags wait delay name target. Only those that lead to a door are kept."""
    rows = []
    for e in bsp.entities:
        cls, m = e.get('classname'), e.get('model', '')
        if cls not in ('func_button', 'trigger_multiple', 'trigger_once') or not m.startswith('*'):
            continue
        tgt = e.get('target')
        if not tgt or tgt not in door_names:
            continue
        x0, y0, z0, x1, y1, z1 = bsp.models[int(m[1:])][:6]
        flags = int(float(e.get('spawnflags', 0) or 0))
        wait = float(e.get('wait', 1 if cls == 'func_button' else 0.2) or 0)
        if cls == 'trigger_once':
            wait = -1
        delay = float(e.get('delay', 0) or 0)
        name = e.get('targetname')
        rows.append((1 if cls == 'func_button' else 2, round(x0 + ox, 2), round(oy - y1, 2), round(z0, 2),
                     round(x1 + ox, 2), round(oy - y0, 2), round(z1, 2), flags, wait, delay,
                     'n_' + re.sub(r'\s+', '_', name) if name else '-', 'n_' + re.sub(r'\s+', '_', tgt),
                     int(float(e.get('sounds', 0) or 0)) if cls == 'func_button' else 0))     # buttons/ButtonSound(n)
    return rows


def ambient_rows(bsp, ox, oy):
    """@ambients: the ambient_generic sounds that start with the map. Row: x y z volume(0-10) pitch flags wav (no extension).
    A name with a space or a sentence ("!...") is left out. The game plays the ones whose wav loops (sounds/cstrike/loops.txt)."""
    rows = []
    for e in bsp.entities:
        if e.get('classname') != 'ambient_generic':
            continue
        msg = (e.get('message') or '').strip().replace('\\', '/')
        # BSP entities usually store a path relative to sound/, but some custom maps prefix it with sound/ or cstrike/sound/.
        msg = re.sub(r'^(?:(?:cstrike|valve)/)?sound/', '', msg, flags=re.I)
        msg = re.sub(r'^(?:cstrike|valve)/', '', msg, flags=re.I).lstrip('/')
        if not msg or msg[0] in '!*' or re.search(r'\s', msg):
            continue
        if msg.lower().endswith('.wav'):
            msg = msg[:-4]
        x, y, z = vec3(e.get('origin'))
        rows.append((round(x + ox, 1), round(oy - y, 1), round(z, 1), int(float(e.get('health', 10) or 0)), int(float(e.get('pitch', 100) or 100)),
                     int(float(e.get('spawnflags', 0) or 0)), msg))
    return rows


def sprite_rows(bsp, ox, oy):
    """@sprites: the env_glow and env_sprite entities: the glow of a lamp, grass, fire. Row: x y z sprite rendermode renderamt r g b scale
    framerate renderfx roll (engine/lights.lua draws them; the pictures come from bake_sprites.py). One that waits to be switched on is left out."""
    rows = []
    for e in bsp.entities:
        kind, name = e.get('classname'), re.sub(r'\.spr$', '', e.get('model', '').replace('\\', '/').split('/')[-1], flags=re.I).lower()
        if kind not in ('env_glow', 'env_sprite') or not name or re.search(r'\s', name):
            continue
        if kind == 'env_sprite' and e.get('targetname') and not int(to_float(e.get('spawnflags'))) & 1:
            continue
        mode, amt = int(to_float(e.get('rendermode'))), int(to_float(e.get('renderamt')))
        if mode and amt <= 0:
            continue
        x, y, z = vec3(e.get('origin'))
        _, yaw, roll = vec3(e.get('angles'))
        if kind == 'env_sprite' and not roll:                      # (the game's CSprite::Spawn: the editor could only set the yaw)
            roll = yaw
        colour = [int(c) for c in vec3(e.get('rendercolor'))]
        rows.append((round(x + ox, 1), round(oy - y, 1), round(z, 1), name, mode, amt if mode else 255, *(colour if any(colour) else (255, 255, 255)),
                     to_float(e.get('scale')) or 1.0, to_float(e.get('framerate')), int(to_float(e.get('renderfx'))), roll))
    return rows


def clear_rows(bsp, ox, oy):
    """@clear, on a map with glows: the solid brushes with a rendermode (glass, wire, fences). Glows shine through those. Row: 0 row-of-@models, or 1 door-id."""
    if not any(r[4] == 3 for r in sprite_rows(bsp, ox, oy)):
        return []
    rowno, seen = solid_rows(bsp, ox, oy)[1], lambda e: int(to_float(e.get('rendermode')))
    return [(0, rowno[int(e['model'][1:])]) for e in bsp.entities if e.get('model', '')[:1] == '*' and seen(e) and int(e['model'][1:]) in rowno] \
        + [(1, n) for n, e in door_entities(bsp) if seen(e)]


def room_rows(bsp, ox, oy):
    """@rooms: the env_sound entities, the echo of the place you are in. Row: x y z radius roomtype (0 none ... 28, see engine/reverb.lua)."""
    rows = []
    for e in bsp.entities:
        if e.get('classname') == 'env_sound':
            x, y, z = vec3(e.get('origin'))
            rows.append((round(x + ox, 1), round(oy - y, 1), round(z, 1), int(float(e.get('radius', 0) or 0)), int(float(e.get('roomtype', 0) or 0))))
    return rows


def logic_rows(bsp, ox, oy):
    """@logic: what the map's triggers do besides working doors. The first word of a row says what it is; names are n_<targetname>.
    trigger x0 y0 z0 x1 y1 z1 flags wait delay target message(or -)      a volume a body touches (trigger_multiple / once)
    button  x0 y0 z0 x1 y1 z1 flags wait delay target sound              a button that works no door (those are in @usables)
    relay   name delay target             multi_manager and trigger_relay: `target` goes off `delay` seconds after `name`
    start   delay target                  trigger_auto: goes off with the round
    bomb    x0 y0 z0 x1 y1 z1 target      goes off when the bomb explodes in this bomb site
    broken  breakable target              goes off when that breakable (id in @breakables) breaks
    break   name breakable                a breakable that something breaks (the walls and crates of a bomb site)
    sound   name x y z volume pitch flags wav        an ambient_generic that something sets off
    view    name x y z yaw pitch seconds  trigger_camera: whoever set it off sees through this camera (radians, pitch up)
    boom    name x y z magnitude          env_explosion
    hurt    x0 y0 z0 x1 y1 z1 damage      trigger_hurt (damage a second)
    spark   x y z maxdelay                env_spark that is on from the start
    door    id damage locked unlocked     a door that crushes, or has a lock sound (ButtonSound numbers)"""
    rows, num = [], lambda e, k, d=0.0: float(e.get(k) or d)
    name = lambda s: 'n_' + re.sub(r'\s+', '_', s)
    flags = lambda e: int(num(e, 'spawnflags'))

    def box(e):
        x0, y0, z0, x1, y1, z1 = bsp.models[int(e['model'][1:])][:6]
        x, y, z = vec3(e.get('origin'))
        return tuple(round(v, 2) for v in (x0 + x + ox, oy - y1 - y, z0 + z, x1 + x + ox, oy - y0 - y, z1 + z))

    def at(e):
        x, y, z = vec3(e.get('origin'))
        return round(x + ox, 1), round(oy - y, 1), round(z, 1)
    doors = {e['targetname'] for _, e in door_entities(bsp) if e.get('targetname')}
    named = {e['targetname']: e for e in bsp.entities if e.get('targetname')}
    for n, e in door_entities(bsp):
        extra = [int(num(e, k)) for k in ('dmg', 'locked_sound', 'unlocked_sound')]
        if any(extra):
            rows.append(('door', n, *extra))
    for n, e, _ in breakable_entities(bsp):
        if e.get('target'):
            rows.append(('broken', n, name(e['target'])))
        if e.get('targetname'):
            rows.append(('break', name(e['targetname']), n))
    passed = {r[4] for r in mover_rows(bsp, ox, oy)[1]}         # (what a train sets off on its round)
    for e in bsp.entities:
        cls, target, brush = e.get('classname'), e.get('target'), e.get('model', '').startswith('*')
        if cls in ('trigger_multiple', 'trigger_once') and brush and target and target not in doors and not flags(e) & 2:
            rows.append(('trigger', *box(e), flags(e), -1 if cls == 'trigger_once' else num(e, 'wait', 0.2), num(e, 'delay'), name(target),
                         re.sub(r'\s+', '_', (e.get('message') or '').strip()) or '-'))
        elif cls in ('func_button', 'func_rot_button') and brush and target not in doors:
            rows.append(('button', *box(e), flags(e), num(e, 'wait', 1), num(e, 'delay'), name(target) if target else '-', int(num(e, 'sounds'))))
        elif cls == 'multi_manager' and e.get('targetname'):
            for k, v in e.items():
                if k not in ('classname', 'targetname', 'origin', 'spawnflags', 'angles', 'angle', 'wait'):
                    try:
                        rows.append(('relay', name(e['targetname']), float(v), name(k.split('#')[0])))
                    except ValueError:
                        pass
        elif cls == 'trigger_relay' and e.get('targetname') and target:
            rows.append(('relay', name(e['targetname']), num(e, 'delay'), name(target)))
        elif cls == 'trigger_auto' and target:
            rows.append(('start', num(e, 'delay'), name(target)))
        elif cls == 'func_bomb_target' and brush and target:
            rows.append(('bomb', *box(e), name(target)))
        elif cls == 'ambient_generic' and e.get('targetname'):
            for r in ambient_rows(argparse.Namespace(entities=[e]), ox, oy):
                rows.append(('sound', name(e['targetname']), *r))
        elif cls == 'trigger_camera' and e.get('targetname'):
            (x, y, z), look = vec3(e.get('origin')), named.get(target)
            dx, dy, dz = (b - a for a, b in zip((x, y, z), vec3(look.get('origin')))) if look else (1.0, 0.0, 0.0)
            rows.append(('view', name(e['targetname']), *at(e), round(-math.atan2(dy, dx), 3), round(math.atan2(dz, math.hypot(dx, dy)), 3), num(e, 'wait', 10)))
        elif cls == 'env_explosion' and e.get('targetname'):
            rows.append(('boom', name(e['targetname']), *at(e), int(num(e, 'iMagnitude'))))
        elif cls == 'trigger_hurt' and brush and num(e, 'dmg') > 0:
            rows.append(('hurt', *box(e), num(e, 'dmg')))
        elif cls == 'env_spark' and (not e.get('targetname') or flags(e) & 64):
            rows.append(('spark', *at(e), num(e, 'MaxDelay')))
    # what nothing listens to is left out (lights, sprites and the like that this port does not switch)
    goes = {'trigger': 10, 'relay': 3, 'start': 2, 'bomb': 7, 'broken': 2}

    def ends(rows):                                            # the names that lead to something, through any number of relays
        live = {r[1] for r in rows if r[0] in ('sound', 'view', 'boom', 'break')} | {name(d) for d in doors}
        while True:
            more = {r[1] for r in rows if r[0] == 'relay' and r[3] in live} - live
            if not more:
                return live
            live |= more
    rows = [r for r in rows if r[0] != 'relay' or r[1] != r[3]]        # (a manager that calls its own name is still busy: nothing happens)
    heard = ends(rows)
    while True:
        keep = [r for r in rows if r[0] not in goes or r[goes[r[0]]] in heard or (r[0] == 'trigger' and r[11] != '-')]
        fired = {r[goes[r[0]]] for r in keep if r[0] in goes} | {r[10] for r in keep if r[0] == 'button'} | {name(e['target']) for _, e in door_entities(bsp) if e.get('target')} | passed
        keep = [r for r in keep if r[0] not in ('relay', 'sound', 'view', 'boom', 'break') or r[1] in fired]        # (and what nothing sets off)
        heard = ends(keep)
        if len(keep) == len(rows):
            return keep
        rows = keep


# Spawn entities. Counter-Strike 1.6: info_player_deathmatch = Terrorist, info_player_start = Counter-Terrorist. Other games / mods
# use other names; those are collected too, so a map that is not a CS map still gets somewhere to spawn.
SPAWN_T = ('info_player_deathmatch', 'info_player_terrorist', 'info_player_team1')
SPAWN_CT = ('info_player_start', 'info_player_counterterrorist', 'info_player_team2')
SPAWN_ANY = ('info_player_coop', 'info_player_teamspawn', 'info_ctfspawn', 'info_ctfspawn_team1', 'info_ctfspawn_team2', 'info_spawn', 'info_player_spawn')


def spawn_rows(bsp, ox, oy):
    """(rows (team, x, y, z, yaw), cs_style). Team 0 = T, 1 = CT. A map with a proper set of both CS spawn kinds keeps them as they are.
    Anything else (a Half-Life deathmatch map with many deathmatch spawns and one start, a mod with its own entity names...) has all
    its spawns shared out between the two teams, so nobody is stuck on one spot. No spawn entity at all: no rows (the game then finds
    floor to stand on by itself)."""
    t, ct, other = [], [], []
    for e in bsp.entities:
        cls = e.get('classname', '')
        if cls not in SPAWN_T + SPAWN_CT + SPAWN_ANY or 'origin' not in e:
            continue
        x, y, z = map(float, e['origin'].split())
        yaw = float(e.get('angles', f"0 {e.get('angle', 0)} 0").split()[1])
        row = (x + ox, oy - y, z - 36, -math.radians(yaw))
        (t if cls in SPAWN_T else ct if cls in SPAWN_CT else other).append(row)
    cs_style = len(t) >= 2 and len(ct) >= 2
    if cs_style:
        return [(0,) + r for r in t] + [(1,) + r for r in ct], True
    pool = t + ct + other
    return [(i % 2,) + r for i, r in enumerate(pool)], False


def floor_cells(bsp, cell=32):
    """The floor seen from above as pseudo nav areas (bsp space lo / hi), for the radar of a map without a nav mesh: the highest upward
    facing surface in every cell of a grid, runs of cells at the same height merged into one rectangle."""
    top = {}
    skip = ('sky', 'clip', 'null', 'trigger', 'aaatrigger', 'origin', 'hint', 'skip', 'bevel', 'black_hidden')
    # texture names, to leave out sky / clip / trigger brushes
    d = bsp.raw(2)
    n = struct.unpack_from('<i', d)[0]
    tex = []
    for i in range(n):
        o = struct.unpack_from('<i', d, 4 + 4 * i)[0]
        tex.append(d[o:o + 16].split(b'\0')[0].decode('latin1').lower() if o >= 0 else '')
    x0, y0, _, x1, y1, _ = bsp.models[0][:6]
    m0 = bsp.models[0]
    for f in bsp.faces[m0[14]:m0[14] + m0[15]]:
        nx, ny, nz, _ = bsp.planes[f[0]]
        if f[1]:
            nz = -nz
        if nz < 0.7:
            continue
        name = tex[bsp.texinfo[f[4]][8]]
        if name.startswith(skip) or name.startswith('{'):
            continue
        p = bsp.face_points(f)
        if len(p) < 3:
            continue
        zq = float(p[:, 2].mean())
        cxy = p[:, :2].mean(0)
        if any(point_contents(bsp, cxy[0], cxy[1], zq + dz) != -1 for dz in (20, 56)):      # no headroom: the underside of something, a crate top inside a wall...
            continue
        gx0, gx1 = int((p[:, 0].min() - x0) // cell), int((p[:, 0].max() - x0) // cell)
        gy0, gy1 = int((p[:, 1].min() - y0) // cell), int((p[:, 1].max() - y0) // cell)
        gx, gy = np.meshgrid(np.arange(gx0, gx1 + 1), np.arange(gy0, gy1 + 1))
        cx, cy = x0 + (gx + 0.5) * cell, y0 + (gy + 0.5) * cell
        inside = np.ones(cx.shape, bool)
        sign = 0
        for i in range(len(p)):                               # convex polygon: the cell centre is on the same side of every edge
            a, b = p[i], p[(i + 1) % len(p)]
            cr = (b[0] - a[0]) * (cy - a[1]) - (b[1] - a[1]) * (cx - a[0])
            if sign == 0:
                area2 = sum(p[k][0] * p[(k + 1) % len(p)][1] - p[(k + 1) % len(p)][0] * p[k][1] for k in range(len(p)))
                sign = 1 if area2 > 0 else -1
            inside &= cr * sign >= -1e-6
        if not inside.any():                                  # a face thinner than a cell still marks the cell it sits in
            inside[len(inside) // 2, len(inside[0]) // 2] = True
        for ix, iy in zip(gx[inside], gy[inside]):
            k = (int(ix), int(iy))
            if k not in top or zq > top[k]:
                top[k] = zq
    out = []
    for gy in sorted({k[1] for k in top}):
        run = None
        for gx in sorted(k[0] for k in top if k[1] == gy):
            z = round(top[(gx, gy)] / 16) * 16
            if run and run[1] == gx - 1 and run[2] == z:
                run[1] = gx
            else:
                if run:
                    out.append((run, gy))
                run = [gx, gx, z]
        if run:
            out.append((run, gy))
    return [dict(lo=(x0 + r[0] * cell, y0 + gy * cell, r[2]), hi=(x0 + (r[1] + 1) * cell, y0 + (gy + 1) * cell, r[2]),
                 nez=r[2], swz=r[2], place='', attr=0, links=[], id=0) for r, gy in out]


USES = ('auto', 'bomb', 'hostage', 'vip', 'escape', 'elim', 'sandbox')   # what a map is used for ("gamemode:<id>" picks a gamemode of an addon)


def parse_use(use):
    """'auto', a Counter-Strike objective, 'sandbox' or 'gamemode:<id>'  ->  the normalised text. Raises ConvertError for anything else."""
    use = (use or 'auto').strip().lower()
    if use in USES:
        return use
    if use.startswith('gamemode:') and re.fullmatch(r'[a-z0-9_-]+', use[9:]):
        return use
    _fail(f'"{use}" is not something a map can be used as. Pick one of: {", ".join(USES)}, or gamemode:<id> for a gamemode an addon brings.')


def world_sections(text, names):
    """The lines of some small sections of an existing world.txt: {'gamemode': [...], 'weapons': [...]} (only those present)."""
    found, cur = {}, None
    for ln in text.splitlines():
        if ln.startswith('@'):
            cur = ln[1:].strip()
            if cur in names:
                found[cur] = []
            else:
                cur = None
        elif cur and ln.strip():
            found[cur].append(ln.strip())
    return found


def objective_rows(bsp, ox, oy):
    """The sections of assassination and escape maps: VIP safety zones and escape zones as boxes, and the VIP's own spawn point."""
    rows = {'vipzone': [], 'vipstart': [], 'escapezone': []}
    for e in bsp.entities:
        cls, m = e.get('classname'), e.get('model', '')
        if cls in ('func_vip_safetyzone', 'func_escapezone') and m.startswith('*'):
            x0, y0, z0, x1, y1, z1 = bsp.models[int(m[1:])][:6]
            rows['vipzone' if cls == 'func_vip_safetyzone' else 'escapezone'].append((x0 + ox, oy - y1, z0, x1 + ox, oy - y0, z1))
        elif cls == 'info_vip_start' and 'origin' in e:
            x, y, z = map(float, e['origin'].split())
            yaw = float(e.get('angles', f"0 {e.get('angle', 0)} 0").split()[1])
            rows['vipstart'].append((x + ox, oy - y, z - 36, -math.radians(yaw)))
    return rows


# bomb site A of the stock maps whose files do not say it (or say it wrong): x y in the .bsp, from the signs and place names of Counter-Strike: Source
# (de_vertigo is not in it: the later games)
SITE_A = {'de_aztec': (-2048, 1056), 'de_dust': (1952, 608), 'de_inferno': (288, 2784), 'de_vertigo': (-312, 208)}


def site_rows(bsp, areas, ox, oy, name, old=()):
    """@sites: (letter, box). The order of the brushes says nothing about which one is A, so it is taken from, in turn: the nav places inside the site,
    SITE_A, a "{siteA" / "{siteB" sign on the walls around it, the name of what it blows up (bomb_a, target01, bp2), the old rows (hand edits),
    and only then the order."""
    signs = [(e['texture'][-1].upper(), *map(float, e['origin'].split()[:2])) for e in bsp.entities
             if e.get('classname') == 'infodecal' and e.get('texture', '').lower() in ('{sitea', '{siteb') and 'origin' in e]
    named = []
    for e in bsp.entities:
        m = e.get('model', '')
        if e.get('classname') != 'func_bomb_target' or not m.startswith('*'):
            continue
        x0, y0, z0, x1, y1, z1 = bsp.models[int(m[1:])][:6]
        cx, cy, letter = (x0 + x1) / 2, (y0 + y1) / 2, None
        b = [x0 + ox, oy - y1, z0, x1 + ox, oy - y0, z1]
        for a in areas:
            if a['place'].startswith('Bombsite') and x0 <= (a['lo'][0] + a['hi'][0]) / 2 <= x1 and y0 <= (a['lo'][1] + a['hi'][1]) / 2 <= y1:
                letter = a['place'][-1]
                break
        if not letter and name in SITE_A:
            letter = 'A' if math.dist(SITE_A[name], (cx, cy)) < 300 else 'B'
        if not letter and signs:
            d, sign = min((math.dist((cx, cy), at), c) for c, *at in signs)
            letter = sign if d < 512 else None
        if not letter:
            t = re.search(r'(?:^|_|target|site|crates|bomb|bp)0?([ab12])(?:_|$)', e.get('target', '').lower())
            letter = t and {'1': 'A', '2': 'B'}.get(t[1], t[1].upper())
        named.append((letter, b))
    if not any(letter for letter, _ in named):
        boxes = [(q[0], *map(float, q[1:7])) for q in old]
        named = [(next((q[0] for q in boxes if q[1] <= (b[0] + b[3]) / 2 <= q[4] and q[2] <= (b[1] + b[4]) / 2 <= q[5]), None), b) for _, b in named]
    if len(named) > 1 and not any(letter for letter, _ in named):
        LOG('which bomb site is A is a guess (nothing in the map says it): when it is wrong, swap the two letters under @sites in world.txt, that is kept')
    # one box per letter: duplicates and extra boxes are merged into the nearest site (a map may have more than two target brushes)
    rows, pending = {}, []
    for letter, b in named:
        if letter and letter not in rows:
            rows[letter] = b
        else:
            pending.append(b)
    for b in pending:
        free = [c for c in 'AB' if c not in rows]
        if free:
            rows[free[0]] = b
            continue
        best = min(rows.values(), key=lambda q: (q[0] + q[3] - b[0] - b[3]) ** 2 + (q[1] + q[4] - b[1] - b[4]) ** 2)
        for i in range(3):
            best[i] = min(best[i], b[i])
            best[i + 3] = max(best[i + 3], b[i + 3])
    return sorted((k, *v) for k, v in rows.items())


def write_world(bsp, areas, ox, oy, path, radar_scale, use=None):
    """Writes world.txt. use: what the map is for (see USES). Returns the bomb sites, the mode, and the gamemode id ('' = Counter-Strike)."""
    use = parse_use(use)
    old = world_sections(Path(path).read_text(), ('gamemode', 'weapons', 'sites')) if Path(path).exists() else {}     # (hand edits are kept)
    out = []

    def section(name, rows):
        out.append('@' + name)
        out.extend(' '.join(num(v) for v in r) for r in rows)

    # planes, moved into port space: n' = (nx, -ny, nz), d' = d + nx*ox - ny*oy
    section('planes', [(nx, -ny, nz, d + nx * ox + (-ny) * oy) for nx, ny, nz, d in bsp.planes])
    section('clip', [(p, a, b) for p, a, b in bsp.clip])
    contents = lambda c: c if c >= 0 else bsp.leafs[-1 - c]          # hull 0 from the drawing tree (Mod_MakeHull0)
    section('nodes', [(p, a if a >= 0 else contents(a), b if b >= 0 else contents(b)) for p, a, b in bsp.nodes])

    def box(m):
        x0, y0, z0, x1, y1, z1 = bsp.models[m][:6]
        return (x0 + ox, oy - y1, z0, x1 + ox, oy - y0, z1)

    sites, rescue = [], []
    for e in bsp.entities:
        m, cls = e.get('model', ''), e.get('classname', '')
        if not m.startswith('*'):
            continue
        i = int(m[1:])
        if cls == 'func_bomb_target':
            sites.append(box(i))
        if cls == 'func_hostage_rescue':
            rescue.append(box(i))
    solid = solid_rows(bsp, ox, oy)[0]
    section('models', solid)
    section('water', water_rows(bsp, ox, oy))

    spawns, cs_spawns = spawn_rows(bsp, ox, oy)
    section('spawns', spawns)

    hostages = []
    for e in bsp.entities:
        cls = e.get('classname')
        if cls == 'hostage_entity':
            x, y, z = map(float, e['origin'].split())
            yaw = float(e.get('angles', f"0 {e.get('angle', 0)} 0").split()[1])
            hostages.append((x + ox, oy - y, z - 36, -math.radians(yaw)))
        elif cls == 'info_hostage_rescue':                           # point entity: a 128 unit box around it
            x, y, z = map(float, e['origin'].split())
            rescue.append((x + ox - 64, oy - y - 64, z - 40, x + ox + 64, oy - y + 64, z + 88))
    section('hostages', hostages)
    section('rescue', rescue)
    buyrows = buy_zone_rows(bsp, ox, oy)
    section('buyzones', buyrows)
    objective = objective_rows(bsp, ox, oy)
    for name, zone in objective.items():
        if zone:
            section(name, zone)
    vip, escape = objective['vipstart'], objective['escapezone']

    section('sites', site_rows(bsp, areas, ox, oy, Path(path).parent.name, [r.split() for r in old.get('sites', ())]))

    # nav areas: x0 y0 x1 y1 (port), heights at the corners (x0y0, x1y0, x0y1, x1y1), attributes, links
    index = {a['id']: i + 1 for i, a in enumerate(areas)}
    nav = []
    for a in areas:
        (x0, y0, z0), (x1, y1, z1) = a['lo'], a['hi']
        # lo is the north-west corner (min x, min y in bsp space); port y is flipped
        h_lo_lo, h_hi_lo, h_lo_hi, h_hi_hi = z0, a['nez'], a['swz'], z1          # bsp (x0,y0) (x1,y0) (x0,y1) (x1,y1)
        nav.append((x0 + ox, oy - y1, x1 + ox, oy - y0, h_lo_hi, h_hi_hi, h_lo_lo, h_hi_lo, a['attr'],
                    *[index[l] for l in a['links'] if l in index]))
    section('nav', nav)
    if any(a['place'] for a in areas):                             # the stock CS 1.6 navs have no place names, Condition Zero's do (the bots name them aloud)
        section('navplace', [(a['place'] or '-',) for a in areas])
    if not areas:                                                  # only for the radar picture (make_radars.py); the game does not read it
        section('radar', [(a['lo'][0] + ox, oy - a['hi'][1], a['hi'][0] + ox, oy - a['lo'][1], a['lo'][2], a['lo'][2], a['lo'][2], a['lo'][2]) for a in radar_areas(bsp, areas)])
    section('ladders', ladder_rows(bsp, areas, ox, oy))
    drows = door_rows(bsp, ox, oy)
    section('doors', drows)
    section('breakables', breakable_rows(bsp, ox, oy))
    for name, rows in zip(('movers', 'paths'), mover_rows(bsp, ox, oy)):
        if rows:
            section(name, rows)
    section('usables', use_rows(bsp, ox, oy, {e['targetname'] for _, e in door_entities(bsp) if e.get('targetname')}))
    section('ambients', ambient_rows(bsp, ox, oy))
    section('sprites', sprite_rows(bsp, ox, oy))
    if clear_rows(bsp, ox, oy):
        section('clear', clear_rows(bsp, ox, oy))
    section('rooms', room_rows(bsp, ox, oy))
    section('logic', logic_rows(bsp, ox, oy))
    w = bsp.models[0][3] + ox
    h = oy - bsp.models[0][1]
    section('meta', [(float(w), float(h), radar_scale)])
    # what the entities say: a map with none of Counter-Strike's objectives and no proper set of CS spawns is not a CS map: sandbox
    detected = 'bomb' if sites else 'hostage' if (hostages or rescue) else 'vip' if vip else 'escape' if escape else 'elim' if (cs_spawns or buyrows) else 'sandbox'
    mode, gamemode = detected, ''
    if use == 'auto':
        gamemode = (old.get('gamemode') or [''])[0] or ('sandbox' if detected == 'sandbox' else '')
    elif use.startswith('gamemode:'):
        gamemode = use[9:]
    elif use == 'sandbox':
        mode, gamemode = 'sandbox', 'sandbox'
    else:                                                       # a Counter-Strike objective the map has to be able to play
        need = {'bomb': (sites, 'bomb sites (func_bomb_target)'), 'hostage': (hostages, 'hostages (hostage_entity)'),
                'vip': (vip, 'a VIP start (info_vip_start)'), 'escape': (escape, 'an escape zone (func_escapezone)')}
        if use in need and not need[use][0]:
            _fail(f'This map has no {need[use][1]}, so it cannot be used as "{use}". It is {detected} as it stands: pick that, "elim" or "sandbox".')
        mode = use
    if gamemode:
        out += ['@gamemode', gamemode]
    out += ['@uses', ' '.join(m for m, ok in (('bomb', sites), ('hostage', hostages), ('vip', vip), ('escape', escape), ('elim', True), ('sandbox', True)) if ok)]   # (for Studio's "use as")
    if old.get('weapons'):
        out += ['@weapons', *old['weapons']]
    out.append('@mode')
    out.append(mode)
    path.write_text('\n'.join(out) + '\n')
    return rows, mode, gamemode


_radar_cache = {}


def radar_areas(bsp, areas):
    """The rectangles the radar is drawn from: the nav mesh, or (no nav) the floor seen from above."""
    if areas:
        return areas
    if id(bsp) not in _radar_cache:
        _radar_cache[id(bsp)] = floor_cells(bsp)
    return _radar_cache[id(bsp)]


def draw_radar(areas, ox, oy, scale, size, path, factor=1):   # factor 4 = the big copy the circular minimap zooms into
    ss = 3 if factor == 1 else 2
    scale, size = scale * factor, (size[0] * factor, size[1] * factor)
    img = Image.new('RGBA', (size[0] * ss, size[1] * ss), (6, 30, 6, 160))
    dr = ImageDraw.Draw(img)
    zs = sorted(a['lo'][2] for a in areas) or [0]
    lo, hi = zs[0], zs[-1]
    if areas and not areas[0]['id']:                         # no nav: floor cells, whose extremes are roofs and pits; ignore the outliers
        lo, hi = zs[len(zs) // 20], zs[-1 - len(zs) // 20]
    for a in sorted(areas, key=lambda a: a['lo'][2]):
        k = max(0.0, min(1.0, (a['lo'][2] - lo) / max(hi - lo, 1)))
        col = (int(30 + 60 * k), int(90 + 120 * k), int(30 + 60 * k), 225)
        dr.rectangle([(a['lo'][0] + ox) * scale * ss, (oy - a['hi'][1]) * scale * ss,
                      (a['hi'][0] + ox) * scale * ss, (oy - a['lo'][1]) * scale * ss], fill=col)
    img.resize(size, Image.LANCZOS).save(path)


GOLDSRC_VERSION = 12      # written into every chart as "GoldSrcVersion". Hosts and players whose charts differ are offered a verify/repair of the mod,
                         # which is how an update gets forced. Bump it with dev-tools/bump_chart_version.py (it keeps this number in step).


CHART_SECTION = {'sectionNotes': [], 'sectionBeats': 4, 'typeOfSection': 0, 'mustHitSection': True, 'gfSection': False, 'bpm': 120,
                 'changeBPM': False, 'altAnim': False}


def make_chart(name):                                          # an empty chart: the "song" is only a way to start the map
    return {'song': {'song': name, 'notes': [dict(CHART_SECTION) for _ in range(120)], 'events': [], 'bpm': 120, 'needsVoices': False,
                     'speed': 1, 'offset': 0, 'player1': 'bf', 'player2': 'bf', 'gfVersion': 'gf', 'stage': 'bl', 'arrowSkin': '',
                     'splashSkin': '', 'validScore': False, 'GoldSrcVersion': GOLDSRC_VERSION}}


BLANK_STAGE = {'directory': '', 'defaultZoom': 1, 'isPixelStage': False, 'boyfriend': [770, 100], 'girlfriend': [400, 130], 'opponent': [100, 100],
               'hide_girlfriend': True, 'camera_boyfriend': [0, 0], 'camera_opponent': [0, 0], 'camera_girlfriend': [0, 0], 'camera_speed': 1}
LOADER_HEADER = '-- DO NOT DELETE. This loads the actual game of Counter-Strike.\n\n'


def is_game_mod(path):
    """The Counter-Strike mod itself (it has the game script) as opposed to an addon, a mod that only brings content."""
    return (Path(path) / 'scripts' / 'counter-strike.lua').exists()


def list_weeks(mod):
    """The week files of a mod folder (these are what put songs in Freeplay)."""
    return sorted((Path(mod) / 'weeks').glob('*.json'))


class NeedsChoice(ConvertError):
    """More than one week file: the caller has to say which one the map goes in (options: the file names)."""
    def __init__(self, options):
        super().__init__('This mod has several week files (' + ', '.join(options) + '). Say which one the map goes in.')
        self.options = options


def add_song(name, title=None, week=None):
    """Everything a map needs besides its own files: the empty chart (a "song" is only the way a map gets started), the freeplay entry
    and, in an addon, the loader that starts the Counter-Strike mod's game script."""
    d = OUT / 'data' / name
    d.mkdir(parents=True, exist_ok=True)
    (d / f'{name}.json').write_text(json.dumps(make_chart(name)))
    game = is_game_mod(OUT)
    weeks = list_weeks(OUT)
    if week:
        week = OUT / 'weeks' / (Path(week).name if str(week).endswith('.json') else f'{week}.json')
        if not week.exists():
            _fail(f'There is no week file {week.name} in {OUT.name}/weeks.')
    elif len(weeks) > 1:
        raise NeedsChoice([w.name for w in weeks])
    elif weeks:
        week = weeks[0]
    if not game:                                               # an addon starts the game from its song's script
        (d / 'script.lua').unlink(missing_ok=True)             # (what older converters called the loader)
        (d / 'load-cs.lua').write_text(LOADER_HEADER + (HERE / 'map_pack_loader.lua').read_text())
        (OUT / 'stages').mkdir(exist_ok=True)                  # the chart's blank stage; an addon has to bring its own
        if not (OUT / 'stages' / 'bl.json').exists():
            (OUT / 'stages' / 'bl.json').write_text(json.dumps(BLANK_STAGE, indent=1))
        pack = OUT / 'pack.json'
        if not pack.exists():
            pack.write_text(json.dumps({'name': title or OUT.name, 'description': 'Counter-Strike addon. Needs the Counter-Strike mod.',
                                        'restart': False, 'runsGlobally': True, 'color': [255, 120, 40]}, indent=1))
        icon = OUT / 'images' / 'icons' / 'icon-hlmod-pixel.png'
        if not icon.exists() and (HERE / 'icon-hlmod.png').exists():
            icon.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(HERE / 'icon-hlmod.png', icon)
    if week is None:                                           # a new addon: its first week file
        (OUT / 'weeks').mkdir(exist_ok=True)
        week = OUT / 'weeks' / ((re.sub(r'[^a-z0-9_-]', '', OUT.name.lower()) or 'maps') + '.json')
        w = {'storyName': title or OUT.name, 'hideFreeplay': False, 'weekBackground': 'black', 'startUnlocked': True,
             'weekCharacters': ['', '', ''], 'hideStoryMode': True, 'weekName': re.sub(r'[^a-z0-9_-]', '', OUT.name.lower()) or 'maps',
             'difficulties': 'Normal', 'songs': []}
    else:
        w = json.loads(week.read_text())
    if name not in [s[0] for s in w['songs']]:
        w['songs'].append([name, 'cstrike-pixel' if game else 'hlmod-pixel', [200, 170, 110]])
    week.write_text(json.dumps(w, indent=1))
    return week


def save_png(arr, path):
    Image.fromarray(arr).save(path)
    if shutil.which('pngquant'):
        subprocess.run(['pngquant', '--force', '--skip-if-larger', '--ext', '.png', '256', str(path)])


def bsp_wads(path):
    """The WAD files a map asks for (from the worldspawn's "wad" key), lower case, without folders."""
    m = re.search(r'"wad"\s+"([^"]*)"', Bsp(path).raw(0).decode('latin1'))
    return wad_names(m.group(1) if m else '')


def wad_names(value):
    return [re.split(r'[\\/]', w)[-1].lower() for w in value.split(';') if w.strip()]


def inspect_bsp(path):
    """A quick look at a map before converting it: what the entities say it is."""
    bsp = Bsp(path)
    classes = [e.get('classname', '') for e in bsp.entities]
    spawns, cs = spawn_rows(bsp, 0, 0)
    sites = sum(1 for c in classes if c == 'func_bomb_target' or c == 'info_bomb_target')
    hostages = sum(1 for c in classes if c == 'hostage_entity')
    rescue = sum(1 for c in classes if c in ('func_hostage_rescue', 'info_hostage_rescue'))
    vip, escape = 'info_vip_start' in classes, 'func_escapezone' in classes
    detected = 'bomb' if sites else 'hostage' if (hostages or rescue) else 'vip' if vip else 'escape' if escape else 'elim' if (cs or buy_zone_rows(bsp, 0, 0)) else 'sandbox'
    kind = {'bomb': 'bomb defusal', 'hostage': 'hostage rescue', 'vip': 'VIP assassination', 'escape': 'escape', 'elim': 'elimination', 'sandbox': 'sandbox (not a CS map)'}[detected]
    can = ['auto', *(m for m, ok in (('bomb', sites), ('hostage', hostages), ('vip', vip), ('escape', escape)) if ok), 'elim', 'sandbox']     # what this map can be used as
    return dict(wads=bsp_wads(path), spawns=len(spawns), cs_spawns=cs, bomb_sites=sites, hostages=hostages, mode=kind, detected=detected, uses=can,
                doors=sum(1 for c in classes if c in DOOR_ENTS), breakables=classes.count('func_breakable'), name=Path(path).stem)


def clean_name(text):
    return re.sub(r'[^a-z0-9_]', '_', str(text).lower()).strip('_') or 'map'


def convert(bsp_path, name=None, wads=(), nav=None, out=None, title=None, pages=3, world_only=False, graphics_only=False,
            week=None, game_root=None, log=None, use=None, materials=None, materials_only=False):
    """Convert one map into the mod folder `out` (default: this repo's Counter-Strike mod). The same thing the command line does.
    nav: a .nav path, or None to look next to the .bsp (no file: the map works without bots). Raises ConvertError for anything the person
    can fix. Returns a dict: name, mode, sites, nav_areas, missing_textures, wads_missing."""
    global OUT, LOG, ROOT
    old = OUT, LOG, ROOT
    OUT = Path(out).resolve() if out else ROOT
    if game_root:
        ROOT = Path(game_root).resolve()
    if log:
        LOG = log
    try:
        return _convert(Path(bsp_path), clean_name(name or Path(bsp_path).stem), list(wads), nav, title, pages, world_only, graphics_only, week, use, materials, materials_only)
    finally:
        OUT, LOG, ROOT = old


def _convert(bsp_path, name, wads, nav, title, pages, world_only, graphics_only, week, use=None, materials=None, materials_only=False):
    use = parse_use(use)                                       # (before the slow part)
    if use != 'auto' and not use.startswith('gamemode:'):
        info = inspect_bsp(bsp_path) if bsp_path.exists() else None
        if info and use not in info['uses']:
            _fail(f'{bsp_path.name} cannot be used as "{use}": it has none of that objective\'s entities. It is {info["detected"]} as it stands; '
                  f'pick one of: {", ".join(info["uses"])}.')
    if not bsp_path.exists():
        _fail(f'{bsp_path} does not exist.')
    if OUT != ROOT and (ROOT / 'maps' / name / 'world.txt').exists():
        _fail(f'The Counter-Strike mod already has a map called "{name}", and it would always win over yours. Pick another name.')
    nav = Path(nav) if nav else bsp_path.with_suffix('.nav')
    explicit_nav = nav != bsp_path.with_suffix('.nav')
    if explicit_nav and not nav.exists():
        _fail(f'No nav mesh at {nav}.')

    bsp = Bsp(bsp_path)
    if materials_only:
        write_materials(bsp, bsp_path, OUT / 'maps' / name / 'materials.txt', 64 - bsp.models[0][0], bsp.models[0][4] + 64, materials)
        return dict(name=name, out=OUT)
    textures, missing = load_textures(bsp, wads)
    areas = read_nav(nav) if nav.exists() else []
    if not areas:
        LOG(f'no nav mesh at {nav.name}: the map works without bots (add one with --nav to give it bot navigation)')
    x0, y0, _, x1, y1, _ = bsp.models[0][:6]
    ox, oy = 64 - x0, y1 + 64                                  # every port coordinate is positive
    result = dict(name=name, nav_areas=len(areas), missing_textures=sorted(missing), wads_missing=[], mode=None, sites=[], out=OUT)
    if world_only:
        w, h = x1 + ox, oy - y0
        sites, mode, gamemode = write_world(bsp, areas, ox, oy, OUT / 'maps' / name / 'world.txt', 230 / max(w, h), use)
        LOG(f'{name}: world.txt rewritten ({mode}{", gamemode " + gamemode if gamemode else ""})')
        result.update(mode=mode, gamemode=gamemode, sites=[s[0] for s in sites])
        return result
    if not graphics_only and not week and len(list_weeks(OUT)) > 1:     # (before the slow part)
        raise NeedsChoice([w.name for w in list_weeks(OUT)])
    (OUT / 'maps' / name).mkdir(parents=True, exist_ok=True)
    img = OUT / 'images' / 'maps' / name
    img.mkdir(parents=True, exist_ok=True)

    LOG('geometry and lightmaps')
    atlases, lmpage, buffers, sky = build_mesh(bsp, textures, ox, oy, pages)
    for old in img.glob('atlas*.png'):                         # pages of an earlier conversion
        old.unlink()
    for i, atlas in enumerate(atlases):
        save_png(atlas, img / f'atlas{i}.png')
    (img / 'lightmap.png').unlink(missing_ok=True)
    if lmpage is not None:
        Image.fromarray(lmpage).save(img / 'lightmap.png', optimize=True)
    meshes = []
    for (kind, page, door, alpha, move), chunks in buffers:
        meshes += [dict(tex=page, door=door, kind=kind, alpha=alpha, move=move, v=v, i=idx) for v, idx in chunks]
    meshes += [dict(tex=-1, door=0, kind=0, alpha=0, v=v, i=idx) for v, idx in sky if idx]
    skyc = SKY_COLOR[0] << 16 | SKY_COLOR[1] << 8 | SKY_COLOR[2]
    # plain text: the game's scripting can't read JSON. Header: sky colour, texture pages, meshes, lightmap pages (1 = format 2)
    out = [f'{skyc} {len(atlases)} {len(meshes)} {1 if lmpage is not None else 0}']
    # kind 0: plain, 1: lit (texture x overbright, then the lightmap layer), 2: translucent water, 3: glass, 4: light rays (alpha 0-255 in the 6th number)
    # a texture that moves (moving_texture): columns, frames, frames of the other series, rate, width and height of a frame on the page, the button's corner
    # water (frames -1): the last two are the reach of its waves on the page; then the place and size of the cell there, and the quarter turn of
    # the wave at its left, right, top and bottom side
    for m in meshes:
        out += [' '.join(map(num, (m['tex'], len(m['v']) // 7, len(m['i']), m['door'], m['kind'], m['alpha'], *m.get('move', ())))), ' '.join(num(x) for x in m['v']), ' '.join(map(str, m['i']))]
    (OUT / 'maps' / name / 'mesh.txt').write_text('\n'.join(out) + '\n')
    write_materials(bsp, bsp_path, OUT / 'maps' / name / 'materials.txt', ox, oy, materials)
    try:                                                       # the sky box (worldspawn's skyname -> gfx/env/<sky>{rt,bk,lf,ft,up,dn}.tga); optional
        import bake_skies
        bake_skies.bake_sky(bsp, name, OUT, game_dir=bsp_path.resolve().parent.parent, log=LOG)
    except Exception as e:
        LOG(f'sky skipped: {e}')

    baked = ROOT / 'models/fx/map_sprites.txt'
    baked = {ln.split()[0] for ln in baked.read_text().split('\n') if len(ln.split()) == 6} if baked.exists() else set()
    if new := sorted({r[3] for r in sprite_rows(bsp, ox, oy)} - baked):
        LOG(f'sprites without a picture yet: {", ".join(new)}. Run bake_sprites.py again (Studio: "Bake effect sprites and HUD pictures"){f" with {OUT} as its last argument" if OUT.parent != ROOT.parent else ""}')

    if graphics_only:
        LOG(f'{name}: textures, lightmap and mesh.txt rewritten; {patch_breakables(bsp, ox, oy, OUT / "maps" / name / "world.txt")}; '
            f'{patch_section("water", water_rows(bsp, ox, oy), OUT / "maps" / name / "world.txt")}, '
            f'{patch_section("sprites", sprite_rows(bsp, ox, oy), OUT / "maps" / name / "world.txt")}, '
            f'{patch_section("clear", clear_rows(bsp, ox, oy), OUT / "maps" / name / "world.txt")}; radar and song left alone')
        return result
    LOG('collision, spawns, bomb sites, bot navigation')
    w, h = x1 + ox, oy - y0
    scale = 230 / max(w, h)
    sites, mode, gamemode = write_world(bsp, areas, ox, oy, OUT / 'maps' / name / 'world.txt', scale, use)
    ra = radar_areas(bsp, areas)
    draw_radar(ra, ox, oy, scale, (math.ceil(w * scale), math.ceil(h * scale)), img / 'radar.png')
    draw_radar(ra, ox, oy, scale, (math.ceil(w * scale), math.ceil(h * scale)), img / 'radar_hi.png', 4)
    wk = add_song(name, title, week)
    LOG(f'done: "{name}" added to {OUT.name} ({wk.name}). Mode: {mode}{", gamemode " + gamemode if gamemode else ""}. Bomb sites: {", ".join(s[0] for s in sites) or "none"}; {len(areas) or "no"} nav areas{"" if areas else " (bots off)"}.')
    result.update(mode=mode, gamemode=gamemode, sites=[s[0] for s in sites], week=wk.name)
    have = {Path(w).name.lower() for w in wads}
    result['wads_missing'] = [w for w in bsp_wads(bsp_path) if w not in have] if missing else []
    if result['wads_missing']:
        LOG('WADS_MISSING: ' + ','.join(result['wads_missing']))
    if missing:
        LOG('Textures not found (flat colour used): ' + ', '.join(sorted(missing)))
        LOG('Pass the WAD that has them (usually valve/halflife.wad).')
    return result


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('bsp')
    ap.add_argument('--wad', action='append', default=[], help='texture WAD (repeat for several)')
    ap.add_argument('--nav', help='nav mesh (default: next to the bsp)')
    ap.add_argument('--name', help='map name (default: the bsp file name)')
    ap.add_argument('--world-only', action='store_true', help='only rewrite maps/<name>/world.txt (collision, nav, ladders...), not the textures')
    ap.add_argument('--graphics-only', action='store_true', help='rewrite only the textures, lightmap and mesh.txt, and add the @breakables section to world.txt (keeps a hand-edited world.txt)')
    ap.add_argument('--materials', help='the game\'s sound/materials.txt (default: the one of the game folder the bsp is in)')
    ap.add_argument('--materials-only', action='store_true', help='only write maps/<name>/materials.txt (footstep and impact materials) of a map that is already converted')
    ap.add_argument('--pages', type=int, default=3, help='maximum texture pages (default 3)')
    ap.add_argument('--pack', help='write into this mod folder (an addon) instead of the Counter-Strike mod')
    ap.add_argument('--title', help='a new addon\'s display name (default: the folder name)')
    ap.add_argument('--week', help='which week file of the mod the map goes in (when it has several)')
    ap.add_argument('--use', default='auto', help='what the map is used for: ' + ', '.join(USES) + ', or gamemode:<id> (default: auto, from what the map contains)')
    args = ap.parse_args()
    try:
        convert(args.bsp, args.name, args.wad, args.nav, args.pack, args.title, args.pages, args.world_only, args.graphics_only, args.week, use=args.use,
                materials=args.materials, materials_only=args.materials_only)
    except ConvertError as e:
        sys.exit(str(e))


if __name__ == '__main__':
    main()
