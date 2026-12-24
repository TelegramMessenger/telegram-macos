import re
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SOURCES = REPO / "packages/TelegramCoreBackend/Sources"
BACKEND = SOURCES / "TelegramEngineBackend/LoomAppDataAccountBackend.swift"
HOST = SOURCES / "TelegramCoreBackend/LoomAppDataAccountHost.swift"
APP = REPO / "Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift"
ENGINE_DEFAULTS = {"storeFolder", "folderSharing"}


def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def top_level(line):
    depth = 0
    kept = []
    for index, character in enumerate(line):
        if character in ")]}":
            depth -= 1
        if depth == 0:
            kept.append(character)
        if character in "([{":
            depth += 1
    return "".join(kept)


def declared(text):
    names = set()
    for line in section(text, "public struct LoomAppDataAccountHooks", "\n}\n").splitlines():
        if re.match(r"    (?:public |package )(?:package\(set\) )?(?:weak )?var ", line):
            names.update(re.findall(r"(?:\bvar |, )(\w+): ", top_level(line)))
    return names


def installed(host, app):
    assigned = section(host, "public init(context:", "func screenHostObject") + section(app, "func makeLoomAppData()", "return LoomAppDataAccountBackend(")
    names = set(re.findall(r"(?:^\s*|; |\()(?:hooks\.|self\.)?(\w+)(?: =|\) =|, )", assigned, re.M))
    for group in re.findall(r"^\s*\(((?:[\w.]+, )+[\w.]+)\) = ", assigned, re.M):
        names.update(name.split(".")[-1] for name in group.split(", "))
    return names | set(re.findall(r"\bhooks\.(\w+) = ", assigned))


class AppDataHookTests(unittest.TestCase):
    def test_the_mac_app_installs_every_hook_before_the_backend_exists(self):
        hooks = declared(BACKEND.read_text())
        self.assertGreater(len(hooks), 100)
        self.assertEqual(sorted(hooks - installed(HOST.read_text(), APP.read_text()) - ENGINE_DEFAULTS), [])

    def test_the_mac_app_makes_the_backend_in_one_place(self):
        makers = [path for folder in ("packages", "Telegram-Mac", "TelegramShare") for path in (REPO / folder).rglob("*.swift")
                  if "/Tests/" not in path.as_posix() and "/.build/" not in path.as_posix() and "LoomAppDataAccountBackend(" in path.read_text(errors="ignore")]
        self.assertEqual(makers, [APP])

    def test_a_hook_that_is_not_installed_is_found(self):
        app = APP.read_text()
        self.assertIn("hooks.deleteHiddenSpace = ", app)
        broken = app.replace("hooks.deleteHiddenSpace = ", "let unused = ")
        self.assertIn("deleteHiddenSpace", declared(BACKEND.read_text()) - installed(HOST.read_text(), broken))


if __name__ == "__main__":
    unittest.main()
