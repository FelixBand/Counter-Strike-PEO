#!/usr/bin/env python3
# CS16_EXPANSION_VIEWMODELS_V2
"""Bake the data the game reads from the GoldSrc models.

    pip install numpy pillow        (ffmpeg on PATH for the sounds)
    python dev-tools/bake_assets.py

Reads cstrike/models/*.mdl and writes:
  images/cstrike/generated/fx/muzzle.png              muzzle flash sprite
  sounds/cstrike/weapons/*.ogg                        sounds named by the MDL events
  the GENERATED block of engine/generated.lua  VIEW_DATA (clips, events, muzzle positions of the first-person weapons), LEG_DZ

The players, hostages, bomb and weapons are 3D meshes: bake_meshes.py, bake_hostages.py, bake_bomb.py, bake_weapons.py, bake_viewmodels.py.
This module also holds what those share: the animation set of every team (TEAMS), the pitch blending and the triangle export.
"""
import re, shutil, subprocess, sys
import os
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from goldsrc_mdl import Mdl, concat, slerp

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
MODELS = Path(os.environ.get('CS_MODELS', Path(__file__).resolve().parent / 'cstrike' / 'models'))
OUT = ROOT/'images/cstrike/generated'
SCRIPT = ROOT/'engine/generated.lua'
W, H, FOCAL = 1280, 720, 640.0          # tan(horizontal fov / 2) = 1, i.e. default_fov 90

