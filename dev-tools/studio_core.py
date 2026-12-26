"""The logic of the studio app (studio.py), with no window in it: everything here can be called from the GUI, the command line or another script.

    mods        finding and describing mod folders (the Counter-Strike mod and addons)
    addons      making an addon, removing a map from one, zipping one for sharing
    wads / nav  finding the files a map needs next to it and in the usual game folders
    tasks       the developer tools (baking models, radars...) as named tasks that can be run from either front end
"""
import contextlib, io, json, os, re, runpy, shutil, sys, zipfile
from dataclasses import dataclass, field
from pathlib import Path

FROZEN = bool(getattr(sys, 'frozen', False))
TOOLS_DIR = Path(getattr(sys, '_MEIPASS', Path(__file__).resolve().parent)) if FROZEN else Path(__file__).resolve().parent
REPO = TOOLS_DIR.parent if not FROZEN else None            # a checkout of the repository (dev-tools/ next to the mods), if there is one
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import bsp2port as conv                                    # noqa: E402  (the converter)
from bsp2port import ConvertError, NeedsChoice             # noqa: E402,F401


def log_print(msg=''):
    print(msg, file=sys.__stdout__, flush=True)          # (not sys.stdout: run_script() points that at the log)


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
        return json.loads(settings_path().read_text())
    except Exception:
        return {}


def save_settings(data):
    try:
        p = settings_path()
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(data, indent=1))
    except OSError:
        pass                                                   # settings are a convenience, never a reason to fail


# ----- mods ------------------------------------------------------------------------------------------------------------------
@dataclass
class Mod:
    path: Path
    name: str = ''
    is_game: bool = False                                      # the Counter-Strike mod itself (has the game script)
    weeks: list = field(default_factory=list)                  # week file names
    maps: list = field(default_factory=list)                   # map names (maps/<name>/world.txt)

    @property
    def kind(self):
        return 'game' if self.is_game else 'addon'

    def label(self):
        return f"{self.path.name}  ({'Counter-Strike mod' if self.is_game else 'addon'}, {len(self.maps)} map{'s' if len(self.maps) != 1 else ''})"


def describe_mod(path):
    path = Path(path).resolve()
    maps = sorted(p.parent.name for p in (path / 'maps').glob('*/world.txt'))
    weeks = [w.name for w in conv.list_weeks(path)]
    name = path.name
    try:
        name = json.loads((path / 'pack.json').read_text()).get('name', name)
    except Exception:
        pass
    return Mod(path, name, conv.is_game_mod(path), weeks, maps)


def looks_like_mod(path):
    p = Path(path)
    return p.is_dir() and ((p / 'pack.json').exists() or (p / 'weeks').is_dir() or conv.is_game_mod(p))


def find_mods(extra=()):
    """Mod folders worth offering: the ones beside dev-tools (a checkout), Psych Online's mods/ folder when the app is somewhere
    near it, and any the person used before."""
    roots = []
    for start in [TOOLS_DIR, Path(sys.executable).resolve().parent if FROZEN else None, Path.cwd()]:
        if start is None:
            continue
        for p in [start, *start.parents][:5]:
            if p.name.lower() == 'mods' or (p / 'mods').is_dir():
                roots.append(p if p.name.lower() == 'mods' else p / 'mods')
                break
    if REPO:
        roots.append(REPO)
    found, seen = [], set()
    for r in roots:
        for d in sorted(r.iterdir()) if r.is_dir() else []:
            if looks_like_mod(d) and d.resolve() not in seen:
                seen.add(d.resolve())
                found.append(describe_mod(d))
    for e in extra:
        if looks_like_mod(e) and Path(e).resolve() not in seen:
            seen.add(Path(e).resolve())
            found.append(describe_mod(e))
    found.sort(key=lambda m: (not m.is_game, m.path.name.lower()))
    return found


