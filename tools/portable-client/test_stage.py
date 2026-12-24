import contextlib
import io
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stage
from stage import files


class IconTests(unittest.TestCase):
    def test_every_icon_has_a_drawing(self):
        self.assertEqual([icon["file"] for icon in stage.ICONS.values() if not stage.drawing(icon["file"]).is_file()], [])

    def test_the_newest_messages_button_has_its_arrow(self):
        icon = stage.ICONS["icon.chatNavigation.scroller"]
        self.assertEqual(icon["tint"], "palette.text")
        self.assertIn(b"M9.5 16l9 9 9-9", stage.drawing(icon["file"]).read_bytes())


class CredentialTests(unittest.TestCase):
    PUBLIC = 'static var apiId: Int32 {\n Int32(environment("TELEGRAM_API_ID")) ?? 9 }\nstatic var apiHash: String {\n environment("TELEGRAM_API_HASH") }'

    def test_public_checkout_reads_the_environment(self):
        self.assertEqual(stage.credentials(self.PUBLIC, {"TELEGRAM_API_ID": "17", "TELEGRAM_API_HASH": "abc"}), ["17", "abc"])
        with contextlib.redirect_stderr(io.StringIO()) as warning:
            self.assertEqual(stage.credentials(self.PUBLIC, {}), ["9", ""])
        self.assertIn("--sample", warning.getvalue())

    def test_values_in_the_source_win(self):
        source = 'static var apiId: Int32 {\n return 5 }\nstatic var apiHash: String {\n return "abc" }'
        self.assertEqual(stage.credentials(source, {"TELEGRAM_API_ID": "17"}), ["5", "abc"])

    def test_unusable_values_are_refused(self):
        for environment in ({"TELEGRAM_API_ID": "x"}, {"TELEGRAM_API_HASH": 'a"b'}):
            with self.assertRaises(SystemExit):
                stage.credentials(self.PUBLIC, environment)


class EngineTargetTests(unittest.TestCase):
    def test_the_data_layer_is_linked_and_never_copied(self):
        self.assertIn("TelegramEngineBackend", stage.PORTABLE)
        self.assertEqual([name for name, source in stage.APP.items() if "TelegramCoreBackend" in source.parts], [])

    def test_the_linked_target_imports_no_ui(self):
        ui = re.compile(r"\bimport (?:AppKit|InputDataUI|Localization|LoomAppKit|LoomTelegram|LoomUI|ObjcUtils|TelegramContext|TelegramTheme|TelegramUtils)\b")
        sources = {path.name: files.read(path) for path in stage.PORTABLE["TelegramEngineBackend"].glob("*.swift")}
        self.assertIn("LoomAppDataAccountBackend.swift", sources)
        self.assertEqual([name for name, text in sources.items() if ui.search(text)], [])


if __name__ == "__main__":
    unittest.main()
