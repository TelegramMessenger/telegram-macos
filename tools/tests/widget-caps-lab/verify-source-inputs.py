import argparse
import hashlib
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('output', type=Path)
parser.add_argument('--working-tree', action='store_true')
args = parser.parse_args()
expected = json.loads(Path(__file__).with_name('required-sources.json').read_text())
result = {'workingTreeMatches': True, 'committedGitlinksMatch': True, 'dependencies': {}, 'failures': []}
for dependency, files in expected.items():
    tree = subprocess.check_output(['git', 'ls-tree', 'HEAD', dependency], cwd=root, text=True).split()
    pin = tree[2] if len(tree) >= 3 and tree[0] == '160000' else None
    details = {'parentGitlink': pin, 'files': {}}
    for name, digest in files.items():
        path = root / dependency / name
        working_matches = path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == digest
        committed = subprocess.run(['git', 'show', str(pin) + ':' + name], cwd=root / dependency, capture_output=True)
        committed_matches = pin is not None and committed.returncode == 0 and hashlib.sha256(committed.stdout).hexdigest() == digest
        details['files'][name] = {'workingTreeMatches': working_matches, 'committedGitlinkMatches': committed_matches}
        result['workingTreeMatches'] &= working_matches
        result['committedGitlinksMatch'] &= committed_matches
        if not working_matches:
            result['failures'].append('working source differs: ' + dependency + '/' + name)
        if not args.working_tree and not committed_matches:
            result['failures'].append('parent gitlink does not capture: ' + dependency + '/' + name)
    result['dependencies'][dependency] = details
result['passed'] = not result['failures']
args.output.parent.mkdir(parents=True, exist_ok=True)
args.output.write_text(json.dumps(result, indent=2) + '\n')
for failure in result['failures']:
    print(failure)
if not result['passed']:
    raise SystemExit(1)
