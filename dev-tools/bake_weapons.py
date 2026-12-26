#!/usr/bin/env python3
"""Bake the 3D weapons: what every other player holds (third person) and what you hold (first person).

    python dev-tools/bake_weapons.py            (needs cstrike/models/*.mdl like the other bakers; see bake_assets.MODELS)
    python dev-tools/bake_weapons.py --strip    (also cuts the guns that are baked into models/players3d/{t,ct}.txt)

Third person.  The player meshes used to carry one gun per pose class (USP, AK-47, M3, AWP, knife, HE grenade) welded into the torso
geometry, so an M4A1 or an MP5 showed an AK-47.  Now the guns are separate meshes:
  models/weapons3d/p_weapons.txt       every p_*.mdl in "hand space" (the Bip01 R Hand bone of the player model is the origin)
  models/weapons3d/hands_{t,ct}.txt    where the right hand is, for each torso pose and pitch sample
  images/cstrike/generated/models/p_weapons.png   one atlas for all the weapon textures
  models/players3d/ct_shield.txt, hands_shield.txt, images/.../ct_shield.png   the upper bodies that carry the tactical shield (bake_shield)
The renderer parents the weapon of the soldier's current weapon id to the torso mesh with the hand matrix of the torso pose.
--strip removes the old class guns from the torso poses (their triangles are the tail of each pose's index list) and checks that the
vertices it removes are exactly where the new weapon meshes will be, so nothing is lost.  bake_meshes.py now writes gun-less torsos itself.

p_weapons.txt:   N, then per weapon:  "key nv ni" / nv * "x y z u v" (renderer axes, see below) / ni indices
                 After the weapons of the script come the USP and the M4A1 without their silencer and the shield as it lies on the ground (EXTRA).
hands_*.txt:     "poseCount pitchCount" / base poses / one line per pitch sample; every line is poseCount * 12 numbers
                 (poseCount = 32: torso poses 24..51 then 62..65, the same order as the pitch bank of the player files).
                 A matrix is  r00 r10 r20 r01 r11 r21 r02 r12 r22 tx ty tz  = column-major rotation, then translation, in renderer axes.
Renderer axes: the player files store (x, z + origin, y) of the MDL, i.e. y and z swapped.  Weapon vertices use the same swap, so
the matrix maps swapped hand space to swapped torso space:  M = S * [R | t + (0,0,origin)] * S   with S = swap(y, z).
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bake_assets as B
from goldsrc_mdl import Mdl, concat

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
OUTW = ROOT / 'models/weapons3d'
PITCH_MIN, PITCH_MAX, PITCH_SAMPLES = -15.0, 15.0, 25
WEAPONS = B.WEAPONS                 # the order of the weapons table in the script: usp ak47 m3 awp glock18 deagle mp5 m4a1 knife hegrenade flashbang smokegrenade
TORSO_GUN_NAMES = B.TORSO_GUNS + ['knife', 'hegrenade']
DEBUG = '--debug' in sys.argv
SWAP = np.array([[1, 0, 0], [0, 0, 1], [0, 1, 0]], float)


def inv_affine(a):
    r = np.eye(4); r[:3, :4] = a
    return np.linalg.inv(r)[:3, :4]


def bone_index(m, name):
    for i, b in enumerate(m.bones):
        if b[0] == name: return i
    raise KeyError(name)


def torso_specs(m, cfg):
    """(pose index, sequence, frame, crouched, gun class) for the 32 torso poses, in the order bake_assets.bake_team lays them out."""
    out, idx = [], 24
    for w, anim in enumerate(cfg['anim']):
        for kind, fracs in (('aim', (0,)), ('shoot', (0.12, 0.4)), ('reload', (0.3, 0.65))):
            sn = cfg[kind].format(anim)
            for f in fracs:
                out.append((idx, sn, f * (m.seq(sn)['frames'] - 1), False, w)); idx += 1
    for w, anim in enumerate(cfg['anim']):
        for kind, f in (('caim', 0), ('cshoot', 0.15)):
            sn = cfg[kind].format(anim)
            out.append((idx, sn, f * (m.seq(sn)['frames'] - 1), True, w)); idx += 1
    idx = 62
    for w, anim in enumerate(cfg['extra']):
        for kind, f in (('ref_aim_{}', 0), ('ref_shoot_{}', 0.35)):
            sn = kind.format(anim)
            out.append((idx, sn, f * (m.seq(sn)['frames'] - 1), False, 4 + w)); idx += 1
    return out


class Team:
    def __init__(self, key):
        self.key, self.cfg = key, B.TEAMS[key]
        self.m = Mdl(B.MODELS / f"{self.cfg['model']}.mdl")
        self.pelvis = bone_index(self.m, 'Bip01 Pelvis')
        self.rhand = bone_index(self.m, 'Bip01 R Hand')
        self.stand_ref = self.bones('stand', 0)
        self.crouch_ref = self.bones('crouch', 0)
        self.specs = torso_specs(self.m, self.cfg)

    def bones(self, which, frame):
        sn = self.cfg[which]
        return self.m.world(*B.seq_blend(self.m, self.m.seq(sn), frame, 0.0))

    def hand(self, spec, pitch):
        """The 3x4 matrix of Bip01 R Hand for a torso pose, in the player's model space (as bake_assets.torso() places it)."""
        idx, sn, frame, crouched, w = spec
        ref = self.crouch_ref if crouched else self.stand_ref
        pos, q = B.seq_blend(self.m, self.m.seq(sn), frame, pitch)
        own = self.m.world(pos, q)
        delta = ref[self.pelvis][:2, 3] - own[self.pelvis][:2, 3]
        dz = ref[self.pelvis][2, 3] - own[self.pelvis][2, 3]
        root = ref[self.pelvis][:2, 3]
        h = own[self.rhand].copy()
        h[0, 3] += delta[0] - root[0]; h[1, 3] += delta[1] - root[1]; h[2, 3] += dz
        return h, (18.0 if crouched else 36.0)

    def render_matrix(self, spec, pitch):
        h, origin = self.hand(spec, pitch)
        r = SWAP @ h[:, :3] @ SWAP
        t = SWAP @ (h[:, 3] + np.array([0, 0, origin]))
        return r, t