def game_mod(mods=None):
    """The Counter-Strike mod (for the built-in map names and the dev tools): the one with the game script."""
    if REPO and conv.is_game_mod(REPO / 'Counter-Strike'):
        return REPO / 'Counter-Strike'
    for m in mods if mods is not None else find_mods():
        if m.is_game:
            return m.path
    return None


def valid_mod_name(name):
    return bool(re.fullmatch(r'[A-Za-z0-9_-]+', name or ''))


def new_addon(parent, name, title=None):
    """Create an empty addon mod folder (pack.json, week file, stages/bl.json, icon). Returns its path."""
    if not valid_mod_name(name):
        raise ConvertError('An addon folder name can only have letters, digits, - and _ (no spaces or dots: Psych Online names a downloaded mod after its zip).')
    p = Path(parent) / name
    if p.exists() and any(p.iterdir()):
        raise ConvertError(f'{p} already exists and is not empty.')
    (p / 'weeks').mkdir(parents=True, exist_ok=True)
    (p / 'stages').mkdir(exist_ok=True)
    (p / 'pack.json').write_text(json.dumps({'name': title or name, 'description': 'A Counter-Strike addon. Needs the Counter-Strike mod.',
                                             'restart': False, 'runsGlobally': True, 'color': [255, 120, 40]}, indent=1))
    (p / 'stages' / 'bl.json').write_text(json.dumps(conv.BLANK_STAGE, indent=1))
    slug = re.sub(r'[^a-z0-9_-]', '', name.lower()) or 'maps'
    (p / 'weeks' / f'{slug}.json').write_text(json.dumps({
        'storyName': title or name, 'hideFreeplay': False, 'weekBackground': 'black', 'startUnlocked': True, 'weekCharacters': ['', '', ''],
        'hideStoryMode': True, 'weekName': slug, 'difficulties': 'Normal', 'songs': []}, indent=1))
    if (conv.HERE / 'icon-hlmod.png').exists():
        (p / 'images' / 'icons').mkdir(parents=True, exist_ok=True)
        shutil.copyfile(conv.HERE / 'icon-hlmod.png', p / 'images' / 'icons' / 'icon-hlmod-pixel.png')
    return p


def map_info(mod, name):
    """What world.txt says about an installed map: game mode, bots or not."""
    try:
        text = (Path(mod) / 'maps' / name / 'world.txt').read_text()
    except OSError:
        return {}
    mode = re.search(r'@mode\s*\n(\w+)', text)
    nav = re.search(r'@nav\s*\n([^\n@]+)', text)
    gm = re.search(r'@gamemode\s*\n([\w-]+)', text)
    uses = re.search(r'@uses\s*\n([^\n@]+)', text)
    return {'mode': mode.group(1) if mode else '?', 'bots': bool(nav), 'gamemode': gm.group(1) if gm else '',
            'uses': uses.group(1).split() if uses else []}


def describe_use(info):
    """One line for lists: 'bomb', 'sandbox', 'bomb (gamemode my-mode)'."""
    return info.get('mode', '?') + (f" (gamemode {info['gamemode']})" if info.get('gamemode') and info['gamemode'] != info.get('mode') else '')


def set_map_use(mod, name, use):
    """Change what an installed map is used for without converting it again: patches @gamemode and @mode in its world.txt.
    use: one of conv.USES (not 'auto') or 'gamemode:<id>'. Raises ConvertError when the map cannot be used that way."""
    use = conv.parse_use(use)
    path = Path(mod) / 'maps' / name / 'world.txt'
    if not path.is_file():
        raise ConvertError(f'There is no converted map called "{name}" in {Path(mod).name}.')
    text = path.read_text()
    info = map_info(mod, name)
    if use == 'auto':
        raise ConvertError('Pick what the map should be used for (bomb, hostage, vip, elim, sandbox or gamemode:<id>). "auto" is only for converting.')
    if not info['uses']:
        info['uses'] = [info['mode'], 'elim', 'sandbox']           # converted before Studio wrote @uses: only what it already is, elim and sandbox
    mode, gamemode = info['mode'], ''
    if use.startswith('gamemode:'):
        gamemode = use[9:]
    elif use in info['uses']:
        mode, gamemode = use, 'sandbox' if use == 'sandbox' else ''
    else:
        raise ConvertError(f'"{name}" cannot be used as "{use}" (it has to contain the objective). It can be: {", ".join(info["uses"])}.')
    # drop the old @gamemode and @mode sections, then write the new ones where the old @mode was (the end of the file)
    keep, skip = [], False
    for ln in text.splitlines():
        if ln.startswith('@'):
            skip = ln.strip() in ('@gamemode', '@mode')
        if not skip:
            keep.append(ln)
    if gamemode:
        keep += ['@gamemode', gamemode]
    keep += ['@mode', mode]
    path.write_text('\n'.join(keep) + '\n')
    return mode, gamemode


