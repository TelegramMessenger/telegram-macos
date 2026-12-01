import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


class SurfacePolicyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = Path(__file__).with_name("backend-tests.c").read_text()
        match = re.search(r"static bool skip_surface_tests\(void\) \{.*?\n\}", source, re.S)
        if match is None:
            raise AssertionError("Native diagnostic has no explicit surface-skip policy")
        cls.scratch = tempfile.TemporaryDirectory()
        path = Path(cls.scratch.name)
        program = path / "policy.c"
        program.write_text("#include <stdbool.h>\n#include <stdlib.h>\n#include <string.h>\n" + match.group(0) + "\nint main(void) { return skip_surface_tests() ? 1 : 0; }\n")
        cls.binary = path / "policy"
        subprocess.run(["xcrun", "clang", "-std=c11", "-Wall", "-Werror", str(program), "-o", str(cls.binary)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def skipped(self, value):
        environment = dict(os.environ)
        environment.pop("MEDIA_BACKEND_SKIP_SURFACE_TESTS", None)
        if value is not None:
            environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] = value
        return subprocess.run([str(self.binary)], env=environment).returncode == 1

    def test_default_is_full(self):
        self.assertFalse(self.skipped(None))

    def test_zero_is_full(self):
        self.assertFalse(self.skipped("0"))

    def test_only_explicit_one_skips(self):
        self.assertTrue(self.skipped("1"))

    def test_empty_or_other_values_do_not_skip(self):
        self.assertFalse(self.skipped(""))
        self.assertFalse(self.skipped("true"))


if __name__ == "__main__":
    unittest.main()
