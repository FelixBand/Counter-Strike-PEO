"""The logic of Port Studio (studio.py), with no window in it: the window, the command line and other scripts all call this.

The game reads the original game files as they are (engine/raw.lua: Counter-Strike 1.6 / Half-Life 1 for GoldSrc, and the .bsp of Source maps),
so there is nothing to convert. What is left for a tool to do:

    game files    check that the mod has its `cstrike` and `valve` folders, copy them in from a Steam install
    maps          put a .bsp (+ .nav, .wad) in a mod, write its chart (data/<map>/) and its entry in a week file, so it is in Freeplay
    addons        make an addon (a small mod for Psych Online that adds to the Counter-Strike mod: maps, models, sounds, scripts, anything),
                  in the right mods folder, and zip it for sharing

Only the standard library is used here, so the command line works without PyQt6.
"""
import json, os, re, shutil, struct, sys, zipfile
from dataclasses import dataclass, field
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
TEMPLATE = REPO / 'mod-template'
GAME_FOLDERS = ('cstrike', 'valve')
CHART_SECTIONS = 120                                           # as long as the charts of the shipped maps (the song is silent)
DEFAULT_VERSION = 12
COLOR = [200, 170, 110]
# what the game can never use: the compiled game code, Windows icons, installers. Left out when game files are copied.
SKIP_SUFFIX = {'.dll', '.so', '.dylib', '.exe', '.ico', '.icns', '.bat', '.msi', '.pdb'}
SKIP_DIRS = {'dlls', 'cl_dlls'}


class StudioError(Exception):
    """Something the person can fix; the message says what."""


def log_print(msg=''):
    print(msg, flush=True)


# ----- settings --------------------------------------------------------------------------------------------------------------
def settings_path():
    if sys.platform == 'win32':
        base = Path(os.environ.get('APPDATA', Path.home()))
    elif sys.platform == 'darwin':
        base = Path.home() / 'Library' / 'Application Support'
    else:
        base = Path(os.environ.get('XDG_CONFIG_HOME', Path.home() / '.config'))
    return base / 'psych-goldsrc-studio' / 'settings.json'


def load_settings():
    try:
        return json.loads(settings_path().read_text(encoding='utf-8'))
    except Exception:
        return {}


def save_settings(data):
    try:
        p = settings_path()
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(data, indent=1), encoding='utf-8')
    except OSError:
        pass                                                   # settings are a convenience, never a reason to fail


# ----- mods ------------------------------------------------------------------------------------------------------------------
def is_game_mod(path):
    return (Path(path) / 'scripts' / 'counter-strike.lua').is_file()


def looks_like_mod(path):
    p = Path(path)
    return p.is_dir() and ((p / 'pack.json').is_file() or (p / 'weeks').is_dir() or is_game_mod(p))


def valid_name(name):
    return bool(re.fullmatch(r'[a-z0-9_-]+', name or ''))


def clean_name(text):
    return re.sub(r'[^a-z0-9_-]+', '_', str(text).lower()).strip('_')


@dataclass
class Mod:
    path: Path
    name: str = ''
    is_game: bool = False

    def label(self):
        return f"{self.path.name}  ({'the Counter-Strike mod' if self.is_game else 'addon'})"


def describe_mod(path):
    path = Path(path).resolve()
    name = path.name
    try:
        name = json.loads((path / 'pack.json').read_text(encoding='utf-8')).get('name', name)
    except Exception:
        pass
    return Mod(path, name, is_game_mod(path))


def find_mods(extra=(), roots_extra=()):
    """Mod folders worth offering: the ones next to this checkout, Psych Online's mods/ folder when the app sits near it (and the one
    that was picked: roots_extra), and any used before."""
    roots = [REPO, *map(Path, roots_extra)]
    for start in (HERE, Path(sys.executable).resolve().parent, Path.cwd()):
        for p in [start, *start.parents][:5]:
            if p.name.lower() == 'mods':
                roots.append(p)
                break
            if (p / 'mods').is_dir():
                roots.append(p / 'mods')
                break
    found, seen = [], set()
    candidates = [d for r in roots if r.is_dir() for d in sorted(r.iterdir())] + [Path(e) for e in extra]
    for d in candidates:
        try:
            ok = d.resolve() not in seen and looks_like_mod(d) and d.name != 'mod-template'
        except OSError:
            continue
        if ok:
            seen.add(d.resolve())
            found.append(describe_mod(d))
    found.sort(key=lambda m: (not m.is_game, m.path.name.lower()))
    return found


def game_mod():
    """The Counter-Strike mod (it has the game script). Used for the maps it already comes with."""
    for d in (REPO / 'Counter-Strike', *(m.path for m in find_mods() if m.is_game)):
        if is_game_mod(d):
            return Path(d)
    return None


def shipped_maps():
    """Maps the Counter-Strike mod comes with (weeks/cs.json): their charts and Freeplay entries are already there."""
    gm = game_mod()
    if not gm:
        return set()
    try:
        return {s[0] for s in json.loads((gm / 'weeks' / 'cs.json').read_text(encoding='utf-8')).get('songs', [])}
    except Exception:
        return set()


# ----- the game files (cstrike / valve) ------------------------------------------------------------------------------------------
def count_files(folder, pattern):
    try:
        return sum(1 for _ in Path(folder).glob(pattern))
    except OSError:
        return 0


