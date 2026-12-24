#!/usr/bin/env python3
"""The bots' radio chatter database, converted for the game: BotChatter.db (what a bot can say) and BotProfile.db (who the bots are:
their voice pitch and difficulty) of Counter-Strike 1.6 -> Counter-Strike/gamemodes/counter-strike/chatter_data.lua.

    python dev-tools/bake_chatter.py <BotChatter.db> <BotProfile.db> <cstrike/sound>

It reads the files the way the game does (BotPhraseManager::Initialize, BotProfileManager::Init): "Place" and "Chatter" blocks with
Place / Count / Radio / Important lines and the wav names, and the Default -> Template(s) -> profile inheritance of the profiles. A wav
that is not in <cstrike/sound>/radio/bot (or its cooked/ folder) is skipped, as the game skips files it can not find. The length of each
wav (the time before the next phrase of a statement can start) comes from its header.

The voice lines themselves are converted by bake_sounds.py --bots into sounds/cstrike/radio/bot/<name>.ogg.
"""
import re
import sys
import wave
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / 'Counter-Strike/gamemodes/counter-strike/chatter_data.lua'
DIFFICULTY = ['EASY', 'NORMAL', 'HARD', 'EXPERT']


def tokens(text):
    """SharedParse: whitespace separated words, // starts a comment that runs to the end of the line."""
    out = []
    for line in text.splitlines():
        line = line.split('//', 1)[0]
        out.extend(line.split())
    return out


def find_wav(sound, name):
    for sub in ('radio/bot', 'radio/bot/cooked'):
        p = sound / sub / name
        if p.is_file():
            return p
    return None


def duration(p):
    try:
        with wave.open(str(p)) as w:
            return round(w.getnframes() / w.getframerate(), 3)
    except Exception:
        return 1.0                                   # "Couldn't get duration of phrase": the game assumes a second


def parse_chatter(path, sound):
    t = tokens(Path(path).read_text(errors='ignore'))
    base = ''
    i = 0
    phrases = []                                     # in file order: places first, as the file says
    while i < len(t):
        tok = t[i]
        i += 1
        if tok.lower() == 'basedir':
            base = t[i]
            i += 1
        elif tok.lower() in ('place', 'chatter'):
            ph = dict(name=t[i], place=tok.lower() == 'place', radio=None, important=False, s=[])
            i += 1
            place, count = None, None                # None: ANY / undefined
            while True:
                tok = t[i]
                i += 1
                low = tok.lower()
                if low == 'place':
                    v = t[i]
                    i += 1
                    place = None if v.upper() == 'ANY' else ('UNDEFINED' if v.upper() == 'UNDEFINED' else v)
                elif low == 'count':
                    v = t[i]
                    i += 1
                    count = 4 if v.lower() == 'many' else int(v)
                elif low == 'radio':
                    ph['radio'] = t[i]
                    i += 1
                elif low == 'important':
                    ph['important'] = True
                elif low == 'end':
                    break
                else:
                    name = (base + tok).replace('\\', '/').split('/')[-1]
                    wav = find_wav(sound, name)
                    if wav is None:
                        continue
                    ph['s'].append((Path(name).stem, duration(wav), place, count))
            phrases.append(ph)
    return phrases


def parse_profiles(path):
    t = tokens(Path(path).read_text(errors='ignore'))
    default, templates, profiles = {}, {}, []

    def block(i):
        attrs = {}
        while t[i].lower() != 'end':
            if t[i + 1] == '=':
                key, val = t[i], t[i + 2]
                i += 3
                attrs[key.lower()] = val
            else:
                i += 1
        return attrs, i + 1

    i = 0
    while i < len(t):
        tok = t[i]
        if tok.lower() == 'default':
            attrs, i = block(i + 1)
            default = attrs
        elif tok.lower() == 'template':
            name = t[i + 1]
            attrs, i = block(i + 2)
            templates[name] = attrs
        else:
            # "Elite+Shotgun Crusher": the templates it inherits from, then its own name
            kinds, name = tok.split('+'), t[i + 1]
            attrs, i = block(i + 2)
            a = dict(default)
            for k in kinds:
                a.update(templates.get(k, {}))
            a.update(attrs)
            mask = 0
            for part in a.get('difficulty', 'NORMAL').split('+'):
                if part.upper() in DIFFICULTY:
                    mask |= 1 << DIFFICULTY.index(part.upper())
            profiles.append((name, int(float(a.get('voicepitch', 100))), mask))
    return profiles


def lua_str(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'") + "'"


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    chatter, profile, sound = sys.argv[1], sys.argv[2], Path(sys.argv[3])
    phrases = parse_chatter(chatter, sound)
    profiles = parse_profiles(profile)
    files = {}
    for ph in phrases:
        for stem, dur, _, _ in ph['s']:
            files.setdefault(stem, dur)
    order = sorted(files)
    index = {n: i + 1 for i, n in enumerate(order)}
    out = ['-- (gamemode counter-strike) the bots\' radio chatter: BotChatter.db and the voice pitch of BotProfile.db, written by dev-tools/bake_chatter.py.',
           '-- f: the voice lines (sounds/cstrike/radio/bot/<name>) and their length in seconds; phrases: every Place / Chatter block with its speakables',
           '-- { file, place, count } (place: nil any, false undefined, or a name; count: nil any, or 1-4 where 4 is "many"); profiles: { name, pitch, difficulties }',
           '-- (a bit mask, 1 easy 2 normal 4 hard 8 expert).',
           'CHATTER_DB = { f = {', ]
    out.append('    ' + ', '.join(f'{{{lua_str(n)},{files[n]}}}' for n in order))
    out.append('}, phrases = {')
    for ph in phrases:
        rows = []
        for stem, _, place, count in ph['s']:
            p = 'nil' if place is None else ('false' if place == 'UNDEFINED' else lua_str(place))
            rows.append(f'{{{index[stem]},{p},{"nil" if count is None else count}}}')
        out.append(f'    {{ name = {lua_str(ph["name"])}, place = {"true" if ph["place"] else "false"}, radio = '
                   f'{lua_str(ph["radio"]) if ph["radio"] else "nil"}, important = {"true" if ph["important"] else "false"}, s = {{ ' + ', '.join(rows) + ' } },')
    out.append('}, profiles = {')
    out.append('    ' + ', '.join(f'{{{lua_str(n)},{p},{m}}}' for n, p, m in profiles))
    out.append('} }')
    OUT.write_text('\n'.join(out) + '\n')
    print(f'{len(phrases)} phrases ({sum(len(p["s"]) for p in phrases)} lines, {len(order)} wavs), {len(profiles)} profiles -> {OUT}')


if __name__ == '__main__':
    main()
