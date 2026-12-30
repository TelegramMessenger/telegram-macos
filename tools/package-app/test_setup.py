import os
import re
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

import package

APP = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
SCRIPT = APP / "telegram.iss"
WINDOWS = package.SYSTEM == "Windows"
if WINDOWS:
    import winreg

    SOFTWARE = r"Software\Microsoft\Windows\CurrentVersion\Uninstall"
    LINKS = ("tg", "org.telegram.LinkHandler.tg")
    START = "org.telegram.Autostart"
    STARTS = (r"Software\Microsoft\Windows\CurrentVersion\Run", r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run")
    DATA = Path(os.environ["LOCALAPPDATA"]) / "Telegram Desktop Loom"

STAND_IN = """
using System;
public class StandIn {
    public static int Main(string[] all) {
        if (all.Length == 0) { Console.In.ReadLine(); return 0; }
        string says = Environment.GetEnvironmentVariable("TELEGRAM_SAYS");
        if (says == null) return 0;
        System.IO.File.WriteAllText(says, string.Join(" ", all));
        int code = int.Parse(Environment.GetEnvironmentVariable("TELEGRAM_CODE"));
        if (code == 0 && all.Length == 3 && all[0] == "--remove-data" && all[1] == "--root") {
            System.IO.File.Delete(System.IO.Path.Combine(all[2], "accounts"));
            System.IO.File.Delete(System.IO.Path.Combine(all[2], "telegram.folder"));
            System.IO.Directory.Delete(all[2]);
        }
        return code;
    }
}
"""


def value(key, name=""):
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key) as opened:
            return winreg.QueryValueEx(opened, name)[0]
    except OSError:
        return None


def application():
    line = next(line for line in SCRIPT.read_text("utf-8").splitlines() if line.startswith("AppId="))
    return SOFTWARE + "\\" + line.removeprefix("AppId={") + "_is1"


def compiler():
    try:
        return package.setup_compiler()
    except SystemExit:
        return None


class ScriptTests(unittest.TestCase):
    def test_the_uninstaller_knows_the_entry_that_starts_the_app(self):
        source = (APP.parent / "PlatformServices/Sources/PlatformWindows/WindowsAutostart.swift").read_text("utf-8")
        name = re.search(r'static let name = ("[^"]+")', source)[1]
        self.assertIn(f"#define Autostart {name}\n", SCRIPT.read_text("utf-8"))


