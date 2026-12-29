import io
import os
import platform
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HOST = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
sys.dont_write_bytecode = True
sys.path.insert(0, str(HOST))
import requirements

VERSIONS = {"swift": "Swift version 6.4.4 (swift-6.4.4-RELEASE)", "cargo": "cargo 1.96.1"}
CHECKOUT = ["packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox/Package.swift", "submodules/tlottie/Cargo.toml", "submodules/tinyasr/Cargo.toml", "submodules/libprisma/libprisma/grammars.dat", "submodules/tg_owt/CMakeLists.txt", "submodules/tg_owt/src/api/audio_codecs/audio_decoder_factory.h", "submodules/tgcalls/tgcalls/Call.h",
            "submodules/telegram-ios/submodules/README.md", "submodules/telegram-ios/third-party/mtproto-engine/Cargo.toml", "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt",
            "engine/Package.swift", "engine/native/Cargo.toml", *requirements.mac_libraries()]


class Requirements(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name in CHECKOUT:
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).touch()

    def check(self, system="Linux", engine="engine", programs=lambda name: name, libraries=lambda name: True, release=None, rebuild=True):
        def run(command, **options):
            if command[:2] == ["pkg-config", "--exists"]:
                return subprocess.CompletedProcess(command, 0 if all(map(libraries, command[2:])) else 1)
            if command[0] == "swift" and command[-1] == "dump-package":
                return subprocess.CompletedProcess(command, 0, stdout="", stderr="")
            if len(command) == 2 and command[0] in ("swift", "cargo") and command[1] == "--version":
                version = VERSIONS.get(command[0])
                return subprocess.CompletedProcess(command, 0 if version is not None else 1, stdout=version)
            raise AssertionError(command)

        with mock.patch.object(requirements.shutil, "which", programs), mock.patch.object(requirements.subprocess, "run", run), mock.patch.object(requirements, "distribution", lambda: release or {}):
            try:
                calls, ffmpeg = ([self.root / "calls"], [self.root / "ffmpeg"]) if rebuild else ([], [])
                requirements.check(self.root, system, self.root / engine, calls, ffmpeg)
            except SystemExit as stop:
                return str(stop)
        return ""

    def test_a_complete_machine_is_not_stopped(self):
        for system in ("Linux", "Windows", "Darwin"):
            self.assertEqual(self.check(system), "")

    def test_everything_that_is_missing_is_named_at_once(self):
        message = self.check(engine="nowhere", programs=lambda name: None, libraries=lambda name: False, release={"ID": "ubuntu"})
        for part in ("git is not on PATH", "swift is not on PATH", "cargo is not on PATH", "rustup is not on PATH", "cc, ", "clang-18", "gperf", "pkg-config", "libxkbcommon-x11-dev", "libxtst-dev", "the engine is not staged"):
            self.assertIn(part, message)

    def test_webkit_is_needed_on_linux_even_with_prebuilt_calls(self):
        missing = lambda name: not name.startswith("webkit2gtk")
        self.assertIn("libwebkit2gtk-4.1-dev", self.check(libraries=missing, release={"ID": "ubuntu"}, rebuild=False))
        self.assertEqual(self.check("Windows", libraries=missing), "")
        self.assertEqual(self.check("Darwin", libraries=missing), "")

    def test_unbuilt_native_libraries_stop_only_the_mac(self):
        self.assertIn("core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a", requirements.mac_libraries())
        for path in requirements.mac_libraries()[-4:]:
            (self.root / path).unlink()
            self.assertIn(f"not built, such as {path}: follow steps 1 to 3 of INSTALL.md", self.check("Darwin"))
            for system in ("Linux", "Windows"):
                self.assertNotIn("INSTALL.md", self.check(system))
            (self.root / path).touch()
        self.assertNotIn("INSTALL.md", self.check("Darwin"))

    def test_install_command_of_the_distribution(self):
        missing = lambda name: name != "alsa"
        self.assertIn("sudo apt-get install libasound2-dev", self.check(libraries=missing, release={"ID": "ubuntu", "ID_LIKE": "debian"}))
        self.assertIn("sudo dnf install alsa-lib-devel", self.check(libraries=missing, release={"ID": "fedora"}))
        old = self.check(programs=lambda name: None if name == "clang-18" else name, release={"ID": "debian", "VERSION_ID": "12"})
        self.assertIn("apt.llvm.org", old)

    def test_missing_submodules_are_named_with_the_command(self):
        (self.root / "submodules/tlottie/Cargo.toml").unlink()
        with mock.patch.dict(VERSIONS, {"swift": "Swift version 6.0.3"}):
            message = self.check()
        self.assertIn("url.https://github.com/.insteadOf=git@github.com: submodule update --init -- submodules/tlottie", message)

    def test_missing_code_grammars_are_named_with_the_other_submodules(self):
        (self.root / "submodules/libprisma/libprisma/grammars.dat").unlink()
        self.assertIn("submodule update --init -- submodules/libprisma", self.check())

    def test_an_older_version_is_a_note_and_not_a_stop(self):
        with mock.patch.dict(VERSIONS, {"swift": "Swift version 6.0.3", "cargo": "cargo 1.75.0"}), mock.patch.object(requirements.sys, "stderr", io.StringIO()) as notes:
            self.assertEqual(self.check(), "")
        self.assertIn("swift is 6.0", notes.getvalue())
        self.assertIn("cargo is 1.75.0, the build is made for 1.96.1 or newer", notes.getvalue())

    def test_cargo_minimum_includes_the_patch_version(self):
        for system in ("Linux", "Windows", "Darwin"):
            for version, older in (("1.88.0", True), ("1.95.1", True), ("1.96.0", True), ("1.96.1", False), ("1.96.2", False), ("1.101.0", False)):
                with self.subTest(system=system, version=version), mock.patch.dict(VERSIONS, {"cargo": f"cargo {version} (0123456 2026-12-01)"}), mock.patch.object(requirements.sys, "stderr", io.StringIO()) as notes:
                    self.assertEqual(self.check(system), "")
                    expected = f"Note: cargo is {version}, the build is made for 1.96.1 or newer: from https://rustup.rs\n" if older else ""
                    self.assertEqual(notes.getvalue(), expected)

    def test_missing_or_invalid_cargo_is_still_a_stop(self):
        message = self.check(programs=lambda name: None if name == "cargo" else name)
        self.assertIn("cargo is not on PATH: install 1.96.1 or newer", message)
        for version in (None, "cargo unknown", "cargo 1.96"):
            with self.subTest(version=version), mock.patch.dict(VERSIONS, {"cargo": version}):
                self.assertIn("`cargo --version` fails: install 1.96.1 or newer", self.check())

    def test_a_path_with_a_space_stops_only_what_has_to_be_built(self):
        with tempfile.TemporaryDirectory(prefix="my code ") as folder:
            for name in CHECKOUT:
                (Path(folder) / name).parent.mkdir(parents=True, exist_ok=True)
                (Path(folder) / name).touch()
            self.root = Path(folder)
            self.assertIn("has a space in it", self.check())
            self.assertEqual(self.check("Darwin"), "")

    def test_interrupted_build_is_named(self):
        for arch in ("x64", "arm64"):
            (self.root / "ffmpeg" / arch / "build").mkdir(parents=True)
        self.assertIn("is left from a build that stopped before its end", self.check())

    def test_windows_preflight_checks_spaces_ffmpeg_tools_and_cmd_quoting(self):
        with tempfile.TemporaryDirectory(prefix="my code ") as folder:
            for name in CHECKOUT:
                (Path(folder) / name).parent.mkdir(parents=True, exist_ok=True)
                (Path(folder) / name).touch()
            for arch in ("x64", "arm64"):
                (Path(folder) / "ffmpeg" / arch / "build").mkdir(parents=True)
            root = Path(folder)

            def message(calls, films):
                with self.assertRaises(SystemExit) as stop:
                    requirements.check(root, "Windows", root / "engine", calls, films)
                return str(stop.exception)

            stopped = message([root / "ffmpeg"], [])
            self.assertIn("has a space in it", stopped)
            self.assertIn('rmdir /s /q "', stopped)
            self.assertNotIn("rmdir /s /q '", stopped)
            with mock.patch.object(requirements.platform, "machine", return_value="x86_64"), mock.patch.object(requirements.shutil, "which", lambda name: None if name in ("meson", "nasm") else name):
                ffmpeg_only = message([], [root / "ffmpeg"])
            self.assertIn("put meson, nasm on PATH, see core-xprojects/ffmpeg/README.md", ffmpeg_only)


class Build(unittest.TestCase):
    def test_bare_machine_gets_a_list_and_no_traceback(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "Package.swift").touch()
            done = subprocess.run([sys.executable, "-B", str(HOST / "build.py"), "--engine", folder], capture_output=True, text=True, env=os.environ | {"PATH": folder})
        self.assertNotIn("Traceback", done.stderr)
        for part in ("git is not on PATH", "swift is not on PATH", "cargo is not on PATH", "the engine is not staged"):
            self.assertIn(part, done.stderr)
        if platform.system() == "Linux":
            self.assertRegex(done.stderr, r"missing programs: [^\n]*\bpatch\b")


if __name__ == "__main__":
    unittest.main()