@dataclass
class FolderStatus:
    name: str
    path: Path
    exists: bool
    maps: int = 0
    wads: int = 0
    models: int = 0
    sounds: int = 0
    notes: list = field(default_factory=list)

    @property
    def ok(self):
        return self.exists and not self.notes

    def summary(self):
        if not self.exists:
            return 'not found'
        return f'{self.maps} maps, {self.wads} texture files, {self.models} models, {self.sounds} sounds'


def folder_status(mod):
    """What the mod has of the original game folders. The Counter-Strike mod needs both; an addon needs none of them (it uses the
    mod's), except for what it adds."""
    mod = Path(mod)
    out = []
    for name in GAME_FOLDERS:
        d = mod / name
        st = FolderStatus(name, d, d.is_dir())
        if st.exists:
            st.maps = count_files(d / 'maps', '*.bsp')
            st.wads = count_files(d, '*.wad')
            st.models = count_files(d / 'models', '*.mdl')
            st.sounds = count_files(d / 'sound', '**/*.wav')
            if name == 'cstrike':
                if not st.wads:
                    st.notes.append('no .wad texture files: map walls will be a flat colour')
                if not (d / 'models' / 'p_ak47.mdl').is_file() and is_game_mod(mod):
                    st.notes.append('weapon models are missing (models/p_ak47.mdl)')
                if not st.maps:
                    st.notes.append('there are no maps in cstrike/maps')
            if name == 'valve' and not (d / 'halflife.wad').is_file():
                st.notes.append('halflife.wad is missing')
        out.append(st)
    return out


def steam_roots():
    roots = []
    if sys.platform == 'win32':
        for env in ('PROGRAMFILES(X86)', 'PROGRAMFILES'):
            if os.environ.get(env):
                roots.append(Path(os.environ[env]) / 'Steam')
        roots += [Path(f'{d}:/{x}') for d in 'CDEF' for x in ('SteamLibrary', 'Steam', 'Games')]
    elif sys.platform == 'darwin':
        roots.append(Path.home() / 'Library/Application Support/Steam')
    else:
        roots += [Path.home() / '.steam/steam', Path.home() / '.local/share/Steam', Path.home() / '.var/app/com.valvesoftware.Steam/.local/share/Steam']
    return roots


def find_installs():
    """Folders that hold a `cstrike` (and usually `valve`) folder, in the usual Steam places."""
    out = []
    for s in steam_roots():
        for game in ('Half-Life', 'Counter-Strike', 'Counter-Strike 1.6', 'Half-Life 1'):
            for base in (s / 'steamapps' / 'common' / game, s / game):
                if (base / 'cstrike').is_dir() and base not in out:
                    out.append(base)
    return out


def resolve_install(src):
    """The person may pick the install folder, or the cstrike / valve folder itself. Returns {'cstrike': Path, 'valve': Path} for what exists."""
    src = Path(src)
    if src.name.lower() in GAME_FOLDERS and src.is_dir():
        found = {src.name.lower(): src}
        sibling = src.parent / ('valve' if src.name.lower() == 'cstrike' else 'cstrike')
        if sibling.is_dir():
            found[sibling.name] = sibling
        return found
    found = {n: src / n for n in GAME_FOLDERS if (src / n).is_dir()}
    if not found:
        raise StudioError(f'{src} has no cstrike or valve folder. Pick the folder of your Counter-Strike 1.6 (or Half-Life) install: the one that contains "cstrike".')
    return found


def import_game_folders(src, mod, log=log_print, progress=None, cancelled=lambda: False):
    """Copy `cstrike` and `valve` from an install into the mod. Files that are already there with the same size are kept, so it can be run again.
    progress(done, total) is called now and then. Returns the number of files copied."""
    mod = Path(mod)
    found = resolve_install(src)
    files = []
    for name, d in found.items():
        if d.resolve() == (mod / name).resolve():
            raise StudioError(f'{d} is already the mod\'s {name} folder.')
        for root, dirs, names in os.walk(d):
            dirs[:] = [x for x in dirs if x.lower() not in SKIP_DIRS]
            for f in names:
                if Path(f).suffix.lower() not in SKIP_SUFFIX:
                    p = Path(root) / f
                    files.append((p, mod / name / p.relative_to(d)))
    copied = 0
    for i, (a, b) in enumerate(files):
        if cancelled():
            log('stopped')
            break
        try:
            if not (b.is_file() and b.stat().st_size == a.stat().st_size):
                b.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(a, b)
                copied += 1
        except OSError as e:
            raise StudioError(f'could not copy {a.name}: {e}')
        if progress and (i % 40 == 0 or i == len(files) - 1):
            progress(i + 1, len(files))
    log(f'{copied} files copied, {len(files) - copied} were already there ({", ".join(found)}).')
    return copied


# ----- reading a .bsp ----------------------------------------------------------------------------------------------------------
def read_entities(bsp):
    """(version, list of {key: value}) of the entity lump of a GoldSrc map (version 30) or a Source map (VBSP 19 to 21). Raises StudioError for
    anything else."""
    bsp = Path(bsp)
    try:
        with open(bsp, 'rb') as f:
            head = f.read(8)
            if len(head) < 8:
                raise StudioError(f'{bsp.name} is not a map (too small).')
            version, off = struct.unpack('<ii', head)
            if head[:4] == b'VBSP':
                version = off                                  # (VBSP, version, then the lumps: the entities are the first)
                if not 19 <= version <= 21:
                    raise StudioError(f'{bsp.name} is a Source map of version {version}; versions 19 to 21 (CS:S, HL2, Portal...) are read.')
                off, length, _, four = struct.unpack('<iiii', f.read(16))
                if four:
                    raise StudioError(f'{bsp.name} is compressed (a console map); it can not be read.')
            elif version != 30:
                raise StudioError(f'{bsp.name} is not a map this game reads (BSP version {version}: GoldSrc is 30, Source is VBSP 19 to 21).')
            else:
                length = struct.unpack('<i', f.read(4))[0]
            f.seek(off)
            text = f.read(length).decode('latin-1', 'replace')
    except OSError as e:
        raise StudioError(f'{bsp.name} could not be read ({e}).')
    ents = []
    for block in re.findall(r'\{([^{}]*)\}', text):
        ents.append(dict(re.findall(r'"([^"]*)"\s+"([^"]*)"', block)))
    return version, ents


