#!/usr/bin/env python3
"""GoldSrc Studio: the one tool for Counter-Strike (GoldSrc) content for Psych Online. A window for people making addons, and the same
things on the command line (headless) for development.

    python dev-tools/studio.py                        open the window
    python dev-tools/studio.py map add my_map.bsp [--mod MODFOLDER] [--nav my_map.nav | --no-nav] [--wad f.wad] [--wad-dir DIR] [--week W]
    python dev-tools/studio.py map list [--mod MODFOLDER]
    python dev-tools/studio.py map use my_map sandbox [--mod MODFOLDER]      what an installed map is used for (bomb, hostage, vip, elim, sandbox, gamemode:<id>)
    python dev-tools/studio.py map remove my_map [--mod MODFOLDER]
    python dev-tools/studio.py addon new MyAddon [--parent mods/] [--title "My Addon"]
    python dev-tools/studio.py addon zip [--mod MODFOLDER] [--url https://...] [--out DIR]
    python dev-tools/studio.py mods                   the mod folders it can see
    python dev-tools/studio.py task list              the developer tasks (baking models and so on)
    python dev-tools/studio.py task run bake-all      run one (add --param key=value for its options)
    python dev-tools/studio.py doctor                 check what is installed

Without --mod the Counter-Strike mod next to dev-tools is used. Exit code 0 = fine, 1 = something went wrong, 2 = it needs an answer
(a nav file, which week file) that it cannot ask for without a terminal.
"""
import argparse, os, queue, subprocess, sys, threading
from pathlib import Path

import studio_core as core
from studio_core import ConvertError, NeedsChoice, MapJob

APP = 'GoldSrc Studio'


# ================================================== command line ===================================================================
def _mod_from(args):
    if getattr(args, 'mod', None):
        p = Path(args.mod)
        if not p.is_dir():
            raise ConvertError(f'{p} is not a folder.')
        return p.resolve()
    s = core.load_settings()
    gm = core.game_mod()
    if gm:
        return gm
    if s.get('last_mod') and Path(s['last_mod']).is_dir():
        return Path(s['last_mod'])
    raise ConvertError('Say which mod folder with --mod (the Counter-Strike mod was not found next to dev-tools).')


def _ask(prompt):
    try:
        return input(prompt).strip()
    except EOFError:
        return ''


