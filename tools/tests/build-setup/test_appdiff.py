import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
EXTENSION = Path("Contents/Extensions/FocusIntents.appex/Contents")
EXECUTABLE = EXTENSION / "MacOS/Telegram Focus Filters"


class AppDiffTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="app comparison ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.apps = [self.root / name for name in ["First Telegram.app", "Second Telegram.app"]]
        self.env = dict(os.environ, TMPDIR=str(self.root))
        header = struct.pack("<8I", 0xfeedfacf, 0x0100000c, 0, 2, 0, 0, 0, 0)
        for app in self.apps:
            executable = app / EXECUTABLE
            executable.parent.mkdir(parents=True)
            executable.write_bytes(header + b"focus")
        if sys.platform != "darwin":
            compiler = self.root / "clang++"
            compiler.write_text(
                '#!/bin/sh\n'
                'while [ "$1" != "-o" ]; do shift; done\n'
                'cp "$APPDIFF_TEST_HELPER" "$2"\n'
            )
            compiler.chmod(0o755)
            helper = self.root / "helper"
            helper.write_text(
                '#!/bin/sh\n'
                '[ "$#" -eq 2 ] || exit 2\n'
                'if cmp -s "$1" "$2"; then echo Equal; else echo "Not Equal"; exit 1; fi\n'
            )
            helper.chmod(0o755)
            self.env.update(APPDIFF_TEST_HELPER=str(helper), PATH=str(self.root) + os.pathsep + self.env["PATH"])

    def compare(self):
        return subprocess.run(
            [sys.executable, ROOT / "buildbox/appdiff.py", *self.apps],
            cwd=self.root, env=self.env, capture_output=True, text=True,
        )

    def test_equal_executables_with_spaces_allow_different_signatures(self):
        signed = self.apps[0] / EXTENSION
        signature = signed / "_CodeSignature/CodeResources"
        signature.parent.mkdir()
        signature.write_bytes(b"signed")
        (signed / "embedded.provisionprofile").write_bytes(b"profile")
        result = self.compare()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @unittest.skipUnless(sys.platform == "darwin", "requires the native Mach-O comparison helper")
    def test_native_helper_compares_code_independently_of_embedded_signatures(self):
        def executable(code, signature):
            header = struct.pack("<8I", 0xfeedfacf, 0x0100000c, 0, 2, 1, 16, 0, 0)
            signature_command = struct.pack("<4I", 0x1d, 16, 48 + len(code), len(signature))
            return header + signature_command + code + signature

        for app, signature in zip(self.apps, [b"first signature", b"other"]):
            (app / EXECUTABLE).write_bytes(executable(b"focus", signature))
        result = self.compare()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        (self.apps[1] / EXECUTABLE).write_bytes(executable(b"edit!", b"other"))
        result = self.compare()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(EXECUTABLE), result.stdout)

    def test_changed_executable_is_reported(self):
        with (self.apps[1] / EXECUTABLE).open("ab") as binary:
            binary.write(b"changed")
        result = self.compare()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(EXECUTABLE), result.stdout)


if __name__ == "__main__":
    unittest.main()
