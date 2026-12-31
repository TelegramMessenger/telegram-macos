import importlib.util
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "packages/TelegramHost"))
spec = importlib.util.spec_from_file_location("host_build", ROOT / "packages/TelegramHost/build.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class HostHelpersTests(unittest.TestCase):
    def test_the_grammars_are_named_before_anything_is_built(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "Package.swift").touch()
            with mock.patch.object(build, "GRAMMARS", Path(folder, "grammars.dat")), mock.patch.object(build, "run") as run, \
                    mock.patch.object(build, "SYSTEM", "Linux"), mock.patch.object(build.sys, "argv", ["build.py", "--engine", folder, "--unchecked"]):
                with self.assertRaises(SystemExit) as stop:
                    build.main()
        self.assertIn("grammars.dat", str(stop.exception))
        self.assertIn("submodules/libprisma", str(stop.exception))
        run.assert_not_called()

    def test_the_code_helper_and_its_file_have_the_names_the_app_asks_for(self):
        source = (ROOT / "packages/TelegramXPC/Sources/CodeHighlightCore/CodeHighlightRequest.swift").read_text()
        name, file = re.search(r'IsolatedHelper\(name: "(\w+)".*files: \["([\w.]+)"\]\)', source).groups()
        self.assertIn(name, build.HELPERS["TelegramXPC"])
        self.assertEqual(build.GRAMMARS.name, file)

    def test_the_sound_helper_of_plugins_is_built_under_the_name_the_app_asks_for(self):
        source = (ROOT / "packages/TelegramXPC/Sources/AudioDecodeCore/AudioDecodeRequest.swift").read_text()
        name = re.search(r'audioDecode = IsolatedHelper\(name: "(\w+)"', source).group(1)
        self.assertIn(name, build.HELPERS["TelegramXPC"])

    def test_a_library_is_found_in_the_folder_that_its_script_was_given_until_a_source_changes(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(build, "ROOT", Path(folder)), mock.patch.object(build, "SYSTEM", "Linux"), \
                mock.patch.object(build.stamp, "digest") as digest, mock.patch.object(build, "bash") as bash:
            products = Path(folder, "core-xprojects/speech-native/build")
            bash.side_effect = lambda *_: (products / "libtelegram_speech.a").write_text("library")
            args = ("speech-native/speech-native/build.sh", "telegram_speech", "third-party/speech-native", Path(folder, "third-party/speech-native"), products)
            for sources, builds in (("first", 1), ("first", 1), ("second", 2), ("second", 2)):
                digest.return_value = sources
                build.rust_library(*args)
                self.assertEqual(bash.call_count, builds)

            cargo = Path(folder, "external/speech-native")
            files = ("Cargo.toml", "Cargo.lock", "src/lib.rs", "patched/tinyasr/Cargo.toml", "patched/tinyasr/src/lib.rs",
                     "upstream/tinylid/Cargo.toml", "upstream/tinylid/src/lib.rs")
            for name in files:
                (cargo / name).parent.mkdir(parents=True, exist_ok=True)
                (cargo / name).touch()
            for name in files:
                with self.subTest(missing=name):
                    (cargo / name).unlink()
                    self.assertFalse(build.rust_library(*args, build=False, cargo_tree=cargo))
                (cargo / name).touch()
                self.assertTrue(build.rust_library(*args, build=False, cargo_tree=cargo))
            self.assertEqual(bash.call_count, 2)

    def test_a_pinned_speech_checkout_restores_missing_sources_without_replacing_local_edits(self):
        script = (ROOT / "core-xprojects/speech-native/speech-native/build.sh").read_text(encoding="utf-8")
        fetch = re.search(r"^fetch_source\(\) \{.*?^\}", script, re.M | re.S).group()
        environment = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        environment.update(GIT_ALLOW_PROTOCOL="file", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        with tempfile.TemporaryDirectory(prefix="speech cache ") as folder, mock.patch.dict(os.environ, environment, clear=True):
            cache = Path(folder).resolve()
            checkout = cache / "upstream/tinylid"
            (checkout / "src").mkdir(parents=True)

            def git(*arguments):
                return subprocess.check_output(["git", "-C", checkout, *arguments], text=True).strip()

            git("init", "-q")
            sources = ("Cargo.toml", "src/lib.rs", "src/model.rs")
            for name in sources:
                (checkout / name).write_bytes(b"pinned")
            git("add", "--", *sources)
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "speech")
            revision = git("rev-parse", "HEAD")
            probe = cache / "recover.sh"
            probe.write_bytes(f'set -euo pipefail\nENGINE_CARGO_DIR="$1"\n{fetch}\nfetch_source tinylid "$2"\n'.encode())
            (checkout / "src/model.rs").write_bytes(b"local edit")
            for name in ("Cargo.toml", "src/lib.rs"):
                with self.subTest(missing=name):
                    (checkout / name).unlink()
                    build.bash(probe, cache.as_posix(), revision)
                    self.assertTrue((checkout / name).is_file())
                    self.assertEqual((checkout / name).read_bytes(), b"pinned")
                    self.assertEqual((checkout / "src/model.rs").read_bytes(), b"local edit")

    def test_a_rust_library_is_built_once_and_again_after_a_change(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(build, "ROOT", Path(folder)), mock.patch.object(build, "SYSTEM", "Linux"), \
                mock.patch.object(build.stamp, "digest", return_value="first") as digest, mock.patch.object(build, "bash") as bash:
            library = Path(folder, "core-xprojects/tinyasr/build/linux/libtinyasr.a")
            bash.side_effect = lambda *_: library.write_text("library")

            def runs():
                bash.reset_mock()
                build.rust_library("tinyasr/build.sh", "tinyasr", "submodules/tinyasr", inside="linux")
                return bash.call_count

            self.assertEqual([runs(), runs()], [1, 0])
            digest.return_value = "second"
            self.assertEqual([runs(), runs()], [1, 0])
            library.unlink()
            self.assertEqual([runs(), runs()], [1, 0])
            os.utime(library, (4e9, 4e9))
            self.assertEqual(runs(), 1)
            digest.return_value, bash.side_effect = "third", RuntimeError
            for _ in range(2):
                with self.assertRaises(RuntimeError):
                    runs()

    def test_a_helper_is_linked_again_after_its_libraries_were_built(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(build, "ROOT", Path(folder)):
            program, library = Path(folder, "Service"), Path(folder, "core-xprojects/ffmpeg/build/x64/stamp")
            library.parent.mkdir(parents=True)
            library.touch()
            for age, stays in ((100, True), (-100, False)):
                program.write_text("program")
                program.chmod(0o755)
                os.utime(library, (program.stat().st_mtime - age,) * 2)
                build.forget_older(program)
                self.assertEqual(program.is_file(), stays)


if __name__ == "__main__":
    unittest.main()