def fmt_matrix(r, t):
    return ' '.join([f'{v:.5f}' for v in r.T.reshape(-1)] + [f'{v:.2f}' for v in t])


# ------------------------------------------------------------------ weapon geometry in hand space
EXTRA = ['usp_off', 'm4a1_off', 'shield']
SILENCER_X = {'usp': 9.5, 'm4a1': 24.4}         # where the silencer starts along the barrel


def weapon_triangles(key):
    """[(3 vertices in hand space (model axes), 3 uvs in texels, texture)] of p_<key>.mdl."""
    if key.endswith('_off'):
        key = key[:-4]
        return [t for t in weapon_triangles(key) if t[0][:, 0].min() < SILENCER_X[key]]
    if key == 'shield':                                 # w_shield.mdl; the game lays a dropped weapon down with its x axis up
        g = Mdl(B.MODELS / 'w_shield.mdl')
        bones = g.world(*g.pose(g.seqs[0], 0))
        return [(np.stack([p[:, 2], p[:, 1], -p[:, 0]], 1), uv, tex) for p, uv, n, tex in B.player_triangles(g, bones, None, None)]
    g = Mdl(B.MODELS / f'p_{key}.mdl')
    bp = g.world(*g.pose(g.seqs[0], 0))
    hand = bone_index(g, 'Bip01 R Hand')
    inv = inv_affine(bp[hand])
    rel = [concat(inv, b) for b in bp]
    tris = []
    for p, uv, n, tex in B.player_triangles(g, rel, None, None):
        tris.append((p, uv, tex))
    return tris


