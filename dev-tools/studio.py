#!/usr/bin/env python3
"""Port Studio: set up the game files, add maps (GoldSrc or Source), make addons.

    python dev-tools/studio.py                              the window (needs PyQt6: pip install PyQt6)
    python dev-tools/studio.py status [--mod DIR]           are the cstrike and valve folders there?
    python dev-tools/studio.py import SRC [--mod DIR]       copy cstrike/valve from an install (SRC: its folder, or the cstrike folder)
    python dev-tools/studio.py map add a.bsp b.bsp [--mod DIR] [--nav f.nav] [--wad-dir DIR]
    python dev-tools/studio.py map list [--mod DIR]  |  map remove NAME [--mod DIR]  |  map register [--mod DIR]
    python dev-tools/studio.py addon new NAME [--in DIR] [--title T]  |  addon zip --mod DIR [--url URL]  |  addon bump --mod DIR
    python dev-tools/studio.py where [DIR]                  find Psych Online's mods folder (DIR: anything near it: the exe, the folder, Downloads...)
    python dev-tools/studio.py doctor

An addon is a small mod for Psych Online that adds to the Counter-Strike mod: maps, models, sounds, scripts, anything. `addon new` puts it in
Psych Online's mods folder, which is looked for in the usual places unless --in says where ("pack" still works as a name for "addon").

The game reads the original game files as they are (Counter-Strike 1.6 / Half-Life 1 maps, and Source .bsp maps), so nothing is converted. Without --mod the Counter-Strike mod next to
dev-tools is used. Exit code: 0 fine, 1 an error.
"""
import argparse, os, subprocess, sys
from pathlib import Path

import studio_core as core
from studio_core import StudioError


# ===== command line ======================================================================================================
def target(args):
    mod = Path(args.mod) if getattr(args, 'mod', None) else core.game_mod()
    if not mod or not core.looks_like_mod(mod):
        raise StudioError('Say which mod folder to use with --mod (the Counter-Strike mod was not found next to dev-tools).')
    return mod


def psych_mods(where, settings, strict=False):
    """The ModsFolder for what the person said (anything near Psych Online), else the one used last, else the first one found. None if there is none.
    strict: with `where` given, a wrong one is an error instead of a quiet look elsewhere."""
    if where:
        try:
            return core.resolve_mods_folder(where)
        except StudioError:
            if strict:
                raise
    for saved in (settings.get('psych'),):
        if saved:
            try:
                return core.resolve_mods_folder(saved)
            except StudioError:
                pass
    found = core.find_psych_online()
    return found[0] if found else None


