import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[4]
RUNNER = ROOT / 'tools/tests/docs-p2-lab/signed-run.sh'


class SignedRunnerTests(unittest.TestCase):
    def run_mock_lab(self, checks, budget):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            commands = root / 'commands'
            commands.mkdir()
            binary = root / 'bin'
            binary.mkdir()
            (binary / 'SwiftMath_SwiftMath.bundle').mkdir()
            for name in ['DocsP2Lab', 'DocsP2Service']:
                path = binary / name
                path.write_text('#!/bin/sh\nexit 0\n')
                path.chmod(0o755)
            stub = '''import os
from pathlib import Path
import sys
name = Path(sys.argv[0]).name
args = sys.argv[1:]
if name == 'python3':
    if args[0] == '-m':
        raise SystemExit(int(os.environ['MOCK_CHECKS_STATUS']))
    if args[0].endswith('/budget.py'):
        Path(os.environ['MOCK_BUDGET_MARKER']).write_text('budget reached')
        raise SystemExit(int(os.environ['MOCK_BUDGET_STATUS']))
if name == 'swift' and '--show-bin-path' in args:
    print(os.environ['MOCK_LAB_BINARY'])
'''
            for name in ['python3', 'swift', 'codesign']:
                path = commands / name
                path.write_text('#!' + sys.executable + '\n' + stub)
                path.chmod(0o755)
            marker = root / 'budget-reached'
            env = dict(os.environ, PATH=str(commands) + ':' + os.environ['PATH'], IMAGE_LAB_SIGN_IDENTITY='mock-only', MOCK_CHECKS_STATUS=str(checks), MOCK_BUDGET_STATUS=str(budget), MOCK_BUDGET_MARKER=str(marker), MOCK_LAB_BINARY=str(binary))
            result = subprocess.run(['/bin/bash', str(RUNNER), str(root / 'output')], env=env, capture_output=True, text=True)
            return result.returncode, marker.exists(), result.stderr

    def test_route_failure_still_collects_budgets_and_fails(self):
        status, budget, error = self.run_mock_lab(1, 0)
        self.assertTrue(budget, error)
        self.assertNotEqual(status, 0)

    def test_budget_failure_is_fatal(self):
        status, budget, error = self.run_mock_lab(0, 1)
        self.assertTrue(budget, error)
        self.assertNotEqual(status, 0)

    def test_all_gates_must_pass(self):
        status, budget, error = self.run_mock_lab(0, 0)
        self.assertTrue(budget, error)
        self.assertEqual(status, 0, error)
