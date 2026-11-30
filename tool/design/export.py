"""Render the Misty OS icon set and copy it into assets/.

    pip install skia-python pillow
    python3 tool/design/export.py
"""
import os
import subprocess
import sys

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
OUT = os.path.join(ROOT, 'build', 'design', 'icons')

APPS = ['terminal', 'files', 'settings', 'calculator', 'notes', 'desktop', 'launchpad', 'trash', 'trash_full']
FOLDERS = ['home', 'projects', 'downloads', 'phone', 'documents', 'pictures', 'music', 'desktop', 'generic']
AGENTS = ['opencode', 'claude', 'codex', 'gemini']

subprocess.check_call([sys.executable, os.path.join(HERE, 'make_icons.py')], cwd=HERE)
subprocess.check_call([sys.executable, os.path.join(HERE, 'make_folders.py')], cwd=HERE)
subprocess.check_call([sys.executable, os.path.join(HERE, 'make_agents.py')], cwd=HERE)

for name in APPS:
    Image.open(os.path.join(OUT, f'{name}.png')).convert('RGBA').resize((512, 512), Image.LANCZOS) \
        .save(os.path.join(ROOT, 'assets', 'icons', 'apps', f'{name}.png'), optimize=True)
for name in FOLDERS:
    Image.open(os.path.join(OUT, f'folder_{name}.png')).convert('RGBA').resize((384, 384), Image.LANCZOS) \
        .save(os.path.join(ROOT, 'assets', 'icons', 'folders', f'{name}.png'), optimize=True)
os.makedirs(os.path.join(ROOT, 'assets', 'icons', 'agents'), exist_ok=True)
for name in AGENTS:
    Image.open(os.path.join(OUT, f'agent_{name}.png')).convert('RGBA').resize((512, 512), Image.LANCZOS) \
        .save(os.path.join(ROOT, 'assets', 'icons', 'agents', f'{name}.png'), optimize=True)
print('Icons exported to assets/icons/{apps,folders,agents}')