@dataclass
class MapInfo:
    bsp: Path
    name: str = ''
    kind: str = 'sandbox'
    wads: list = field(default_factory=list)
    spawns: int = 0
    title: str = ''
    engine: str = 'goldsrc'                                    # or 'source'


def inspect_bsp(bsp):
    bsp = Path(bsp)
    version, ents = read_entities(bsp)
    classes = [e.get('classname', '') for e in ents]
    has = lambda *names: any(c in names for c in classes)
    if has('func_bomb_target', 'info_bomb_target'):
        kind = 'bomb'
    elif has('hostage_entity', 'monster_scientist', 'func_hostage_rescue', 'info_hostage_rescue'):
        kind = 'hostage'
    elif has('info_vip_start', 'func_vip_safetyzone'):
        kind = 'vip'
    elif has('func_escapezone'):
        kind = 'escape'
    elif has('func_buyzone') or (has('info_player_start') and has('info_player_deathmatch')):
        kind = 'elim'
    else:
        kind = 'sandbox'
    world = next((e for e in ents if e.get('classname') == 'worldspawn'), {})
    wads = [re.split(r'[\\/]', w.strip())[-1].lower() for w in world.get('wad', '').split(';') if w.strip()]
    spawns = sum(1 for c in classes if c.startswith('info_player_') or c in ('info_spawn', 'info_ctfspawn'))
    return MapInfo(bsp, clean_name(bsp.stem), kind, wads, spawns, world.get('message', ''), 'goldsrc' if version == 30 else 'source')


# ----- charts, week files ----------------------------------------------------------------------------------------------------
def chart_version(mod):
    """The "GoldSrcVersion" the charts of this mod (or of the game mod) have: a new chart gets the same, so nobody is asked to update for nothing."""
    best = 0
    for base in (Path(mod), game_mod()):
        for f in sorted((base / 'data').glob('*/*.json')) if base and (base / 'data').is_dir() else []:
            try:
                song = json.loads(f.read_text(encoding='utf-8')).get('song')
            except (ValueError, OSError):
                continue
            if isinstance(song, dict) and isinstance(song.get('GoldSrcVersion'), int):
                best = max(best, song['GoldSrcVersion'])
        if best:
            break
    return best or DEFAULT_VERSION


def make_chart(name, version):
    """An empty chart. The "song" is only the way a map gets started."""
    section = {'sectionNotes': [], 'sectionBeats': 4, 'typeOfSection': 0, 'mustHitSection': True, 'gfSection': False, 'bpm': 120,
               'changeBPM': False, 'altAnim': False}
    return json.dumps({'song': {'song': name, 'notes': [section] * CHART_SECTIONS, 'events': [], 'bpm': 120, 'needsVoices': False, 'speed': 1,
                                'offset': 0, 'player1': 'bf', 'player2': 'bf', 'gfVersion': 'gf', 'stage': 'bl', 'arrowSkin': '', 'splashSkin': '',
                                'validScore': False, 'GoldSrcVersion': version}}, separators=(', ', ': '))


BLANK_STAGE = {'directory': '', 'defaultZoom': 1, 'isPixelStage': False, 'boyfriend': [770, 100], 'girlfriend': [400, 130], 'opponent': [100, 100],
               'hide_girlfriend': True, 'camera_boyfriend': [0, 0], 'camera_opponent': [0, 0], 'camera_girlfriend': [0, 0], 'camera_speed': 1}


def week_files(mod):
    d = Path(mod) / 'weeks'
    return sorted(d.glob('*.json')) if d.is_dir() else []


def own_week(mod):
    """The week file a map of the mod goes in. The Counter-Strike mod: weeks/cstrike-maps.json (the game keeps that one up to date too).
    An addon: its first week file."""
    mod = Path(mod)
    if is_game_mod(mod):
        return mod / 'weeks' / 'cstrike-maps.json'
    files = week_files(mod)
    return files[0] if files else mod / 'weeks' / f'{clean_name(mod.name) or "maps"}.json'


def new_week(mod):
    mod = Path(mod)
    if is_game_mod(mod):
        return {'storyName': 'Counter-Strike maps', 'weekName': 'cstrike-maps', 'hideStoryMode': True, 'hideFreeplay': False, 'weekBackground': 'black',
                'startUnlocked': True, 'weekCharacters': ['', '', ''], 'difficulties': 'Normal', 'songs': []}
    slug = clean_name(mod.name) or 'maps'
    return {'storyName': describe_mod(mod).name, 'hideFreeplay': False, 'weekBackground': 'black', 'startUnlocked': True,
            'weekCharacters': ['', '', ''], 'hideStoryMode': True, 'weekName': slug, 'difficulties': 'Normal', 'songs': []}


def week_entry(mod, name):
    return [name, 'cstrike' if is_game_mod(mod) else 'hlmod', list(COLOR)]


def read_week(path, mod):
    try:
        return json.loads(Path(path).read_text(encoding='utf-8'))
    except OSError:
        return new_week(mod)
    except ValueError:
        raise StudioError(f'{Path(path).name} is not valid JSON: fix or delete it, then try again.')