def remove_map(mod, name):
    """Delete a map from a mod: its files and its entry in every week file. Returns what was removed."""
    mod = Path(mod)
    if not valid_mod_name(name):
        raise ConvertError(f'"{name}" is not a map name.')
    gone = []
    for rel in (f'maps/{name}', f'images/maps/{name}', f'data/{name}', f'songs/{name}'):
        if (mod / rel).is_dir():
            shutil.rmtree(mod / rel)
            gone.append(rel)
    for wk in conv.list_weeks(mod):
        w = json.loads(wk.read_text())
        keep = [s for s in w.get('songs', []) if s[0] != name]
        if len(keep) != len(w.get('songs', [])):
            w['songs'] = keep
            wk.write_text(json.dumps(w, indent=1))
            gone.append(f'weeks/{wk.name}')
    return gone


def zip_addon(mod, dest=None, url=None):
    """Zip an addon the way Psych Online wants it for the download prompt: <folder>.zip with the folder at its top."""
    mod = Path(mod).resolve()
    if conv.is_game_mod(mod):
        raise ConvertError('That is the Counter-Strike mod, not an addon.')
    if not valid_mod_name(mod.name):
        raise ConvertError(f'The folder name "{mod.name}" has characters Psych Online cannot name a download after: rename the folder to letters, digits, - and _ only.')
    if url is not None:
        (mod / 'mod_url.txt').write_text(url.strip())
    dest = Path(dest) if dest else mod.parent / f'{mod.name}.zip'
    if dest.is_dir():
        dest = dest / f'{mod.name}.zip'
    with zipfile.ZipFile(dest, 'w', zipfile.ZIP_DEFLATED) as z:
        for f in sorted(mod.rglob('*')):
            if f.is_file() and f.name not in ('.DS_Store', 'Thumbs.db') and '__pycache__' not in f.parts and not any(p.startswith('.git') for p in f.relative_to(mod).parts):
                z.write(f, Path(mod.name) / f.relative_to(mod))
    return dest


# ----- finding a map's files ---------------------------------------------------------------------------------------------------
def find_nav(bsp):
    """The .nav that belongs to a .bsp: same name, same folder (any letter case)."""
    bsp = Path(bsp)
    for f in bsp.parent.iterdir():
        if f.suffix.lower() == '.nav' and f.stem.lower() == bsp.stem.lower():
            return f
    return None


def game_folders():
    """Where Half-Life / Counter-Strike keep their WADs, on this computer."""
    steam = []
    if sys.platform == 'win32':
        for env in ('PROGRAMFILES(X86)', 'PROGRAMFILES'):
            if os.environ.get(env):
                steam.append(Path(os.environ[env]) / 'Steam')
        steam += [Path('C:/Games'), Path('D:/Games'), Path('D:/SteamLibrary'), Path('C:/SteamLibrary')]
    elif sys.platform == 'darwin':
        steam.append(Path.home() / 'Library/Application Support/Steam')
    else:
        steam += [Path.home() / '.steam/steam', Path.home() / '.local/share/Steam', Path.home() / '.var/app/com.valvesoftware.Steam/.local/share/Steam']
    out = []
    for s in steam:
        for game in ('Half-Life', 'Counter-Strike', 'Half-Life 1', 'Counter-Strike 1.6'):
            for sub in ('', 'cstrike', 'valve', 'cstrike_downloads', 'czero'):
                for base in (s / 'steamapps' / 'common' / game, s / game):
                    d = base / sub if sub else base
                    if d.is_dir():
                        out.append(d)
    return out


