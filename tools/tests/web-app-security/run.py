import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--configuration', choices=['debug', 'release'], default='debug')
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='web-app-security-') as directory:
    directory = Path(directory)
    environment = os.environ.copy()
    environment['LOOM_PORTABLE'] = '1'
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(root / 'packages/WebAppUI'), '--scratch-path', str(directory), '--filter', 'MiniAppSecurityTests', '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--configuration', args.configuration], env=environment).returncode)