def write_json(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=1), encoding='utf-8')


def add_to_week(mod, name):
    path = own_week(mod)
    week = read_week(path, mod)
    songs = week.setdefault('songs', [])
    if not any(s and s[0] == name for s in songs):
        songs.append(week_entry(mod, name))
        songs.sort(key=lambda s: s[0])
    write_json(path, week)
    return path


# ----- maps ------------------------------------------------------------------------------------------------------------------
@dataclass
class InstalledMap:
    name: str
    shipped: bool                                              # one of the maps the Counter-Strike mod comes with
    bots: bool
    chart: bool
    listed: bool                                               # has a line in a week file (shows in Freeplay)
    kind: str = '?'


def listed_maps(mod):
    names = set()
    for w in week_files(mod):
        try:
            names.update(s[0] for s in json.loads(w.read_text(encoding='utf-8')).get('songs', []) if s)
        except (ValueError, OSError):
            pass
    return names


def list_maps(mod):
    mod = Path(mod)
    ship = shipped_maps()
    listed = listed_maps(mod)
    out = []
    for bsp in sorted((mod / 'cstrike' / 'maps').glob('*.bsp')):
        name = bsp.stem.lower()
        try:
            kind = inspect_bsp(bsp).kind
        except StudioError:
            kind = 'unreadable'
        out.append(InstalledMap(name, name in ship, bsp.with_suffix('.nav').is_file(), (mod / 'data' / name / f'{name}.json').is_file(),
                                name in listed or name in ship, kind))
    return out


def find_nav(bsp):
    for f in Path(bsp).parent.iterdir():
        if f.suffix.lower() == '.nav' and f.stem.lower() == Path(bsp).stem.lower():
            return f
    return None


def iter_wads(folder):
    try:
        return [f for f in Path(folder).iterdir() if f.suffix.lower() == '.wad']      # (.WAD too: a file system can be case sensitive)
    except OSError:
        return []


def game_bases(mod):
    """The mod itself and every Counter-Strike mod it can lean on: an addon needs no texture file that the Counter-Strike mod already has."""
    mod = Path(mod)
    bases = [mod, game_mod(), mod.parent / 'Counter-Strike', *(m.path for m in find_mods() if m.is_game)]
    out, seen = [], set()
    for b in bases:
        if b and Path(b).is_dir() and Path(b).resolve() not in seen:
            seen.add(Path(b).resolve())
            out.append(Path(b))
    return out


def find_wads(needed, bsp, mod, extra_dirs=()):
    """The WADs a map asks for. Skips the ones the mod already has. Returns (to_copy, already_there, missing)."""
    have = {f.name.lower() for b in game_bases(mod) for n in GAME_FOLDERS for f in iter_wads(b / n)}

    dirs = []
    p = Path(bsp).resolve().parent
    for d in [p, *list(p.parents)[:3]]:
        dirs += [d, d / 'cstrike', d / 'valve', d / 'wads']
    dirs += [Path(d) for d in extra_dirs] + [i / 'cstrike' for i in find_installs()] + [i / 'valve' for i in find_installs()]
    index = {}
    for d in dirs:
        for f in iter_wads(d):
            index.setdefault(f.name.lower(), f)
    copy = [index[n] for n in needed if n not in have and n in index]
    there = [n for n in needed if n in have]
    missing = [n for n in needed if n not in have and n not in index]
    return copy, there, missing


def add_map(bsp, mod, nav=None, wad_dirs=(), name=None, log=log_print):
    """Put a map in a mod and in Freeplay. Returns a dict: name, kind, warnings (a list of sentences for the person)."""
    bsp, mod = Path(bsp), Path(mod)
    if not looks_like_mod(mod):
        raise StudioError(f'{mod} is not a mod folder.')
    info = inspect_bsp(bsp)                                    # (raises for a map the game cannot read)
    name = clean_name(name or info.name)
    if not valid_name(name):
        raise StudioError(f'"{bsp.stem}" cannot be turned into a map name (letters, digits, _ and - only).')
    warn = []
    ship = shipped_maps()
    if not is_game_mod(mod) and name in ship:
        raise StudioError(f'The Counter-Strike mod already has a map called "{name}". Rename the file to something else (an addon with the same name would clash).')
    maps = mod / 'cstrike' / 'maps'
    maps.mkdir(parents=True, exist_ok=True)
    dst = maps / f'{name}.bsp'
    if bsp.resolve() != dst.resolve():
        shutil.copyfile(bsp, dst)
    log(f'map: {dst.relative_to(mod)}')
    nav = Path(nav) if nav else find_nav(bsp)
    if info.engine == 'source':
        nav = None
        warn.append('This is a Source map. It is drawn and walkable, but its materials (VTF/VMT) are not read yet: every surface gets a similar texture '
                    'from the Half-Life / Counter-Strike files. Displacements (terrain), static props and Source .nav files (bots) are not supported yet.')
    elif nav and nav.is_file():
        if nav.resolve() != (maps / f'{name}.nav').resolve():
            shutil.copyfile(nav, maps / f'{name}.nav')
        log(f'bots: {name}.nav')
    else:
        warn.append('There is no .nav file next to the map, so it has no bots. Counter-Strike 1.6 writes one in cstrike/maps when you play the map there with bots.')
    txt = bsp.with_suffix('.txt')
    if txt.is_file() and txt.resolve() != (maps / f'{name}.txt').resolve():
        shutil.copyfile(txt, maps / f'{name}.txt')
    copy, there, missing = find_wads(info.wads, bsp, mod, wad_dirs)
    for w in copy:
        if w.resolve() != (mod / 'cstrike' / w.name).resolve():
            shutil.copyfile(w, mod / 'cstrike' / w.name)
        log(f'textures: {w.name}')
    if there:
        log('textures already in the mod: ' + ', '.join(there))
    if missing:
        warn.append('Texture files not found: ' + ', '.join(missing) + '. Walls that use them are a flat colour. Put those .wad files in this mod\'s cstrike folder.')
    if name in ship and is_game_mod(mod):
        log(f'"{name}" is one of the maps the mod comes with: only its files were replaced.')
    else:
        chart = mod / 'data' / name / f'{name}.json'
        chart.parent.mkdir(parents=True, exist_ok=True)
        if not chart.is_file():
            chart.write_text(make_chart(name, chart_version(mod)), encoding='utf-8')
        log(f'chart: {chart.relative_to(mod)}')
        if not is_game_mod(mod):
            install_loader(mod, name)
            if not (mod / 'stages' / 'bl.json').is_file():
                write_json(mod / 'stages' / 'bl.json', BLANK_STAGE)
        week = add_to_week(mod, name)
        log(f'Freeplay: {week.relative_to(mod)}')
    return {'name': name, 'kind': info.kind, 'warnings': warn, 'info': info}


