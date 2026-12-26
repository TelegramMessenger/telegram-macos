import os
import sys
import tempfile
import unittest
from unittest.mock import patch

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
            text = measure.read(path).decode("utf-8").replace("\r\n", "\n")
            self.assertEqual(text.count(anchor), 1, module)
        self.assertTrue(measure.read(measure.LOOM_PROBE))

    def test_swift_edits_preserve_line_endings(self):
        anchor = measure.PROBE_SITES["TelegramTheme"][1]
        source = f"func refresh() {{\n{anchor}\n}}\n"
        edits = {
            "body": source.replace(anchor, anchor + "\n        _ = 0"),
            "public": source + "\npublic let buildSpeedProbeTelegramTheme = 0\n",
            "internal": source + "\nlet buildSpeedProbeTelegramTheme = 0\n",
        }
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "Probe.swift")
            for newline in ("\n", "\r\n"):
                before = source.replace("\n", newline).encode()
                for scenario, expected in edits.items():
                    with self.subTest(newline=newline, scenario=scenario):
                        measure.write(path, before)
                        saved = measure.apply_edit(scenario, "TelegramTheme", (path, anchor))
                        self.assertEqual(measure.read(path), expected.replace("\n", newline).encode())
                        measure.write(*saved)
                        self.assertEqual(measure.read(path), before)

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

    @patch.object(measure, "MAC", True)
    @patch.object(measure.subprocess, "call", return_value=0)
    def test_package_build_resolves_derived_data_before_changing_directory(self, call):
        measure.build("dd", os.devnull, [], "LoomWidgets")
        command = call.call_args.args[0]
        self.assertEqual(call.call_args.kwargs["cwd"], os.path.join(measure.REPO, "packages", "LoomWidgets"))
        self.assertEqual(command[command.index("-scheme") + 1], "LoomWidgets")
        self.assertEqual(command[command.index("-derivedDataPath") + 1], os.path.abspath("dd"))
        self.assertNotIn("-workspace", command)

    @patch.object(measure, "MAC", True)
    def test_timing_summary_does_not_add_a_link(self):
        with tempfile.TemporaryDirectory() as folder:
            log = os.path.join(folder, "build.log")
            with open(log, "w") as f:
                f.write("Ld /tmp/LoomCore.o normal (in target 'LoomCore')\n")
                f.write("Build Timing Summary\nLd (1 task) | 0.027 seconds\n")
            self.assertEqual(measure.count(log)["relinked"], ["LoomCore.o"])

    def test_xcode_paths_with_spaces(self):
        log = r"""SwiftCompile normal arm64 Compiling\ One.swift /My\ App/One.swift (in target 'ChatUI')
SwiftCompile normal arm64 /My\ App/One.swift (in target 'ChatUI')
SwiftCompile normal arm64 /Other/Two.swift (in target 'SettingsUI')
Ld /Derived\ Data/My\ App normal (in target 'My App')
"""
        counted = measure.count_xcode(log)
        self.assertEqual(counted["swift_files"], 2)
        self.assertEqual(counted["compiled_per_target"], {"ChatUI": 1, "SettingsUI": 1})
        self.assertEqual(counted["relinked"], ["My App"])

    def test_the_steps_of_swiftpm_are_counted(self):
        counted = measure.count_swiftpm(LOG)
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (4, 1, ["Telegram"]))
        self.assertEqual(counted["compiled_per_target"], {"SettingsUI": 3, "AppWiring": 1})

    def test_the_targets_of_swiftpm_6_4_are_counted_and_its_files_are_unknown(self):
        log = "\n".join(["[1\u2009/\u20095] SettingsUI", "warning: a warning", "[5\u2009/\u20098] SettingsUI",
                         "[7\u2009/\u20099] SettingsUI_SettingsUI", "[9\u2009/\u20099] Telegram-product", "Build complete! (17.05 secs)", ""])
        counted = measure.count_swiftpm(log)
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (None, 1, ["Telegram"]))

    def test_a_product_that_swiftpm_6_4_names_again_is_one_link(self):
        log = "\n".join(["[3\u2009/\u20099] loom-plans-product", "[4\u2009/\u20099] LoomTelegram", "[6\u2009/\u20099] loom-plans-product",
                         "[8\u2009/\u20099] LoomTelegram-product", "[9\u2009/\u20099] loom-plans-product", ""])
        counted = measure.count_swiftpm(log)
        self.assertEqual((counted["targets_relinked"], counted["relinked"]), (2, ["loom-plans", "LoomTelegram"]))

    def test_a_build_that_did_nothing_counts_nothing(self):
        counted = measure.count_swiftpm("Build complete! (0.52s)\n")
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (0, 0, []))


if __name__ == "__main__":
    unittest.main()