def find_wads(needed, bsp, extra_dirs=()):
    """Locate the WADs a map asks for. Looks beside the map and in its parent folders (cstrike/maps -> cstrike), in the usual game folders
    and in any folder the person added. Returns (found: list of Path, missing: list of names)."""
    dirs = []
    p = Path(bsp).resolve().parent
    for d in [p, *list(p.parents)[:3]]:
        dirs.append(d)
        dirs += [d / x for x in ('cstrike', 'valve', 'wads', 'wad', 'textures')]
    dirs += [Path(d) for d in extra_dirs] + game_folders()
    if REPO:
        dirs.append(REPO / 'dev-tools' / 'wads')
    index = {}
    for d in dirs:
        try:
            for f in d.iterdir():
                if f.suffix.lower() == '.wad':
                    index.setdefault(f.name.lower(), f)
        except OSError:
            continue
    found = [index[n] for n in needed if n in index]
    if 'halflife.wad' in index and index['halflife.wad'] not in found:
        found.append(index['halflife.wad'])                    # the generic textures many maps use without listing them
    return found, [n for n in needed if n not in index]


@dataclass
class MapJob:
    bsp: Path
    name: str = ''
    nav: object = None                                         # a Path, or None (no bots)
    nav_decided: bool = False                                  # the person (or --no-nav) has already answered "no nav file"
    wads: list = field(default_factory=list)
    use: str = 'auto'                                          # what the map is used for (conv.USES, or "gamemode:<id>")
    info: dict = field(default_factory=dict)
    error: str = ''

    def __post_init__(self):
        self.bsp = Path(self.bsp)
        self.name = self.name or conv.clean_name(self.bsp.stem)
        if self.nav is None:
            self.nav = find_nav(self.bsp)
        try:
            self.info = conv.inspect_bsp(self.bsp)
        except ConvertError as e:
            self.error = str(e)
        except Exception as e:                                 # a damaged file
            self.error = f'{self.bsp.name} could not be read ({e})'


def run_job(job, mod, week=None, extra_wad_dirs=(), extra_wads=(), log=log_print, world_only=False, graphics_only=False, pages=3, title=None):
    """Convert one map into a mod folder. Raises ConvertError / NeedsChoice."""
    found, missing = find_wads(job.info.get('wads', []), job.bsp, extra_wad_dirs)
    wads = [str(w) for w in [*found, *map(Path, extra_wads), *map(Path, job.wads)]]
    for w in found:
        log(f'texture file: {w}')
    if missing:
        log('texture files not found: ' + ', '.join(missing))
    return conv.convert(job.bsp, job.name, wads, job.nav, mod, title, pages, world_only, graphics_only, week, game_mod(), log, job.use)


# ----- developer tasks ---------------------------------------------------------------------------------------------------------
class _Writer(io.TextIOBase):
    def __init__(self, log):
        self.log, self.buf = log, ''

    def write(self, s):
        self.buf += s
        parts = re.split(r'\r\n|\n|\r', self.buf)
        self.buf = parts.pop()
        for line in parts:
            if line.strip():
                self.log(line.rstrip())
        return len(s)

    def flush(self):
        if self.buf.strip():
            self.log(self.buf.rstrip())
        self.buf = ''