def template_file(*parts):
    """A file of mod-template/ if this checkout has it, else None."""
    f = TEMPLATE.joinpath(*parts)
    return f if f.is_file() else None


def install_loader(mod, name):
    """An addon starts the game through data/<map>/load-cs.lua (the same file for every map)."""
    import studio_assets
    src = template_file('data', 'my_map', 'load-cs.lua')
    text = src.read_text(encoding='utf-8') if src else studio_assets.LOADER
    dst = Path(mod) / 'data' / name / 'load-cs.lua'
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(text, encoding='utf-8', newline='\n')


def remove_map(mod, name):
    """Take a map out of a mod: its chart folder, its Freeplay entry and (not the Counter-Strike mod's own) its files."""
    mod = Path(mod)
    if not valid_name(name):
        raise StudioError(f'"{name}" is not a map name.')
    if name in shipped_maps():
        raise StudioError(f'"{name}" is one of the maps the Counter-Strike mod comes with; it is not removed here.')
    gone = []
    if (mod / 'data' / name).is_dir():
        shutil.rmtree(mod / 'data' / name)
        gone.append(f'data/{name}')
    for ext in ('.bsp', '.nav', '.txt'):
        f = mod / 'cstrike' / 'maps' / f'{name}{ext}'
        if f.is_file():
            f.unlink()
            gone.append(f'cstrike/maps/{name}{ext}')
    for wk in week_files(mod):
        w = read_week(wk, mod)
        keep = [s for s in w.get('songs', []) if s and s[0] != name]
        if len(keep) != len(w.get('songs', [])):
            w['songs'] = keep
            write_json(wk, w)
            gone.append(f'weeks/{wk.name}')
    return gone


def register_existing(mod, log=log_print):
    """Give every map that is in cstrike/maps but not yet in Freeplay a chart and a week entry (the game does this when a map starts;
    this does it right now). Returns the names."""
    mod = Path(mod)
    ship, listed, done = shipped_maps(), listed_maps(mod), []
    for m in list_maps(mod):
        if (m.shipped and is_game_mod(mod)) or m.kind == 'unreadable' or not valid_name(m.name):
            continue
        if m.listed and m.chart:
            continue
        add_map(mod / 'cstrike' / 'maps' / f'{m.name}.bsp', mod, log=lambda *_: None)
        done.append(m.name)
    return done


# ----- Psych Online's mods folder ---------------------------------------------------------------------------------------------
# The game is `PsychOnline.exe` (Windows), `PsychOnline` (Linux) or `PsychOnline.app` (Mac), and it reads mods from a `mods` folder next to it.
# People point at all sorts of things (the exe, the zip they unpacked, the Downloads folder, a mod inside mods, a typo with quotes), so
# resolve_mods_folder() accepts any of them and works out the mods folder; find_psych_online() looks in the usual places.
ENGINE_NAMES = {'psychonline.exe', 'psychonline', 'psychonline.app', 'psych online.exe', 'psych online', 'psychengine.exe', 'psychengine'}
SEARCH_WORDS = ('psych', 'funkin', 'fnf', 'friday', 'online')


@dataclass
class ModsFolder:
    path: Path                     # the mods folder (it may not exist yet: it is made when something is created in it)
    game: object = None            # the folder with PsychOnline.exe, if it was seen
    sure: bool = False             # PsychOnline itself was seen (not just a folder called mods)
    note: str = ''                 # a sentence for the person

    def mods_inside(self):
        try:
            return sum(1 for d in self.path.iterdir() if looks_like_mod(d))
        except OSError:
            return 0

    def has_counter_strike(self):
        try:
            return any(is_game_mod(d) for d in self.path.iterdir())
        except OSError:
            return False


def engine_here(d):
    """Is this the folder of Psych Online (its exe, or the files that always sit beside it)?"""
    try:
        entries = list(Path(d).iterdir())
    except OSError:
        return False
    names = {p.name.lower() for p in entries}
    # (a folder that is called PsychOnline is not the program; a .app is a folder and is)
    exe = any(p.name.lower() in ENGINE_NAMES and (p.is_file() or p.suffix.lower() == '.app') for p in entries)
    return exe or ('lime.ndll' in names and 'assets' in names)


