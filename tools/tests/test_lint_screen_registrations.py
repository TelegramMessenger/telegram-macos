import runpy
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

scan = runpy.run_path(str(Path(__file__).resolve().parents[1] / "lint-screen-registrations"))["scan"]


class ScreenRegistrationTests(unittest.TestCase):
    def test_counts_multiline_calls_without_a_single_line_match(self):
        with tempfile.TemporaryDirectory() as directory:
            subprocess.run(["git", "init", "-q", directory], check=True)
            folder = Path(directory, "packages/Example/Sources")
            folder.mkdir(parents=True)
            (folder / "Panel.swift").write_text("LoomScreenRegistry\n    .register(id)\nLoomScreenRegistry\n    .registerScreen(other)\n")
            (folder / "Other.swift").write_text("LoomScreenRegistry.lookup(id)\n")
            with mock.patch.dict(scan.__globals__, ROOT=directory):
                self.assertEqual(scan(), {"packages/Example/Sources/Panel.swift": 2})


if __name__ == "__main__":
    unittest.main()