@unittest.skipUnless(WINDOWS and compiler(), "needs Windows and Inno Setup 6")
class SetupTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if value(application(), "DisplayName") or any(value(rf"Software\Classes\{name}\shell\open\command") for name in LINKS) or DATA.exists():
            raise unittest.SkipTest("an installed Telegram or its accounts would be removed")
        cls.scratch = tempfile.TemporaryDirectory(prefix="Telegram setup ", dir=os.environ["LOCALAPPDATA"], ignore_cleanup_errors=True)
        cls.folder = Path(cls.scratch.name)
        files = cls.folder / "Telegram-windows"
        (files / "Telegram_Strings.resources").mkdir(parents=True)
        cls.compile(files / "Telegram.exe")
        (files / "Telegram_Strings.resources/en.strings").write_text("strings", "utf-8")
        architecture = package.ARCHITECTURES[os.environ["PROCESSOR_ARCHITECTURE"].lower()]
        cls.data = cls.folder / "Profile"
        script = cls.folder / SCRIPT.name
        script.write_text(SCRIPT.read_text("utf-8").replace('#define Data "Telegram Desktop Loom"', rf'#define Data "{cls.folder.name}\Profile"'), "utf-8")
        cls.setup = package.windows_setup(APP, script, files, architecture, "13.5")

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def setUp(self):
        self.app = self.folder / "app"
        self.menu = Path(os.environ["APPDATA"]) / "Microsoft/Windows/Start Menu/Programs/Telegram"
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders") as folders:
            self.desktop = Path(winreg.QueryValueEx(folders, "Desktop")[0]) / "Telegram.lnk"
        self.addCleanup(self.uninstall)

    def install(self, folder=None):
        log = self.folder / "setup.log"
        result = subprocess.run([self.setup, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/LANG=en", f"/LOG={log}", f"/DIR={folder or self.app}"], timeout=300)
        return result.returncode, log.read_text("utf-8", errors="replace")

    def remove(self, environment={}):
        program = Path(value(application(), "UninstallString").strip('"'))
        return subprocess.run([program, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"], timeout=300, env=os.environ | environment).returncode

    def uninstall(self, **environment):
        command = value(application(), "UninstallString")
        if command:
            program = Path(command.strip('"'))
            self.assertEqual(self.remove(environment), 0)
            end = time.monotonic() + 60
            while (value(application(), "DisplayName") or any(path.exists() for path in (program, self.menu, self.desktop))) and time.monotonic() < end:
                time.sleep(0.2)

    def register(self, program):
        for name in LINKS:
            winreg.SetValue(winreg.HKEY_CURRENT_USER, rf"Software\Classes\{name}\shell\open\command", winreg.REG_SZ, f'"{program}" -- "%1"')

    def remove_links(self):
        for name in LINKS:
            for part in (r"\shell\open\command", r"\shell\open", r"\shell", ""):
                try:
                    winreg.DeleteKey(winreg.HKEY_CURRENT_USER, rf"Software\Classes\{name}{part}")
                except OSError:
                    pass

    def test_the_app_is_in_the_menu_and_leaves_nothing_behind(self):
        code, log = self.install()
        self.assertEqual(code, 0, log)
        self.assertTrue((self.app / "Telegram_Strings.resources/en.strings").is_file())
        self.assertEqual({link.name for link in self.menu.iterdir()}, {"Telegram.lnk", "Uninstall Telegram.lnk"})
        self.assertTrue(self.desktop.is_file())
        self.assertEqual(value(application(), "DisplayName"), "Telegram")
        self.assertEqual(value(application(), "DisplayVersion"), "13.5")
        rights = subprocess.run([package.system_folder() / "icacls.exe", self.app], capture_output=True, text=True, check=True, timeout=30).stdout
        self.assertIn("ALL APPLICATION PACKAGES:(OI)(CI)(RX)", rights)
        (self.app / ".telegram-update").mkdir()
        self.register(self.app / "Telegram.exe")
        self.addCleanup(self.remove_links)
        self.uninstall()
        self.assertFalse(self.app.exists())
        self.assertFalse(self.menu.exists() or self.desktop.exists())
        self.assertIsNone(value(application(), "DisplayName"))
        self.assertEqual([value(rf"Software\Classes\{name}\shell\open\command") for name in LINKS], [None, None])

    def test_only_its_own_entry_leaves_the_send_to_menu(self):
        entry = Path(os.environ["APPDATA"]) / "Microsoft/Windows/SendTo/Telegram.lnk"
        if entry.exists():
            self.skipTest("the entry of an installed Telegram would be removed")
        self.addCleanup(entry.unlink, missing_ok=True)
        for folder, stays in ((self.app, False), (self.folder / "another", True)):
            self.assertEqual(self.install()[0], 0)
            command = f"$link = (New-Object -ComObject WScript.Shell).CreateShortcut('{entry}'); $link.TargetPath = '{folder}\\Telegram.exe'; $link.WorkingDirectory = '{folder}'; $link.Save()"
            subprocess.run([package.system_folder() / "WindowsPowerShell/v1.0/powershell.exe", "-NoProfile", "-Command", command], check=True, timeout=120)
            self.uninstall()
            self.assertEqual(entry.exists(), stays)

    def remove_start(self):
        for key in STARTS:
            with winreg.CreateKey(winreg.HKEY_CURRENT_USER, key) as opened:
                try:
                    winreg.DeleteValue(opened, START)
                except FileNotFoundError:
                    pass

    def test_only_its_own_entry_stops_starting_with_the_computer(self):
        if any(value(key, START) for key in STARTS):
            self.skipTest("the entry of an installed Telegram would be removed")
        self.addCleanup(self.remove_start)
        for folder, stays in ((self.app, False), (self.folder / "another", True)):
            self.assertEqual(self.install()[0], 0)
            entry = [f'"{folder}\\Telegram.exe" --hidden', b"\x03" + bytes(11)]
            for key, kind, content in zip(STARTS, (winreg.REG_SZ, winreg.REG_BINARY), entry):
                with winreg.CreateKey(winreg.HKEY_CURRENT_USER, key) as opened:
                    winreg.SetValueEx(opened, START, 0, kind, content)
            self.uninstall()
            self.assertEqual([value(key, START) for key in STARTS], entry if stays else [None, None])

    def test_untracked_files_stay(self):
        self.assertEqual(self.install()[0], 0)
        letter = self.app / "letter.txt"
        letter.write_bytes(b"keep")
        self.uninstall()
        self.assertEqual(letter.read_bytes(), b"keep")
        self.assertFalse((self.app / "Telegram.exe").exists())
        letter.unlink()
        self.app.rmdir()

    def test_what_the_last_uninstaller_left_is_no_other_file(self):
        self.app.mkdir(exist_ok=True)
        for name in ("unins000.exe", "unins000.dat"):
            (self.app / name).write_bytes(b"left")
        code, log = self.install()
        self.assertEqual(code, 0, log)

    def test_links_of_another_copy_stay(self):
        self.assertEqual(self.install()[0], 0)
        other = self.folder / "another/Telegram.exe"
        self.register(other)
        self.addCleanup(self.remove_links)
        self.uninstall()
        self.assertEqual([value(rf"Software\Classes\{name}\shell\open\command") for name in LINKS], [f'"{other}" -- "%1"'] * 2)

    def test_a_running_copy_is_closed_and_replaced(self):
        self.assertEqual(self.install()[0], 0)
        (self.app / ".telegram-update").mkdir()
        running = subprocess.Popen([self.app / "Telegram.exe"], stdin=subprocess.PIPE, creationflags=subprocess.CREATE_NEW_CONSOLE)
        self.addCleanup(running.stdin.close)
        self.addCleanup(running.kill)
        with self.assertRaises(subprocess.TimeoutExpired):
            running.wait(3)
        code, log = self.install()
        self.assertEqual(code, 0, log)
        self.assertIsNotNone(running.wait(30))
        self.assertFalse((self.app / ".telegram-update").exists())

    def test_nothing_is_removed_while_the_app_runs(self):
        self.assertEqual(self.install()[0], 0)
        running = subprocess.Popen([self.app / "Telegram.exe"], stdin=subprocess.PIPE, creationflags=subprocess.CREATE_NEW_CONSOLE)
        self.addCleanup(running.wait, 30)
        self.addCleanup(running.stdin.close)
        self.assertNotEqual(self.remove(), 0)
        self.assertIsNone(running.poll())
        self.assertTrue((self.app / "Telegram_Strings.resources/en.strings").is_file())
        self.assertEqual(value(application(), "DisplayName"), "Telegram")

    def test_only_the_app_removes_its_accounts(self):
        for existing, marked, code in ((False, True, 0), (False, True, 3), (False, False, 0), (True, True, 0)):
            with self.subTest(existing=existing, marked=marked, code=code):
                if not existing:
                    self.assertEqual(self.install()[0], 0)
                self.data.mkdir()
                accounts = self.data / "accounts"
                accounts.write_bytes(b"keep")
                marker = self.data / "telegram.folder"
                if marked:
                    marker.touch()
                if existing:
                    self.assertEqual(self.install()[0], 0)
                said = self.folder / "said.txt"
                self.uninstall(TELEGRAM_SAYS=str(said), TELEGRAM_CODE=str(code))
                self.assertFalse(self.app.exists())
                if marked and not existing:
                    self.assertEqual(said.read_text("utf-8"), f"--remove-data --root {self.data}")
                    said.unlink()
                    if not code:
                        self.assertFalse(self.data.exists())
                        continue
                else:
                    self.assertFalse(said.exists())
                self.assertEqual(accounts.read_bytes(), b"keep")
                accounts.unlink()
                marker.unlink(missing_ok=True)
                self.data.rmdir()

    @staticmethod
    def compile(program):
        command = f"Add-Type -OutputAssembly '{program}' -OutputType ConsoleApplication -TypeDefinition ($input | Out-String)"
        subprocess.run([package.system_folder() / "WindowsPowerShell/v1.0/powershell.exe", "-NoProfile", "-Command", command], input=STAND_IN, text=True, check=True, timeout=120)

    def test_a_folder_with_other_files_is_refused(self):
        folder = self.folder / "documents"
        folder.mkdir()
        (folder / "letter.txt").write_text("letter", "utf-8")
        self.assertNotEqual(self.install(folder)[0], 0)
        self.assertEqual([path.name for path in folder.iterdir()], ["letter.txt"])
        self.assertIsNone(value(application(), "DisplayName"))
        (folder / "Telegram.exe").write_bytes(b"another program")
        self.assertNotEqual(self.install(folder)[0], 0)
        self.assertEqual((folder / "Telegram.exe").read_bytes(), b"another program")
        self.assertIsNone(value(application(), "DisplayName"))


if __name__ == "__main__":
    unittest.main()
