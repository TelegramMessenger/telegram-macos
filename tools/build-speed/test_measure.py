import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure

LOG = """[0/2] Write swift-version.txt
[1/9] Emitting module SettingsUI
[2/9] Compiling SettingsUI Privacy.swift
[3/9] Compiling SettingsUI Sessions.swift
[3/9] Compiling SettingsUI Sessions.swift
[4/9] Compiling AppWiring Links.swift
[5/9] Compiling SettingsUI resource_bundle_accessor.swift
[6/9] Wrapping AST for Telegram for debugging
[9/9] Linking Telegram
"""


class MeasureTests(unittest.TestCase):
    def test_every_probe_has_its_place_once(self):
        for module, (path, anchor) in measure.PROBE_SITES.items():
            self.assertEqual(measure.read(path).decode("utf-8").count(anchor), 1, module)
        self.assertTrue(measure.read(measure.LOOM_PROBE))

    def test_an_edit_changes_the_file_and_is_taken_back(self):
        path, _ = measure.PROBE_SITES["SettingsUI"]
        before = measure.read(path)
        for scenario in ("body", "public", "internal"):
            saved = measure.apply_edit(scenario, "SettingsUI", None)
            try:
                self.assertNotEqual(measure.read(path), before)
            finally:
                measure.write(*saved)
            self.assertEqual(measure.read(path), before)

    def test_the_steps_of_swiftpm_are_counted(self):
        counted = measure.count_swiftpm(LOG)
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (4, 1, ["Telegram"]))
        self.assertEqual(counted["compiled_per_target"], {"SettingsUI": 3, "AppWiring": 1})


if __name__ == "__main__":
    unittest.main()
