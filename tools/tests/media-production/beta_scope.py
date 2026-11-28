from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]


def verify_beta(*paths):
    for path in paths:
        expected = subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT)
        if (ROOT / path).read_bytes() != expected:
            raise AssertionError('Deferred route differs from beta: ' + path)
    print(f'{len(paths)} deferred production routes match beta exactly')