def run_script(script, args=(), env=None, log=log_print):
    """Run one of the old command line tools (dev-tools/<script>.py) in this process, as if from a terminal, with its output going to `log`.
    Raises ConvertError when it exits with an error."""
    path = TOOLS_DIR / f'{script}.py'
    if not path.exists():
        raise ConvertError(f'{path.name} is not part of this build.')
    for m in [m for m in sys.modules if m.startswith(('bake_', 'goldsrc_', 'make_radars', 'add_buyzones'))]:
        del sys.modules[m]                                     # they read their settings (CS_MODELS...) when they are imported
    old_argv, old_env, old_cwd = sys.argv, dict(os.environ), os.getcwd()
    sys.argv = [str(path), *map(str, args)]
    os.environ.update({k: str(v) for k, v in (env or {}).items()})
    w = _Writer(log)
    try:
        os.chdir(REPO or Path.cwd())
        with contextlib.redirect_stdout(w), contextlib.redirect_stderr(w):
            try:
                runpy.run_path(str(path), run_name='__main__')
            except SystemExit as e:
                if e.code not in (None, 0):
                    raise ConvertError(str(e.code) if isinstance(e.code, str) else f'{script} stopped with exit code {e.code}')
    finally:
        w.flush()
        sys.argv = old_argv
        os.chdir(old_cwd)
        os.environ.clear()
        os.environ.update(old_env)


def assets_dir():
    return (REPO / 'dev-tools' / 'cstrike') if REPO else settings_path().parent / 'cstrike'


def import_assets(cstrike, log=log_print):
    """Copy the models and sounds the bakers read out of a Counter-Strike 1.6 / Half-Life install (its cstrike folder), so the bakers have
    them in one place. (This replaces prepare_goldsrc_assets.ps1.)"""
    cstrike = Path(cstrike)
    if not (cstrike / 'models').is_dir():
        raise ConvertError(f'{cstrike} has no models folder. Pick the cstrike folder of your Counter-Strike 1.6 install (or cstrike_downloads).')
    dst = assets_dir()
    n = 0
    for f in (cstrike / 'models').glob('*.mdl'):
        (dst / 'models').mkdir(parents=True, exist_ok=True)
        shutil.copyfile(f, dst / 'models' / f.name)
        n += 1
    for src, to in (('models/player/gign/gign.mdl', 'player.mdl'), ('models/player/guerilla/guerilla.mdl', 'guerilla.mdl')):
        if (cstrike / src).exists():
            shutil.copyfile(cstrike / src, dst / 'models' / to)
            n += 1
    for src, to in ((cstrike / 'decals.wad', dst), (cstrike.parent / 'valve' / 'models' / 'shotgunshell.mdl', dst / 'models')):       # bake_effects.py
        if src.exists():
            to.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, to / src.name)
            n += 1
    for sub in ('weapons', 'player', 'debris', 'radio', 'hostage', 'items'):
        for f in (cstrike / 'sound' / sub).glob('*.wav') if (cstrike / 'sound' / sub).is_dir() else []:
            (dst / 'sound' / sub).mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, dst / 'sound' / sub / f.name)
            n += 1
    for sub, to in ((cstrike / 'sprites', 'sprites_cs'), (cstrike.parent / 'valve' / 'sprites', 'sprites_valve')):    # the effect sprites; HL's own are in valve
        for f in [*sub.glob('*.spr'), *sub.glob('hud.txt'), *sub.glob('weapon_*.txt')] if sub.is_dir() else []:
            (dst / to).mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, dst / to / f.name)
            n += 1
    for sub in (cstrike / 'gfx' / 'env', cstrike.parent / 'valve' / 'gfx' / 'env'):          # the sky boxes (bake_skies.py)
        for f in sub.glob('*') if sub.is_dir() else []:
            if f.suffix.lower() in ('.tga', '.bmp'):
                (dst / 'gfx' / 'env').mkdir(parents=True, exist_ok=True)
                shutil.copyfile(f, dst / 'gfx' / 'env' / f.name)
                n += 1
    log(f'copied {n} files into {dst}')
    return dst


def _need_models():
    d = assets_dir() / 'models'
    if not d.is_dir():
        raise ConvertError('Run "Import game files" first: the bakers read the models from a Counter-Strike 1.6 install.')
    return d