def _mods_dir_of(game):
    """game/mods, spelled the way it is on disk (Mods on a case-sensitive disk), else the plain name."""
    try:
        for d in Path(game).iterdir():
            if d.is_dir() and d.name.lower() == 'mods':
                return d
    except OSError:
        pass
    return Path(game) / 'mods'


def _children(d, limit=300):
    try:
        return [c for c in sorted(Path(d).iterdir()) if c.is_dir()][:limit]
    except OSError:
        return []


def resolve_mods_folder(picked):
    """Whatever the person gave (the mods folder, the Psych Online folder or its exe, a mod inside mods, a folder above it, a zip...):
    the ModsFolder it means. Raises StudioError with what to do when it can not be told."""
    text = str(picked or '').strip().strip('"\'').strip()
    if not text:
        raise StudioError('Pick the folder where Psych Online is (the one with PsychOnline.exe in it).')
    p = Path(text).expanduser()
    if p.suffix.lower() in ('.zip', '.7z', '.rar') and p.is_file():
        raise StudioError('That is a compressed file. Unpack it first (right click, Extract all), then pick the folder it made.')
    if p.is_file():
        p = p.parent
    if not p.exists():
        raise StudioError(f'{p} does not exist. Check the spelling, or use Browse...')
    p = p.resolve()
    # a Mac app is a folder: its mods live inside it
    for a in (p, *p.parents):
        if a.suffix.lower() == '.app':
            for m in sorted(a.rglob('mods'))[:1] if a.is_dir() else []:
                if m.is_dir():
                    return ModsFolder(m, m.parent, True, f'Found Psych Online ({a.name}).')
            raise StudioError(f'There is no mods folder inside {a.name}. Start Psych Online once, or make a folder called mods next to it.')
    chain = [p, *p.parents][:5]
    for a in chain:                                            # a mods folder, or something inside one
        if a.name.lower() == 'mods' and a.is_dir():
            sure = engine_here(a.parent)
            return ModsFolder(a, a.parent if sure else None, sure,
                              'Found Psych Online\'s mods folder.' if sure else 'This is a folder called mods. (PsychOnline.exe is not next to it, so check that it is the right one.)')
    for a in chain:                                            # the Psych Online folder, or a folder inside it (assets, plugins...)
        if engine_here(a):
            m = _mods_dir_of(a)
            return ModsFolder(m, a, True, 'Found Psych Online.' + ('' if m.is_dir() else ' It has no mods folder yet, one is made when you create a mod.'))
    hits = []                                                  # a folder above it: Downloads, Desktop, the unpacked zip...
    for c in _children(p):
        if engine_here(c):
            hits.append(c)
        else:                                                  # (Games/PsychOnline, Downloads/PsychOnline-win/PsychOnline)
            hits += [g for g in _children(c, 80) if engine_here(g)]
            if any(w in c.name.lower() for w in SEARCH_WORDS):
                hits += [h for g in _children(c, 20) for h in _children(g, 20) if engine_here(h)]
    if hits:
        hits.sort(key=lambda d: (not _mods_dir_of(d).is_dir(), -d.stat().st_mtime))
        m = _mods_dir_of(hits[0])
        return ModsFolder(m, hits[0], True, f'Found Psych Online in {hits[0].name}.' + (' (There are more; pick the one you play from if this is not it.)' if len(hits) > 1 else ''))
    if (p / 'mods').is_dir():
        return ModsFolder(p / 'mods', None, False, 'This has a mods folder but PsychOnline.exe was not found beside it.')
    if sum(1 for d in _children(p) if looks_like_mod(d)) >= 1:
        return ModsFolder(p, None, False, 'This looks like a folder of mods (PsychOnline.exe is not beside it).')
    raise StudioError('Psych Online was not found there. Pick the folder that has PsychOnline.exe in it (or the folder called mods next to it).')


def find_psych_online(saved=()):
    """ModsFolders of the Psych Online installs found in the usual places, the one to use first."""
    bases = [Path(x) for x in saved]
    bases += [REPO.parent, REPO.parent.parent, HERE.parent, Path(sys.executable).resolve().parent, Path.cwd()]
    home = Path.home()
    for n in ('Desktop', 'Downloads', 'Documents', 'Games', 'Applications', ''):
        bases.append(home / n if n else home)
    if sys.platform == 'win32':
        for d in 'CDEFG':
            bases += [Path(f'{d}:/'), Path(f'{d}:/Games'), Path(f'{d}:/Program Files'), Path(f'{d}:/Program Files (x86)')]
        bases += [Path(os.environ.get(v, 'C:/')) for v in ('LOCALAPPDATA', 'APPDATA')]
    else:
        bases += [Path('/opt'), Path('/Applications'), home / '.local/share', home / '.local/opt']
    seen, found = set(), []

    def check(d):
        try:
            key = d.resolve()
            if key in seen or not d.is_dir():
                return
            seen.add(key)
            if engine_here(d):
                found.append(d)
        except OSError:
            pass

    for b in bases:
        check(b)
        for c in _children(b):
            check(c)
            if any(w in c.name.lower() for w in SEARCH_WORDS):
                for g in _children(c, 60):
                    check(g)
                    if any(w in g.name.lower() for w in SEARCH_WORDS):
                        for h in _children(g, 30):
                            check(h)
    found.sort(key=lambda d: (not _mods_dir_of(d).is_dir(), -d.stat().st_mtime))
    out = []
    for d in found:
        m = _mods_dir_of(d)
        out.append(ModsFolder(m, d, True, ''))
    return out


