#!/usr/bin/env python3
"""Build GoldSrc Studio as a stand-alone app (Windows .exe, macOS .app, Linux binary): whatever system this is run on.

    pip install pyinstaller numpy pillow
    python dev-tools/build_app.py

The result is in dist/ (GoldSrcStudio.exe, GoldSrcStudio.app or GoldSrcStudio). PyInstaller does not cross-compile: build on each system you
ship for (a GitHub Actions matrix with windows / macos / ubuntu runners does exactly that). The app has the map converter, the addon tools
and the window. The developer tools tab (baking models) only appears when the app sits in a checkout of the repository, so it is not in
the shipped build.
"""
import os, subprocess, sys
from pathlib import Path

here = Path(__file__).resolve().parent
sep = os.pathsep
cmd = [sys.executable, '-m', 'PyInstaller', '--noconfirm', '--clean', '--onefile', '--windowed', '--name', 'GoldSrcStudio',
       '--paths', str(here),
       '--add-data', f'{here / "map_pack_loader.lua"}{sep}.', '--add-data', f'{here / "icon-hlmod.png"}{sep}.',
       '--hidden-import', 'bsp2port', '--hidden-import', 'studio_core', '--hidden-import', 'PIL._tkinter_finder',
       '--distpath', str(here.parent / 'dist'), '--workpath', str(here.parent / 'build'), '--specpath', str(here.parent / 'build'),
       str(here / 'studio.py')]
if (here / 'icon.ico').exists():
    cmd[cmd.index('--name'):cmd.index('--name')] = ['--icon', str(here / 'icon.ico')]
sys.exit(subprocess.call(cmd))