def _task_bake_sprites(ctx, **_):
    d = assets_dir()
    if not (d / 'sprites_cs').is_dir() and not (d / 'sprites_valve').is_dir():
        raise ConvertError('Run "Import game files" first: no sprites were found (cstrike/sprites, and valve/sprites beside the cstrike folder).')
    folders = [str(x) for x in (d / 'sprites_cs', d / 'sprites_valve') if x.is_dir()]
    run_script('bake_sprites', folders + [str(m.path) for m in find_mods() if not m.is_game], None, ctx.log)
    if (d / 'sprites_cs' / 'hud.txt').exists():
        run_script('bake_hud', folders, None, ctx.log)


def _task_bake(script, *args):
    def run(ctx, **_):
        models = _need_models()
        run_script(script, [a.format(models=models) for a in args], {'CS_MODELS': models}, ctx.log)
    return run


def _task_import(ctx, cstrike='', **_):
    import_assets(cstrike, ctx.log)


def _task_convert_folder(ctx, folder='', mod='', wads='', **_):
    """Convert every .bsp below a folder (the old convert_all.py), with the WADs found beside them and in `wads`."""
    mods = find_mods()
    target = Path(mod) if mod else game_mod(mods)
    if not target:
        raise ConvertError('Say which mod folder the maps go in.')
    report, bad = {}, 0
    for bsp in sorted(Path(folder).rglob('*.bsp')):
        ctx.log(f'== {bsp.stem}')
        job = MapJob(bsp)
        try:
            res = run_job(job, target, extra_wad_dirs=[wads] if wads else [], log=ctx.log)
            report[bsp.stem] = res['wads_missing']
        except ConvertError as e:
            ctx.log(f'   skipped: {e}')
            bad += 1
    lines = [f'{n}: ' + (', '.join(w) or 'all textures found') for n, w in report.items()]
    ctx.log('\n'.join(lines))
    ctx.log(f'{len(report)} converted, {bad} skipped')


def _task_bake_all(ctx, **_):
    for step in ('bake-meshes', 'bake-hostages', 'bake-bomb', 'bake-sprites', 'bake-effects', 'bake-sounds', 'bake-weapons', 'bake-gibs', 'bake-assets', 'make-radars'):
        ctx.log(f'--- {step}')
        TASKS[step]['run'](ctx)


def _task_bake_skies(ctx, folder='', mod='', **_):
    """Bake the sky box of every map in a folder of .bsp files (the maps must be converted already)."""
    if not folder:
        raise ConvertError('Pick the folder with the .bsp files.')
    mods = find_mods()
    target = Path(mod) if mod else game_mod(mods)
    args = ['--folder', folder, '--game-dir', str(assets_dir())]
    if target:
        args += ['--pack', str(target)]
    run_script('bake_skies', args, None, ctx.log)


def _task_make_radars(ctx, **_):
    run_script('make_radars', [], None, ctx.log)