def cli(argv):
    ap = argparse.ArgumentParser(prog='studio.py', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('gui', help='open the window')
    sub.add_parser('mods', help='list the mod folders found')
    sub.add_parser('doctor', help='check what is installed')

    m = sub.add_parser('map', help='add, list or remove maps')
    ms = m.add_subparsers(dest='action', required=True)
    a = ms.add_parser('add', help='convert one or more .bsp files into a mod')
    a.add_argument('bsp', nargs='+')
    a.add_argument('--mod'), a.add_argument('--name', help='map name (only with one .bsp; default: the file name)')
    a.add_argument('--title'), a.add_argument('--week', help='which week file (when the mod has several)')
    a.add_argument('--nav', help='the nav file (default: next to the .bsp)')
    a.add_argument('--no-nav', action='store_true', help='no bots on this map; do not ask')
    a.add_argument('--require-nav', action='store_true', help='fail when there is no nav file')
    a.add_argument('--wad', action='append', default=[], help='a texture WAD (repeat)')
    a.add_argument('--wad-dir', action='append', default=[], help='a folder to look for WADs in (repeat)')
    a.add_argument('--world-only', action='store_true', help='only redo world.txt (collision, nav, spawns)')
    a.add_argument('--graphics-only', action='store_true', help='only redo textures, lightmap and mesh')
    a.add_argument('--pages', type=int, default=3)
    a.add_argument('--use', default='auto', help='what the map is used for: auto (from what it contains), bomb, hostage, vip, elim, sandbox, or gamemode:<id>')
    a.add_argument('--yes', '-y', action='store_true', help='never ask a question')
    l = ms.add_parser('list'),
    ms.choices['list'].add_argument('--mod')
    u = ms.add_parser('use', help='change what an installed map is used for')
    u.add_argument('name'), u.add_argument('use'), u.add_argument('--mod')
    r = ms.add_parser('remove')
    r.add_argument('name'), r.add_argument('--mod'), r.add_argument('--yes', '-y', action='store_true')

    ad = sub.add_parser('addon', help='make or package an addon')
    ads = ad.add_subparsers(dest='action', required=True)
    n = ads.add_parser('new')
    n.add_argument('name'), n.add_argument('--parent', default=None), n.add_argument('--title')
    z = ads.add_parser('zip')
    z.add_argument('--mod'), z.add_argument('--out'), z.add_argument('--url')

    t = sub.add_parser('task', help='developer tasks')
    ts = t.add_subparsers(dest='action', required=True)
    ts.add_parser('list')
    tr = ts.add_parser('run')
    tr.add_argument('id'), tr.add_argument('--param', action='append', default=[], metavar='KEY=VALUE')
    sub.add_parser('bake-all', help='shortcut for: task run bake-all')

    args = ap.parse_args(argv)
    try:
        return _run(args)
    except NeedsChoice as e:
        print(f'{e}\nUse --week <file>.', file=sys.stderr)
        return 2
    except ConvertError as e:
        print(f'error: {e}', file=sys.stderr)
        return 1


def _run(args):
    if args.cmd == 'gui':
        gui()
    elif args.cmd == 'mods':
        for md in core.find_mods(core.load_settings().get('mods', [])):
            print(f'{md.path}\t{md.kind}\t{len(md.maps)} maps\tweeks: {", ".join(md.weeks) or "-"}')
    elif args.cmd == 'doctor':
        bad = 0
        for ok, msg in core.doctor():
            print(('ok    ' if ok else 'MISSING ') + msg)
            bad += (not ok and msg.startswith(('numpy', 'PIL')))
        return 1 if bad else 0
    elif args.cmd == 'map':
        mod = _mod_from(args)
        if args.action == 'list':
            md = core.describe_mod(mod)
            print(f'{md.path} ({md.kind}), weeks: {", ".join(md.weeks) or "-"}')
            for name in md.maps:
                i = core.map_info(mod, name)
                print(f'  {name:24} {core.describe_use(i):28} {"bots" if i.get("bots") else "no bots"}')
        elif args.action == 'use':
            mode, gm = core.set_map_use(mod, args.name, args.use)
            print(f'{args.name}: {mode}' + (f', gamemode {gm}' if gm else ''))
        elif args.action == 'remove':
            if not args.yes and sys.stdin.isatty() and _ask(f'Remove {args.name} from {mod.name}? [y/N] ').lower() != 'y':
                return 1
            gone = core.remove_map(mod, args.name)
            print('removed: ' + (', '.join(gone) or 'nothing (no such map)'))
            return 0 if gone else 1
        else:
            return _map_add(args, mod)
    elif args.cmd == 'addon':
        if args.action == 'new':
            parent = Path(args.parent) if args.parent else (core.game_mod() or Path.cwd()).parent
            print(f'created {core.new_addon(parent, args.name, args.title)}')
        else:
            print(f'wrote {core.zip_addon(_mod_from(args), args.out, args.url)}')
    elif args.cmd in ('task', 'bake-all'):
        if args.cmd == 'bake-all' or args.action == 'run':
            tid = 'bake-all' if args.cmd == 'bake-all' else args.id
            params = dict(p.split('=', 1) for p in getattr(args, 'param', []) if '=' in p)
            core.run_task(tid, params)
        else:
            for tid, tk in core.TASKS.items():
                print(f'{tid:16} {tk["title"]}: {tk["help"]}')
    return 0


def _map_add(args, mod):
    if args.name and len(args.bsp) > 1:
        raise ConvertError('--name only works with a single .bsp.')
    interactive = sys.stdin.isatty() and not args.yes
    bad = 0
    for path in args.bsp:
        job = MapJob(path, args.name or '')
        if job.error:
            print(f'{path}: {job.error}', file=sys.stderr)
            bad += 1
            continue
        if args.no_nav:
            job.nav = None
        elif args.nav:
            job.nav = Path(args.nav)
        elif job.nav is None:
            if args.require_nav:
                raise ConvertError(f'No .nav file for {job.bsp.name} (looked in {job.bsp.parent}). Pass --nav FILE or --no-nav.')
            if interactive:
                ans = _ask(f'No .nav file found for {job.bsp.name}. Without one the map has no bots. Enter a path, or press Enter to continue without bots: ')
                job.nav = Path(ans.strip('"')) if ans else None
            else:
                print(f'warning: no .nav for {job.bsp.name}: converting without bots (--nav FILE adds them)', file=sys.stderr)
        job.use = core.conv.parse_use(args.use)
        week = args.week
        while True:
            try:
                res = core.run_job(job, mod, week, args.wad_dir + core.load_settings().get('wad_dirs', []), args.wad, print,
                                   args.world_only, args.graphics_only, args.pages, args.title)
                break
            except NeedsChoice as e:
                if not interactive:
                    raise
                for i, o in enumerate(e.options, 1):
                    print(f'  {i}. {o}')
                pick = _ask('Which week file? number: ')
                week = e.options[int(pick) - 1] if pick.isdigit() and 0 < int(pick) <= len(e.options) else None
                if week is None:
                    return 1
        if res.get('wads_missing'):
            print('note: missing texture files: ' + ', '.join(res['wads_missing']) + ' (use --wad-dir / --wad)')
    return 1 if bad else 0


# ======================================================== window ===================================================================
# what a map can be used for: (value, text in the window). 'gamemode' means "another gamemode": its id goes in the box next to it.
USE_CHOICES = [('auto', 'Automatic (from what the map contains)'), ('bomb', 'Counter-Strike: bomb defusal'), ('hostage', 'Counter-Strike: hostage rescue'),
               ('vip', 'Counter-Strike: VIP assassination'), ('escape', 'Counter-Strike: escape'), ('elim', 'Counter-Strike: team elimination'), ('sandbox', 'Sandbox (free play, no rounds)'),
               ('gamemode', 'Another gamemode (an addon brings it)…')]


def use_label(use):
    use = use or 'auto'
    return next((t for v, t in USE_CHOICES if v == use.split(':')[0]), use)


def gui(run=True):
    try:
        import tkinter as tk
        from tkinter import ttk, filedialog, messagebox
    except ImportError:
        sys.exit('This Python has no tkinter, so there is no window. On Linux install it (Debian/Ubuntu: sudo apt install python3-tk).\n'
                 'The command line works without it: python studio.py --help')
    missing = [m for m in ('numpy', 'PIL') if __import__('importlib').util.find_spec(m) is None]
    if missing:
        root = tk.Tk()
        root.withdraw()
        messagebox.showerror(APP, 'Missing Python packages: ' + ', '.join(missing) + '\n\nInstall them with:\n  pip install numpy pillow')
        sys.exit(1)

    import bsp2port as conv

    class Choice(tk.Toplevel):
        """A small question with a button per answer. .answer is the label of the button pressed (None when closed)."""
        def __init__(self, parent, title, text, buttons):
            super().__init__(parent)
            self.title(title)
            self.answer = None
            self.transient(parent)
            ttk.Label(self, text=text, wraplength=460, justify='left').pack(padx=18, pady=(16, 10))
            row = ttk.Frame(self)
            row.pack(padx=18, pady=(0, 14), anchor='e')
            for b in buttons:
                ttk.Button(row, text=b, command=lambda b=b: self.pick(b)).pack(side='left', padx=4)
            self.protocol('WM_DELETE_WINDOW', self.destroy)
            self.grab_set()
            self.wait_window()

        def pick(self, b):
            self.answer = b
            self.destroy()

    class App:
        def __init__(self, root):
            self.root = root
            root.title(APP)
            root.geometry('1020x760')
            root.minsize(820, 600)
            self.s = core.load_settings()
            self.logq = queue.Queue()
            self.busy = False
            self.jobs = []
            self.mods = []
            self.mod = None
            self.ask = lambda title, text, buttons: Choice(self.root, title, text, buttons).answer      # (a hook for tests)
            self.build()
            self.refresh_mods(select=self.s.get('last_mod'))
            self.poll()
            for ok, msg in core.doctor()[:2]:
                if not ok:
                    self.log('! ' + msg)

        # ---- layout
        def build(self):
            r = self.root
            bar = ttk.Frame(r, padding=(10, 10, 10, 4))
            bar.pack(fill='x')
            ttk.Label(bar, text='Mod folder:').pack(side='left')
            self.modvar = tk.StringVar()
            self.combo = ttk.Combobox(bar, textvariable=self.modvar, state='readonly', width=48)
            self.combo.pack(side='left', padx=6, fill='x', expand=True)
            self.combo.bind('<<ComboboxSelected>>', lambda e: self.pick_mod())
            ttk.Button(bar, text='Browse…', command=self.browse_mod).pack(side='left', padx=2)
            ttk.Button(bar, text='New addon…', command=self.new_addon).pack(side='left', padx=2)
            ttk.Button(bar, text='Open folder', command=lambda: self.open_path(self.mod.path if self.mod else None)).pack(side='left', padx=2)
            self.info = ttk.Label(r, text='', foreground='#555', padding=(12, 0, 10, 6))
            self.info.pack(fill='x')

            pw = ttk.PanedWindow(r, orient='vertical')
            pw.pack(fill='both', expand=True, padx=10, pady=(0, 10))
            self.nb = ttk.Notebook(pw)
            pw.add(self.nb, weight=3)
            self.build_maps(ttk.Frame(self.nb, padding=10))
            self.build_installed(ttk.Frame(self.nb, padding=10))
            if core.REPO:
                self.build_dev(ttk.Frame(self.nb, padding=10))
            logf = ttk.Frame(pw)
            pw.add(logf, weight=1)
            self.logbox = tk.Text(logf, height=7, wrap='word', state='disabled', background='#1e1e1e', foreground='#d8d8d8', font=('Consolas', 9) if sys.platform == 'win32' else ('Menlo' if sys.platform == 'darwin' else 'DejaVu Sans Mono', 9))
            sb = ttk.Scrollbar(logf, command=self.logbox.yview)
            self.logbox.configure(yscrollcommand=sb.set)
            sb.pack(side='right', fill='y')
            self.logbox.pack(fill='both', expand=True)
            self.logbox.tag_configure('err', foreground='#ff8a80')
            self.logbox.tag_configure('ok', foreground='#8be28b')

        def build_maps(self, f):
            self.nb.add(f, text='  Maps  ')
            ttk.Label(f, text='1. Add your map(s) (.bsp).   2. Convert.   3. Start Psych Online: the map is in Freeplay.', font=('', 10, 'bold')).pack(anchor='w')
            top = ttk.Frame(f)
            top.pack(fill='both', expand=True, pady=8)
            cols = ('name', 'kind', 'nav', 'file')
            self.tree = ttk.Treeview(top, columns=cols, show='headings', height=4, selectmode='browse')
            for c, t, w in (('name', 'Map name', 150), ('kind', 'Game mode', 150), ('nav', 'Bots (.nav)', 250), ('file', 'File', 300)):
                self.tree.heading(c, text=t)
                self.tree.column(c, width=w, anchor='w')
            self.tree.bind('<<TreeviewSelect>>', lambda e: self.select_job())
            side = ttk.Frame(top)
            side.pack(side='right', fill='y', padx=(10, 0))
            self.tree.pack(side='left', fill='both', expand=True)
            ttk.Button(side, text='Add maps…', width=18, command=self.add_maps).pack(fill='x', pady=2)
            ttk.Button(side, text='Remove from list', width=18, command=self.remove_job).pack(fill='x', pady=2)
            act = ttk.Frame(f)
            act.pack(fill='x', pady=(0, 8))
            self.convert_btn = ttk.Button(act, text='Convert and install', width=24, command=self.convert)
            self.convert_btn.pack(side='left')
            self.progress = ttk.Progressbar(act, mode='indeterminate', length=160)
            self.progress.pack(side='left', padx=12)
            self.advanced = tk.BooleanVar(value=False)
            ttk.Checkbutton(act, text='Only redo collision / nav / spawns (keeps textures)', variable=self.advanced).pack(side='right')
            self.det = ttk.LabelFrame(f, text='Selected map', padding=8)
            self.det.pack(fill='x')
            ttk.Label(self.det, text='Name in game:').grid(row=0, column=0, sticky='w')
            self.namevar = tk.StringVar()
            e = ttk.Entry(self.det, textvariable=self.namevar, width=28)
            e.grid(row=0, column=1, sticky='w', padx=6)
            self.namevar.trace_add('write', lambda *a: self.rename_job())
            ttk.Label(self.det, text='lower case letters, digits and _').grid(row=0, column=2, sticky='w')
            ttk.Label(self.det, text='Bot navigation:').grid(row=1, column=0, sticky='w', pady=(6, 0))
            self.navlabel = ttk.Label(self.det, text='')
            self.navlabel.grid(row=1, column=1, columnspan=2, sticky='w', padx=6, pady=(6, 0))
            nb = ttk.Frame(self.det)
            nb.grid(row=1, column=3, sticky='e', pady=(6, 0))
            ttk.Button(nb, text='Choose .nav…', command=self.choose_nav).pack(side='left', padx=2)
            ttk.Button(nb, text='No bots', command=self.no_nav).pack(side='left', padx=2)
            ttk.Label(self.det, text='Texture files:').grid(row=2, column=0, sticky='w', pady=(6, 0))
            self.wadlabel = ttk.Label(self.det, text='', wraplength=420, justify='left')
            self.wadlabel.grid(row=2, column=1, columnspan=2, sticky='w', padx=6, pady=(6, 0))
            ttk.Button(self.det, text='Add .wad files…', command=self.add_wads).grid(row=2, column=3, sticky='e', pady=(6, 0))
            self.det.columnconfigure(2, weight=1)
            self.usebox = ttk.LabelFrame(f, text='Use this map as', padding=8)
            self.usebox.pack(fill='x', pady=(8, 0))
            self.usevar, self.gmvar = tk.StringVar(), tk.StringVar()
            self.usecombo = ttk.Combobox(self.usebox, textvariable=self.usevar, state='readonly', width=44)
            self.usecombo.grid(row=0, column=0, sticky='w')
            ttk.Label(self.usebox, text='Gamemode id:').grid(row=0, column=1, padx=(12, 4))
            self.gmentry = ttk.Entry(self.usebox, textvariable=self.gmvar, width=18)
            self.gmentry.grid(row=0, column=2)
            self.usehint = ttk.Label(self.usebox, foreground='#555', wraplength=620, justify='left')
            self.usehint.grid(row=1, column=0, columnspan=3, sticky='w', pady=(6, 0))
            self.usecombo.bind('<<ComboboxSelected>>', lambda e: self.use_changed())
            self.gmvar.trace_add('write', lambda *a: self.use_changed())
            self.select_job()

        def build_installed(self, f):
            self.nb.add(f, text='  Installed maps & sharing  ')
            self.itree = ttk.Treeview(f, columns=('name', 'mode', 'bots'), show='headings', height=8)
            for c, t, w in (('name', 'Map', 220), ('mode', 'Used as', 200), ('bots', 'Bots', 100)):
                self.itree.heading(c, text=t)
                self.itree.column(c, width=w)
            self.itree.pack(fill='both', expand=True)
            row = ttk.Frame(f)
            row.pack(fill='x', pady=8)
            ttk.Button(row, text='Remove selected map', command=self.remove_installed).pack(side='left')
            ttk.Label(row, text='Use as:').pack(side='left', padx=(18, 4))
            self.iusevar, self.igmvar = tk.StringVar(), tk.StringVar()
            self.iuse = ttk.Combobox(row, textvariable=self.iusevar, state='readonly', width=36)
            self.iuse.pack(side='left')
            self.iuse.bind('<<ComboboxSelected>>', lambda e: self.igmentry.configure(state='normal' if self.iuse_value() == 'gamemode' else 'disabled'))
            ttk.Label(row, text='id:').pack(side='left', padx=(8, 2))
            self.igmentry = ttk.Entry(row, textvariable=self.igmvar, width=14, state='disabled')
            self.igmentry.pack(side='left')
            ttk.Button(row, text='Apply', command=self.apply_installed_use).pack(side='left', padx=6)
            self.itree.bind('<<TreeviewSelect>>', lambda e: self.fill_iuse())
            self.sharebox = ttk.LabelFrame(f, text='Share this addon', padding=8)
            self.sharebox.pack(fill='x')
            ttk.Label(self.sharebox, text='Download link for the zip (optional, goes in mod_url.txt):').grid(row=0, column=0, sticky='w')
            self.urlvar = tk.StringVar()
            ttk.Entry(self.sharebox, textvariable=self.urlvar, width=60).grid(row=1, column=0, sticky='we', pady=4)
            ttk.Button(self.sharebox, text='Make zip…', command=self.make_zip).grid(row=1, column=1, padx=6)
            ttk.Label(self.sharebox, justify='left', foreground='#555',
                      text='Upload the zip somewhere with a direct download (GitHub release, GameBanana, a Drive / MediaFire file link) and paste that link above.\n'
                           'Players who join your room without the addon get the normal Psych Online download prompt.').grid(row=2, column=0, columnspan=2, sticky='w')
            self.sharebox.columnconfigure(0, weight=1)

        def build_dev(self, f):
            self.nb.add(f, text='  Developer tools  ')
            ttk.Label(f, text='The asset pipeline for the Counter-Strike mod itself (needs a checkout of the repository).', foreground='#555').pack(anchor='w')
            body = ttk.Frame(f)
            body.pack(fill='both', expand=True, pady=8)
            self.tlist = tk.Listbox(body, exportselection=False, width=34, height=10)
            for tid, t in core.TASKS.items():
                self.tlist.insert('end', f"{t['group']}: {t['title']}")
            self.tlist.pack(side='left', fill='y')
            self.tlist.bind('<<ListboxSelect>>', lambda e: self.select_task())
            self.tpane = ttk.Frame(body, padding=(14, 0))
            self.tpane.pack(side='left', fill='both', expand=True)
            self.task_vars = {}
            self.tlist.selection_set(0)
            self.select_task()

        # ---- plumbing
        def log(self, msg, tag=None):
            self.logq.put((str(msg), tag))

        def poll(self):
            try:
                while True:
                    msg, tag = self.logq.get_nowait()
                    if callable(tag):
                        tag()
                        continue
                    if tag is None and msg.lower().startswith(('error', '!')):
                        tag = 'err'
                    self.logbox.configure(state='normal')
                    self.logbox.insert('end', msg + '\n', tag or ())
                    self.logbox.see('end')
                    self.logbox.configure(state='disabled')
            except queue.Empty:
                pass
            self.root.after(80, self.poll)

        def set_busy(self, on):
            self.busy = on
            self.convert_btn.configure(state='disabled' if on else 'normal')
            (self.progress.start if on else self.progress.stop)(*([] if not on else [12]))

        def background(self, work, done=None):
            if self.busy:
                return
            self.set_busy(True)
            result = {}

            def run():
                try:
                    result['value'] = work()
                except NeedsChoice as e:
                    result['error'] = e
                except ConvertError as e:
                    result['error'] = e
                    self.log(f'error: {e}')
                except Exception as e:                         # a bug: say so, and where
                    import traceback
                    result['error'] = e
                    self.log('error: ' + ''.join(traceback.format_exception(e))[-1500:])
                self.logq.put(('', finish))                   # (tk is only touched from the main thread: poll() calls it)

            def finish():
                self.set_busy(False)
                if done:
                    done(result)
            threading.Thread(target=run, daemon=True).start()

        @staticmethod
        def open_path(p):
            if not p:
                return
            if sys.platform == 'win32':
                os.startfile(str(p))
            else:
                subprocess.Popen(['open' if sys.platform == 'darwin' else 'xdg-open', str(p)])

        # ---- mods
        def refresh_mods(self, select=None):
            self.mods = core.find_mods(self.s.get('mods', []))
            self.combo['values'] = [m.label() for m in self.mods]
            pick = next((i for i, m in enumerate(self.mods) if select and m.path.resolve() == Path(select).resolve()), 0 if self.mods else None)
            if pick is not None:
                self.combo.current(pick)
                self.pick_mod()
            else:
                self.mod = None
                self.info.configure(text='No mod folder found. Use "Browse…" to pick your addon (or the Counter-Strike mod), or "New addon…".')

        def pick_mod(self):
            i = self.combo.current()
            if i < 0:
                return
            self.mod = core.describe_mod(self.mods[i].path)
            self.mods[i] = self.mod
            self.s['last_mod'] = str(self.mod.path)
            core.save_settings(self.s)
            weeks = ', '.join(self.mod.weeks) or 'none yet (one is made with the first map)'
            self.info.configure(text=f"{'The Counter-Strike mod itself: maps are added to its freeplay list.' if self.mod.is_game else 'An addon: it brings its own maps, and the Counter-Strike mod runs them.'}   Week file: {weeks}")
            self.fill_installed()
            for w in self.sharebox.winfo_children():
                try:
                    w.configure(state='disabled' if self.mod.is_game and isinstance(w, (ttk.Entry, ttk.Button)) else 'normal')
                except tk.TclError:
                    pass

        def browse_mod(self):
            d = filedialog.askdirectory(title='Pick the mod folder (inside Psych Online\'s mods folder)', initialdir=str(self.mod.path.parent) if self.mod else None)
            if not d:
                return
            if not core.looks_like_mod(d):
                if messagebox.askyesno(APP, f'{Path(d).name} does not look like a mod yet (no pack.json or weeks folder).\n\nMake it an addon?'):
                    try:
                        p = core.new_addon(Path(d).parent, Path(d).name)
                    except ConvertError as e:
                        messagebox.showerror(APP, str(e))
                        return
                    d = str(p)
                else:
                    return
            self.s.setdefault('mods', [])
            if d not in self.s['mods']:
                self.s['mods'].append(d)
            self.refresh_mods(select=d)

        def new_addon(self):
            top = tk.Toplevel(self.root)
            top.title('New addon')
            top.transient(self.root)
            parent = self.mod.path.parent if self.mod else Path.cwd()
            name, title = tk.StringVar(value='MyAddon'), tk.StringVar()
            loc = tk.StringVar(value=str(parent))
            fr = ttk.Frame(top, padding=14)
            fr.pack()
            ttk.Label(fr, text='Folder name (letters, digits, - and _ only):').grid(row=0, column=0, sticky='w')
            ttk.Entry(fr, textvariable=name, width=34).grid(row=1, column=0, columnspan=2, sticky='w')
            ttk.Label(fr, text='Display name (optional):').grid(row=2, column=0, sticky='w', pady=(8, 0))
            ttk.Entry(fr, textvariable=title, width=34).grid(row=3, column=0, columnspan=2, sticky='w')
            ttk.Label(fr, text='Create it in (Psych Online\'s mods folder):').grid(row=4, column=0, sticky='w', pady=(8, 0))
            ttk.Entry(fr, textvariable=loc, width=34).grid(row=5, column=0, sticky='w')
            ttk.Button(fr, text='Browse…', command=lambda: loc.set(filedialog.askdirectory(initialdir=loc.get()) or loc.get())).grid(row=5, column=1, padx=4)

            def create():
                try:
                    p = core.new_addon(loc.get(), name.get().strip(), title.get().strip() or None)
                except ConvertError as e:
                    messagebox.showerror(APP, str(e), parent=top)
                    return
                top.destroy()
                self.s.setdefault('mods', []).append(str(p))
                self.log(f'created addon {p}', 'ok')
                self.refresh_mods(select=p)
            ttk.Button(fr, text='Create', command=create).grid(row=6, column=0, columnspan=2, pady=(12, 0), sticky='e')

        # ---- maps tab
        def job_row(self, j):
            kind = j.error or (j.info.get('mode', '?') if j.use == 'auto' else 'as: ' + j.use.replace('gamemode:', 'gamemode '))
            nav = 'yes: ' + Path(j.nav).name if j.nav else ('no bots (chosen)' if j.nav_decided else 'none found (you will be asked)')
            return (j.name, kind, nav, str(j.bsp))

        def add_maps(self):
            files = filedialog.askopenfilenames(title='Pick one or more maps', initialdir=self.s.get('last_bsp_dir'), filetypes=[('GoldSrc maps', '*.bsp'), ('All files', '*.*')])
            for f in files:
                self.s['last_bsp_dir'] = str(Path(f).parent)
                j = MapJob(f)
                if j.error:
                    messagebox.showerror(APP, j.error)
                    continue
                self.jobs.append(j)
                j.iid = self.tree.insert('', 'end', values=self.job_row(j))
                if j.nav:
                    self.log(f'{j.bsp.name}: found its nav file {Path(j.nav).name}', 'ok')
                else:
                    self.log(f'{j.bsp.name}: no .nav file next to it (the map will have no bots unless you choose one)')
            core.save_settings(self.s)
            if files:
                self.tree.selection_set(self.jobs[-1].iid)

        def cur(self):
            sel = self.tree.selection()
            return next((j for j in self.jobs if sel and j.iid == sel[0]), None)

        def select_job(self):
            j = self.cur() if hasattr(self, 'tree') else None
            state = 'normal' if j else 'disabled'
            for w in self.det.winfo_children():
                try:
                    w.configure(state=state)
                except tk.TclError:
                    pass
                if isinstance(w, ttk.Frame):
                    for c in w.winfo_children():
                        c.configure(state=state)
            self.loading = True
            self.namevar.set(j.name if j else '')
            self.loading = False
            self.fill_use(j)
            self.navlabel.configure(text=(str(j.nav) if j and j.nav else 'none' + (' (no bots)' if j and j.nav_decided else '')) if j else '')
            if j:
                want = j.info.get('wads', [])
                found, missing = core.find_wads(want, j.bsp, self.s.get('wad_dirs', []))
                short = lambda names: ', '.join(names[:5]) + (f' and {len(names) - 5} more' if len(names) > 5 else '')
                txt = f'{len(want) - len(missing)} of {len(want)} found' + (f' (not found: {short(missing)})' if missing else '')
                if j.wads:
                    txt += f"; added by you: {short([Path(w).name for w in j.wads])}"
                self.wadlabel.configure(text=txt + ('\nOnly an issue if textures end up flat-coloured: the converter checks.' if missing else ''))
            else:
                self.wadlabel.configure(text='')

        def fill_use(self, j):
            """The 'Use this map as' box for the selected map: only what the map can be (it has to contain an objective's entities)."""
            can = j.info.get('uses', []) if j else []
            self.use_values = [(v, t) for v, t in USE_CHOICES if v in can or v == 'gamemode']
            self.loading = True
            self.usecombo.configure(values=[t for _, t in self.use_values], state='readonly' if j else 'disabled')
            cur = (j.use if j else 'auto').split(':')[0]
            self.usevar.set(use_label(cur))
            self.gmvar.set(j.use.split(':', 1)[1] if j and ':' in j.use else '')
            self.gmentry.configure(state='normal' if j and cur == 'gamemode' else 'disabled')
            self.loading = False
            self.usehint.configure(text=(f'By its entities this map is: {j.info.get("mode", "?")}. ' + self.use_help(cur)) if j else '')

        @staticmethod
        def use_help(v):
            return {'auto': 'It plays as that. A map with none of Counter-Strike\'s objectives and spawns becomes a sandbox.',
                    'bomb': 'Terrorists plant, Counter-Terrorists defuse.', 'hostage': 'Counter-Terrorists rescue the hostages.',
                    'vip': 'Assassination: protect or kill the VIP.', 'escape': 'Escape: the terrorists have to get out.', 'elim': 'Rounds are won by killing the other team (no objective).',
                    'sandbox': 'No rounds, no score: respawn, free buying and a pile of commands (/help).',
                    'gamemode': 'The id of a gamemode folder (gamemodes/<id>/) that your addon brings along.'}.get(v, '')

        def use_changed(self):
            j = self.cur()
            if not j or getattr(self, 'loading', False):
                return
            text = self.usevar.get()
            v = next((v for v, t in self.use_values if t == text), 'auto')
            if v == 'gamemode':
                gid = ''.join(c for c in self.gmvar.get().strip().lower() if c.isalnum() or c in '-_')
                j.use = f'gamemode:{gid}' if gid else 'auto'
            else:
                j.use = v
            self.gmentry.configure(state='normal' if v == 'gamemode' else 'disabled')
            self.usehint.configure(text=f'By its entities this map is: {j.info.get("mode", "?")}. ' + self.use_help(v))
            self.tree.item(j.iid, values=self.job_row(j))

        def rename_job(self):
            j = self.cur()
            if j and not getattr(self, 'loading', False):
                j.name = conv.clean_name(self.namevar.get()) if self.namevar.get() else j.name
                self.tree.item(j.iid, values=self.job_row(j))

        def remove_job(self):
            j = self.cur()
            if j:
                self.tree.delete(j.iid)
                self.jobs.remove(j)
                self.select_job()

        def choose_nav(self):
            j = self.cur()
            if not j:
                return
            f = filedialog.askopenfilename(title='Pick the .nav file', initialdir=str(j.bsp.parent), filetypes=[('Nav mesh', '*.nav'), ('All files', '*.*')])
            if f:
                j.nav, j.nav_decided = Path(f), True
                self.tree.item(j.iid, values=self.job_row(j))
                self.select_job()

        def no_nav(self):
            j = self.cur()
            if j:
                j.nav, j.nav_decided = None, True
                self.tree.item(j.iid, values=self.job_row(j))
                self.select_job()

        def add_wads(self):
            j = self.cur()
            if not j:
                return
            fs = filedialog.askopenfilenames(title='Pick the .wad files with the textures', initialdir=(self.s.get('wad_dirs') or [None])[0], filetypes=[('Texture files', '*.wad'), ('All files', '*.*')])
            for f in fs:
                j.wads.append(f)
                d = str(Path(f).parent)
                if d not in self.s.setdefault('wad_dirs', []):
                    self.s['wad_dirs'].append(d)
            core.save_settings(self.s)
            self.select_job()

        def preflight(self):
            """Ask the questions a conversion needs answered (nav file, textures, overwrite, week file). Returns the week, and False to stop."""
            for j in self.jobs:
                if j.nav is None and not j.nav_decided:
                    a = self.ask('No nav file', f'{j.bsp.name} has no .nav file next to it.\n\nThe .nav tells the bots where they can walk. Without it the map works '
                               'exactly the same, but there are no bots on it.\n\nCounter-Strike 1.6 writes one into cstrike/maps/ when you load the map with bots (bot_add).',
                               ['Convert without bots', 'Choose a .nav file…', 'Cancel'])
                    if a == 'Choose a .nav file…':
                        self.tree.selection_set(j.iid)
                        self.choose_nav()
                        if j.nav is None:
                            return False
                    elif a == 'Convert without bots':
                        j.nav_decided = True
                        self.tree.item(j.iid, values=self.job_row(j))
                    else:
                        return False
                found, missing = core.find_wads(j.info.get('wads', []), j.bsp, self.s.get('wad_dirs', []))
                if missing:
                    try:
                        still = conv.load_textures(conv.Bsp(j.bsp), [*found, *j.wads])[1]
                    except Exception:
                        still = missing
                    while still:
                        a = self.ask('Missing textures', f'{j.bsp.name} uses textures from {", ".join(missing)}, which were not found. {len(still)} texture(s) '
                                   f'would be a flat colour (e.g. {", ".join(still[:3])}).\n\nThe WADs are in your Half-Life / Counter-Strike install (the valve and cstrike folders).',
                                   ['Pick .wad files…', 'Continue anyway', 'Cancel'])
                        if a == 'Pick .wad files…':
                            self.tree.selection_set(j.iid)
                            self.add_wads()
                            found, missing = core.find_wads(j.info.get('wads', []), j.bsp, self.s.get('wad_dirs', []))
                            try:
                                still = conv.load_textures(conv.Bsp(j.bsp), [*found, *j.wads])[1]
                            except Exception:
                                still = []
                        elif a == 'Continue anyway':
                            break
                        else:
                            return False
                if self.mod and j.name in self.mod.maps and not self.advanced.get():
                    if not messagebox.askyesno(APP, f'"{j.name}" is already in {self.mod.path.name}. Replace it?'):
                        return False
            week = None
            if len(self.mod.weeks) > 1:
                a = self.ask('Which week file?', f'{self.mod.path.name} has more than one week file. Which one should the map be listed in?', [*self.mod.weeks, 'Cancel'])
                if a in (None, 'Cancel'):
                    return False
                week = a
            return week or True

        def convert(self):
            if self.busy:
                return
            if not self.mod:
                messagebox.showinfo(APP, 'Pick a mod folder first (or make a new addon).')
                return
            if not self.jobs:
                messagebox.showinfo(APP, 'Add a map first.')
                return
            week = self.preflight()
            if week is False:
                return
            week = None if week is True else week
            jobs, mod, only = list(self.jobs), self.mod.path, self.advanced.get()
            wad_dirs = self.s.get('wad_dirs', [])

            def work():
                out = []
                for j in jobs:
                    self.log(f'=== {j.name} -> {mod.name}')
                    out.append((j, core.run_job(j, mod, week, wad_dirs, [], self.log, world_only=only)))
                return out

            def done(res):
                self.refresh_mods(select=mod)
                if 'value' in res:
                    names = ', '.join(r['name'] for _, r in res['value'])
                    self.log(f'finished: {names}', 'ok')
                    for _, r in res['value']:
                        if r.get('missing_textures'):
                            self.log(f"! {r['name']}: {len(r['missing_textures'])} texture(s) are a flat colour (missing from the WADs)")
                    messagebox.showinfo(APP, f'Done: {names}\n\nStart Psych Online, make sure the mods ("{self.mod.path.name}"' + ('' if self.mod.is_game else ' and Counter-Strike') + ') are enabled, and open Freeplay.')
                    for j, _ in res['value']:
                        self.remove_job_obj(j)
                elif isinstance(res.get('error'), NeedsChoice):
                    messagebox.showerror(APP, str(res['error']))
                else:
                    messagebox.showerror(APP, f"The conversion failed:\n\n{res.get('error')}")
            self.background(work, done)

        def remove_job_obj(self, j):
            if j in self.jobs:
                self.tree.delete(j.iid)
                self.jobs.remove(j)
            self.select_job()

        # ---- installed tab
        def fill_installed(self):
            self.itree.delete(*self.itree.get_children())
            if self.mod:
                for n in self.mod.maps:
                    i = core.map_info(self.mod.path, n)
                    self.itree.insert('', 'end', values=(n, core.describe_use(i), 'yes' if i.get('bots') else 'no'))
            self.fill_iuse()

        def iuse_value(self):
            return next((v for v, t in getattr(self, 'iuse_values', []) if t == self.iusevar.get()), 'auto')

        def fill_iuse(self):
            """The 'Use as' box of the Installed tab: what the selected installed map can be used as."""
            sel = self.itree.selection()
            if not sel or not self.mod:
                self.iuse.configure(values=[], state='disabled')
                self.iusevar.set('')
                return
            name = str(self.itree.item(sel[0])['values'][0])
            i = core.map_info(self.mod.path, name)
            can = i.get('uses') or [i.get('mode', ''), 'elim', 'sandbox']
            self.iuse_values = [(v, t) for v, t in USE_CHOICES if v in can or v == 'gamemode']
            self.iuse.configure(values=[t for _, t in self.iuse_values], state='readonly')
            if i.get('gamemode') and i['gamemode'] != 'sandbox':
                self.iusevar.set(use_label('gamemode'))
                self.igmvar.set(i['gamemode'])
                self.igmentry.configure(state='normal')
            else:
                cur = 'sandbox' if i.get('mode') == 'sandbox' else i.get('mode', 'elim')
                self.iusevar.set(use_label(cur))
                self.igmentry.configure(state='disabled')

        def apply_installed_use(self):
            sel = self.itree.selection()
            if not sel or not self.mod:
                return
            name, v = str(self.itree.item(sel[0])['values'][0]), self.iuse_value()
            if v == 'gamemode':
                gid = ''.join(c for c in self.igmvar.get().strip().lower() if c.isalnum() or c in '-_')
                if not gid:
                    messagebox.showinfo(APP, 'Type the id of the gamemode (the name of its gamemodes/<id> folder).')
                    return
                v = f'gamemode:{gid}'
            elif v == 'auto':
                messagebox.showinfo(APP, 'Pick what the map should be used for.')
                return
            try:
                mode, gm = core.set_map_use(self.mod.path, name, v)
            except (ConvertError, OSError) as e:
                messagebox.showerror(APP, str(e))
                return
            self.log(f'{name}: now used as {mode}' + (f' (gamemode {gm})' if gm else ''), 'ok')
            self.fill_installed()

        def remove_installed(self):
            sel = self.itree.selection()
            if not sel or not self.mod:
                return
            name = self.itree.item(sel[0])['values'][0]
            if messagebox.askyesno(APP, f'Delete the map "{name}" from {self.mod.path.name}? Its files and its Freeplay entry go away.'):
                try:
                    gone = core.remove_map(self.mod.path, str(name))
                except (ConvertError, OSError) as e:
                    messagebox.showerror(APP, str(e))
                    return
                self.log('removed: ' + ', '.join(gone), 'ok')
                self.refresh_mods(select=self.mod.path)

        def make_zip(self):
            if not self.mod:
                return
            dest = filedialog.askdirectory(title='Where should the zip go?', initialdir=str(self.mod.path.parent))
            if not dest:
                return
            try:
                z = core.zip_addon(self.mod.path, dest, self.urlvar.get() or None)
            except ConvertError as e:
                messagebox.showerror(APP, str(e))
                return
            self.log(f'wrote {z} ({z.stat().st_size // 1024} KB)', 'ok')
            messagebox.showinfo(APP, f'Made {z.name}.\n\nUpload it, put the direct download link in mod_url.txt (the field above does that) and zip again.')

        # ---- developer tab
        def select_task(self):
            for w in self.tpane.winfo_children():
                w.destroy()
            i = self.tlist.curselection()
            if not i:
                return
            tid = list(core.TASKS)[i[0]]
            t = core.TASKS[tid]
            ttk.Label(self.tpane, text=t['title'], font=('', 11, 'bold')).pack(anchor='w')
            ttk.Label(self.tpane, text=t['help'], wraplength=520, justify='left').pack(anchor='w', pady=(2, 10))
            vars_ = {}
            for p in t['params']:
                ttk.Label(self.tpane, text=p['label']).pack(anchor='w')
                row = ttk.Frame(self.tpane)
                row.pack(fill='x', pady=(0, 6))
                v = tk.StringVar(value=self.s.get('task_' + p['key'], ''))
                vars_[p['key']] = v
                ttk.Entry(row, textvariable=v).pack(side='left', fill='x', expand=True)
                ttk.Button(row, text='Browse…', command=lambda v=v: v.set(filedialog.askdirectory(initialdir=v.get() or None) or v.get())).pack(side='left', padx=4)

            def run():
                params = {k: v.get().strip() for k, v in vars_.items()}
                for k, v in params.items():
                    self.s['task_' + k] = v
                core.save_settings(self.s)

                def work():
                    core.run_task(tid, params, self.log)
                    return True
                self.log(f'--- {t["title"]}')
                self.background(work, lambda r: self.log('finished' if 'value' in r else 'failed', 'ok' if 'value' in r else 'err'))
            ttk.Button(self.tpane, text='Run', command=run).pack(anchor='w', pady=8)

    root = tk.Tk()
    try:
        ttk.Style().theme_use('vista' if sys.platform == 'win32' else 'aqua' if sys.platform == 'darwin' else 'clam')
    except tk.TclError:
        pass
    app = App(root)
    if run:
        root.mainloop()
    return app


def main():
    if len(sys.argv) == 1:
        gui()
    else:
        sys.exit(cli(sys.argv[1:]))


if __name__ == '__main__':
    main()
