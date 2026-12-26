#!/usr/bin/env python3
"""Refresh only the @ambients and @rooms sections of already-converted maps from their original GoldSrc BSPs.

    python3 dev-tools/bake_ambients.py [folder containing .bsp files]

By default, reads dev-tools/cstrike/maps and updates Counter-Strike/maps/<name>/world.txt.
Unlike a full map conversion, this preserves the existing nav mesh, collision data, hand edits and map settings.
"""
import argparse
import sys
from pathlib import Path

import bsp2port as conv

HERE = Path(__file__).resolve().parent


def section(name, rows):
    return [name, *(' '.join(conv.num(value) for value in row) for row in rows)]


def replace_section(world_path: Path, name, rows):
    lines = world_path.read_text(encoding='utf-8').splitlines()
    replacement = section(name, rows)
    out = []
    i = 0
    replaced = False

    while i < len(lines):
        if lines[i].strip() == name:
            if not replaced:
                out.extend(replacement)
                replaced = True
            i += 1
            while i < len(lines) and not lines[i].startswith('@'):
                i += 1
            continue
        out.append(lines[i])
        i += 1

    if not replaced:
        # Keep the canonical section order used by bsp2port.write_world().
        at = next((i for i, line in enumerate(out) if line.strip() == '@meta'), len(out))
        out[at:at] = replacement

    world_path.write_text('\n'.join(out) + '\n', encoding='utf-8')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('folder', nargs='?', default=str(HERE / 'cstrike' / 'maps'),
                        help='folder to search recursively for source .bsp files (default: dev-tools/cstrike/maps)')
    parser.add_argument('--mod', default=str(conv.ROOT), help='mod folder containing maps/<name>/world.txt')
    args = parser.parse_args()

    folder = Path(args.folder).expanduser()
    mod = Path(args.mod).expanduser()
    if not folder.is_dir():
        parser.error(f'{folder} is not a folder containing source BSPs')

    bsps = sorted(folder.rglob('*.bsp'))
    if not bsps:
        parser.error(f'no .bsp files found below {folder}')

    updated = skipped = 0
    for bsp_path in bsps:
        name = conv.clean_name(bsp_path.stem)
        world_path = mod / 'maps' / name / 'world.txt'
        if not world_path.is_file():
            print(f'{name}: skipped (no existing {world_path})')
            skipped += 1
            continue

        try:
            bsp = conv.Bsp(bsp_path)
            x0, _, _, _, y1, _ = bsp.models[0][:6]
            ox, oy = 64 - x0, y1 + 64
            rows = conv.ambient_rows(bsp, ox, oy)
            rooms = conv.room_rows(bsp, ox, oy)
            replace_section(world_path, '@ambients', rows)
            replace_section(world_path, '@rooms', rooms)
            print(f'{name}: wrote {len(rows)} ambient_generic emitters, {len(rooms)} env_sound rooms')
            updated += 1
        except Exception as exc:
            print(f'{name}: ERROR: {exc}', file=sys.stderr)
            skipped += 1

    print(f'\n{updated} maps updated, {skipped} skipped')
    return 0 if updated else 1


if __name__ == '__main__':
    raise SystemExit(main())
