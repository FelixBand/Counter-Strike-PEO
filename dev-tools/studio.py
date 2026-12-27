#!/usr/bin/env python3
"""GoldSrc Studio: set up the game files, add maps, make map packs.

    python dev-tools/studio.py                              the window (needs PyQt6: pip install PyQt6)
    python dev-tools/studio.py status [--mod DIR]           are the cstrike and valve folders there?
    python dev-tools/studio.py import SRC [--mod DIR]       copy cstrike/valve from an install (SRC: its folder, or the cstrike folder)
    python dev-tools/studio.py map add a.bsp b.bsp [--mod DIR] [--nav f.nav] [--wad-dir DIR]
    python dev-tools/studio.py map list [--mod DIR]  |  map remove NAME [--mod DIR]  |  map register [--mod DIR]
    python dev-tools/studio.py pack new NAME [--parent DIR] [--title T]  |  pack zip --mod DIR [--url URL]  |  pack bump --mod DIR
    python dev-tools/studio.py doctor

The game reads the original Counter-Strike 1.6 files as they are, so nothing is converted. Without --mod the Counter-Strike mod next to
dev-tools is used. Exit code: 0 fine, 1 an error.
"""
import argparse, sys
from pathlib import Path

import studio_core as core
from studio_core import StudioError


# ===== command line ======================================================================================================
def target(args):
    mod = Path(args.mod) if getattr(args, 'mod', None) else core.game_mod()
    if not mod or not core.looks_like_mod(mod):
        raise StudioError('Say which mod folder to use with --mod (the Counter-Strike mod was not found next to dev-tools).')
    return mod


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
    k = sub.add_parser('pack').add_subparsers(dest='sub', required=True)
    p = k.add_parser('new'); p.add_argument('name'); p.add_argument('--parent', default=None); p.add_argument('--title')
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
    if args.cmd == 'pack':
        if args.sub == 'new':
            parent = Path(args.parent) if args.parent else (core.game_mod() or core.REPO).parent
            print(core.new_pack(parent, args.name, args.title))
        elif args.sub == 'zip':
            print(core.zip_pack(args.mod, args.dest, args.url))
        else:
            print(core.bump_version([args.mod], args.to))
        return 0


# ===== window ============================================================================================================
HELP = """
<h2>How it works</h2>
<p>The game reads the <b>original Counter-Strike 1.6 files</b> as they are: maps, textures, models, sounds. Nothing is converted. It needs
two folders from your own Counter-Strike 1.6 install inside the mod: <code>cstrike</code> and <code>valve</code>.</p>
<h3>1. Game files</h3>
<p>On the <b>Start</b> tab, pick your install (Steam is searched for you) and press <b>Copy game files</b>. Files that are already there are
kept, so you can run it again. DLLs, icons and installers are left out: the game can never use them.</p>
<h3>2. Maps</h3>
<p>On the <b>Maps</b> tab press <b>Add maps</b> (or drop <code>.bsp</code> files onto the window). Studio copies the map, its <code>.nav</code>
(bots) and the <code>.wad</code> texture files it asks for, writes the map's chart in <code>data/&lt;map&gt;/</code> and puts it in the week file,
so it is in <b>Freeplay</b> straight away. Only GoldSrc maps work (the ones from Counter-Strike 1.6 and Half-Life 1).</p>
<p>You can also just drop files into <code>cstrike/maps</code> yourself and press <b>Add the maps already in the folder</b>. (The game also does
that by itself when you start any map, and the new maps are in Freeplay the next time you open it.)</p>
<h3>3. Sharing: map packs</h3>
<p>A <b>map pack</b> is a small mod that carries maps. Make one on the <b>Map packs</b> tab, choose it at the top, add your maps to it, then zip it.
Put the zip's download link in the box: players who join your room are offered the download. Everyone also needs the Counter-Strike mod.</p>
<h3>Good to know</h3>
<ul>
<li>A map <b>without a .nav</b> file has no bots. Counter-Strike 1.6 writes one in <code>cstrike/maps</code> when you play the map there with bots.</li>
<li>Walls in <b>one flat colour</b> mean a <code>.wad</code> file is missing. Put it in the mod's <code>cstrike</code> folder.</li>
<li>Map names use lowercase letters, digits, <code>_</code> and <code>-</code>. Studio fixes the name for you.</li>
<li>What a map is used for (bomb, hostage rescue, VIP, escape, or <b>sandbox</b>) is read from what is in it.</li>
<li>Source engine maps (CS:S, CS:GO, HL2) are a different format and do not work.</li>
<li>Then start Psych Online, open the <b>Mods</b> menu, and check the mods are enabled (for a pack, both it and Counter-Strike).</li>
</ul>
"""


