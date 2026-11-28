import argparse
from pathlib import Path
import subprocess
import sys


root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--repeat', type=int, default=1)
parser.add_argument('--include-release', action='store_true')
args = parser.parse_args()
if args.repeat < 1:
    parser.error('--repeat must be positive')

configurations = ['debug', 'release'] if args.include_release else ['debug']
suites = ['database-security', 'passcode-database-transaction', 'passcode-integration', 'web-app-security']
commands = [
    [sys.executable, str(root / 'tools/tests' / suite / 'run.py'), '--configuration', configuration]
    for configuration in configurations
    for suite in suites
]
commands += [
    [sys.executable, str(root / 'tools/tests' / suite / 'run.py')]
    for suite in ['local-agent-passcode', 'assistant-storage', 'media-storage-suspension']
]
for iteration in range(args.repeat):
    for command in commands:
        print(f'Security regression round {iteration + 1}/{args.repeat}: {Path(command[1]).parent.name} {" ".join(command[2:])}', flush=True)
        subprocess.run(command, cwd=root, check=True)
print('All security regression suites passed.', flush=True)