def pack_textures(textures, width=1024):
    """Shelf-pack {name: rgba} into one atlas. Returns the atlas array and {name: (x, y)}."""
    order = sorted(textures, key=lambda k: -textures[k].shape[0])
    x = y = shelf = 0
    pos = {}
    for k in order:
        h, w = textures[k].shape[:2]
        if x + w > width: x, y, shelf = 0, y + shelf, 0
        pos[k] = (x, y); x += w; shelf = max(shelf, h)
    atlas = np.zeros((y + shelf, width, 4), np.uint8)
    for k, (px, py) in pos.items():
        h, w = textures[k].shape[:2]
        atlas[py:py + h, px:px + w] = textures[k]
    return atlas, pos


def bake_p_models():
    import hashlib
    per_weapon, textures = {}, {}
    for key in WEAPONS + EXTRA:
        tris = weapon_triangles(key)
        per_weapon[key] = tris
        for _, _, tex in tris:
            textures.setdefault(hashlib.sha1(tex['rgba'].tobytes()).hexdigest() + tex['name'], tex['rgba'])
    atlas, pos = pack_textures(textures)
    H, W = atlas.shape[:2]
    (ROOT / 'images/cstrike/generated/models').mkdir(parents=True, exist_ok=True)
    Image.fromarray(atlas).save(ROOT / 'images/cstrike/generated/models/p_weapons.png', optimize=True)
    lines = [str(len(WEAPONS + EXTRA))]
    stats = []
    for key in WEAPONS + EXTRA:
        verts, idx, remap = [], [], {}
        for p, uv, tex in per_weapon[key]:
            tk = hashlib.sha1(tex['rgba'].tobytes()).hexdigest() + tex['name']
            ox, oy = pos[tk]
            for k in range(3):
                x, y, z = p[k]
                u = (uv[k][0] + ox) / W
                v = (uv[k][1] + oy) / H
                sig = (round(x, 2), round(y, 2), round(z, 2), round(u, 5), round(v, 5))
                if sig not in remap:
                    remap[sig] = len(verts)
                    verts.append((x, z, y, u, v))          # swapped like the player meshes
                idx.append(remap[sig])
        lines += [f'{key} {len(verts)} {len(idx)}',
                  ' '.join(f'{a:.3f} {b:.3f} {c:.3f} {d:.5f} {e:.5f}' for a, b, c, d, e in verts),
                  ' '.join(map(str, idx))]
        stats.append((key, len(idx) // 3))
    OUTW.mkdir(parents=True, exist_ok=True)
    (OUTW / 'p_weapons.txt').write_text('\n'.join(lines) + '\n')
    print('p_weapons.txt:', ', '.join(f'{k} {n}' for k, n in stats), f'| atlas {W}x{H}')
    return per_weapon


# ------------------------------------------------------------------ hand matrices + stripping the baked guns
def bake_hands(team):
    samples = np.linspace(PITCH_MIN, PITCH_MAX, PITCH_SAMPLES)
    rows = [' '.join(fmt_matrix(*team.render_matrix(s, 0.0)) for s in team.specs)]
    for deg in samples:
        rows.append(' '.join(fmt_matrix(*team.render_matrix(s, float(deg))) for s in team.specs))
    (OUTW / f'hands_{team.key}.txt').write_text(f'{len(team.specs)} {PITCH_SAMPLES}\n' + '\n'.join(rows) + '\n')
    print(f'hands_{team.key}.txt:', len(team.specs), 'poses x', PITCH_SAMPLES + 1, 'samples')


# ------------------------------------------------------------------ the tactical shield
SHIELD_PITCH = 5        # pitch samples per pose
SHIELD_POSES = [f'{c}_{kind}_{w}' for c in ('ref', 'crouch') for w in ('shieldgun', 'shieldknife', 'shieldgren') for kind in
                (('aim', 'shoot', 'reload') if w == 'shieldgun' else ('aim', 'shoot'))]
SHIELD_POSES = SHIELD_POSES[:7] + ['ref_aim_shielded'] + SHIELD_POSES[7:] + ['crouch_aim_shielded']


def bake_shield(team):
    """Upper bodies of the counter-terrorist with the shield: SHIELD_POSES x SHIELD_PITCH poses (pitch -15..15 like the bank of the player
    files), the shield welded on. The bone it hangs on is a child of the left hand. The pistol, knife or grenade in the other hand is the
    ordinary p_ weapon, placed by the matrices in hands_shield.txt. The legs are those of ct.txt."""
    m, g = team.m, Mdl(B.MODELS / 'shield/p_shield_usp.mdl')
    lower = B.leg_bones(m)
    bp = g.world(*g.pose(g.seqs[0], 0))
    rel = concat(inv_affine(bp[bone_index(g, 'Bip01 L Hand')]), bp[bone_index(g, 'shield')])
    shield = bone_index(g, 'shield')
    lhand = bone_index(m, 'Bip01 L Hand')
    parts = []                                          # (texture, which model, vertex, s, t) per corner of the triangles
    md = m.bodyparts[0][1][0]
    for skinref, tris in md['meshes']:
        for t in tris:
            if not all(lower[md['vbone'][i]] for i in t[:, 0]):
                parts += [(m.texture_for(skinref), 0, int(c[0]), int(c[2]), int(c[3])) for c in t]
    gd = g.bodyparts[0][1][0]
    for skinref, tris in gd['meshes']:
        for t in tris:
            if all(gd['vbone'][i] == shield for i in t[:, 0]):
                parts += [(g.texture_for(skinref), 1, int(c[0]), int(c[2]), int(c[3])) for c in t]
    textures = {p[0]['name']: p[0]['rgba'] for p in parts}
    atlas, pos = pack_textures(textures, 512)
    H, W = atlas.shape[:2]
    Image.fromarray(atlas).save(ROOT / 'images/cstrike/generated/models/ct_shield.png', optimize=True)
    verts, idx = {}, []
    for tex, which, v, s, t in parts:
        ox, oy = pos[tex['name']]
        idx.append(verts.setdefault((which, v, f'{(s + ox) / W:.4f} {(t + oy) / H:.4f}'), len(verts)))
    lines, hands = [f'{len(SHIELD_POSES) * SHIELD_PITCH} {W} {H}'], []
    for name in SHIELD_POSES:
        crouched, seq = name.startswith('crouch'), m.seq(name)
        ref, origin = (team.crouch_ref, 18.0) if crouched else (team.stand_ref, 36.0)
        frame = (0.12 if name.endswith('shoot_shieldgun') else 0.35 if '_shoot_' in name else 0.4 if '_reload_' in name else 0) * (seq['frames'] - 1)
        for pitch in np.linspace(PITCH_MIN, PITCH_MAX, SHIELD_PITCH):
            bones = np.array(m.world(*B.seq_blend(m, seq, frame, float(pitch))))
            bones[:, :3, 3] -= bones[team.pelvis][:3, 3] - np.array([0, 0, ref[team.pelvis][2, 3] + origin])
            sb = concat(bones[lhand], rel)
            pts = []
            for which, v, uv in verts:
                b, p = (sb, gd['verts'][v]) if which else (bones[md['vbone'][v]], md['verts'][v])
                x, y, z = b[:, :3] @ p + b[:, 3]
                pts.append(f'{x:.2f} {z:.2f} {y:.2f} {uv}')
            lines += [f'1 {len(verts)} {len(idx)}', ' '.join(pts), ' '.join(map(str, idx)) if len(lines) == 1 else '=0']
            h = bones[team.rhand]
            hands.append(fmt_matrix(SWAP @ h[:, :3] @ SWAP, SWAP @ h[:, 3]))
    (ROOT / 'models/players3d/ct_shield.txt').write_text('\n'.join(lines) + '\n')
    (OUTW / 'hands_shield.txt').write_text(f'{len(hands)} 0\n' + ' '.join(hands) + '\n')
    print(f'ct_shield.txt: {len(hands)} poses, {len(verts)} vertices, {len(idx) // 3} triangles | atlas {W}x{H}')


def parse_pose_file(path):
    lines = path.read_text().split('\n')
    if lines[-1] == '': lines.pop()
    return lines


def strip_guns(team, per_weapon):
    """Cut the class guns out of the torso poses of models/players3d/<team>.txt, verifying each against the hand matrices."""
    path = ROOT / f'models/players3d/{team.key}.txt'
    lines = parse_pose_file(path)
    head = lines[0].split()
    if len(head) >= 7 and head[6] == '1':
        print(f'{path.name}: already gun-less'); return
    n = int(head[0]); pitch_count = int(head[3]); pitch_start = int(head[4]); pitch_poses = int(head[5])
    ntris = {w: len(per_weapon[TORSO_GUN_NAMES[w]]) for w in range(6)}
    worst = 0.0
    removed = 0

    def strip_pose(at, spec, pitch):
        nonlocal worst, removed
        meta = lines[at].split()
        ng = ntris[spec[4]]
        v = np.array(lines[at + 1].split(), float).reshape(-1, 5)
        ii = [int(s) for s in lines[at + 2].split()]
        body, gun_ix = ii[:len(ii) - ng * 3], ii[len(ii) - ng * 3:]
        keep = max(body) + 1
        assert not (set(body) & set(gun_ix)), f'{path.name} pose {spec[0]}: the gun shares vertices with the body'
        # every gun vertex must sit where the hand matrix puts the weapon mesh
        r, t = team.render_matrix(spec, pitch)
        expect = []
        for p, uv, tex in per_weapon[TORSO_GUN_NAMES[spec[4]]]:
            for k in range(3):
                expect.append(r @ SWAP @ p[k] + t)
        got = v[keep:, :3]
        dev = max(np.min(np.linalg.norm(got - e, axis=1)) for e in expect)
        if dev > 0.12 and DEBUG: print('  dev %.3f pose %d pitch %.1f' % (dev, spec[0], pitch))
        worst = max(worst, dev)
        removed += ng
        lines[at] = f'{meta[0]} {keep} {len(body)}'
        lines[at + 1] = ' '.join(f'{a:.2f} {b:.2f} {c:.2f} {d:.4f} {e:.4f}' for a, b, c, d, e in v[:keep])
        lines[at + 2] = ' '.join(map(str, body))

    for spec in team.specs:
        strip_pose(1 + spec[0] * 3, spec, 0.0)
    samples = np.linspace(PITCH_MIN, PITCH_MAX, PITCH_SAMPLES)
    bank = 1 + n * 3
    for s, deg in enumerate(samples):
        for j, spec in enumerate(team.specs):
            strip_pose(bank + (s * pitch_poses + j) * 3, spec, float(deg))
    assert worst < 0.12, f'{team.key}: baked gun differs from the hand-matrix weapon by {worst:.3f} units'
    lines[0] = ' '.join(head[:6] + ['1'])
    path.write_text('\n'.join(lines) + '\n')
    print(f'{path.name}: removed {removed} gun triangles, max deviation {worst:.4f} units, now {path.stat().st_size // 1024} KB')


def main():
    import os
    if os.environ.get('CS_MODELS'): B.MODELS = Path(os.environ['CS_MODELS'])
    only_strip = '--strip' in sys.argv
    per_weapon = bake_p_models()
    teams = [Team(k) for k in B.TEAMS]
    for t in teams:
        bake_hands(t)
        if t.key == 'ct': bake_shield(t)
    if only_strip:
        for t in teams:
            strip_guns(t, per_weapon)
    bake_view_models()


def bake_view_models():
    try:
        import bake_viewmodels
    except ImportError:
        return
    bake_viewmodels.main()


if __name__ == '__main__':
    main()