def safe_folder_name(text):
    """A folder name Psych Online is happy with: letters, digits, - and _ (a space or a dot breaks the download of a zip). '' if nothing is left."""
    return re.sub(r'[^A-Za-z0-9_-]+', '_', str(text or '').strip()).strip('_')


def free_name(parent, name):
    """name, or name_2, name_3... when that folder is there already (in any spelling: Windows does not tell Abc and abc apart)."""
    try:
        taken = {d.name.lower() for d in Path(parent).iterdir()}
    except OSError:
        taken = set()
    out, n = name, 1
    while out.lower() in taken:
        n += 1
        out = f'{name}_{n}'
    return out


def create_mod(mods, name, title=None, description=None):
    """Make a new addon (a mod that adds to the Counter-Strike mod, which supplies the game) in Psych Online's mods folder (a ModsFolder or a path).
    The name may be anything typed ("My cool maps!" gives the folder My_cool_maps and keeps the words as the title). Returns its path."""
    folder = mods.path if isinstance(mods, ModsFolder) else Path(mods)
    typed = str(name or '').strip()
    safe = safe_folder_name(typed)
    if not safe:
        raise StudioError('Give the mod a name (letters and digits).')
    if safe.lower() in ('mods', 'counter-strike'):
        raise StudioError(f'"{safe}" would be confused with something else. Pick another name.')
    try:
        folder.mkdir(parents=True, exist_ok=True)
    except OSError as e:
        raise StudioError(f'The folder {folder} can not be made ({e.strerror or e}). Pick another place.')
    probe = folder / '.studio_write_test'
    try:
        probe.write_text('x')
        probe.unlink()
    except OSError:
        raise StudioError(f'This program may not write in {folder}. If it is in Program Files, move Psych Online to a folder like C:\\Games, or run Studio as administrator.')
    if REPO in (folder, *folder.parents) and folder.name == 'mod-template':
        raise StudioError('That is the template itself. Pick the mods folder of Psych Online.')
    final = free_name(folder, safe)
    p = new_addon(folder, final, title or (typed if typed != final else None), description)
    (p / 'cstrike' / 'maps').mkdir(parents=True, exist_ok=True)
    tut = TEMPLATE / 'ADDON_TUTORIAL.md'
    if tut.is_file():
        shutil.copyfile(tut, p / 'ADDON_TUTORIAL.md')
    return p


# ----- addons -------------------------------------------------------------------------------------------------------------
def new_addon(parent, name, title=None, description=None):
    """An empty addon: pack.json (the file Psych Online reads), a week file, the blank stage and the Freeplay icon. Returns its path."""
    if not re.fullmatch(r'[A-Za-z0-9_-]+', name or ''):
        raise StudioError('An addon\'s folder name can only have letters, digits, - and _ (no spaces or dots: Psych Online names a download after the zip).')
    p = Path(parent) / name
    if p.exists() and any(p.iterdir()):
        raise StudioError(f'{p} already exists and is not empty.')
    p.mkdir(parents=True, exist_ok=True)
    write_json(p / 'pack.json', {'name': title or name, 'description': description or 'An addon for the Counter-Strike port for Psych Online. Needs the Counter-Strike mod.',
                                 'restart': False, 'runsGlobally': True, 'color': [255, 120, 40]})
    write_json(p / 'stages' / 'bl.json', BLANK_STAGE)
    write_json(own_week(p), new_week(p))
    import base64, studio_assets
    icon = template_file('images', 'icons', 'icon-hlmod.png')
    (p / 'images' / 'icons').mkdir(parents=True, exist_ok=True)
    (p / 'images' / 'icons' / 'icon-hlmod.png').write_bytes(icon.read_bytes() if icon else base64.b64decode(studio_assets.ICON))
    install_lumod(p)
    return p


LUMOD_STATES = ('MainMenuState', 'FreeplayState', 'RoomState')


def lumod_text():
    import studio_assets
    t = template_file('lumod', 'MainMenuState.lua')
    return t.read_text(encoding='utf-8').replace('\r\n', '\n') if t else studio_assets.LUMOD


def lumod_skins_text():
    import studio_assets
    t = template_file('lumod', 'SkinsState.lua')
    return t.read_text(encoding='utf-8').replace('\r\n', '\n') if t else studio_assets.LUMOD_SKINS


def install_lumod(pack):
    """lumod/<State>.lua: when the Counter-Strike mod is not installed, Psych Online offers to download it (needs a build with lumod)."""
    d = Path(pack) / 'lumod'
    d.mkdir(parents=True, exist_ok=True)
    for st in LUMOD_STATES:
        (d / f'{st}.lua').write_text(lumod_text(), encoding='utf-8', newline='\n')
    (d / 'SkinsState.lua').write_text(lumod_skins_text(), encoding='utf-8', newline='\n')   # the character-model menu instead of the skin menu


def pack_models(mod):
    """The names of the player models an addon carries: cstrike/models/player/<name>/<name>.mdl, and the lines of data/models.txt."""
    mod, names = Path(mod), set()
    for sub in ('cstrike', 'valve', ''):
        base = mod / sub / 'models' / 'player' if sub else mod / 'models' / 'player'
        for f in base.glob('*/*.mdl') if base.is_dir() else []:
            if f.stem.lower() == f.parent.name.lower():
                names.add(f.stem.lower())
    try:
        for line in (mod / 'data' / 'models.txt').read_text(encoding='utf-8').splitlines():
            n = line.split('|')[0].strip().lower()
            if n and not n.startswith('#'):
                names.add(n)
    except OSError:
        pass
    return sorted(n for n in names if valid_name(n))


