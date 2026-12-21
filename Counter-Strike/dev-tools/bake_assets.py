#!/usr/bin/env python3
"""Bake Counter-Strike view models and player animations into Psych Engine sprites.

    pip install numpy pillow        (ffmpeg on PATH for the sounds)
    python dev-tools/bake_assets.py

Reads cstrike/models/*.mdl and writes:
  images/cstrike/generated/view/v_*.png + .xml   first-person frames (Sparrow atlases)
  images/cstrike/generated/players/{ct,t}.png    layered third-person poses
  images/cstrike/generated/fx/muzzle.png         muzzle flash
  sounds/cstrike/weapons/*.ogg                   sounds named by the MDL events
  the GENERATED block of data/counter-strike/script.lua
"""
import math, re, shutil, subprocess, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
from goldsrc_mdl import Mdl, concat, slerp
from goldsrc_raster import Canvas, mesh_triangles, clip_near

ROOT = Path(__file__).resolve().parents[1]
MODELS = ROOT/'cstrike/models'
OUT = ROOT/'images/cstrike/generated'
SCRIPT = ROOT/'data/counter-strike/script.lua'
W, H, FOCAL = 1280, 720, 640.0          # tan(horizontal fov / 2) = 1, i.e. default_fov 90
ATLAS = 4096

# ------------------------------------------------------------------ view models
# weapon -> (clip name, sequence, sampled frames per second; 0 = single frame)
VIEW = {
    'usp':  [('idle','idle_unsil',0), ('shoot','shoot1_unsil',30), ('shootlast','shootlast_unsil',24),
             ('reload','reload_unsil',22), ('draw','draw_unsil',24)],
    'ak47': [('idle','idle1',0), ('shoot','shoot1',30), ('reload','reload',22), ('draw','draw',24)],
    'm3':   [('idle','idle',0), ('shoot','shoot1',24), ('draw','draw',24), ('reloadStart','start_reload',24),
             ('reloadInsert','insert',24), ('reloadEnd','after_reload',22)],
    'awp':  [('idle','idle1',0), ('shoot','shoot1',24), ('reload','reload',20), ('draw','draw',24)],
    'glock18': [('idle','idle1',0), ('shoot','shoot',30), ('shootlast','shoot_empty',24), ('reload','reload',22),
                ('draw','draw',24)],
    'deagle':  [('idle','idle1',0), ('shoot','shoot1',30), ('shootlast','shoot_empty',24), ('reload','reload',22),
                ('draw','draw',24)],
    'mp5':     [('idle','idle1',0), ('shoot','shoot1',30), ('reload','reload',22), ('draw','draw',24)],
    'm4a1':    [('idle','idle',0), ('shoot','shoot1',24), ('reload','reload',22), ('draw','draw',24)],
    'knife':   [('idle','idle',0), ('draw','draw',24), ('shoot','midslash1',24), ('shoot2','midslash2',24),
                ('stab','stab',24)],
    'hegrenade':    [('idle','idle',0), ('draw','deploy',24), ('pullpin','pullpin',24), ('throw','throw',24)],
    'flashbang':    [('idle','idle',0), ('draw','deploy',24), ('pullpin','pullpin',24), ('throw','throw',24)],
    'smokegrenade': [('idle','idle',0), ('draw','deploy',24), ('pullpin','pullpin',24), ('throw','throw',24)],
}

def view_project(p):
    side = p[:, 1]              # v_ models are built left-handed; mirroring = cl_righthand 1
    up = p[:, 2] - 1.0          # V_CalcRefdef draws the view model one unit low
    return np.stack([W/2 + FOCAL*side/p[:, 0], H/2 - FOCAL*up/p[:, 0]], 1)

def render_view(m, seq, frame, ss=2):
    bones = m.world(*m.pose(seq, frame))
    c = Canvas(W*ss, H*ss)
    for p, uv, lit, tex in mesh_triangles(m, bones):
        for p2, uv2, lit2 in clip_near(p, uv, lit, 2.0):
            c.draw(view_project(p2)*ss, p2[:, 0], uv2, lit2, tex)
    return c.resolve(ss), bones

