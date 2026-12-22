from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import tgdocs_ios as ios


class IOSIndexTests(unittest.TestCase):
    def test_unicode_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            swift = "submodules/Чат/Chat View.swift"
            guide = "docs/Меню.md"
            for name in (ios.IOS_STRINGS, swift, guide, "third-party/Чат.swift", "docs/superpowers/Чат.md"):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            for quote in ("true", "false"):
                with self.subTest(quote=quote), patch.object(ios, "locate", return_value=(directory, "test")):
                    subprocess.run(["git", "config", "core.quotePath", quote], cwd=root, check=True)
                    index = ios.load(directory, cache=False)
                    self.assertEqual(index["files"], [swift])
                    self.assertEqual(index["guides"], [guide])


if __name__ == "__main__":
    unittest.main()
