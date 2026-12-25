#!/usr/bin/env python3
"""The sounds of the game, converted from the WAVs of Counter-Strike 1.6 (cstrike/sound) to OGG.

    python dev-tools/bake_sounds.py [<cstrike>/sound]        (ffmpeg on PATH)

Without an argument it reads the folder the Studio's "Import game files" fills (assets/sound, or CS_MODELS/../sound).
Writes sounds/cstrike/<folder>/<name>.ogg for every folder that has WAVs, for example:

    weapons   every weapon, reload, grenade and C4 sound
    player    steps on every surface (concrete, dirt, metal, duct, grate, tile, snow, ladder), jumping, swimming, pain, death, hits, falling
    radio     the announcer (the round is won, the bomb is planted/defused, "let's move out" ...)  the folder radio/bot is the bots' voices:
              they come with the voice lines (bake_sounds.py --bots)
    hostage   what the hostages say when you use them
    items     armor, night vision
    ambience  and the map folders: what the maps' ambient_generic play. The WAVs that loop (they carry loop points) are listed in
              sounds/cstrike/loops.txt, which is what the game plays as ambience.
    common, doors, buttons   the Half-Life ones (valve/sound): use / can't use, the doors, the buttons. Run the script a second time with
              the valve/sound folder (and with the cstrike/sound folder for the rest); files and loop lists add up.

Files that are there already are left alone. Sounds are mono so the engine can pan them (playAt).
"""
import shutil
import subprocess
import sys
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'


def wav_loops(path):
    """Does the WAV carry loop points (a "cue " chunk with cue points, or a "smpl" chunk with loops)? That is how the engine knows to loop it."""
    try:
        d = Path(path).read_bytes()
    except OSError:
        return False
    i = 12
    while i + 8 <= len(d):
        tag, size = d[i:i + 4], int.from_bytes(d[i + 4:i + 8], 'little')
        body = d[i + 8:i + 8 + size]
        if tag == b'cue ' and len(body) >= 4 and int.from_bytes(body[:4], 'little') > 0:
            return True
        if tag == b'smpl' and len(body) >= 36 and int.from_bytes(body[28:32], 'little') > 0:
            return True
        i += 8 + size + (size & 1)
    return False


def convert(src, dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(src), '-ar', '44100', '-ac', '1', '-c:a', 'libvorbis', '-q:a', '4', str(dst)], check=True)


def main():
    if not shutil.which('ffmpeg'):
        raise SystemExit('ffmpeg is not on the PATH')
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    bots = '--bots' in sys.argv
    models = Path(os.environ.get('CS_MODELS', Path(__file__).resolve().parent / 'cstrike' / 'models'))
    base = Path(args[0]) if args else models.parent / 'sound'
    if not base.is_dir():
        raise SystemExit(f'{base} does not exist (give the cstrike/sound folder)')
    total = new = 0
    loops_file = ROOT / 'sounds/cstrike/loops.txt'
    loops = set(loops_file.read_text().split()) if loops_file.exists() else set()
    # every folder with wavs (ambience, plats, misc, the map folders ...); radio/bot only with --bots, and never the "cooked" copies
    folders = sorted({p.parent.relative_to(base).as_posix() for p in base.rglob('*.wav')})
    for folder in folders:
        parts = folder.split('/')
        if 'cooked' in parts or (folder.startswith('radio/bot') and not bots) or folder == '.':
            continue
        n = 0
        for f in sorted((base / folder).glob('*.wav')):
            total += 1
            if wav_loops(f):
                loops.add((folder + '/' + f.stem).lower())
            dst = ROOT / 'sounds/cstrike' / folder / (f.stem + '.ogg')
            if dst.exists():
                continue
            convert(f, dst)
            n += 1
        new += n
        print(f'{folder:20s} {n} new')
    loops_file.parent.mkdir(parents=True, exist_ok=True)
    loops_file.write_text('\n'.join(sorted(loops)) + '\n')
    print(f'{len(loops)} of them loop (sounds/cstrike/loops.txt: the map ambients that play)')
    print(f'{new} converted, {total - new} were there already')


if __name__ == '__main__':
    main()
