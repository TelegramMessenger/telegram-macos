"""Regression coverage for the Windows Swift build-tool Python launcher."""
import os
import sys
import unittest
from unittest.mock import patch

import build


class PythonLauncherTests(unittest.TestCase):
    def child_env(self, system, command, inherited, **overrides):
        with patch.object(build, "SYSTEM", system), patch.dict(os.environ, inherited, clear=True), \
             patch.object(build.subprocess, "run") as process:
            build.run(*command, **overrides)
            self.assertEqual(dict(os.environ), inherited)
            self.assertEqual(process.call_args.args[0], list(command))
            return process.call_args.kwargs["env"]

    def test_windows_swift_uses_running_interpreter(self):
        inherited = {"PATH": r"C:\Users\example\AppData\Local\Microsoft\WindowsApps", "SDKROOT": "sdk"}
        self.assertEqual(self.child_env("Windows", ("swift", "build"), inherited),
                         inherited | {"PYTHON": sys.executable})

    def test_empty_setting_uses_running_interpreter(self):
        self.assertEqual(self.child_env("Windows", ("swift", "test"), {"PYTHON": ""})["PYTHON"], sys.executable)

    def test_explicit_parent_interpreter_is_preserved(self):
        inherited = {"PYTHON": r"C:\Python313\python.exe"}
        self.assertEqual(self.child_env("Windows", ("swift", "build"), inherited), inherited)

    def test_explicit_child_interpreter_has_priority(self):
        self.assertEqual(self.child_env("Windows", ("swift", "build"), {"PYTHON": "parent"}, PYTHON="child"),
                         {"PYTHON": "child"})

    def test_other_platforms_and_programs_keep_original_environment(self):
        inherited = {"PATH": "path"}
        for system, command in (("Windows", ("cargo", "build")), ("Linux", ("swift", "build")), ("Darwin", ("swift", "build"))):
            with self.subTest(system=system, command=command):
                self.assertEqual(self.child_env(system, command, inherited), inherited)


if __name__ == "__main__":
    unittest.main()