TASKS = {
    'import-assets': dict(title='Import game files', group='Setup', run=_task_import,
                          help='Copy the models and sounds the bakers need out of your Counter-Strike 1.6 install.',
                          params=[dict(key='cstrike', label='cstrike folder of your CS 1.6 install', kind='dir', required=True)]),
    'convert-folder': dict(title='Convert every map in a folder', group='Maps', run=_task_convert_folder,
                           help='Convert all .bsp files below a folder into a mod (the old convert_all).',
                           params=[dict(key='folder', label='Folder with .bsp files', kind='dir', required=True),
                                   dict(key='mod', label='Mod folder to put them in (blank: the Counter-Strike mod)', kind='dir'),
                                   dict(key='wads', label='Extra folder with .wad files', kind='dir')]),
    'bake-meshes': dict(title='Bake player models', group='Models', run=_task_bake('bake_meshes'),
                        help='The 3D player poses (models/players3d).', params=[]),
    'bake-hostages': dict(title='Bake hostage models', group='Models', run=_task_bake('bake_hostages', '{models}/hostage.mdl'), help='The hostage meshes.', params=[]),
    'bake-bomb': dict(title='Bake the bomb and grenade models', group='Models', run=_task_bake('bake_bomb', '{models}'), help='The planted C4, the backpack and the thrown grenades.', params=[]),
    'bake-sounds': dict(title='Convert game sounds', group='Models', run=_task_bake('bake_sounds'), help='Weapons, footsteps, pain and death, the announcer, hostages (needs ffmpeg).', params=[]),
    'bake-sprites': dict(title='Bake effect sprites and HUD pictures', group='Models', run=_task_bake_sprites, help='Explosions, steam and smoke, and the digits and icons of the HUD (two sheets, needs the sprites of the game).', params=[]),
    'bake-effects': dict(title='Bake decals, puffs and shells', group='Models', run=_task_bake('bake_effects', '{models}/..'),
                         help='Bullet holes, blood, scorch marks, sparks, light spots, empty shells and the flashlight icon (needs decals.wad of the game).', params=[]),
    'bake-gibs': dict(title='Bake break debris', group='Models', run=_task_bake('bake_gibs', '{models}/..'),
                      help='The shards and sounds of breaking glass, crates, metal, concrete (needs the gibs models and sounds/debris of the game).', params=[]),
    'bake-weapons': dict(title='Bake weapon models', group='Models', run=_task_bake('bake_weapons'), help='First and third person weapon meshes.', params=[]),
    'bake-assets': dict(title='Bake animation data', group='Models', run=_task_bake('bake_assets'),
                        help='View model clips, leg heights, muzzle flash, sounds; rewrites the generated block in the game script.', params=[]),
    'bake-skies': dict(title='Bake sky boxes', group='Maps', run=_task_bake_skies,
                       help='The sky of every converted map (worldspawn skyname -> gfx/env/<sky>rt/bk/lf/ft/up/dn.tga). Run "Import game files" first, or use the cstrike folder beside the maps.',
                       params=[dict(key='folder', label='Folder with the .bsp files', kind='dir', required=True),
                               dict(key='mod', label='Mod folder the maps are in (blank: the Counter-Strike mod)', kind='dir')]),
    'make-radars': dict(title='Redraw the radars', group='Maps', run=_task_make_radars, help='radar_hi.png for every map of the Counter-Strike mod.', params=[]),
    'bake-all': dict(title='Bake everything', group='Models', run=_task_bake_all, help='All of the model bakers, in order.', params=[]),
}


class Ctx:
    def __init__(self, log=log_print):
        self.log = log


def run_task(task_id, params=None, log=log_print):
    t = TASKS.get(task_id)
    if not t:
        raise ConvertError(f'No task "{task_id}". Tasks: ' + ', '.join(TASKS))
    params = params or {}
    for p in t['params']:
        if p.get('required') and not params.get(p['key']):
            raise ConvertError(f'"{p["label"]}" is needed.')
    t['run'](Ctx(log), **params)


def doctor():
    """A list of (ok, message): what is installed, what is missing."""
    out = []
    for mod in ('numpy', 'PIL'):
        try:
            __import__(mod)
            out.append((True, f'{mod} found'))
        except ImportError:
            out.append((False, f'{mod} missing: pip install numpy pillow'))
    out.append((bool(shutil.which('pngquant')), 'pngquant ' + ('found (smaller textures)' if shutil.which('pngquant') else 'not found (optional: smaller maps)')))
    out.append((bool(shutil.which('ffmpeg')), 'ffmpeg ' + ('found' if shutil.which('ffmpeg') else 'not found (only the sound baking step needs it)')))
    gm = game_mod()
    out.append((bool(gm), f'Counter-Strike mod: {gm}' if gm else 'Counter-Strike mod not found (needed for the built-in map names; addons still work)'))
    wf = game_folders()
    out.append((bool(wf), 'game folders with WADs: ' + (', '.join(map(str, wf[:3])) if wf else 'none found (point the app at a folder with .wad files when asked)')))
    return out