def save_png(im, path):
    im.save(path, optimize=True)
    if shutil.which('pngquant'):          # optional: GoldSrc textures are 8-bit, so this is nearly lossless
        subprocess.run(['pngquant', '--force', '--skip-if-larger', '--ext', '.png', '256', str(path)])

def shelf_pack(sizes, width, pad=2):
    order = sorted(range(len(sizes)), key=lambda i: -sizes[i][1])
    pos = [None]*len(sizes); x = y = shelf = 0
    for i in order:
        w, h = sizes[i]
        if x + w > width: x, y, shelf = 0, y + shelf + pad, 0
        pos[i] = (x, y); x += w + pad; shelf = max(shelf, h)
    return pos, y + shelf

def write_atlas(name, frames):
    """frames: list of 1280x720 RGBA images. Returns the scale the atlas was stored at."""
    for scale in (1.0, 0.9, 0.8, 0.72, 0.64, 0.56, 0.5):
        fw, fh = round(W*scale), round(H*scale)
        crops = []
        for im in frames:
            s = im if scale == 1.0 else im.convert('RGBa').resize((fw, fh), Image.LANCZOS).convert('RGBA')
            box = s.getbbox() or (0, 0, 1, 1)
            crops.append((s.crop(box), box))
        pos, used = shelf_pack([c.size for c, _ in crops], ATLAS)
        if used <= ATLAS: break
    else:
        raise RuntimeError(name + ': frames do not fit one atlas')
    sheet = Image.new('RGBA', (ATLAS, used))
    xml = [f'<?xml version="1.0" encoding="utf-8"?>\n<TextureAtlas imagePath="v_{name}.png">']
    for i, ((c, box), (x, y)) in enumerate(zip(crops, pos)):
        sheet.paste(c, (x, y))
        xml.append(f'  <SubTexture name="f{i:04d}" x="{x}" y="{y}" width="{c.width}" height="{c.height}" '
                   f'frameX="{-box[0]}" frameY="{-box[1]}" frameWidth="{fw}" frameHeight="{fh}"/>')
    xml.append('</TextureAtlas>\n')
    save_png(sheet, OUT/'view'/f'v_{name}.png')
    (OUT/'view'/f'v_{name}.xml').write_text('\n'.join(xml))
    print(f'  v_{name}: {len(frames)} frames, scale {scale}, atlas {ATLAS}x{used}')
    return scale

def bake_views():
    data, sounds = {}, set()
    import json
    for name, clips in VIEW.items():
        cache = OUT/'view'/f'v_{name}.json'            # a finished weapon is kept: delete its .json to bake it again
        if cache.exists() and '--force' not in sys.argv:
            data[name] = json.loads(cache.read_text())
            for a in data[name]['clips'].values():
                for e in a['events']: sounds.add(e[1])
            print(f'  v_{name}: cached'); continue
        m = Mdl(MODELS/f'v_{name}.mdl')
        frames, info = [], {}
        for action, seqname, rate in clips:
            seq = m.seq(seqname)
            dur = (seq['frames'] - 1)/seq['fps']
            count = 1 if rate == 0 else max(2, round(dur*rate) + 1)
            events, muzzle = [], None
            for fr, ev, opt in seq['events']:
                if ev == 5004:
                    snd = Path(opt).stem; sounds.add(snd)
                    events.append((round(fr/seq['fps'], 3), snd))
            first = len(frames)
            for k in range(count):
                img, bones = render_view(m, seq, k*(seq['frames'] - 1)/max(count - 1, 1))
                if k == 0 and action.startswith('shoot') and m.attachments:
                    bone, org = m.attachments[0]
                    p = bones[bone][:, :3] @ org + bones[bone][:, 3]
                    muzzle = [int(round(v)) for v in view_project(p[None])[0]]
                frames.append(Image.fromarray(img))
            info[action] = dict(first=first, count=count, dur=round(dur, 3), events=events, muzzle=muzzle)
        data[name] = dict(scale=write_atlas(name, frames), clips=info)
        cache.write_text(json.dumps(data[name]))
    return data, sounds

