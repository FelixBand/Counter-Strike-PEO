#!/usr/bin/env python3
"""Stamp every chart with "GoldSrcVersion" so that an update can be forced.

Psych Online compares the charts of the host and the other players. When they differ it offers to verify/repair the mod, which downloads the
update. Changing the number below in every chart is therefore the "everyone must update" switch.

    python dev-tools/bump_chart_version.py            add one to the current version (or start at 1)
    python dev-tools/bump_chart_version.py 5          set it to 5
    python dev-tools/bump_chart_version.py --dry-run  only say what would change
    python dev-tools/bump_chart_version.py 3 path/to/MyMapPack another/mod    only these mod folders

Without folders it handles every mod in the repository (any folder with a data/<song>/<song>.json: Counter-Strike, CS-Addon-example, packs
you put beside them). The number is also written to GOLDSRC_VERSION in bsp2port.py, so charts made by the converter from now on carry it.
"""
import json, re, sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
KEY = 'GoldSrcVersion'


def charts(mods):
    for mod in mods:
        for f in sorted((Path(mod) / 'data').glob('*/*.json')):
            yield f


def current(files):
    best = 0
    for f in files:
        try: song = json.loads(f.read_text(encoding='utf-8')).get('song')
        except (ValueError, OSError): continue
        if isinstance(song, dict) and isinstance(song.get(KEY), int): best = max(best, song[KEY])
    return best


def main():
    args = sys.argv[1:]
    dry = '--dry-run' in args
    args = [a for a in args if a != '--dry-run']
    version = int(args.pop(0)) if args and args[0].lstrip('-').isdigit() else None
    mods = [Path(a) for a in args] or [d for d in sorted(REPO.iterdir()) if (d / 'data').is_dir()]
    files = list(charts(mods))
    if version is None: version = current(files) + 1
    changed = skipped = 0
    for f in files:
        try: chart = json.loads(f.read_text(encoding='utf-8'))
        except (ValueError, OSError):
            print(f'  skipped (not json): {f}'); skipped += 1; continue
        song = chart.get('song') if isinstance(chart, dict) else None
        if not isinstance(song, dict) or 'notes' not in song: continue          # not a chart
        if song.get(KEY) == version: continue
        song[KEY] = version
        if not dry: f.write_text(json.dumps(chart), encoding='utf-8')
        changed += 1
    print(f'{KEY} = {version}: {changed} chart(s) {"would change" if dry else "updated"} in {len(mods)} mod folder(s)'
          + (f', {skipped} skipped' if skipped else ''))
    conv = Path(__file__).with_name('bsp2port.py')
    text = conv.read_text(encoding='utf-8')
    new, n = re.subn(r'^(GOLDSRC_VERSION = )\d+', rf'\g<1>{version}', text, flags=re.M)
    if n and new != text and not dry: conv.write_text(new, encoding='utf-8'); print(f'  bsp2port.py now stamps new charts with {version}')


if __name__ == '__main__':
    main()
