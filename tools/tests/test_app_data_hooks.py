import re
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SOURCES = REPO / "packages/TelegramCoreBackend/Sources"
BACKEND = SOURCES / "TelegramEngineBackend/LoomAppDataAccountBackend.swift"
SCREENS = SOURCES / "TelegramScreenBackend/LoomAccountScreens.swift"
HOST = SOURCES / "TelegramCoreBackend/LoomAppDataAccountHost.swift"
WIRING = REPO / "packages/AppWiring/Sources/AppWiring/AccountDataWiring.swift"
SETTINGS = WIRING.with_name("SettingsWiring.swift")
APP = REPO / "Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift"
PORTABLE_HOST = REPO / "packages/TelegramHost/Sources/TelegramStart/StartContext.swift"
WALLET = {"features", "walletBalance", "walletProtection"}
CALLED_DIRECTLY = {
    "avatarName", "canSend", "clearRecentSettings", "countryFlag", "folderSharing", "languageCatalog", "languageCode", "listDate",
    "localizationRevision", "onlineCounts", "solarTimes", "stickerName", "storeFolder", "updateMemberRank", "workspace",
}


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


def mac(app):
    return section(HOST.read_text(), "public init(wallet: ", "\n    }\n}") + section(app, "func makeLoomAppData()", "return LoomAppDataAccountBackend(")


def portable(app):
    return section(app, "var loomAppData: LoomAppDataAccountBackend", "return LoomAppDataAccountBackend(")


def installed(screens, wiring, host):
    settings = SETTINGS.read_text()
    assigned = (
        section(screens, "public init(context:", "package func screenHostObject")
        + section(screens, "public mutating func setPages(", "\n    }\n")
        + section(settings, "mutating func connectSettingsPages(", "\n    }\n}")
        + section(wiring, "mutating func connect(", "\n    }\n}")
        + host
    )
    names = set(re.findall(r"(?:^\s*|; |\()(?:hooks\.|self\.)?(\w+)(?: =|\) =|, )", assigned, re.M))
    for group in re.findall(r"^\s*\(((?:[\w.]+, )+[\w.]+)\) = ", assigned, re.M):
        names.update(name.split(".")[-1] for name in group.split(", "))
    return names | set(re.findall(r"\bhooks\.(\w+) = ", assigned))


class AppDataHookTests(unittest.TestCase):
    def test_the_mac_app_installs_every_hook_before_the_backend_exists(self):
        hooks = declared(BACKEND.read_text())
        self.assertIn("openPeer", hooks)
        self.assertEqual(sorted(hooks - installed(SCREENS.read_text(), WIRING.read_text(), mac(APP.read_text()))), [])

    def test_linux_and_windows_install_every_hook_but_those_of_the_wallet(self):
        app = portable(PORTABLE_HOST.read_text())
        self.assertIn("hooks.connect(self)", app)
        self.assertEqual(declared(BACKEND.read_text()) - installed(SCREENS.read_text(), WIRING.read_text(), app), WALLET)

    def test_what_the_backend_calls_directly_is_no_hook(self):
        self.assertEqual(sorted(CALLED_DIRECTLY & declared(BACKEND.read_text())), [])

    def test_the_mac_app_makes_the_backend_in_one_place(self):
        makers = sorted(
            path for folder in ("packages", "Telegram-Mac", "TelegramShare") for path in (REPO / folder).rglob("*.swift")
            if "/Tests/" not in path.as_posix() and "/.build/" not in path.as_posix() and path.is_file() and "LoomAppDataAccountBackend(" in path.read_text(errors="ignore")
        )
        self.assertEqual(makers, sorted([APP, PORTABLE_HOST]))

    def test_a_hook_that_is_not_installed_is_found(self):
        app = APP.read_text()
        self.assertIn("hooks.connect(self)", app)
        wiring = WIRING.read_text()
        hooks = declared(BACKEND.read_text())
        self.assertNotIn("confirmClearHistory", hooks)
        self.assertNotIn("openMiniApp", hooks)
        for name in ("discovery", "createSupergroup"):
            with self.subTest(hook=name):
                self.assertIn(name + " = ", wiring)
                broken = wiring.replace(name + " = ", "let unused = ")
                self.assertEqual(hooks - installed(SCREENS.read_text(), broken, mac(app)), {name})
        screens = SCREENS.read_text()
        self.assertIn("chatLocation = context.openChatLocations", screens)
        broken = screens.replace("chatLocation = ", "let unused = ")
        self.assertIn("chatLocation", declared(BACKEND.read_text()) - installed(broken, WIRING.read_text(), mac(app)))


if __name__ == "__main__":
    unittest.main()