# ------------------------------------------------------------------ first-person clips
# weapon -> (clip name, sequence, sampled frames per second; 0 = single frame)
VIEW = {
    'usp': [('idle', 'idle', 0), ('shoot', 'shoot1', 30), ('shootlast', 'shootlast', 24), ('reload', 'reload', 22), ('draw', 'draw', 24), ('attach', 'add_silencer', 15), ('detach', 'detach_silencer', 15)],
    'ak47': [('idle', 'idle1', 0), ('shoot', 'shoot1', 30), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'm3': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('draw', 'draw', 24), ('reloadStart', 'start_reload', 24), ('reloadInsert', 'insert', 24), ('reloadEnd', 'after_reload', 22)],
    'awp': [('idle', 'idle1', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 20), ('draw', 'draw', 24)],
    'glock18': [('idle', 'idle1', 0), ('shoot', 'shoot', 30), ('shoot2', 'shoot2', 30), ('shoot3', 'shoot3', 30), ('shootlast', 'shoot_empty', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'deagle': [('idle', 'idle1', 0), ('shoot', 'shoot1', 30), ('shootlast', 'shoot_empty', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'mp5': [('idle', 'idle1', 0), ('shoot', 'shoot1', 30), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'm4a1': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24), ('attach', 'add_silencer', 15), ('detach', 'detach_silencer', 15)],
    'knife': [('idle', 'idle', 0), ('draw', 'draw', 24), ('shoot', 'midslash1', 24), ('shoot2', 'midslash2', 24), ('stab', 'stab', 24)],
    'hegrenade': [('idle', 'idle', 0), ('draw', 'deploy', 24), ('pullpin', 'pullpin', 24), ('throw', 'throw', 24)],
    'flashbang': [('idle', 'idle', 0), ('draw', 'deploy', 24), ('pullpin', 'pullpin', 24), ('throw', 'throw', 24)],
    'smokegrenade': [('idle', 'idle', 0), ('draw', 'deploy', 24), ('pullpin', 'pullpin', 24), ('throw', 'throw', 24)],
    'p228': [('idle', 'idle1', 0), ('shoot', 'shoot1', 30), ('shootlast', 'shoot_empty', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'fiveseven': [('idle', 'idle1', 0), ('shoot', 'shoot1', 30), ('shootlast', 'shoot_empty', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'elite': [('idle', 'idle', 0), ('shoot', 'shoot_left1', 24), ('shoot2', 'shoot_right1', 24), ('shootlast', 'shoot_leftlast', 24), ('shootlast2', 'shoot_rightlast', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'xm1014': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('shoot2', 'shoot2', 24), ('draw', 'draw', 24), ('reloadStart', 'start_reload', 24), ('reloadInsert', 'insert', 24), ('reloadEnd', 'after_reload', 22)],
    'tmp': [('idle', 'idle1', 0), ('shoot', 'shoot', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'mac10': [('idle', 'idle1', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'ump45': [('idle', 'idle1', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'p90': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'galil': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'famas': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('shoot2', 'shoot2', 24), ('shoot3', 'shoot3', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'sg552': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'aug': [('idle', 'idle', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'scout': [('idle', 'idle1', 0), ('shoot', 'shoot', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'sg550': [('idle', 'idle1', 0), ('shoot', 'shoot', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'g3sg1': [('idle', 'idle1', 0), ('shoot', 'shoot', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'm249': [('idle', 'idle1', 0), ('shoot', 'shoot1', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)],
    'c4': [('idle', 'idle1', 0), ('draw', 'draw', 24), ('place', 'drop', 24), ('arm', 'arm', 24)],
}
# the two weapons with a silencer: the bone it hangs on. Their clips above are the silenced ones; the sequences without it (*_unsil) are the
# "off" clips. Where those move the gun exactly like the silenced ones (most do) they use the same baked frames, with the silencer hidden.
SILENCER = {'usp': 'Bone56', 'm4a1': 'Bone48'}
# the tactical shield has a view model per weapon that can be held with it (models/shield/v_shield_<weapon>.mdl), unlike the others built right-handed
SHIELD_WEAPONS = ['usp', 'glock18', 'deagle', 'p228', 'fiveseven', 'knife', 'hegrenade', 'flashbang', 'smokegrenade']
for _w in SHIELD_WEAPONS:
    _up = [('up', 'shield_up', 30), ('upIdle', 'shield_idle', 0), ('down', 'shield_down', 30)]
    if _w == 'knife': _own = [('idle', 'idle', 0), ('draw', 'deploy', 24), ('shoot', 'slash', 24), ('shoot2', 'hit', 24)]
    elif _w in ('hegrenade', 'flashbang', 'smokegrenade'): _own = [('idle', 'idle1', 0), ('draw', 'draw', 24), ('pullpin', 'pullpin', 24), ('throw', 'throw', 24)]
    else: _own = [('idle', 'idle1', 0), ('shoot', 'shoot1', 24), ('shootlast', 'shoot_empty', 24), ('reload', 'reload', 22), ('draw', 'draw', 24)]
    VIEW['shield_' + _w] = _own + _up

def view_model(key):
    return Mdl(MODELS/(f'shield/v_{key}.mdl' if key.startswith('shield_') else f'v_{key}.mdl'))

def view_project(p):
    side = p[:, 1]              # v_ models are built left-handed; mirroring = cl_righthand 1
    up = p[:, 2] - 1.0          # V_CalcRefdef draws the view model one unit low
    return np.stack([W/2 + FOCAL*side/p[:, 0], H/2 - FOCAL*up/p[:, 0]], 1)

# sequences that may carry another name in some model versions; the C4's sequences are always in the order of the game's enum
# (C4_IDLE1, C4_DRAW, C4_DROP, C4_ARM), so a name that is not found falls back to its place in that list
SEQ_ALIASES = {'arm': ['arm', 'pressbutton', 'press_button', 'arming', 'arm_c4'], 'drop': ['drop', 'place', 'plant']}
C4_ORDER = ['idle1', 'draw', 'drop', 'arm']

def find_seq(m, key, seqname):
    for name in SEQ_ALIASES.get(seqname, [seqname]):
        try: return m.seq(name)
        except KeyError: pass
    if key == 'c4' and seqname in C4_ORDER and C4_ORDER.index(seqname) < len(m.seqs):
        seq = m.seqs[C4_ORDER.index(seqname)]
        print(f"  v_{key}: no sequence '{seqname}', using #{C4_ORDER.index(seqname)} '{seq['name']}' (the game's order)")
        return seq
    print(f"  v_{key}: no sequence '{seqname}'. The model has: " + ', '.join(s['name'] for s in m.seqs))
    raise KeyError(seqname)

def clip_frames(m, key):
    """[(action, first frame, count, sequence)] of one weapon, in the order of VIEW. The 3D view model (bake_viewmodels.py) has one baked
    frame per entry; the game plays clip.first + k, see updateViewModel in the script."""
    out, first = [], 0
    for action, seqname, rate in VIEW[key]:
        seq = find_seq(m, key, seqname)
        dur = (seq['frames'] - 1)/seq['fps']
        count = 1 if rate == 0 else max(2, round(dur*rate) + 1)
        out.append((action, first, count, seq))
        first += count
    return out

def off_clips(m, key):
    """[(action, first frame, count, sequence, fresh)] of the clips without the silencer. fresh: these frames differ from the silenced ones and
    have to be baked, after all the others."""
    if key not in SILENCER: return []
    clips = clip_frames(m, key)
    keep = sorted({int(b) for _, ms in m.bodyparts for b in ms[0]['vbone'] if m.bones[int(b)][0] != SILENCER[key]})
    out, end = [], clips[-1][1] + clips[-1][2]
    for action, first, count, seq in clips:
        try: un = m.seq(seq['name'] + '_unsil')
        except KeyError: continue                           # (attaching and detaching)
        same = un['frames'] == seq['frames'] and all(
            np.abs(np.array(m.world(*m.pose(un, k)))[keep] - np.array(m.world(*m.pose(seq, k)))[keep]).max() < 0.005 for k in range(seq['frames']))
        out.append((action, first if same else end, count, un, not same))
        if not same: end += count
    return out

def bake_views():
    """The clip table of every weapon for the script (VIEW_DATA) and the sounds its events name."""
    data, sounds = {}, set()
    for name in VIEW:
        m = view_model(name)
        side = -1 if name.startswith('shield_') else 1
        info, off = {}, {}
        for action, first, count, seq, table in [c + (info,) for c in clip_frames(m, name)] + [c[:4] + (off,) for c in off_clips(m, name)]:
            dur = (seq['frames'] - 1)/seq['fps']
            events, muzzle = [], None
            for fr, ev, opt in seq['events']:
                if ev == 5004:
                    snd = Path(opt).stem; sounds.add(snd)
                    events.append((round(fr/seq['fps'], 3), snd))
                elif ev in (5001, 5011, 5021, 5031) and action.startswith('shoot') and not muzzle:
                    # The muzzle flash: { x, y, size, sprite }. x, y: screen pixels, first frame of the clip. The event number says at which
                    # attachment (with or without silencer, left or right pistol), its option "SI" the scale S/10 and the sprite I.
                    bones = m.world(*m.pose(seq, 0))
                    bone, org = m.attachments[(ev - 5001)//10]
                    p = bones[bone][:, :3] @ org + bones[bone][:, 3]
                    scale, sprite = int(opt) // 10 or 5, int(opt) % 10
                    size = MUZZLE_CELL*scale/10*FOCAL/p[0]
                    muzzle = [int(round(v)) for v in view_project(p[None]*[1, side, 1])[0]] + [int(round(size)), sprite]
            table[action] = dict(first=first, count=count, dur=round(dur, 3), events=events, muzzle=muzzle)
        data[name] = dict(clips=info)
        if off: data[name]['off'] = off
        print(f'  v_{name}: {sum(c["count"] for c in info.values())} frames')
    return data, sounds

# ------------------------------------------------------------------ players (the pose list, see bake_meshes.py)
WEAPONS = ['usp', 'ak47', 'm3', 'awp', 'glock18', 'deagle', 'mp5', 'm4a1', 'knife', 'hegrenade', 'flashbang', 'smokegrenade', 'p228', 'fiveseven', 'elite', 'xm1014', 'tmp', 'mac10', 'ump45', 'p90', 'galil', 'famas', 'sg552', 'aug', 'scout', 'sg550', 'g3sg1', 'm249', 'c4']
VIEW_KEYS = WEAPONS + ['shield_' + w for w in SHIELD_WEAPONS]        # the order of VIEW_DATA and of VM_KEYS in maps/bsp_world.lua
TORSO_GUNS = ['usp', 'ak47', 'm3', 'awp']       # third-person weapon classes 0-3 (pistol, rifle, shotgun, sniper); 4 = knife, 5 = grenade
DEATH_FRAMES = 5
# Set by bake_meshes.py while it pre-bakes the GoldSrc pitch blend at each sample.
PITCH_BAKE_DEGREES = 0.0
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

def capture_cells(meshes, origin_z):
    """Receives the triangles of every pose bake_team walks through; bake_meshes.py replaces it to collect them."""

def bake_team(key, cfg):
    m = Mdl(MODELS/f"{cfg['model']}.mdl")
    lower = leg_bones(m)
    pelvis = next(i for i, b in enumerate(m.bones) if b[0] == 'Bip01 Pelvis')

    def bones_for(seqname, frame):
        return m.world(*seq_blend(m, m.seq(seqname), frame, 0.0))

    def pelvis_height(bones, origin): return bones[pelvis][2, 3] + origin

    stand_ref = bones_for(cfg['stand'], 0); crouch_ref = bones_for(cfg['crouch'], 0)
    ref_stand, ref_crouch = pelvis_height(stand_ref, 36), pelvis_height(crouch_ref, 18)
    leg_dz = []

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
            capture_cells([player_triangles(m, bones, lower, 'legs')], origin)

    def torso(seqname, frame, ref, origin):
        """Upper body of `seqname` on the reference pelvis (the weapon is a separate mesh, see bake_weapons.py)."""
        pos, q = seq_blend(m, m.seq(seqname), frame, PITCH_BAKE_DEGREES)
        own = m.world(pos, q)
        # move the whole upper body so its spine root sits where the reference pose has it
        delta = ref[pelvis][:2, 3] - own[pelvis][:2, 3]
        bones = [b + np.array([[0,0,0,delta[0]], [0,0,0,delta[1]], [0,0,0,ref[pelvis][2,3]-own[pelvis][2,3]]]) for b in own]
        root = ref[pelvis][:2, 3]
        bones = [b - np.array([[0,0,0,root[0]], [0,0,0,root[1]], [0,0,0,0]]) for b in bones]
        return capture_cells([player_triangles(m, bones, lower, 'torso'), []], origin)

    for w, anim in enumerate(cfg['anim']):
        for kind, fracs in (('aim', (0,)), ('shoot', (0.12, 0.4)), ('reload', (0.3, 0.65))):
            seqname = cfg[kind].format(anim)
            for f in fracs:
                torso(seqname, f*(m.seq(seqname)['frames'] - 1), stand_ref, 36)
    for w, anim in enumerate(cfg['anim']):
        for kind, f in (('caim', 0), ('cshoot', 0.15)):
            seqname = cfg[kind].format(anim)
            torso(seqname, f*(m.seq(seqname)['frames'] - 1), crouch_ref, 18)
    for seqname in cfg['deaths']:
        seq = m.seq(seqname)
        for k in range(DEATH_FRAMES):
            bones = bones_for(seqname, k*(seq['frames'] - 1)/(DEATH_FRAMES - 1))
            capture_cells([player_triangles(m, bones, lower, None)], 36)

    for w, anim in enumerate(cfg['extra']):                 # knife and grenade, standing only: aim, then slash / throw
        for kind, f in (('ref_aim_{}', 0), ('ref_shoot_{}', 0.35)):
            seqname = kind.format(anim)
            torso(seqname, f*(m.seq(seqname)['frames'] - 1), stand_ref, 36)

    return leg_dz

# ------------------------------------------------------------------ extras
MUZZLE_CELL = 72        # the largest of the flash sprites; the others are centred in a cell of this size

def bake_muzzle():
    """The muzzle flashes of the view models: a sheet of 3 x 2 cells, the three frames of muzzleflash2.spr and of muzzleflash3.spr (number 1 and
    2 of the engine's list, the only ones the models ask for)."""
    from bake_sprites import read_spr
    n = MUZZLE_CELL
    sheet = np.zeros((2*n, 3*n, 4), np.uint8)
    for row in range(2):
        _, _, pal, frames = read_spr(MODELS.parent/'sprites'/f'muzzleflash{row + 2}.spr')
        for col, idx in enumerate(frames[:3]):
            rgb = pal[idx].astype(float)
            a = rgb.max(-1, keepdims=True)                  # additive: the brightness goes into the alpha, the colour stays full
            h, w = idx.shape
            y, x = row*n + (n - h)//2, col*n + (n - w)//2
            sheet[y:y + h, x:x + w] = np.concatenate([rgb*255/np.maximum(a, 1), a], -1)
    Image.fromarray(sheet).save(OUT/'fx/muzzle.png', optimize=True)

EXTRA_SOUNDS = ['glock18-1', 'deagle-1', 'mp5-1', 'm4a1-1', 'knife_slash1', 'knife_slash2', 'knife_stab', 'knife_hit1', 'knife_hit2', 'knife_hit3', 'knife_hit4', 'knife_hitwall1', 'knife_deploy1', 'hegrenade-1', 'hegrenade-2', 'flashbang-1', 'flashbang-2', 'sg_explode', 'pinpull', 'he_bounce-1', 'grenade_hit1', 'grenade_hit2', 'grenade_hit3', 'ric_metal-1', 'ric_metal-2', 'ric_conc-1', 'ric_conc-2', 'mp5_clipin', 'mp5_clipout', 'mp5_slideback', 'm4a1_clipin', 'm4a1_clipout', 'm4a1_boltpull', 'm4a1_deploy', 'glock18-2', 'deagle-2', 'mp5-2', 'clipin1', 'clipout1', 'slideback1', 'sliderelease1', 'de_clipin', 'de_clipout', 'usp_unsil-1', 'zoom', 'dryfire_pistol', 'dryfire_rifle', 'headshot2', 'c4_beep1', 'c4_beep2', 'c4_beep3', 'c4_beep4', 'c4_beep5', 'c4_click', 'c4_plant', 'c4_disarm', 'c4_disarmed', 'c4_explode1', 'p228-1', 'fiveseven-1', 'elite_fire', 'xm1014-1', 'tmp-1', 'mac10-1', 'ump45-1', 'p90-1', 'galil-1', 'famas-1', 'sg552-1', 'aug-1', 'scout_fire-1', 'sg550-1', 'g3sg1-1', 'm249-1']

def convert_sounds(names):
    if not shutil.which('ffmpeg'):
        print('  ffmpeg not found: sounds skipped'); return
    for n in sorted(names | set(EXTRA_SOUNDS)):
        src = MODELS.parent/'sound'/'weapons'/f'{n}.wav'
        dst = ROOT/'sounds/cstrike/weapons'/f'{n}.ogg'
        if dst.exists(): continue
        if not src.exists(): raise FileNotFoundError(src)
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(src), '-ar', '44100', '-c:a', 'libvorbis',
                        '-q:a', '4', str(dst)], check=True)

PLAYER_SOUNDS = [f'pl_{k}{i}' for k in ('wade', 'swim', 'slosh') for i in range(1, 5)]      # swimming and wading (pm_shared.c, player.cpp)

def convert_player_sounds():
    """cstrike/sound/player -> sounds/cstrike/player. Missing files are skipped: the game is silent where a sound is missing."""
    if not shutil.which('ffmpeg'): return
    (ROOT/'sounds/cstrike/player').mkdir(parents=True, exist_ok=True)
    for n in PLAYER_SOUNDS:
        src, dst = MODELS.parent/'sound'/'player'/f'{n}.wav', ROOT/'sounds/cstrike/player'/f'{n}.ogg'
        if dst.exists(): continue
        if not src.exists(): print(f'  {src} not found: skipped'); continue
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(src), '-ar', '44100', '-ac', '1', '-c:a', 'libvorbis', '-q:a', '4', str(dst)], check=True)

def lua(v):
    if v is None: return 'nil'
    if isinstance(v, str): return "'%s'" % v
    if isinstance(v, dict): return '{ ' + ', '.join(f'{k} = {lua(x)}' for k, x in v.items()) + ' }'
    if isinstance(v, (list, tuple)): return '{ ' + ', '.join(lua(x) for x in v) + ' }'
    return str(v)

def main():
    (OUT/'fx').mkdir(parents=True, exist_ok=True)
    print('first-person clips'); views, sounds = bake_views()
    print('leg heights'); dz = {k: bake_team(k, c) for k, c in TEAMS.items()}
    bake_muzzle()
    print('sounds'); convert_sounds(sounds); convert_player_sounds()
    block = ('-- BEGIN GENERATED (dev-tools/bake_assets.py)\n'
             f"VIEW_DATA = {lua([views[w] for w in VIEW_KEYS])}\n"
             f"LEG_DZ = {{ [0] = {lua(dz['t'])}, [1] = {lua(dz['ct'])} }}\n"
             '-- END GENERATED')
    text = SCRIPT.read_text()
    new, n = re.subn(r'-- BEGIN GENERATED.*?-- END GENERATED', lambda _: block, text, flags=re.S)
    if n: SCRIPT.write_text(new)
    else: print(block)

if __name__ == '__main__':
    main()