# ------------------------------------------------------------------ players
CELL_W, CELL_H, COLS, DIRS = 160, 128, 25, 12
PX_PER_UNIT = CELL_W/96.0
FLOOR_PAD = 4.0                  # units of the cell that lie below the floor
DEATH_SCALE = 0.68               # bodies lie flat, so death cells cover a wider area (mirrored in the shader)
WEAPONS = ['usp', 'ak47', 'm3', 'awp', 'glock18', 'deagle', 'mp5', 'm4a1', 'knife', 'hegrenade', 'flashbang', 'smokegrenade']
TORSO_GUNS = ['usp', 'ak47', 'm3', 'awp']       # third-person weapon classes 0-3 (pistol, rifle, shotgun, sniper); 4 = knife, 5 = grenade
DEATH_FRAMES = 5
# Set by bake_meshes.py while it pre-bakes the GoldSrc pitch blend at each sample.
PITCH_BAKE_DEGREES = 0.0
# False: leave the class guns out of the torso geometry (bake_meshes.py; the guns are separate meshes, see bake_weapons.py)
BAKE_GUNS = True
TEAMS = {
    'ct': dict(model='player', stand='idle1', crouch='crouch_idle', run='run', walk='walk', crouchrun='crouchrun',
               jump='jump', deaths=['death1', 'head'], anim=['onehanded', 'ak47', 'shotgun', 'rifle'], extra=['knife', 'grenade'],
               aim='ref_aim_{}', shoot='ref_shoot_{}', reload='ref_reload_{}',
               caim='crouch_aim_{}', cshoot='crouch_shoot_{}'),
    't':  dict(model='guerilla', stand='idle', crouch='crouch_idle', run='run2', walk='walk', crouchrun='crawl',
               jump='jump', deaths=['die_simple', 'headshot'], anim=['onehanded', 'mp5', 'shotgun', 'sniper'], extra=['crowbar', 'trip'],
               aim='ref_aim_{}', shoot='ref_shoot_{}', reload='reload_{}',
               caim='crouch_aim_{}', cshoot='crouch_shoot_{}'),
}
# pose table (identical for both teams): legs, torso standing, torso crouched, deaths
LEGS = [('stand', 1), ('crouch', 1), ('jump', 2), ('run', 8), ('crouchrun', 6), ('walk', 6)]

def _blend_poses(m, seq, frame, first, second, amount):
    p0, q0 = m.pose(seq, frame, first)
    p1, q1 = m.pose(seq, frame, second)
    t = max(0.0, min(1.0, float(amount)))
    return p0*(1.0-t) + p1*t, slerp(q0, q1, t)

def seq_blend(m, seq, frame, pitch_degrees=0.0):
    """GoldSrc/CS player pitch blending, with the torso yaw axis held at centre.

    GoldSrc network pitch is positive down; PEO's gameplay pitch is positive up.
    CS 9-way MDLs store three yaw columns by three pitch rows. Since PEO applies
    torso yaw as a separate entity transform, we blend the central column 1/4/7.
    """
    n = seq['blends']
    gold_pitch = -float(pitch_degrees)
    raw_pitch = gold_pitch * 3.0
    if n == 9:
        # CS's 9-way player path (CalculatePitchBlend) uses a fixed +/-45
        # blend range after multiplying entity pitch by three.
        blend = max(0.0, min(255.0, 255.0 * (45.0 - raw_pitch) / 90.0))
        if blend <= 127.0:
            return _blend_poses(m, seq, frame, 1, 4, (blend * 2.0) / 255.0)
        return _blend_poses(m, seq, frame, 4, 7, ((blend - 127.0) * 2.0) / 255.0)
    if n == 2:
        start = float(seq.get('blendstart', (-45.0, 0.0))[0])
        end = float(seq.get('blendend', (45.0, 0.0))[0])
        if abs(end - start) < 0.1:
            start, end = -45.0, 45.0
        blend = max(0.0, min(255.0, 255.0 * (raw_pitch - start) / (end - start)))
        return _blend_poses(m, seq, frame, 0, 1, blend / 255.0)
    return m.pose(seq, frame)

