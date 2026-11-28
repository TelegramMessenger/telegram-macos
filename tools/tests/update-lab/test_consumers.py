from pathlib import Path
import re
import subprocess
import tempfile
import unittest

from build import ROOT, HERE, UPDATER, declaration, framework_path


class ConsumerTests(unittest.TestCase):
    def check(self, consumer):
        source = (ROOT / UPDATER).read_text()
        declarations = [declaration(source, r"^enum AppUpdateLoadingState"), declaration(source, r"^struct AppUpdateState ")]
        framework = framework_path()
        with tempfile.TemporaryDirectory(prefix="update-consumers-") as temporary:
            directory = Path(temporary)
            main = directory / "Consumers.swift"
            main.write_text("import Cocoa\nimport Sparkle\n" + "\n".join(declarations) + "\n" + consumer)
            result = subprocess.run(["xcrun", "swiftc", "-typecheck", "-module-cache-path", str(directory / "modules"), "-F", str(framework.parent), str(HERE / "ConsumerStubs.swift"), str(main)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_update_screen_compiles_against_sparkle2(self):
        source = (ROOT / UPDATER).read_text()
        identifiers = re.findall(r"^private let _id_.*$", source, re.MULTILINE)
        self.check("\n".join(identifiers) + "\n" + declaration(source, r"^private func appUpdateEntries"))

    def test_settings_state_text_compiles_against_sparkle2(self):
        source = (ROOT / "Telegram-Mac/packages-integration/hooks/SettingsHooksInstall.swift").read_text()
        body = source.split("}, appUpdateStateText: { state in\n", 1)[1].split("}, appUpdateState: {", 1)[0]
        self.check("func settingsUpdateText(_ state: Any?) -> String {\n" + body + "}\n")


if __name__ == "__main__":
    unittest.main()