def skin_stand_in():
    anims = [{'anim': a, 'name': n, 'fps': 24, 'loop': False, 'indices': [], 'offsets': [0, 0]} for a, n in
             (('idle', 'BF idle dance'), ('singLEFT', 'BF NOTE LEFT0'), ('singDOWN', 'BF NOTE DOWN0'), ('singUP', 'BF NOTE UP0'), ('singRIGHT', 'BF NOTE RIGHT0'))]
    return json.dumps({'animations': anims, 'no_antialiasing': False, 'image': 'characters/BOYFRIEND', 'position': [0, 350], 'healthicon': 'bf',
                       'flip_x': True, 'healthbar_colors': [49, 176, 209], 'camera_position': [0, 0], 'sing_duration': 4, 'scale': 1,
                       'speaker': 'gf'}, indent='\t')


def ensure_skin_stand_ins(mod):
    """Wearing a model of an addon in the model menu also makes it the player's Psych Online skin (lumod/SkinsState.lua), so the lobby gets everybody the
    addon. A skin is a character: characters/cs_<model>.json, a plain Boyfriend that the lobby shows. The menu writes it when a model is worn; this
    makes sure an addon that is shared has them all. Returns the names added."""
    mod, added = Path(mod), []
    if is_game_mod(mod):
        return added
    for name in pack_models(mod):
        f = mod / 'characters' / f'cs_{name}.json'
        if not f.is_file():
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(skin_stand_in(), encoding='utf-8')
            added.append(name)
    return added


def zip_addon(mod, dest=None, url=None):
    """Zip an addon the way Psych Online wants it: <folder>.zip with the folder at its top."""
    mod = Path(mod).resolve()
    if is_game_mod(mod):
        raise StudioError('That is the Counter-Strike mod itself, not an addon.')
    if not re.fullmatch(r'[A-Za-z0-9_-]+', mod.name):
        raise StudioError(f'The folder name "{mod.name}" has characters Psych Online cannot name a download after: rename it to letters, digits, - and _ only.')
    ensure_skin_stand_ins(mod)
    if url is not None and url.strip():
        (mod / 'mod_url.txt').write_text(url.strip(), encoding='utf-8')
    dest = Path(dest) if dest else mod.parent / f'{mod.name}.zip'
    if dest.is_dir():
        dest = dest / f'{mod.name}.zip'
    with zipfile.ZipFile(dest, 'w', zipfile.ZIP_DEFLATED) as z:
        for f in sorted(mod.rglob('*')):
            rel = f.relative_to(mod)
            if f.is_file() and f.name not in ('.DS_Store', 'Thumbs.db') and '__pycache__' not in rel.parts and not any(x.startswith('.git') for x in rel.parts):
                z.write(f, Path(mod.name) / rel)
    return dest


def bump_version(mods, to=None):
    """Make everybody update: set (default: add one to) "GoldSrcVersion" in every chart of the mods. Psych Online offers the update to players
    whose charts differ from the host's. Returns a sentence."""
    files = [f for m in mods for f in sorted((Path(m) / 'data').glob('*/*.json'))]
    charts = []
    for f in files:
        try:
            data = json.loads(f.read_text(encoding='utf-8'))
        except (ValueError, OSError):
            continue
        if isinstance(data.get('song'), dict):
            charts.append((f, data))
    now = max([d['song'].get('GoldSrcVersion', 0) for _, d in charts if isinstance(d['song'].get('GoldSrcVersion', 0), int)] or [0])
    new = to if to else now + 1
    for f, d in charts:
        d['song']['GoldSrcVersion'] = new
        f.write_text(json.dumps(d, separators=(', ', ': ')), encoding='utf-8')
    return f'GoldSrcVersion = {new}: {len(charts)} chart(s) updated in {len(mods)} mod folder(s)'


# ----- what is installed -----------------------------------------------------------------------------------------------------
def doctor():
    """A list of (ok, message)."""
    out = []
    gm = game_mod()
    out.append((bool(gm), f'Counter-Strike mod: {gm}' if gm else 'Counter-Strike mod not found (it has scripts/counter-strike.lua)'))
    if gm:
        for st in folder_status(gm):
            out.append((st.ok, f'{st.name}/: {st.summary()}' + (' (' + '; '.join(st.notes) + ')' if st.notes else '')))
    import studio_assets
    t = template_file('data', 'my_map', 'load-cs.lua')
    if t and t.read_text(encoding='utf-8').replace('\r\n', '\n') != studio_assets.LOADER:
        out.append((False, 'mod-template/data/my_map/load-cs.lua differs from the copy in studio_assets.py: paste the new one there'))
    lt = template_file('lumod', 'MainMenuState.lua')
    if lt and lt.read_text(encoding='utf-8').replace('\r\n', '\n') != studio_assets.LUMOD:
        out.append((False, 'mod-template/lumod/MainMenuState.lua differs from the copy in studio_assets.py: paste the new one there'))
    st = template_file('lumod', 'SkinsState.lua')
    if st and st.read_text(encoding='utf-8').replace('\r\n', '\n') != studio_assets.LUMOD_SKINS:
        out.append((False, 'mod-template/lumod/SkinsState.lua differs from the copy in studio_assets.py: paste the new one there'))
    inst = find_installs()
    out.append((bool(inst), 'Counter-Strike installs found: ' + ', '.join(map(str, inst)) if inst else 'no Steam install of Counter-Strike 1.6 found here (you can pick its folder yourself)'))
    return out


new_pack, zip_pack = new_addon, zip_addon                        # (the old names)