def leg_bones(m):
    """Bones GoldSrc takes from the gait sequence (CGameStudioModelRenderer::StudioSetupBones)."""
    copy, out = True, []
    for name, parent, _, _ in m.bones:
        if name == 'Bip01 Spine': copy = False
        elif parent >= 0 and m.bones[parent][0] == 'Bip01 Pelvis': copy = True
        out.append(copy)
    return out

def player_triangles(m, bones, lower, layer):
    for _, models in m.bodyparts[:1]:           # body only: skip the C4 / defuse kit attachments
        md = models[0]
        B = np.array(bones)
        v = np.einsum('nij,nj->ni', B[md['vbone']][:, :, :3], md['verts']) + B[md['vbone']][:, :, 3]
        n = np.einsum('nij,nj->ni', B[md['nbone']][:, :, :3], md['norms'])
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        for skinref, tris in md['meshes']:
            tex = m.texture_for(skinref)
            for t in tris:
                if layer is not None:
                    low = [lower[md['vbone'][i]] for i in t[:, 0]]
                    if layer == 'legs' and not any(low): continue
                    if layer == 'torso' and all(low): continue
                yield v[t[:, 0]], t[:, 2:4].astype(float), n[t[:, 1]], tex

def render_cells(meshes, origin_z, ss=2, zoom=1.0):
    k = PX_PER_UNIT*zoom
    """meshes: list of triangle iterables in model space. Returns DIRS cells."""
    tris = [t for mesh in meshes for t in mesh]
    cells = []
    for d in range(DIRS):
        phi = d*2*math.pi/DIRS                 # angle of the viewer around the player, 0 = in front
        s, c = math.sin(phi), math.cos(phi)
        cv = Canvas(CELL_W*ss, CELL_H*ss)
        for p, uv, n, tex in tris:
            side = p[:, 0]*s + p[:, 1]*c
            toward = p[:, 0]*c - p[:, 1]*s
            z = p[:, 2] + origin_z
            scr = np.stack([(CELL_W/2 + side*k)*ss,
                            (CELL_H - FLOOR_PAD*PX_PER_UNIT - z*k)*ss], 1)
            nv = n[:, 0]*c - n[:, 1]*s; nr = n[:, 0]*s + n[:, 1]*c
            lit = np.clip(0.58 + 0.5*np.clip(0.55*nv - 0.3*nr + 0.78*n[:, 2], 0, 1) + 0.1*np.clip(nv, 0, 1), 0, 1.25)
            cv.draw(scr, 1000.0 - toward, uv, lit, tex)
        cells.append(Image.fromarray(cv.resolve(ss)))
    return cells

