import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NOVA = "core-xprojects/nova-engine/"
SCRIPTS = (
    "tools/loom/loom",
    "tools/loom/compile-screens.sh",
    "tools/loom/fuzz.sh",
    "tools/loom-telegram-gen/run",
    "tools/loom-telegram-gen/test",
    "rust/app/build.sh",
    "core-xprojects/speech-native/speech-native/build.sh",
    "core-xprojects/wallet-engine/wallet-engine/build.sh",
    "core-xprojects/mtproto-engine/mtproto-engine/build.sh",
    "core-xprojects/tinyasr/build.sh",
    "core-xprojects/tlottie/build.sh",
    "core-xprojects/loom-media/build.sh",
    NOVA + "nova-engine/build.sh",
    NOVA + "nova-engine/build-linux.sh",
    NOVA + "nova-engine/build-windows.sh",
    NOVA + "tests/test-linux.sh",
    NOVA + "tests/test-windows.sh",
)


class CDPathTests(unittest.TestCase):
    def test_scripts_drop_cdpath_before_they_change_folder(self):
        for script in SCRIPTS:
            with self.subTest(script):
                lines = (ROOT / script).read_text(encoding="utf-8").splitlines()
                first = next(number for number, line in enumerate(lines) if "cd " in line)
                self.assertIn("unset CDPATH", lines[:first])

    @unittest.skipIf(os.name == "nt", "runs the script with the system bash")
    def test_relative_start_with_cdpath_runs_in_one_root(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            (root / "tools/loom").mkdir(parents=True)
            shutil.copy(ROOT / "tools/loom/loom", root / "tools/loom/loom")
            (root / "tools/loom/require-engine.sh").write_text('printf "%s" "$1" > "$1/seen"\nexit 7\n', encoding="utf-8")
            environment = dict(os.environ, CDPATH=".")
            environment.pop("LOOM_BIN", None)
            result = subprocess.run(["bash", "tools/loom/loom"], cwd=root, env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 7, result.stderr)
            self.assertEqual((root / "seen").read_text(encoding="utf-8"), str(root))


if __name__ == "__main__":
    unittest.main()
