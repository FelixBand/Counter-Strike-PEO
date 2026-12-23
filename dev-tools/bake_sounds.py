#!/usr/bin/env python3
"""The sounds of the game, converted from the WAVs of Counter-Strike 1.6 (cstrike/sound) to OGG.

    python dev-tools/bake_sounds.py [<cstrike>/sound]        (ffmpeg on PATH)

Without an argument it reads the folder the Studio's "Import game files" fills (assets/sound, or CS_MODELS/../sound).
Writes sounds/cstrike/<folder>/<name>.ogg for these folders:

    weapons   every weapon, reload, grenade and C4 sound
    player    steps on every surface (concrete, dirt, metal, duct, grate, tile, snow, ladder), jumping, swimming, pain, death, hits, falling
    radio     the announcer (the round is won, the bomb is planted/defused, "let's move out" ...)  the folder radio/bot is the bots' voices:
              they come with the voice lines (bake_sounds.py --bots)
    hostage   what the hostages say when you use them
    items     armor, night vision

Files that are there already are left alone. Sounds are mono so the engine can pan them (playAt).
"""
import shutil
import subprocess
import sys
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
FOLDERS = ['weapons', 'player', 'radio', 'hostage', 'items']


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
    for folder in FOLDERS + (['radio/bot'] if bots else []):
        src_dir = base / folder
        if not src_dir.is_dir():
            print(f'{folder}: not found, skipped')
            continue
        n = 0
        for f in sorted(src_dir.glob('*.wav')):
            total += 1
            dst = ROOT / 'sounds/cstrike' / folder / (f.stem + '.ogg')
            if dst.exists():
                continue
            convert(f, dst)
            n += 1
        new += n
        print(f'{folder:12s} {n} new')
    print(f'{new} converted, {total - new} were there already')


if __name__ == '__main__':
    main()