def cli(argv):
    ap = argparse.ArgumentParser(prog='studio.py', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd')
    mod = lambda p: p.add_argument('--mod', help='mod folder (default: the Counter-Strike mod)')
    sub.add_parser('gui', help='open the window')
    sub.add_parser('doctor', help='check what is installed')
    p = sub.add_parser('status'); mod(p)
    p = sub.add_parser('import'); p.add_argument('src'); mod(p)
    m = sub.add_parser('map').add_subparsers(dest='sub', required=True)
    p = m.add_parser('add'); p.add_argument('bsp', nargs='+'); p.add_argument('--nav'); p.add_argument('--wad-dir', action='append', default=[]); mod(p)
    p = m.add_parser('list'); mod(p)
    p = m.add_parser('remove'); p.add_argument('name'); mod(p)
    p = m.add_parser('register'); mod(p)
    sub.add_parser('where').add_argument('where', nargs='?')
    k = sub.add_parser('addon', aliases=['pack']).add_subparsers(dest='sub', required=True)
    p = k.add_parser('new'); p.add_argument('name'); p.add_argument('--in', dest='parent', default=None, help="Psych Online's mods folder, or anything near it"); p.add_argument('--parent', dest='parent', help=argparse.SUPPRESS); p.add_argument('--title')
    p = k.add_parser('zip'); p.add_argument('--mod', required=True); p.add_argument('--url'); p.add_argument('--dest')
    p = k.add_parser('bump'); p.add_argument('--mod', required=True); p.add_argument('--to', type=int)
    args = ap.parse_args(argv)
    if args.cmd in (None, 'gui'):
        return gui()
    if args.cmd == 'doctor':
        for ok, msg in core.doctor():
            print(('ok    ' if ok else 'NOTE  ') + msg)
        return 0
    if args.cmd == 'status':
        mod_dir = target(args)
        for st in core.folder_status(mod_dir):
            print(f'{st.name}: {st.summary()}')
            for n in st.notes:
                print(f'   - {n}')
        return 0
    if args.cmd == 'import':
        core.import_game_folders(args.src, target(args), progress=lambda d, t: print(f'\r{d}/{t}', end='', flush=True) if d == t else None)
        return 0
    if args.cmd == 'map':
        mod_dir = target(args)
        if args.sub == 'add':
            for b in args.bsp:
                r = core.add_map(b, mod_dir, args.nav if len(args.bsp) == 1 else None, args.wad_dir)
                print(f'{r["name"]}: added ({r["kind"]})')
                for w in r['warnings']:
                    print('   ! ' + w)
        elif args.sub == 'list':
            for m_ in core.list_maps(mod_dir):
                print(f'{m_.name:24} {m_.kind:9} bots={"yes" if m_.bots else "no ":3} freeplay={"yes" if m_.listed else "no"}{"  (ships with the mod)" if m_.shipped else ""}')
        elif args.sub == 'remove':
            print('removed: ' + (', '.join(core.remove_map(mod_dir, args.name)) or 'nothing'))
        else:
            print('added to Freeplay: ' + (', '.join(core.register_existing(mod_dir)) or 'nothing new'))
        return 0
    if args.cmd == 'where':
        m = psych_mods(args.where, core.load_settings())
        print(f'{m.path}\n{m.note}' if m else 'Psych Online was not found. Say where it is: studio.py where "C:\\path\\to\\PsychOnline"')
        return 0 if m else 1
    if args.cmd in ('addon', 'pack'):
        if args.sub == 'new':
            m = psych_mods(args.parent, core.load_settings(), strict=bool(args.parent))
            if not m:
                raise StudioError('Psych Online was not found. Say where its folder is with --in "C:\\path\\to\\PsychOnline" (the one with PsychOnline.exe).')
            print(core.create_mod(m, args.name, args.title))
            if not m.has_counter_strike():
                print('Note: the Counter-Strike mod is not in that mods folder. Players need it too.', file=sys.stderr)
        elif args.sub == 'zip':
            print(core.zip_pack(args.mod, args.dest, args.url))
        else:
            print(core.bump_version([args.mod], args.to))
        return 0


# ===== window ============================================================================================================
HELP = """
<h2>How it works</h2>
<p>The game reads the <b>original game files</b> as they are: maps, textures, models, sounds. Nothing is converted. The
<b>Counter-Strike mod</b> needs two folders from your own Counter-Strike 1.6 install inside it: <code>cstrike</code> and <code>valve</code>.</p>
<h3>1. Game files</h3>
<p>On the <b>Start</b> tab, pick your install (Steam is searched for you) and press <b>Copy game files</b>. Files that are already there are
kept, so you can run it again. DLLs, icons and installers are left out: the game can never use them.</p>
<h3>2. Addons</h3>
<p>An <b>addon</b> is a small mod for Psych Online that adds to the Counter-Strike mod: maps, models, sounds, scripts, whatever you make.
Press <b>Create addon</b> at the top. Studio finds Psych Online's <code>mods</code> folder by itself (the folder with <code>PsychOnline.exe</code>
in it); if it picks the wrong one, point it at the right one: the exe, the folder, or the <code>mods</code> folder all work, and you can drop
them onto the window of the dialog. Everything about the new addon is set up for you.</p>
<h3>3. Maps</h3>
<p>Pick an addon (or the Counter-Strike mod) at the top, then on the <b>Maps</b> tab press <b>Add maps</b> (or drop <code>.bsp</code> files onto
the window). Studio copies the map, its <code>.nav</code> (bots) and the <code>.wad</code> texture files it asks for, writes the map's chart in
<code>data/&lt;map&gt;/</code> and puts it in the week file, so it is in <b>Freeplay</b> straight away. <b>GoldSrc</b> maps (Counter-Strike 1.6,
Half-Life 1) and <b>Source</b> maps (Counter-Strike: Source, HL2; a first version) work.</p>
<p>You can also drop files into <code>cstrike/maps</code> yourself and press <b>Add the maps already in the folder</b>. (The game also does
that by itself when you start any map, and the new maps are in Freeplay the next time you open it.)</p>
<h3>4. Sharing</h3>
<p>On the <b>Addons</b> tab, choose your addon at the top and press <b>Make the zip</b>. Put the zip's download link in the box: players who join
your room are offered the download. Everyone also needs the Counter-Strike mod.</p>
<h3>Good to know</h3>
<ul>
<li>A GoldSrc map <b>without a .nav</b> file has no bots. Counter-Strike 1.6 writes one in <code>cstrike/maps</code> when you play the map there with bots.</li>
<li>Walls in <b>one flat colour</b> in a GoldSrc map mean a <code>.wad</code> file is missing. Put it in the mod's <code>cstrike</code> folder.</li>
<li><b>Source maps</b> get a similar texture from the Half-Life / Counter-Strike files for every material (Source's own textures are not read yet),
and have no terrain (displacements), static props or bots yet.</li>
<li>Map names use lowercase letters, digits, <code>_</code> and <code>-</code>. Studio fixes the name for you.</li>
<li>What a map is used for (bomb, hostage rescue, VIP, escape, or <b>sandbox</b>) is read from what is in it.</li>
<li>Then start Psych Online, open the <b>Mods</b> menu, and check the mods are enabled (for an addon, both it and Counter-Strike).</li>
</ul>
"""


def gui():
    try:
        from PyQt6.QtCore import Qt, QThread, QUrl, pyqtSignal
        from PyQt6.QtGui import QDesktopServices
        from PyQt6.QtWidgets import (QApplication, QComboBox, QDialog, QDialogButtonBox, QFileDialog, QFormLayout, QFrame, QGroupBox, QHBoxLayout, QHeaderView, QLabel, QLineEdit,
                                     QMainWindow, QMessageBox, QPlainTextEdit, QProgressBar, QPushButton, QTableWidget, QTableWidgetItem, QTabWidget,
                                     QTextBrowser, QVBoxLayout, QWidget, QAbstractItemView)
    except ImportError:
        print('The window needs PyQt6:  pip install PyQt6\n(the command line works without it: python dev-tools/studio.py --help)', file=sys.stderr)
        return 1

    class Job(QThread):
        """Runs fn(log, progress, cancelled) off the window's thread."""
        line, step, done, failed = pyqtSignal(str), pyqtSignal(int, int), pyqtSignal(object), pyqtSignal(str)

        def __init__(self, fn):
            super().__init__()
            self.fn, self.stop = fn, False

        def run(self):
            try:
                self.done.emit(self.fn(self.line.emit, lambda d, t: self.step.emit(d, t), lambda: self.stop))
            except StudioError as e:
                self.failed.emit(str(e))
            except Exception as e:                             # a bug: still tell the person instead of closing silently
                self.failed.emit(f'{type(e).__name__}: {e}')

    def open_folder(p):
        if sys.platform.startswith('linux'):                   # (Qt's own way asks KDE's KIO, which a packaged app often lacks)
            try:
                subprocess.Popen(['xdg-open', str(p)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return
            except OSError:
                pass
        QDesktopServices.openUrl(QUrl.fromLocalFile(str(p)))

    def pick_dir(parent, title, start=''):
        # (Qt's own dialog, not the desktop's: on KDE the packaged app shows an empty KDE dialog, "Unknown protocol 'file'")
        return QFileDialog.getExistingDirectory(parent, title, start, QFileDialog.Option.ShowDirsOnly | QFileDialog.Option.DontUseNativeDialog) or None

    class CreateDialog(QDialog):
        """Name the addon and say where Psych Online is. Anything near it will do: its exe, its folder, the mods folder, Downloads... (also dropped on)."""

        def __init__(self, parent, saved, found):
            super().__init__(parent)
            self.setWindowTitle('Create an addon')
            self.setAcceptDrops(True)
            self.setMinimumWidth(560)
            self.mods = None
            col = QVBoxLayout(self)
            col.addWidget(QLabel('An <b>addon</b> adds to the Counter-Strike mod: maps (GoldSrc or Source), models, sounds, scripts, anything. '
                                 'It is made in Psych Online\'s <b>mods</b> folder.'))
            f = QFormLayout()
            self.name = QLineEdit()
            self.name.setPlaceholderText('My cool addon')
            self.name.textChanged.connect(self.check)
            f.addRow('Name', self.name)
            self.folder_note = QLabel()
            self.folder_note.setStyleSheet('color: #888')
            f.addRow('', self.folder_note)
            self.where = QComboBox()
            self.where.setEditable(True)
            for m in found:
                self.where.addItem(str(m.path))
            if saved and str(saved) not in [self.where.itemText(i) for i in range(self.where.count())]:
                self.where.insertItem(0, str(saved))
            self.where.setCurrentIndex(0 if self.where.count() else -1)
            self.where.currentTextChanged.connect(self.check)
            r = QHBoxLayout()
            r.addWidget(self.where, 1)
            b = QPushButton('Browse...')
            b.clicked.connect(self.browse)
            r.addWidget(b)
            f.addRow('Psych Online', r)
            col.addLayout(f)
            self.status = QLabel()
            self.status.setWordWrap(True)
            col.addWidget(self.status)
            self.buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Cancel)
            self.create_btn = self.buttons.addButton('Create addon', QDialogButtonBox.ButtonRole.AcceptRole)
            self.buttons.accepted.connect(self.accept)
            self.buttons.rejected.connect(self.reject)
            col.addWidget(self.buttons)
            self.check()

        def browse(self):
            d = pick_dir(self, 'Pick the Psych Online folder (the one with PsychOnline.exe in it)', self.where.currentText())
            if d:
                self.where.setEditText(d)

        def dragEnterEvent(self, e):
            if e.mimeData().urls():
                e.acceptProposedAction()

        def dropEvent(self, e):
            urls = e.mimeData().urls()
            if urls:
                self.where.setEditText(urls[0].toLocalFile())

        def check(self, *_):
            safe = core.safe_folder_name(self.name.text())
            typed = self.name.text().strip()
            self.folder_note.setText(f'Folder name: {safe}' + (f'   (players see "{typed}")' if safe and safe != typed else '') if safe else
                                     'Folder name: (letters and digits; spaces and other characters are changed for you)' if typed else '')
            self.mods = None
            note, color = '', '#cc3333'
            try:
                self.mods = core.resolve_mods_folder(self.where.currentText())
                m = self.mods
                bits = [m.note, f'Mods folder: {m.path}']
                bits.append(f'{m.mods_inside()} mod(s) in it' + ('' if m.has_counter_strike() else ', but <b>not the Counter-Strike mod</b>: players need it too'))
                note = '<br>'.join(bits)
                color = '#2e9e4f' if m.sure and m.has_counter_strike() else '#c08000'
            except StudioError as e:
                note = str(e) + ('<br><small>Tip: you can drop PsychOnline.exe (or its folder) on this window.</small>' if self.where.currentText().strip() else '')
            self.status.setText(f'<span style="color:{color}">{note}</span>')
            self.create_btn.setEnabled(bool(self.mods and safe))

    class Window(QMainWindow):
        def __init__(self):
            super().__init__()
            self.setWindowTitle('Port Studio')
            self.resize(900, 700)
            self.setAcceptDrops(True)
            self.settings = core.load_settings()
            self.job = None
            root = QWidget()
            self.setCentralWidget(root)
            col = QVBoxLayout(root)

            top = QHBoxLayout()
            top.addWidget(QLabel('<b>Mod:</b>'))
            self.mods = QComboBox()
            self.mods.setMinimumWidth(320)
            self.mods.currentIndexChanged.connect(self.refresh)
            top.addWidget(self.mods, 1)
            b = QPushButton('Browse...')
            b.clicked.connect(self.browse_mod)
            top.addWidget(b)
            b = QPushButton('Open folder')
            b.clicked.connect(lambda: self.mod() and open_folder(self.mod()))
            top.addWidget(b)
            b = QPushButton('Create addon...')
            b.setStyleSheet('font-weight: bold')
            b.clicked.connect(self.create_addon)
            top.addWidget(b)
            col.addLayout(top)

            self.tabs = QTabWidget()
            col.addWidget(self.tabs, 1)
            self.tabs.addTab(self.start_tab(), 'Start')
            self.tabs.addTab(self.maps_tab(), 'Maps')
            self.tabs.addTab(self.packs_tab(), 'Addons')
            h = QTextBrowser()
            h.setHtml(HELP)
            h.setOpenExternalLinks(True)
            self.tabs.addTab(h, 'Help')

            self.bar = QProgressBar()
            self.bar.hide()
            col.addWidget(self.bar)
            self.log = QPlainTextEdit()
            self.log.setReadOnly(True)
            self.log.setMaximumHeight(120)
            self.log.setPlaceholderText('What Studio does shows up here.')
            col.addWidget(self.log)
            self.statusBar().showMessage('Tip: drop .bsp files onto this window to add them.')
            self.psych = self.detect_psych()
            self.load_mods()

        # ----- helpers
        def say(self, text):
            self.log.appendPlainText(text)

        def mod(self):
            return self.mods.currentData()

        def mod_is_game(self):
            return bool(self.mod()) and core.is_game_mod(self.mod())

        def load_mods(self, select=None):
            self.mods.blockSignals(True)
            self.mods.clear()
            roots = [self.psych.path] if getattr(self, 'psych', None) else []
            found = core.find_mods(self.settings.get('mods', []), roots)
            labels = [m.label() for m in found]
            for m, label in zip(found, labels):             # (two mods of one name: say in which folder each is)
                self.mods.addItem(f'{label}  in {m.path.parent.parent.name}/{m.path.parent.name}' if labels.count(label) > 1 else label, m.path)
            want = select or self.settings.get('last')
            for i in range(self.mods.count()):
                if want and str(self.mods.itemData(i)) == str(want):
                    self.mods.setCurrentIndex(i)
            self.mods.blockSignals(False)
            self.refresh()

        def detect_psych(self, again=False):
            """Psych Online's mods folder: the one used before if it is still good, else the first one found."""
            m = None
            if not again and self.settings.get('psych'):
                try:
                    m = core.resolve_mods_folder(self.settings['psych'])
                except StudioError:
                    m = None
            if not m:
                found = core.find_psych_online()
                m = found[0] if found else None
            if m:
                self.settings['psych'] = str(m.path)
                core.save_settings(self.settings)
            return m

        def browse_mod(self):
            """Pick a mod, or anything near Psych Online (its folder, its exe, the mods folder): then every mod in its mods folder is listed."""
            d = pick_dir(self, 'Pick a mod folder, or the Psych Online folder', self.settings.get('last', ''))
            if not d:
                return
            if core.looks_like_mod(d):
                self.settings['mods'] = sorted({*self.settings.get('mods', []), d})
                self.load_mods(d)
                return
            try:
                m = core.resolve_mods_folder(d)
            except StudioError as e:
                QMessageBox.warning(self, 'Not a mod', 'That folder does not look like a mod (no pack.json or weeks folder), and it is not Psych Online either.\n\n' + str(e))
                return
            self.psych = m
            self.settings['psych'] = str(m.path)
            self.load_mods()
            self.statusBar().showMessage(f'Using Psych Online\'s mods folder: {m.path} ({m.mods_inside()} mod(s)).')

        def create_addon(self):
            found = core.find_psych_online([self.settings['psych']] if self.settings.get('psych') else [])
            dlg = CreateDialog(self, self.psych.path if self.psych else None, found)
            if dlg.exec() != QDialog.DialogCode.Accepted or not dlg.mods:
                return
            try:
                p = core.create_mod(dlg.mods, dlg.name.text())
            except StudioError as e:
                QMessageBox.warning(self, 'Create addon', str(e))
                return
            self.psych = dlg.mods
            self.settings['psych'] = str(dlg.mods.path)
            self.say(f'Addon created: {p}')
            if not dlg.mods.has_counter_strike():
                self.say('Note: the Counter-Strike mod is not in that mods folder. Players (and you) need it too.')
            self.say('Next: add maps on the Maps tab. In Psych Online, open the Mods menu and enable this addon and Counter-Strike.')
            self.load_mods(p)
            self.tabs.setCurrentIndex(1)
            self.statusBar().showMessage(f'Addon "{p.name}" created and selected. Add its maps here.')

        def run_job(self, fn, then=None, busy=True):
            if self.job and self.job.isRunning():
                QMessageBox.information(self, 'Busy', 'Something is still running. Wait for it to finish first.')
                return
            self.job = Job(fn)
            self.job.line.connect(self.say)
            self.job.step.connect(lambda d, t: (self.bar.setMaximum(max(t, 1)), self.bar.setValue(d)))
            self.job.failed.connect(lambda m: (self.bar.hide(), self.say('Error: ' + m), QMessageBox.warning(self, 'That did not work', m)))
            self.job.done.connect(lambda r: (self.bar.hide(), then(r) if then else None, self.refresh()))
            if busy:
                self.bar.setValue(0)
                self.bar.show()
            self.job.start()

        # ----- start tab
        def start_tab(self):
            w = QWidget()
            col = QVBoxLayout(w)
            self.po_box = QGroupBox('Psych Online')
            r = QHBoxLayout(self.po_box)
            self.po_label = QLabel()
            self.po_label.setWordWrap(True)
            r.addWidget(self.po_label, 1)
            b = QPushButton('Change...')
            b.clicked.connect(self.browse_mod)
            r.addWidget(b)
            b = QPushButton('Find again')
            b.clicked.connect(self.find_again)
            r.addWidget(b)
            b = QPushButton('Open mods folder')
            b.clicked.connect(lambda: self.psych and (self.psych.path.mkdir(parents=True, exist_ok=True), open_folder(self.psych.path)))
            r.addWidget(b)
            col.addWidget(self.po_box)
            self.intro = QLabel()
            self.intro.setWordWrap(True)
            col.addWidget(self.intro)
            self.rows = QGroupBox('Game files in this mod')
            self.rows_l = QVBoxLayout(self.rows)
            col.addWidget(self.rows)
            self.import_box = QGroupBox('Copy game files from your Counter-Strike 1.6 install')
            f = QVBoxLayout(self.import_box)
            f.addWidget(QLabel('Pick the folder that holds <b>cstrike</b> (and <b>valve</b>). Steam installs are listed when found. '
                               'Nothing in your install is changed.'))
            r = QHBoxLayout()
            self.installs = QComboBox()
            self.installs.setEditable(True)
            r.addWidget(self.installs, 1)
            b = QPushButton('Browse...')
            b.clicked.connect(self.browse_install)
            r.addWidget(b)
            f.addLayout(r)
            r = QHBoxLayout()
            self.copy_btn = QPushButton('Copy game files')
            self.copy_btn.clicked.connect(self.copy_game)
            r.addWidget(self.copy_btn)
            b = QPushButton('Stop')
            b.clicked.connect(lambda: setattr(self.job, 'stop', True) if self.job else None)
            r.addWidget(b)
            r.addStretch(1)
            f.addLayout(r)
            col.addWidget(self.import_box)
            col.addStretch(1)
            return w

        def browse_install(self):
            d = pick_dir(self, 'Pick your Counter-Strike 1.6 folder (the one with "cstrike" in it)')
            if d:
                self.installs.setEditText(d)

        def copy_game(self):
            src = self.installs.currentText().strip()
            mod = self.mod()
            if not src or not mod:
                QMessageBox.information(self, 'Pick a folder', 'Pick the folder of your Counter-Strike 1.6 install first.')
                return
            self.say(f'Copying game files from {src} ...')
            self.run_job(lambda log, prog, stop: core.import_game_folders(src, mod, log, prog, stop),
                         lambda n: self.statusBar().showMessage(f'Done: {n} files copied.'))

        def find_again(self):
            self.psych = self.detect_psych(again=True)
            self.load_mods()
            if not self.psych:
                QMessageBox.information(self, 'Psych Online', 'Psych Online was not found in the usual places. Press Change... and pick its folder '
                                                              '(the one with PsychOnline.exe in it).')

        def refresh_start(self):
            mod = self.mod()
            m = getattr(self, 'psych', None)
            self.po_label.setText(f'<span style="color:#2e9e4f"><b>✔</b></span> Mods folder: <code>{m.path}</code>' + ('' if m.sure else ' (PsychOnline.exe not seen beside it)')
                                  if m else '<span style="color:#cc3333"><b>✘</b></span> Psych Online was not found. Press <b>Change...</b> and pick its folder '
                                            '(the one with PsychOnline.exe), or its <b>mods</b> folder.')
            while self.rows_l.count():
                it = self.rows_l.takeAt(0)
                if it.widget():
                    it.widget().deleteLater()
            if not mod:
                self.intro.setText('<b>No mod found.</b> Use Browse... at the top to pick the Counter-Strike mod folder.')
                return
            game = core.is_game_mod(mod)
            for st in core.folder_status(mod):
                need = game or st.exists
                mark, color = ('✔', '#2e9e4f') if st.ok else (('•', '#c08000') if st.exists else (('✘', '#cc3333') if need else ('–', '#888')))
                text = f'<span style="color:{color}"><b>{mark} {st.name}</b></span>  {st.summary()}'
                if st.notes:
                    text += '<br><small>' + '<br>'.join(st.notes) + '</small>'
                if not game and not st.exists:
                    text += ' (not needed: an addon uses the Counter-Strike mod\'s files)'
                lab = QLabel(text)
                lab.setWordWrap(True)
                self.rows_l.addWidget(lab)
            ok = all(s.exists for s in core.folder_status(mod))
            if game:
                self.intro.setText('<h3>Ready to play</h3>Both game folders are in place. Next: add your own maps on the <b>Maps</b> tab.' if ok else
                                   '<h3>Step 1: get the game files</h3>The mod reads the real Counter-Strike 1.6 maps, models and sounds. '
                                   'Copy the <b>cstrike</b> and <b>valve</b> folders in from your own install below.')
            else:
                self.intro.setText('<h3>This is an addon</h3>An addon adds to the Counter-Strike mod, which supplies the game. '
                                   'Add maps on the <b>Maps</b> tab. Only add game files here if your addon needs extras (rare).')
            self.import_box.setTitle('Copy game files from your Counter-Strike 1.6 install' if game else 'Copy extra game files (optional)')
            found = [str(p) for p in core.find_installs()]
            if self.installs.count() != len(found):
                self.installs.clear()
                self.installs.addItems(found)
                if not found:
                    self.installs.setEditText('')
                    self.installs.lineEdit().setPlaceholderText('No Steam install found: use Browse...')

        # ----- maps tab
        def maps_tab(self):
            w = QWidget()
            col = QVBoxLayout(w)
            self.table = QTableWidget(0, 5)
            self.table.setHorizontalHeaderLabels(['Map', 'Used for', 'Bots', 'In Freeplay', 'From'])
            self.table.setSelectionBehavior(QAbstractItemView.SelectionBehavior.SelectRows)
            self.table.setEditTriggers(QAbstractItemView.EditTrigger.NoEditTriggers)
            self.table.verticalHeader().hide()
            self.table.horizontalHeader().setSectionResizeMode(0, QHeaderView.ResizeMode.Stretch)
            col.addWidget(self.table, 1)
            self.maps_note = QLabel()
            self.maps_note.setWordWrap(True)
            col.addWidget(self.maps_note)
            r = QHBoxLayout()
            for text, fn in (('Add maps...', self.add_maps_dialog), ('Add the maps already in the folder', self.register),
                             ('Texture folder...', self.add_wad_dir), ('Remove selected', self.remove_selected), ('Open maps folder', self.open_maps)):
                b = QPushButton(text)
                b.clicked.connect(fn)
                r.addWidget(b)
            col.addLayout(r)
            return w

        def refresh_maps(self):
            mod = self.mod()
            maps = core.list_maps(mod) if mod else []
            self.table.setRowCount(len(maps))
            for i, m in enumerate(maps):
                for j, v in enumerate((m.name, m.kind, 'yes' if m.bots else 'no', 'yes' if m.listed else 'not yet', 'mod' if m.shipped else 'yours')):
                    self.table.setItem(i, j, QTableWidgetItem(v))
            n_new = sum(1 for m in maps if not m.shipped and not (m.listed and m.chart) and m.kind != 'unreadable')
            note = f'{len(maps)} maps in <code>cstrike/maps</code>.'
            if n_new:
                note += f' <b>{n_new} not in Freeplay yet</b>: press "Add the maps already in the folder".'
            if not maps:
                note = 'No maps yet. ' + ('Copy the game files first (Start tab), or add your own maps here.' if self.mod_is_game() else 'Press "Add maps...".')
            self.maps_note.setText(note)

        def wad_dirs(self):
            return self.settings.get('wad_dirs', [])

        def add_wad_dir(self):
            d = pick_dir(self, 'A folder with .wad texture files (searched when a map asks for textures the mod does not have)')
            if d:
                self.settings['wad_dirs'] = sorted({*self.wad_dirs(), d})
                core.save_settings(self.settings)
                self.say(f'Texture folder added: {d}')

        def add_maps_dialog(self):
            files, _ = QFileDialog.getOpenFileNames(self, 'Pick maps (GoldSrc or Source)', self.settings.get('last_bsp', ''), 'Maps (*.bsp)', options=QFileDialog.Option.DontUseNativeDialog)
            if files:
                self.settings['last_bsp'] = str(Path(files[0]).parent)
                self.add_maps(files)

        def add_maps(self, files):
            mod = self.mod()
            if not mod:
                return
            dirs = self.wad_dirs()

            def work(log, prog, stop):
                results = []
                for f in files:
                    log(f'-- {Path(f).name}')
                    try:
                        results.append((Path(f).name, core.add_map(f, mod, None, dirs, log=log), None))
                    except StudioError as e:
                        log('   skipped: ' + str(e))
                        results.append((Path(f).name, None, str(e)))
                return results

            def done(results):
                good = [r for r in results if r[1]]
                lines = [f'<b>{len(good)} of {len(results)} maps added.</b>']
                for name, r, err in results:
                    if err:
                        lines.append(f'✘ {name}: {err}')
                    else:
                        lines.append(f'✔ {r["name"]} ({r["kind"]})' + ''.join(f'<br>&nbsp;&nbsp;! {w}' for w in r['warnings']))
                if good:
                    lines.append('<br>It is in <b>Freeplay</b> now. In Psych Online check the <b>Mods</b> menu: ' +
                                 ('Counter-Strike must be enabled.' if self.mod_is_game() else 'both this addon and Counter-Strike must be enabled.'))
                QMessageBox.information(self, 'Maps', '<br>'.join(lines))

            self.run_job(work, done, busy=False)

        def register(self):
            mod = self.mod()
            self.run_job(lambda log, prog, stop: core.register_existing(mod, log),
                         lambda names: self.say('Added to Freeplay: ' + (', '.join(names) or 'nothing new')), busy=False)

        def remove_selected(self):
            rows = sorted({i.row() for i in self.table.selectedIndexes()})
            if not rows:
                return
            names = [self.table.item(r, 0).text() for r in rows]
            if QMessageBox.question(self, 'Remove maps', f'Remove {", ".join(names)} from this mod?\nIts map files and Freeplay entry are deleted.') \
                    != QMessageBox.StandardButton.Yes:
                return
            for n in names:
                try:
                    self.say(f'{n}: removed ' + ', '.join(core.remove_map(self.mod(), n)))
                except StudioError as e:
                    self.say(f'{n}: {e}')
            self.refresh()

        def open_maps(self):
            if self.mod():
                p = self.mod() / 'cstrike' / 'maps'
                p.mkdir(parents=True, exist_ok=True)
                open_folder(p)

        # ----- addons tab
        def packs_tab(self):
            w = QWidget()
            col = QVBoxLayout(w)
            col.addWidget(self.wrap('An <b>addon</b> is a small mod for Psych Online that adds to the Counter-Strike mod: maps (GoldSrc or Source), models, '
                                    'sounds, scripts, whatever you make. Other players get it when they join your room.'))
            b = QPushButton('Create addon...')
            b.setStyleSheet('font-weight: bold; padding: 6px 14px')
            b.clicked.connect(self.create_addon)
            r = QHBoxLayout()
            r.addWidget(b)
            r.addStretch(1)
            col.addLayout(r)
            self.share = QGroupBox('Share the selected addon')
            f = QFormLayout(self.share)
            self.pk_url = QLineEdit()
            self.pk_url.setPlaceholderText('https://...  direct download link of the zip (GitHub release, GameBanana, Drive file)')
            f.addRow('Download link', self.pk_url)
            r = QHBoxLayout()
            b = QPushButton('Make the zip')
            b.clicked.connect(self.zip_pack)
            r.addWidget(b)
            b = QPushButton('Make everybody update (bump version)')
            b.clicked.connect(self.bump)
            r.addWidget(b)
            r.addStretch(1)
            f.addRow('', r)
            col.addWidget(self.share)
            self.share_note = QLabel()
            self.share_note.setWordWrap(True)
            col.addWidget(self.share_note)
            col.addStretch(1)
            return w

        def wrap(self, text):
            lab = QLabel(text)
            lab.setWordWrap(True)
            return lab

        def refresh_packs(self):
            addon = bool(self.mod()) and not self.mod_is_game()
            self.share.setEnabled(addon)
            self.share_note.setText('' if addon else 'Pick an addon at the top to share it. (The Counter-Strike mod itself is not an addon.)')
            if addon and not self.pk_url.hasFocus():
                try:
                    self.pk_url.setText((self.mod() / 'mod_url.txt').read_text(encoding='utf-8').strip())
                except OSError:
                    self.pk_url.setText('')

        def zip_pack(self):
            try:
                z = core.zip_pack(self.mod(), None, self.pk_url.text())
            except StudioError as e:
                QMessageBox.warning(self, 'Zip', str(e))
                return
            self.say(f'Zip made: {z}')
            if not self.pk_url.text().strip():
                self.say('No download link yet: upload the zip, put the link in the box and press the button again (it is saved in mod_url.txt).')
            open_folder(z.parent)

        def bump(self):
            try:
                self.say(core.bump_version([self.mod()]))
            except StudioError as e:
                QMessageBox.warning(self, 'Bump version', str(e))

        # ----- drag and drop, refresh
        def dragEnterEvent(self, e):
            if any(u.toLocalFile().lower().endswith('.bsp') for u in e.mimeData().urls()):
                e.acceptProposedAction()

        def dropEvent(self, e):
            files = [u.toLocalFile() for u in e.mimeData().urls() if u.toLocalFile().lower().endswith('.bsp')]
            if files:
                self.add_maps(files)

        def refresh(self, *_):
            if self.mod():
                self.settings['last'] = str(self.mod())
                core.save_settings(self.settings)
            self.refresh_start()
            self.refresh_maps()
            self.refresh_packs()

        def closeEvent(self, e):
            if self.job and self.job.isRunning():
                self.job.stop = True
                self.job.wait(3000)
            super().closeEvent(e)

    if sys.platform.startswith('linux') and getattr(sys, 'frozen', False):
        os.environ['QT_QPA_PLATFORMTHEME'] = 'generic'        # the packaged Qt can not use the desktop's (KDE) theme: it prints "Unknown protocol 'file'"
    app = QApplication.instance() or QApplication(sys.argv)
    w = Window()
    w.show()
    return app.exec()


def main():
    try:
        return cli(sys.argv[1:]) or 0
    except StudioError as e:
        print('Error: ' + str(e), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