def gui():
    try:
        from PyQt6.QtCore import Qt, QThread, QUrl, pyqtSignal
        from PyQt6.QtGui import QDesktopServices
        from PyQt6.QtWidgets import (QApplication, QComboBox, QFileDialog, QFormLayout, QFrame, QGroupBox, QHBoxLayout, QHeaderView, QLabel, QLineEdit,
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
        QDesktopServices.openUrl(QUrl.fromLocalFile(str(p)))

    def pick_dir(parent, title, start=''):
        return QFileDialog.getExistingDirectory(parent, title, start) or None

    class Window(QMainWindow):
        def __init__(self):
            super().__init__()
            self.setWindowTitle('GoldSrc Studio')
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
            col.addLayout(top)

            self.tabs = QTabWidget()
            col.addWidget(self.tabs, 1)
            self.tabs.addTab(self.start_tab(), 'Start')
            self.tabs.addTab(self.maps_tab(), 'Maps')
            self.tabs.addTab(self.packs_tab(), 'Map packs')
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
            for m in core.find_mods(self.settings.get('mods', [])):
                self.mods.addItem(m.label(), m.path)
            want = select or self.settings.get('last')
            for i in range(self.mods.count()):
                if want and str(self.mods.itemData(i)) == str(want):
                    self.mods.setCurrentIndex(i)
            self.mods.blockSignals(False)
            self.refresh()

        def browse_mod(self):
            d = pick_dir(self, 'Pick a mod folder (the Counter-Strike mod or a map pack)')
            if not d:
                return
            if not core.looks_like_mod(d):
                QMessageBox.warning(self, 'Not a mod', 'That folder has no pack.json or weeks folder, so it does not look like a mod.')
                return
            self.settings['mods'] = sorted({*self.settings.get('mods', []), d})
            self.load_mods(d)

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

        def refresh_start(self):
            mod = self.mod()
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
                    text += ' (not needed: a map pack uses the Counter-Strike mod\'s files)'
                lab = QLabel(text)
                lab.setWordWrap(True)
                self.rows_l.addWidget(lab)
            ok = all(s.exists for s in core.folder_status(mod))
            if game:
                self.intro.setText('<h3>Ready to play</h3>Both game folders are in place. Next: add your own maps on the <b>Maps</b> tab.' if ok else
                                   '<h3>Step 1: get the game files</h3>The mod reads the real Counter-Strike 1.6 maps, models and sounds. '
                                   'Copy the <b>cstrike</b> and <b>valve</b> folders in from your own install below.')
            else:
                self.intro.setText('<h3>This is a map pack</h3>A pack carries maps; the Counter-Strike mod supplies the game. '
                                   'Add maps on the <b>Maps</b> tab. Only add game files here if your maps need extras (rare).')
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
            files, _ = QFileDialog.getOpenFileNames(self, 'Pick GoldSrc maps', self.settings.get('last_bsp', ''), 'Maps (*.bsp)')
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
                                 ('Counter-Strike must be enabled.' if self.mod_is_game() else 'both this pack and Counter-Strike must be enabled.'))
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

        # ----- packs tab
        def packs_tab(self):
            w = QWidget()
            col = QVBoxLayout(w)
            col.addWidget(QLabel('A <b>map pack</b> is a small mod that carries maps, so other players get them when they join your room.'))
            g = QGroupBox('Make a new pack')
            f = QFormLayout(g)
            self.pk_name, self.pk_title, self.pk_parent = QLineEdit(), QLineEdit(), QLineEdit()
            self.pk_name.setPlaceholderText('MyMapPack  (letters, digits, - and _)')
            self.pk_title.setPlaceholderText('Name shown in Psych Online (optional)')
            f.addRow('Folder name', self.pk_name)
            f.addRow('Title', self.pk_title)
            r = QHBoxLayout()
            r.addWidget(self.pk_parent, 1)
            b = QPushButton('Browse...')
            b.clicked.connect(lambda: self.pk_parent.setText(pick_dir(self, 'Where should the pack go? (Psych Online\'s mods folder)') or self.pk_parent.text()))
            r.addWidget(b)
            f.addRow('Create in', r)
            b = QPushButton('Create pack')
            b.clicked.connect(self.new_pack)
            f.addRow('', b)
            col.addWidget(g)
            self.share = QGroupBox('Share the selected pack')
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

        def refresh_packs(self):
            pack = bool(self.mod()) and not self.mod_is_game()
            self.share.setEnabled(pack)
            self.share_note.setText('' if pack else 'Pick a map pack at the top to share it. (The Counter-Strike mod itself is not a pack.)')
            if not self.pk_parent.text():
                gm = core.game_mod()
                self.pk_parent.setText(str((gm or core.REPO).parent))
            if pack and not self.pk_url.hasFocus():
                try:
                    self.pk_url.setText((self.mod() / 'mod_url.txt').read_text(encoding='utf-8').strip())
                except OSError:
                    self.pk_url.setText('')

        def new_pack(self):
            try:
                p = core.new_pack(self.pk_parent.text().strip(), self.pk_name.text().strip(), self.pk_title.text().strip() or None)
            except StudioError as e:
                QMessageBox.warning(self, 'New pack', str(e))
                return
            self.say(f'Pack created: {p}')
            self.settings['mods'] = sorted({*self.settings.get('mods', []), str(p)})
            self.load_mods(p)
            self.tabs.setCurrentIndex(1)
            self.statusBar().showMessage('Pack created and selected. Add its maps here.')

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
