import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stage


class PublicSourcesTests(unittest.TestCase):
    def test_open_files_are_listed_neither_by_the_pinned_nor_by_the_public_sources(self):
        for body in ("    for fd in 0 ..< maxFd {\n        errno = 0;\n    }\n", "    var fd: Int32 = 0\n    while fd < maxFd {\n        fd += 1\n    }\n"):
            text = f"public func printOpenFiles() {{\n{body}}}\n\nstruct FileIdentity {{\n}}\n"
            for pattern, replacement in stage.COMMON_RENAMES:
                text = pattern.sub(replacement, text)
            self.assertEqual(text, "public func printOpenFiles() {\n}\n\nstruct FileIdentity {\n}\n")


if __name__ == "__main__":
    unittest.main()
