#!/usr/bin/env python3
"""Convert every map in a folder tree.

    python dev-tools/convert_all.py <folder with .bsp/.nav files> <folder with .wad files> [map names...]

Each *.bsp found below the first folder is converted with every WAD found in the second. A report of the WADs the maps ask
for but you did not supply is written to dev-tools/wads_needed.txt: copy those WADs from your Counter-Strike install
(cstrike/ and valve/ folders) next to the others and run again.
"""
import re, subprocess, sys
from pathlib import Path

here = Path(__file__).resolve().parent
src, wads = Path(sys.argv[1]), Path(sys.argv[2])
only = set(sys.argv[3:])
report = {}
for bsp in sorted(src.rglob('*.bsp')):
    if only and bsp.stem not in only:
        continue
    cmd = [sys.executable, str(here / 'bsp2port.py'), str(bsp)]
    for w in sorted(wads.rglob('*.wad')):
        cmd += ['--wad', str(w)]
    print('==', bsp.stem, flush=True)
    r = subprocess.run(cmd, capture_output=True, text=True)
    print(r.stdout[-600:], r.stderr[-400:], flush=True)
    m = re.search(r'WADS_MISSING: (.*)', r.stdout)
    report[bsp.stem] = [w for w in (m.group(1).split(',') if m else []) if w]
lines = []
allw = {}
for name, ws in report.items():
    lines.append(f'{name}: ' + (', '.join(ws) or 'all textures found'))
    for w in ws:
        allw.setdefault(w, []).append(name)
lines += ['', 'WAD -> maps that use it'] + [f'{w}: ' + ', '.join(m) for w, m in sorted(allw.items())]
(here / 'wads_needed.txt').write_text('\n'.join(lines) + '\n')
print('\n'.join(lines))