def bake_team(key, cfg):
    m = Mdl(MODELS/f"{cfg['model']}.mdl")
    lower = leg_bones(m)
    guns = [Mdl(MODELS/f'p_{w}.mdl') for w in TORSO_GUNS + ['knife', 'hegrenade']]
    pelvis = next(i for i, b in enumerate(m.bones) if b[0] == 'Bip01 Pelvis')

    def bones_for(seqname, frame):
        return m.world(*seq_blend(m, m.seq(seqname), frame, 0.0))

    def pelvis_height(bones, origin): return bones[pelvis][2, 3] + origin

    stand_ref = bones_for(cfg['stand'], 0); crouch_ref = bones_for(cfg['crouch'], 0)
    ref_stand, ref_crouch = pelvis_height(stand_ref, 36), pelvis_height(crouch_ref, 18)
    cells, leg_dz = [], []

    for pose, count in LEGS:
        seqname = cfg[pose]; seq = m.seq(seqname)
        crouched = pose.startswith('crouch')
        origin = 18 if crouched else 36
        for k in range(count):
            if pose == 'jump': frame = seq['frames']*(0.3, 0.6)[k]
            else: frame = k*(seq['frames'] - 1)/count if count > 1 else 0
            bones = bones_for(seqname, frame)
            # keep the gait centred on the entity: strip any forward root travel
            root = bones[pelvis][:2, 3].copy()
            bones = [b - np.array([[0,0,0,root[0]], [0,0,0,root[1]], [0,0,0,0]]) for b in bones]
            leg_dz.append(round(float(pelvis_height(bones, origin) - (ref_crouch if crouched else ref_stand)), 1))
            cells += render_cells([player_triangles(m, bones, lower, 'legs')], origin)

    def torso(seqname, frame, weapon, ref, origin):
        """Upper body of `seqname` on the reference pelvis, with the p_ weapon bone-merged into the hands."""
        pos, q = seq_blend(m, m.seq(seqname), frame, PITCH_BAKE_DEGREES)
        own = m.world(pos, q)
        # move the whole upper body so its spine root sits where the reference pose has it
        delta = ref[pelvis][:2, 3] - own[pelvis][:2, 3]
        bones = [b + np.array([[0,0,0,delta[0]], [0,0,0,delta[1]], [0,0,0,ref[pelvis][2,3]-own[pelvis][2,3]]]) for b in own]
        root = ref[pelvis][:2, 3]
        bones = [b - np.array([[0,0,0,root[0]], [0,0,0,root[1]], [0,0,0,0]]) for b in bones]
        gun = guns[weapon]
        merged = {name: bones[i] for i, (name, *_) in enumerate(m.bones)}
        gun_bones = gun.world(*gun.pose(gun.seqs[0], 0), merge=merged)
        return render_cells([player_triangles(m, bones, lower, 'torso'),
                             player_triangles(gun, gun_bones, None, None) if BAKE_GUNS else []], origin)

    for w, anim in enumerate(cfg['anim']):
        for kind, fracs in (('aim', (0,)), ('shoot', (0.12, 0.4)), ('reload', (0.3, 0.65))):
            seqname = cfg[kind].format(anim)
            for f in fracs:
                cells += torso(seqname, f*(m.seq(seqname)['frames'] - 1), w, stand_ref, 36)
    for w, anim in enumerate(cfg['anim']):
        for kind, f in (('caim', 0), ('cshoot', 0.15)):
            seqname = cfg[kind].format(anim)
            cells += torso(seqname, f*(m.seq(seqname)['frames'] - 1), w, crouch_ref, 18)
    for seqname in cfg['deaths']:
        seq = m.seq(seqname)
        for k in range(DEATH_FRAMES):
            bones = bones_for(seqname, k*(seq['frames'] - 1)/(DEATH_FRAMES - 1))
            cells += render_cells([player_triangles(m, bones, lower, None)], 36, zoom=DEATH_SCALE)

    for w, anim in enumerate(cfg['extra']):                 # knife and grenade, standing only: aim, then slash / throw
        for kind, f in (('ref_aim_{}', 0), ('ref_shoot_{}', 0.35)):
            seqname = kind.format(anim)
            cells += torso(seqname, f*(m.seq(seqname)['frames'] - 1), 4 + w, stand_ref, 36)

    rows = math.ceil(len(cells)/COLS)
    sheet = Image.new('RGBA', (ATLAS, ATLAS))
    assert rows*CELL_H <= ATLAS, 'player atlas overflow'
    for i, c in enumerate(cells):
        sheet.paste(c, ((i % COLS)*CELL_W, (i//COLS)*CELL_H))
    save_png(sheet, OUT/'players'/f'{key}.png')
    print(f'  {key}: {len(cells)//DIRS} poses x {DIRS} directions')
    return leg_dz

# ------------------------------------------------------------------ extras
def bake_muzzle():
    n = 256
    y, x = (np.mgrid[0:n, 0:n] - (n - 1)/2)/(n/2)
    r, a = np.hypot(x, y), np.arctan2(y, x)
    rays = 0.45 + 0.55*np.abs(np.cos(a*2.5 + 0.4))**6 + 0.2*np.abs(np.cos(a*4.5))**12
    core = np.exp(-(r/0.20)**2); flame = np.clip(1 - r/(0.9*rays), 0, 1)**1.3
    alpha = np.clip(core + flame, 0, 1)
    rgb = np.stack([np.full_like(r, 255), 150 + 105*np.clip(core + flame*0.8, 0, 1), 40 + 190*core], -1)
    Image.fromarray(np.dstack([rgb, alpha*255]).astype(np.uint8)).save(OUT/'fx/muzzle.png')

EXTRA_SOUNDS = ['glock18-1', 'deagle-1', 'mp5-1', 'm4a1-1', 'knife_slash1', 'knife_slash2', 'knife_stab', 'knife_hit1',
                'knife_hit2', 'knife_hit3', 'knife_hit4', 'knife_hitwall1', 'knife_deploy1', 'hegrenade-1', 'hegrenade-2',
                'flashbang-1', 'flashbang-2', 'sg_explode', 'pinpull', 'he_bounce-1', 'grenade_hit1', 'grenade_hit2', 'grenade_hit3',
                'ric_metal-1', 'ric_metal-2', 'ric_conc-1', 'ric_conc-2', 'mp5_clipin', 'mp5_clipout', 'mp5_slideback',
                'm4a1_clipin', 'm4a1_clipout', 'm4a1_boltpull', 'm4a1_deploy', 'glock18-2', 'deagle-2', 'mp5-2',
                'clipin1', 'clipout1', 'slideback1', 'sliderelease1', 'de_clipin', 'de_clipout',
                'usp_unsil-1', 'zoom', 'dryfire_pistol', 'dryfire_rifle', 'headshot2', 'c4_beep1', 'c4_plant',
                'c4_disarm', 'c4_disarmed', 'c4_explode1']

def convert_sounds(names):
    if not shutil.which('ffmpeg'):
        print('  ffmpeg not found: sounds skipped'); return
    for n in sorted(names | set(EXTRA_SOUNDS)):
        src = ROOT/'cstrike/sound/weapons'/f'{n}.wav'
        if not src.exists(): raise FileNotFoundError(src)
        dst = ROOT/'sounds/cstrike/weapons'/f'{n}.ogg'
        if dst.exists(): continue
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(src), '-ar', '44100', '-c:a', 'libvorbis',
                        '-q:a', '4', str(dst)], check=True)

def lua(v):
    if v is None: return 'nil'
    if isinstance(v, str): return "'%s'" % v
    if isinstance(v, dict): return '{ ' + ', '.join(f'{k} = {lua(x)}' for k, x in v.items()) + ' }'
    if isinstance(v, (list, tuple)): return '{ ' + ', '.join(lua(x) for x in v) + ' }'
    return str(v)

def main():
    for d in ('view', 'players', 'fx'): (OUT/d).mkdir(parents=True, exist_ok=True)
    print('view models'); views, sounds = bake_views()
    print('players'); dz = {k: bake_team(k, c) for k, c in TEAMS.items()}
    bake_muzzle()
    print('sounds'); convert_sounds(sounds)
    block = ('-- BEGIN GENERATED (dev-tools/bake_assets.py)\n'
             f"local VIEW_DATA = {lua([views[w] for w in WEAPONS])}\n"
             f"local LEG_DZ = {{ [0] = {lua(dz['t'])}, [1] = {lua(dz['ct'])} }}\n"
             '-- END GENERATED')
    text = SCRIPT.read_text()
    new, n = re.subn(r'-- BEGIN GENERATED.*?-- END GENERATED', lambda _: block, text, flags=re.S)
    if n: SCRIPT.write_text(new)
    else: print(block)

if __name__ == '__main__':
    main()
