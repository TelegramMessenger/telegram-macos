import contextlib
import io
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from threading import Barrier, Event
from types import SimpleNamespace
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build
import mac
import requirements
import stamp
from linked import LinkedSources


def package(name, targets, products=(), dependencies=()):
    return {"name": name, "targets": [{"name": target, "path": f"Sources/{target}", "target_dependencies": inside, "product_dependencies": outside} for target, inside, outside in targets],
            "products": [{"name": product, "targets": [product]} for product in products],
            "dependencies": [{"identity": other.lower(), "type": "fileSystem", "path": f"../{other}"} for other in dependencies]}


PACKAGES = {
    "Photos": package("Photos", [("PhotoService", ["PhotoCore"], []), ("PhotoCore", [], ["Bytes"]), ("PhotoScreens", ["PhotoCore"], [])], dependencies=["Screens", "Loom"]),
    "Films": package("Films", [("FilmService", [], ["Interface"])], dependencies=["Loom"]),
    "Loom": package("Loom", [("Bytes", ["Native"], []), ("Native", [], []), ("Interface", ["Bytes"], [])], ["Bytes", "Interface"]),
    "Screens": package("Screens", [("Screens", [], [])], ["Screens"]),
}
MANIFESTS = {"Photos": 'let media = projects + "films/build/x64"; let portable = Context.environment["PORTABLE"]'}


def window_fixture(root):
    window = root / "packages/Loom/Devkit/gpui"
    manifest = root / "rust/window/Cargo.toml"
    window.mkdir(parents=True, exist_ok=True)
    manifest.parent.mkdir(parents=True, exist_ok=True)
    lock = window / "Cargo.lock"
    if not lock.exists():
        lock.write_bytes(b"fixture window lock")
    zoneinfo = window.with_name("desktop") / "zoneinfo"
    zoneinfo.mkdir(parents=True, exist_ok=True)
    for name in ("zoneinfo64.res", "metaZones.res", "timezoneTypes.res", "windowsZones.res"):
        if not (zoneinfo / name).exists():
            (zoneinfo / name).write_bytes(b"fixture zone data")
    return {"WINDOW": window, "WINDOW_WITH_APP": manifest}


def write_helper(program, content=b"helper fixture"):
    program.write_bytes(content)
    program.chmod(0o755)


def cargo_outputs(folder, run=lambda *_, **__: None, *, webkit=b"webkit fixture"):
    def command(*args, **options):
        result = run(*args, **options)
        if args[:2] == ("cargo", "-vV"):
            return "host: x86_64-unknown-linux-gnu\n"
        if args[:2] == ("cargo", "build") and "--target" in args and options["cwd"].name == "webkit":
            target = args[args.index("--target") + 1]
            program = options["cwd"] / "target" / target / "release" / "loom-webkit"
            program.parent.mkdir(parents=True, exist_ok=True)
            write_helper(program, webkit)
        if "--message-format=json-render-diagnostics" not in args:
            return result
        if args[:2] == ("cargo", "build"):
            manifest, name = options["cwd"] / "Cargo.toml", "client_native.lib" if build.SYSTEM == "Windows" else "libclient_native.a"
        elif args[:2] == ("cargo", "rustc"):
            manifest = args[args.index("--manifest-path") + 1]
            name = {"Linux": "libloom_gpui.so", "Darwin": "libloom_gpui.dylib", "Windows": "loom_gpui.dll"}[build.SYSTEM]
        else:
            raise AssertionError(args)
        folder.mkdir(parents=True, exist_ok=True)
        library = folder / name
        library.touch(exist_ok=True)
        if name == "loom_gpui.dll":
            (folder / "loom_gpui.dll.lib").write_bytes(b"gpui")
        return json.dumps({"reason": "compiler-artifact", "manifest_path": str(manifest), "filenames": [str(library)]})
    return command


def concurrent_helpers(scene, role):
    scene = Path(scene)
    ready, products = scene / "scratch/helpers", scene / "products"
    output = scene / role

    def run(*command, **_):
        assert command[:2] == ("swift", "build")
        (scene / f"{role}-build").touch()
        wait_for(scene / "release")

    def announce(*args, **kwargs):
        if args and str(args[0]).startswith("Waiting for the helper cache"):
            (scene / f"{role}-waiting").touch()
        print(*args, **kwargs)

    with patch.multiple(build, HELPERS={"Fixture": ["Service"]}, SYSTEM="Linux", PROGRAM=str,
                        GRAMMARS=scene / "grammars.dat", build_ffmpeg=lambda *_: None,
                        fingerprints=lambda *_: {("Fixture", "Service"): "same-sources"},
                        products=lambda *_, **__: products, forget_older=lambda *_: None, run=run), patch.object(build, "print", announce, create=True):
        build.build_helpers(output, 1, ready, libraries=())


def wait_for(*paths):
    deadline = time.monotonic() + 10
    while not any(path.exists() for path in paths):
        if time.monotonic() >= deadline:
            raise TimeoutError(paths)
        time.sleep(0.01)


class HelperCacheLockTests(unittest.TestCase):
    def test_two_processes_publish_the_same_cache_only_once(self):
        with tempfile.TemporaryDirectory() as scratch:
            scene = Path(scratch)
            for name in ("first", "second", "products"):
                (scene / name).mkdir()
            write_helper(scene / "products/Service")
            (scene / "grammars.dat").write_bytes(b"grammar fixture")
            command = [sys.executable, "-B", "-c", "import sys; from test_build import concurrent_helpers; concurrent_helpers(*sys.argv[1:])", str(scene)]
            processes = []

            def start(name):
                process = subprocess.Popen([*command, name], cwd=Path(__file__).parent, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                processes.append(process)
                return process

            try:
                first = start("first")
                wait_for(scene / "first-build")
                second = start("second")
                wait_for(scene / "second-build", scene / "second-waiting")
                (scene / "release").touch()
                for process in (first, second):
                    log, _ = process.communicate(timeout=10)
                    self.assertEqual(process.returncode, 0, log)
                self.assertFalse((scene / "second-build").exists(), "the second process should use the published helper")
                self.assertIn("Waiting for the helper cache", log)
                for name in ("first", "second"):
                    self.assertEqual((scene / name / "Service").read_bytes(), b"helper fixture")
                self.assertEqual(stamp.saved(scene / "scratch/helpers/Service"), ["same-sources"])
            finally:
                (scene / "release").touch()
                for process in processes:
                    if process.poll() is None:
                        process.kill()
                    process.communicate()

    def test_a_failed_transaction_releases_its_lock_and_other_caches_are_independent(self):
        with tempfile.TemporaryDirectory() as scratch:
            ready = Path(scratch) / "helpers"
            command = [sys.executable, "-B", "-c", """import sys
from pathlib import Path
from build import helper_cache_lock
with helper_cache_lock(Path(sys.argv[1])):
    print("acquired")"""]

            def acquired(path):
                result = subprocess.run([*command, str(path)], cwd=Path(__file__).parent, capture_output=True, text=True, timeout=5, check=True)
                self.assertEqual(result.stdout.strip(), "acquired")

            with self.assertRaisesRegex(RuntimeError, "interrupted"):
                with build.helper_cache_lock(ready):
                    acquired(Path(scratch) / "other helpers")
                    raise RuntimeError("interrupted")
            acquired(ready)

    def test_windows_lock_waits_on_contention_and_unlocks_after_use(self):
        with tempfile.TemporaryDirectory() as scratch:
            ready = Path(scratch) / "helpers"
            native = Mock(LK_NBLCK=2, LK_UNLCK=0)
            native.locking.side_effect = [OSError(build.errno.EACCES, "locked"), None, None]
            with patch.object(build.os, "name", "nt"), patch.dict(sys.modules, {"msvcrt": native}), patch.object(build.time, "sleep") as sleep:
                with build.helper_cache_lock(ready):
                    self.assertEqual(native.locking.call_count, 2)
                self.assertEqual([call.args[1:] for call in native.locking.call_args_list], [(2, 1), (2, 1), (0, 1)])
                sleep.assert_called_once()
                native.locking.reset_mock()
                native.locking.side_effect = OSError(build.errno.EIO, "bad file")
                with self.assertRaisesRegex(OSError, "bad file"):
                    with build.helper_cache_lock(ready):
                        self.fail("an unexpected lock error must not be swallowed")
                self.assertEqual(native.locking.call_count, 1)


class BuildTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        for name, answer in PACKAGES.items():
            self.write(f"packages/{name}/Package.swift", MANIFESTS.get(name, "let package"))
            for target in answer["targets"]:
                self.write(f"packages/{name}/Sources/{target['name']}/code.swift", "one")
        self.write("packages/Screens/Sources/Screens/page.loom", "one")
        self.write(".gitignore", "build\nbin\n")
        self.git("init", "-q")
        self.git("add", ".")
        self.git("-c", "user.name=a", "-c", "user.email=a@b.c", "commit", "-qm", "first")
        self.library("one")
        self.version, self.built, self.ready, self.output = "Swift 6", [], self.root / "bin/helpers", self.root / "bin/app"
        self.output.mkdir(parents=True)
        self.write("grammars.dat", "words")
        self.rust_library = build.rust_library
        changed = {"ROOT": self.root, **window_fixture(self.root), "HELPERS": {"Photos": ["PhotoService"], "Films": ["FilmService"]}, "GRAMMARS": self.root / "grammars.dat", "SYSTEM": "Linux", "PROGRAM": str, "run": self.run_command, "build_ffmpeg": lambda jobs: None, "rust_library": lambda *_, **__: True}
        for name, value in changed.items():
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        answers = patch.object(LinkedSources, "ask", staticmethod(self.describe))
        answers.start()
        self.addCleanup(answers.stop)

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.root), *arguments], check=True, capture_output=True)

    def write(self, name, text):
        file = self.root / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def library(self, digest):
        self.write("core-xprojects/films/build/x64/stamp", digest)

    def describe(self, folder):
        answer = json.loads(json.dumps(PACKAGES[folder.name]))
        for dependency in answer["dependencies"]:
            dependency["path"] = str((folder / dependency["path"]).resolve())
        for target in answer["targets"]:
            source = folder / target["path"]
            resources = sorted(source.glob("*.txt"))
            target["sources"] = [str(file.relative_to(source)) for file in source.rglob("*.swift")]
            if (source / "code.c").exists():
                target.update(module_type="ClangTarget", sources=["code.c"])
            if resources:
                target["resources"] = [{"path": str(resource)} for resource in resources]
        return answer

    def run_command(self, *command, cwd=None, output=None, **environment):
        if command[1] == "--version":
            return self.version
        folder = cwd / "bin"
        if "--show-bin-path" in command:
            return f"{folder}\n"
        name = command[command.index("--product") + 1]
        folder.mkdir(exist_ok=True)
        program = folder / build.PROGRAM(name)
        program.write_text(f"{name} {len(self.built)}")
        if build.SYSTEM == "Linux":
            program.chmod(0o755)
        self.built.append(name)

    def helpers(self, **options):
        self.built.clear()
        build.tracked.cache_clear()
        with contextlib.redirect_stdout(io.StringIO()):
            build.build_helpers(self.output, 4, self.ready, **options)
        return self.built

    def check(self):
        build.tracked.cache_clear()
        with contextlib.redirect_stdout(io.StringIO()):
            build.check_helpers(self.ready)

    def test_a_second_run_builds_nothing_and_an_empty_folder_gets_the_ready_programs(self):
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        before = (self.output / "PhotoService").read_text()
        (self.output / "PhotoService").unlink()
        self.assertEqual(self.helpers(), [])
        self.assertEqual((self.output / "PhotoService").read_text(), before)
        self.assertFalse((self.output / stamp.NAME).exists())

    def test_helpers_of_a_package_share_one_path_query_in_each_run(self):
        asked = []

        def run(*command, cwd=None, **options):
            if "--show-bin-path" in command:
                asked.append(cwd.name)
            return self.run_command(*command, cwd=cwd, **options)

        with patch.object(build, "run", run), patch.object(build, "HELPERS", {"Photos": ["PhotoService", "PhotoCore"], "Films": ["FilmService"]}):
            self.assertEqual(self.helpers(), ["PhotoService", "PhotoCore", "FilmService"])
            self.assertEqual(asked, ["Photos", "Films"])
            asked.clear()
            self.assertEqual(self.helpers(), [])
            self.assertEqual(asked, [])
            shutil.rmtree(self.ready)
            self.assertEqual(self.helpers(), ["PhotoService", "PhotoCore", "FilmService"])
            self.assertEqual(asked, ["Photos", "Films"])

    def test_unchanged_programs_stay_in_place_and_same_size_edits_are_repaired(self):
        self.shared_windows_build()
        film = self.output / "FilmService.exe"
        before = film.stat()
        content = film.read_bytes()
        film.write_bytes(b"x" * len(content))
        os.utime(film, ns=(before.st_atime_ns, before.st_mtime_ns))
        with patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
            build.place_helpers(self.output, self.ready)
            self.assertEqual(film.read_bytes(), content)
            build.place_helpers(self.output, self.ready)
            programs = [Path(call.args[1]) for call in copy.call_args_list if Path(call.args[1]).suffix == ".exe"]
            self.assertEqual(programs, [film])
            grammars = [Path(call.args[1]) for call in copy.call_args_list if Path(call.args[1]).name == build.GRAMMARS.name]
            self.assertEqual(grammars, [])

    @unittest.skipIf(sys.platform == "win32", "Unix execute bits")
    def test_restore_execute_permission_on_an_unchanged_helper(self):
        self.helpers()
        cached = self.ready / "FilmService/FilmService"
        cached.chmod(0o755)
        film = self.output / "FilmService"
        film.chmod(0o644)
        build.place_helpers(self.output, self.ready)
        self.assertTrue(os.access(film, os.X_OK))

    @unittest.skipUnless(sys.platform == "linux", "Linux executable in use")
    def test_a_running_helper_finishes_while_new_launches_get_its_replacement(self):
        self.helpers()
        film = self.output / "FilmService"
        shutil.copy2("/bin/sh", film)
        command = ["sh", "-c", "printf 'ready\\n'\nIFS= read -r value\nprintf '%s' \"$value\""]
        write_helper(self.ready / "FilmService/FilmService", b"#!/bin/sh\nexit 0\n")
        with subprocess.Popen(command, executable=film, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as running:
            self.assertEqual(running.stdout.readline(), b"ready\n")
            build.place_helpers(self.output, self.ready)
            self.assertIsNone(running.poll())
            self.assertEqual(subprocess.check_output(command, executable=film, input=b"new", timeout=5), b"")
            self.assertEqual(running.communicate(b"old", timeout=5)[0], b"old")
            self.assertEqual(running.returncode, 0)

    def test_replacing_a_helper_leaves_other_links_to_the_previous_build_alone(self):
        self.helpers()
        film = self.output / "FilmService"
        previous = self.root / "previous"
        previous.hardlink_to(film)
        original = film.read_bytes()
        (self.ready / "FilmService/FilmService").write_bytes(b"new")
        build.place_helpers(self.output, self.ready)
        self.assertEqual(film.read_bytes(), b"new")
        self.assertEqual(previous.read_bytes(), original)

    def test_a_failed_copy_keeps_the_previous_helper_and_no_partial_files(self):
        self.helpers()
        before = set(self.output.iterdir())
        film = self.output / "FilmService"
        original = film.read_bytes()
        (self.ready / "FilmService/FilmService").write_bytes(b"new")

        def interrupt(source, target):
            shutil.copyfile(source, target)
            raise OSError("interrupted")

        with patch.object(shutil, "copy2", side_effect=interrupt):
            with self.assertRaisesRegex(OSError, "interrupted"):
                build.place_helpers(self.output, self.ready)
        self.assertEqual(film.read_bytes(), original)
        self.assertEqual(set(self.output.iterdir()), before)

    def test_a_screen_builds_no_helper(self):
        self.helpers()
        self.write("packages/Screens/Sources/Screens/page.loom", "two")
        self.write("packages/Screens/Sources/Screens/code.swift", "two")
        self.write("packages/Photos/Sources/PhotoScreens/code.swift", "two")
        self.assertEqual(self.helpers(), [])

    def test_only_the_helpers_that_link_a_changed_target_are_built(self):
        self.helpers()
        self.write("packages/Loom/Sources/Interface/code.swift", "two")
        self.assertEqual(self.helpers(), ["FilmService"])
        self.write("packages/Loom/Sources/Native/code.swift", "two")
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.write("packages/Loom/Sources/Native/new.swift", "one")
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        (self.root / "packages/Loom/Sources/Native/new.swift").unlink()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])

    def excluded_swift_description(self, plugin=False, resource=False):
        self.write("packages/Loom/Package.swift", 'let fixture = ["exclude:"]')
        def describe(folder):
            answer = self.describe(folder)
            if folder.name != "Loom":
                return answer
            target = next(item for item in answer["targets"] if item["name"] == "Interface")
            target.update(module_type="SwiftTarget", type="library")
            name = "WindowsRecognitionService.swift"
            target["sources"] = [source for source in target["sources"] if source != name]
            if plugin:
                target["target_dependencies"].append("Generator")
                answer["targets"].append({"name": "Generator", "path": "Plugins/Generator", "type": "plugin", "module_type": "PluginTarget", "sources": ["plugin.swift"]})
            if resource:
                target.setdefault("resources", []).append({"path": str(folder / target["path"] / name)})
            return answer
        return describe

    def excluded_swift_manifest(self, folder, environment):
        return {"targets": [{"name": "Interface", "type": "regular", "exclude": ["WindowsRecognitionService.swift"]}]}

    def test_swiftpm_excluded_swift_does_not_rebuild_a_helper(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", staticmethod(self.excluded_swift_manifest)):
            self.helpers()
            self.write(name, "two")
            self.check()
            self.assertEqual(self.helpers(), [])
            self.write("packages/Loom/Sources/Interface/new.swift", "one")
            self.assertEqual(self.helpers(), ["FilmService"])
            (self.root / "packages/Loom/Sources/Interface/new.swift").unlink()
            self.assertEqual(self.helpers(), ["FilmService"])
            (self.root / name).unlink()
            self.assertEqual(self.helpers(), [])

    def test_no_manifest_evaluation_on_warm_cache_even_after_excluded_edit(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", side_effect=self.excluded_swift_manifest) as dump:
            self.helpers()
            self.assertGreater(dump.call_count, 0)
            dump.reset_mock()
            self.check()
            self.assertEqual(self.helpers(), [])
            dump.assert_not_called()
            self.write(name, "two")
            self.assertEqual(self.helpers(), [])
            self.assertGreater(dump.call_count, 0)
            dump.reset_mock()
            self.check()
            self.assertEqual(self.helpers(), [])
            dump.assert_not_called()
            record = self.ready / "FilmService" / "swift-exclusions.json"
            record.write_text('{"built": "wrong", "raw": "wrong", "filtered": "wrong"}')
            self.write(name, "three")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])

    def test_a_real_source_edit_builds_without_waiting_for_optional_manifest(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", side_effect=self.excluded_swift_manifest):
            self.helpers()
            self.write("packages/Loom/Sources/Interface/code.swift", "two")
            started = Event()
            def run(*command, **kwargs):
                if "--product" in command:
                    started.set()
                return self.run_command(*command, **kwargs)
            def dump(folder, environment):
                self.assertTrue(started.wait(5), "the required build waited for an optional manifest")
                return self.excluded_swift_manifest(folder, environment)
            with patch.object(build, "run", side_effect=run), patch.object(LinkedSources, "dump", side_effect=dump):
                self.assertEqual(self.helpers(), ["FilmService"])
            self.write(name, "two")
            self.assertEqual(self.helpers(), [])
            self.check()

    def test_a_manifest_evaluated_after_an_in_flight_excluded_edit_is_not_cached(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        edited = Event()
        def run(*command, **kwargs):
            if "--product" in command and "FilmService" in command:
                self.write(name, "two")
                edited.set()
            return self.run_command(*command, **kwargs)
        def manifest(folder, environment):
            self.assertTrue(edited.wait(5))
            result = self.excluded_swift_manifest(folder, environment)
            result["targets"][0]["settings"] = [{"define": (self.root / name).read_text()}]
            return result
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())):
            with patch.object(build, "run", side_effect=run), patch.object(LinkedSources, "dump", side_effect=manifest):
                self.helpers()
            self.assertFalse((self.ready / "FilmService" / "swift-exclusions.json").exists())
            with patch.object(LinkedSources, "dump", side_effect=manifest):
                with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                    self.check()
                self.assertEqual(self.helpers(), ["FilmService"])
                self.check()

    @unittest.skipUnless(hasattr(os, "mkfifo"), "Unix nonregular files")
    def test_snapshot_never_opens_a_fifo_named_swift(self):
        folder = self.root / "packages/Loom/Sources/Interface"
        os.mkfifo(folder / "Pipe.swift")
        self.assertIsNone(build.excluded_snapshot(folder, frozenset(["code.swift"])))

    @unittest.skipIf(sys.platform == "win32", "Creating symlinks on Windows may require privileges")
    def test_snapshot_does_not_follow_unlisted_swift_symlinks(self):
        folder = self.root / "packages/Loom/Sources/Interface"
        outside = self.root / "outside.swift"
        outside.write_text("outside")
        (folder / "Link.swift").symlink_to(outside)
        self.assertIsNone(build.excluded_snapshot(folder, frozenset(["code.swift"])))

    def test_a_plugin_can_still_observe_unlisted_swift(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        self.write("packages/Loom/Plugins/Generator/plugin.swift", "plugin")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description(plugin=True))):
            self.helpers()
            self.write(name, "two")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])

    def test_a_declared_swift_resource_is_still_an_input(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description(resource=True))), \
                patch.object(LinkedSources, "dump", staticmethod(self.excluded_swift_manifest)):
            self.helpers()
            self.write(name, "two")
            self.assertEqual(self.helpers(), ["FilmService"])

    def test_evaluated_manifest_can_use_an_excluded_swift_file(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        def manifest(folder, environment):
            result = self.excluded_swift_manifest(folder, environment)
            result["targets"][0]["settings"] = [{"define": (self.root / name).read_text()}]
            return result
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", staticmethod(manifest)):
            self.helpers()
            self.write(name, "two")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.assertEqual(self.helpers(), [])

    def test_dependent_manifest_can_use_an_excluded_swift_file(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        def manifest(folder, environment):
            if folder.name == "Films":
                return {"targets": [{"name": "FilmService", "settings": [{"define": (self.root / name).read_text()}]}]}
            return self.excluded_swift_manifest(folder, environment)
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", staticmethod(manifest)):
            self.helpers()
            self.write(name, "two")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.assertEqual(self.helpers(), [])

    def test_unavailable_evaluated_manifest_keeps_the_source_input(self):
        name = "packages/Loom/Sources/Interface/WindowsRecognitionService.swift"
        self.write(name, "one")
        with patch.object(LinkedSources, "ask", staticmethod(self.excluded_swift_description())), \
                patch.object(LinkedSources, "dump", side_effect=OSError("unavailable")):
            self.helpers()
            self.write(name, "two")
            self.assertEqual(self.helpers(), ["FilmService"])

    def test_sources_named_by_swiftpm_count_even_when_git_ignores_them(self):
        local = "packages/Loom/Sources/Interface/build/Local Value.swift"
        self.helpers()
        self.write(local, "one")
        self.assertEqual(self.helpers(), ["FilmService"])
        self.write("packages/Loom/Sources/Interface/build/notes.log", "not an input")
        self.assertEqual(self.helpers(), [])
        self.write(local, "two")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.git("add", "-f", "--", local)
        self.assertEqual(self.helpers(), [])
        (self.root / local).unlink()
        self.assertEqual(self.helpers(), ["FilmService"])

    def test_an_ignored_header_counts_only_for_helpers_linking_its_clang_target(self):
        target = self.root / "packages/Loom/Sources/Interface"
        (target / "code.swift").rename(target / "code.c")
        header = target / "build/private/Local Value.hpp"
        self.helpers()
        self.write(header, "one")
        self.assertEqual(self.helpers(), ["FilmService"])
        self.write(header.with_suffix(".log"), "ignored")
        self.write("packages/Loom/Sources/Bytes/build/Local.h", "Swift target")
        self.assertEqual(self.helpers(), [])
        self.write(header, "two")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        moved = header.rename(header.with_suffix(".h"))
        self.assertEqual(self.helpers(), ["FilmService"])
        self.git("add", "-f", "--", str(moved))
        self.assertEqual(self.helpers(), [])
        moved.unlink()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.check()

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_a_clang_header_link_tracks_its_contents_and_lost_destination(self):
        target = self.root / "packages/Loom/Sources/Interface"
        (target / "code.swift").rename(target / "code.c")
        source = target.parent.parent / "Shared.h"
        self.write(source, "one")
        link = target / "include/Value.h"
        link.parent.mkdir()
        link.symlink_to("../../../Shared.h")
        (target / "Alias.h").symlink_to("include", target_is_directory=True)
        self.git("add", str(link))
        self.helpers()
        self.assertEqual(self.helpers(), [])
        native = stamp.contents(target)
        self.write(source, "two")
        self.assertEqual(stamp.contents(target), native)
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.check()
        source.unlink()
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_a_compiled_symlink_tracks_its_source_contents(self):
        target = self.root / "packages/Loom/Sources/Interface"
        self.write("packages/Loom/Shared.swift", "one")
        self.write("packages/Loom/Sources/Interface/build/notes.log", "not a source")
        link = target / "build/value.swift"
        link.symlink_to(self.root / "packages/Loom/Shared.swift")
        self.helpers()
        self.assertEqual(self.helpers(), [])
        native = stamp.contents(target)
        self.write("packages/Loom/Shared.swift", "two")
        self.assertEqual(stamp.contents(target), native)
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual(self.helpers(), [])
        self.git("add", "-f", "--", str(link))
        self.assertEqual(self.helpers(), [])
        native = stamp.contents(target)
        self.write("packages/Loom/Shared.swift", "two again")
        self.assertEqual(stamp.contents(target), native)
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_a_compiled_symlink_that_loses_its_file_prevents_reuse(self):
        target = self.root / "packages/Loom/Sources/Interface"
        self.write("packages/Loom/Shared.swift", "one")
        self.write("packages/Loom/Sources/Interface/build/notes.log", "not a source")
        source = self.root / "packages/Loom/Shared.swift"
        link = target / "build/value.swift"
        link.symlink_to(source)
        self.helpers()
        source.unlink()
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        source.mkdir()
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        source.rmdir()
        os.mkfifo(source)
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()

    def test_a_source_missing_after_swiftpm_listed_it_prevents_reuse(self):
        self.helpers()

        def describe(folder):
            answer = self.describe(folder)
            if folder.name == "Films":
                answer["targets"][0]["sources"].append("build/missing.swift")
            return answer

        with patch.object(LinkedSources, "ask", staticmethod(describe)):
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.assertEqual(self.helpers(), ["FilmService"])

    def check_copied_directory(self):
        docs = self.root / "packages/Loom/Sources/Interface/Docs"
        local = docs / "build/Local Guide.md"
        self.write(docs / "guide.md", "public")
        self.git("add", "packages/Loom/Sources/Interface/Docs/guide.md")
        self.git("config", "core.autocrlf", "true")

        def describe(folder):
            answer = self.describe(folder)
            if folder.name == "Loom":
                next(target for target in answer["targets"] if target["name"] == "Interface")["resources"] = [{"path": str(docs), "rule": {"copy": {}}}]
            return answer

        def rebuild():
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.check()

        with patch.object(LinkedSources, "ask", staticmethod(describe)):
            self.helpers()
            self.write(docs.parent / "build/notes.log", "not copied")
            self.assertEqual(self.helpers(), [])
            local.parent.mkdir()
            local.write_bytes(b"draft")
            rebuild()
            local.unlink()
            rebuild()
            local.write_bytes(b"one\n")
            rebuild()
            local.write_bytes(b"one\r\n")
            rebuild()
            self.git("add", "-f", "--", str(local))
            self.assertEqual(self.helpers(), [])
            local.write_bytes(b"one\n")
            rebuild()
            local.unlink()
            rebuild()
            self.assertEqual(self.helpers(), [])

    def test_an_ignored_file_in_a_copied_directory_is_an_input(self):
        self.check_copied_directory()

    def test_windows_tracks_ignored_files_in_copied_directories(self):
        self.shared_windows_build()
        self.check_copied_directory()

    def test_an_ignored_resource_file_can_be_reused_until_its_contents_change(self):
        self.write(".gitignore", "build\nbin\nlocal.txt\n")
        asset = "packages/Films/Sources/FilmService/local.txt"
        prefix = "x" * (256 * 1024)
        self.write(asset, prefix + "a")
        self.helpers()
        self.assertEqual(self.helpers(), [])
        self.write(asset, prefix + "b")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual(self.helpers(), [])

    def test_declared_resources_are_inputs_even_when_stamp_leaves_out_their_extension(self):
        def describe(folder):
            answer = self.describe(folder)
            if folder.name == "Loom":
                next(target for target in answer["targets"] if target["name"] == "Interface")["resources"] = [
                    {"path": str(folder / "Sources/Interface/prelude.md"), "rule": {"copy": {}}},
                    {"path": str(folder / "Sources/Interface/help"), "rule": {"copy": {}}},
                ]
            return answer

        self.write("packages/Loom/Sources/Interface/prelude.md", "first")
        self.write("packages/Loom/Sources/Interface/help/design.md", "first")
        self.write("packages/Loom/Sources/Interface/README.md", "first")
        with patch.object(LinkedSources, "ask", staticmethod(describe)):
            self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
            self.assertEqual(self.helpers(), [])
            self.write("packages/Loom/Sources/Interface/README.md", "second")
            self.assertEqual(self.helpers(), [])
            self.write("packages/Loom/Sources/Interface/prelude.md", "second")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.check()
            self.write("packages/Loom/Sources/Interface/help/design.md", "second")
            self.assertEqual(self.helpers(), ["FilmService"])
            self.write("packages/Loom/Sources/Interface/help/extra.md", "new")
            self.assertEqual(self.helpers(), ["FilmService"])
            (self.root / "packages/Loom/Sources/Interface/help/extra.md").unlink()
            self.assertEqual(self.helpers(), ["FilmService"])
            self.assertEqual(self.helpers(), [])

    def test_helper_builds_keep_the_engine_but_choose_the_bridge(self):
        for package in ("DocumentXPC", "TelegramXPC", "LoomApps"):
            with self.subTest(package=package):
                (self.root / "packages" / package).mkdir()
                with patch.dict(os.environ, TELEGRAM_ENGINE="engine"), patch.object(build, "run", wraps=self.run_command) as runner:
                    build.build_helper(package, "Probe", self.ready / package, 2)
                    settings = [call.kwargs.get("TELEGRAM_RUST_STANDALONE") for call in runner.call_args_list]
                    self.assertEqual(settings, ["1", "1"])
                    self.assertEqual(os.environ["TELEGRAM_ENGINE"], "engine")

    def test_bridge_fingerprint_uses_the_service_build_mode_not_the_inherited_value(self):
        folder = "DocumentXPC"
        self.write(f"packages/{folder}/Package.swift", 'let bridge = Context.environment["TELEGRAM_RUST_STANDALONE"]')
        self.write(f"packages/{folder}/Sources/Probe/code.swift", "one")
        answer = package(folder, [("Probe", [], [])], ["Probe"])
        with patch.dict(PACKAGES, {folder: answer}), patch.object(build, "HELPERS", {folder: ["Probe"]}):
            with patch.dict(os.environ, TELEGRAM_RUST_STANDALONE="first"):
                one = build.fingerprints()[folder, "Probe"]
            with patch.dict(os.environ, TELEGRAM_RUST_STANDALONE="second"):
                self.assertEqual(build.fingerprints()[folder, "Probe"], one)
            self.assertTrue(one)

    def test_a_versioned_manifest_counts_only_when_swiftpm_selects_it(self):
        self.version = "Apple Swift version 6.4.4 (swiftlang-6.4.4)"
        self.helpers()
        package = self.root / "packages/Films"
        for suffix in ("6", "6.4", "6.4.4"):
            (package / f"Package@swift-{suffix}.swift").write_text("one")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
                self.check()
            self.assertEqual(self.helpers(), ["FilmService"])
        for name in ("Package.swift", "Package@swift-6.swift", "Package@swift-6.4.swift", "Package@swift-6.4.3.swift"):
            (package / name).write_text("other")
        self.check()
        self.assertEqual(self.helpers(), [])
        selected = package / "Package@swift-6.4.4.swift"
        selected.write_text("two")
        self.assertEqual(self.helpers(), ["FilmService"])
        selected.unlink()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual(self.helpers(), [])

    def test_a_linked_package_uses_its_own_manifest_and_environment(self):
        self.version = "Swift version 6.4.4 (swift-6.4.4-RELEASE)"
        self.helpers()
        self.write("packages/Screens/Package@swift-6.swift", "unused")
        self.assertEqual(self.helpers(), [])
        self.write("packages/Loom/Package@swift-6.swift", 'let value = Context.environment["HELPER_TEST_VALUE"]')
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        with patch.dict(os.environ, HELPER_TEST_VALUE="changed"):
            self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
            self.assertEqual(self.helpers(), [])

    def test_an_unknown_compiler_version_prevents_reuse_only_where_the_manifest_is_ambiguous(self):
        self.version = "development snapshot"
        self.write("packages/Films/Package@swift-6.swift", "settings")
        self.helpers()
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_a_linked_manifest_tracks_the_file_behind_it(self):
        manifest = self.root / "packages/Films/Package.swift"
        source = manifest.with_name("Shared.swift")
        manifest.rename(source)
        manifest.symlink_to(source.name)
        self.git("add", "packages/Films")
        self.helpers()
        self.assertEqual(self.helpers(), [])
        source.write_text("new settings")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual(self.helpers(), [])

    def test_default_bridge_tracks_embedded_compiler_and_export_inputs(self):
        self.write("packages/Films/Package.swift", 'let bridge = root + "/rust/app/build"')
        self.write("rust/app/build.sh", "build")
        self.write("packages/Loom/rust/compiler/build.rs", "build")
        compiler = "packages/Loom/rust/compiler/FEATURES.md"
        intro = "packages/Loom/rust/tools/resources/library-intro.md"
        shaders = "packages/Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"
        templates = "packages/ChatExportUI/Sources/ChatExport/Templates"
        inputs = [compiler, intro, shaders, *(f"{templates}/{name}" for name in ("message.html", "base.css", "script.js"))]
        for path in inputs:
            self.write(path, "one")
        self.git("add", "packages", "rust")
        libraries = [(*build.BRIDGE, "")]
        archive = self.root / "rust/app/build/libloom_bridge.a"

        def compile_bridge(script):
            contents = "".join((self.root / path).read_text() for path in inputs)
            if not archive.exists() or archive.read_text() != contents:
                archive.write_text(contents)

        rebuild = Mock(side_effect=compile_bridge)
        with patch.multiple(build, HELPER_LIBRARIES=libraries, RUST=[], rust_library=self.rust_library, bash=rebuild):
            self.assertEqual(self.helpers(libraries=libraries), ["PhotoService", "FilmService"])
            self.write("packages/Loom/rust/compiler/README.md", "documentation")
            self.write(f"{templates}/notes.txt", "documentation")
            self.write("packages/ChatExportUI/Sources/ChatExport/Export.swift", "app")
            self.write("packages/Screens/Sources/Screens/page.loom", "edit")
            self.check()
            self.assertEqual(self.helpers(libraries=libraries), [])
            rebuild.assert_called_once()
            with patch.object(build, "native_link_inputs", side_effect=AssertionError("warm archive read")):
                self.assertEqual(self.helpers(libraries=libraries), [])
                self.check()
            for name in ("swift", "manifest_title"):
                with self.subTest(test=name):
                    rebuild.reset_mock()
                    path = f"rust/app-manifest/tests/{name}.rs"
                    self.write(path, "#[test] fn check() {}")
                    self.git("add", path)
                    with self.assertRaisesRegex(SystemExit, "older: loom_bridge[.]"):
                        self.check()
                    self.assertEqual(self.helpers(libraries=libraries), [])
                    rebuild.assert_called_once_with(build.BRIDGE[0])
                    self.check()
            for path in inputs:
                with self.subTest(path=path):
                    rebuild.reset_mock()
                    self.write(path, "two")
                    with self.assertRaisesRegex(SystemExit, "older: loom_bridge[.]"):
                        self.check()
                    rebuild.assert_not_called()
                    self.assertEqual(self.helpers(libraries=libraries), ["FilmService"])
                    self.check()
                    self.assertEqual(self.helpers(libraries=libraries), [])
                    rebuild.assert_called_once_with(build.BRIDGE[0])
            previous = stamp.saved(archive.parent)[0]
            stamp.finish(archive.parent, previous)
            with self.assertRaisesRegex(SystemExit, "older: loom_bridge"):
                self.check()
            rebuild.reset_mock()
            self.assertEqual(self.helpers(libraries=libraries), [])
            rebuild.assert_called_once_with(build.BRIDGE[0])

    def test_only_the_helpers_linked_to_a_rust_library_follow_its_compiler_flags(self):
        script = "films/build.sh"
        self.write("core-xprojects/" + script, "build")
        folder = self.root / "core-xprojects/films/build/x64"
        library = (script, "films", "packages/Photos/Sources/PhotoCore", "x64")
        compile_library = Mock(side_effect=lambda _: (folder / "libfilms.a").write_text("built"))
        with patch.dict(os.environ), patch.multiple(build, HELPER_LIBRARIES=[library], RUST=[], rust_library=self.rust_library, bash=compile_library):
            os.environ.pop("RUSTFLAGS", None)
            os.environ.pop("CARGO_ENCODED_RUSTFLAGS", None)
            self.assertEqual(self.helpers(libraries=[library]), ["PhotoService", "FilmService"])
            self.check()
            changes = [("--cfg=one", None), ("--cfg=two", None), ("--cfg=two", "--cfg=two"), ("--cfg=two", "--cfg\x1fthree"),
                       ("--cfg=two", ""), ("--cfg=shadowed", None), ("", None), (None, None)]
            for plain, encoded in changes:
                with self.subTest(plain=plain, encoded=encoded):
                    for key, value in (("RUSTFLAGS", plain), ("CARGO_ENCODED_RUSTFLAGS", encoded)):
                        if value is None:
                            os.environ.pop(key, None)
                        else:
                            os.environ[key] = value
                    compile_library.reset_mock()
                    before = stamp.saved(folder)
                    with self.assertRaisesRegex(SystemExit, "older: films[.]"):
                        self.check()
                    compile_library.assert_not_called()
                    self.assertEqual(stamp.saved(folder), before)
                    self.assertEqual(self.helpers(libraries=[library]), ["PhotoService"])
                    self.assertRegex((folder / stamp.NAME).read_text().strip(), "^[0-9a-f]{64}$")
                    if encoded is not None:
                        os.environ["RUSTFLAGS"] = "--cfg=shadowed"
                    self.check()
                    self.assertEqual(self.helpers(libraries=[library]), [])
                    compile_library.assert_called_once_with(script)

    def test_an_old_library_stamp_does_not_identify_the_rust_flags(self):
        projects = self.root / "core-xprojects"
        self.write("core-xprojects/films/build.sh", "build")
        self.write("core-xprojects/films/build/x64/libfilms.a", "original")
        sources = "packages/Photos/Sources/PhotoCore"
        old = stamp.digest([projects / "films/build.sh", projects / "keep-c-functions.sh", self.root / sources], build.SYSTEM, platform.machine())
        self.assertTrue(old)
        self.library(old)
        with patch.dict(os.environ), patch.object(build, "RUST", []):
            os.environ.pop("RUSTFLAGS", None)
            os.environ.pop("CARGO_ENCODED_RUSTFLAGS", None)
            self.assertFalse(self.rust_library("films/build.sh", "films", sources, inside="x64", build=False))

    def test_manifests_libraries_flags_and_the_compiler_count(self):
        self.helpers()
        self.library("two")
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.write("packages/Films/Package.swift", "let other")
        self.assertEqual(self.helpers(), ["FilmService"])
        with patch.dict(os.environ, PORTABLE="1"):
            self.assertEqual(self.helpers(), ["PhotoService"])
        self.helpers()
        self.version = "Swift 7"
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        with patch.object(build, "HELPER_FLAGS", ["--configuration", "debug"]):
            self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])

    def test_the_packages_are_asked_with_the_call_library_also_when_only_a_package_is_made(self):
        asked = []
        with patch.dict(os.environ), patch.object(LinkedSources, "ask", staticmethod(lambda folder: asked.append(os.environ.get("CLIENT_CALLS_LIBRARY")) or self.describe(folder))):
            os.environ.pop("CLIENT_CALLS_LIBRARY", None)
            self.helpers()
        self.assertEqual(set(asked), {(build.CALL_ENGINE / build.architecture() / "lib").as_posix()})

    def test_an_empty_webkit_build_does_not_replace_the_installed_helper(self):
        installed = self.output / "loom-webkit"
        write_helper(installed, b"installed")
        with patch.object(build, "run", cargo_outputs(self.output, webkit=b"")), self.assertRaisesRegex(SystemExit, "loom-webkit"):
            build.build_webkit(self.output, 1)
        self.assertFalse(installed.is_symlink())
        self.assertEqual(installed.read_bytes(), b"installed")

    def test_helper_is_relinked_only_when_the_app_rust_bridge_is_newer(self):
        program = self.output / build.PROGRAM("PhotoService")
        write_helper(program)
        bridge = self.root / "rust/app/build" / stamp.NAME
        self.write("rust/app/build/" + stamp.NAME, "one")
        newer = int(program.stat().st_mtime) + 10
        os.utime(program, (newer, newer))
        build.forget_older(program)
        self.assertTrue(program.is_file())
        os.utime(bridge, (newer + 1, newer + 1))
        build.forget_older(program)
        self.assertFalse(program.exists())

    def test_call_library_stamp_controls_helpers_that_read_client_calls_library(self):
        self.write("packages/Films/Package.swift", 'let calls = ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"]')
        arch = build.architecture()
        calls_stamp = self.root / f"core-xprojects/calls/build/{arch}/stamp"
        self.write(f"core-xprojects/calls/build/{arch}/stamp", "engine-one")
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.assertEqual(self.helpers(), [])
        self.check()
        self.write(f"core-xprojects/calls/build/{arch}/stamp", "engine-two")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.check()
        self.assertEqual(self.helpers(), [])
        calls_folder = re.escape(str(self.root / "core-xprojects/calls/build"))
        calls_stamp.unlink()
        with self.assertRaisesRegex(SystemExit, f"older: FilmService[.] Remove {calls_folder}, which nothing says what it was built from, and run build.py once without it"):
            self.check()
        self.built.clear()
        build.tracked.cache_clear()
        with contextlib.redirect_stdout(io.StringIO()) as log:
            build.build_helpers(self.output, 4, self.ready)
        self.assertEqual(self.built, ["FilmService"])
        self.assertIn(f"FilmService were built again, and will be on every run, because nothing says what {self.root / 'core-xprojects/calls/build'} was built from. Remove it and run build.py once more", log.getvalue())
        self.write(f"core-xprojects/calls/build/{arch}/unfinished", "")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.] Run build.py once without it"):
            self.check()

    def test_only_app_holds_the_helper_lock_from_validation_to_placement(self):
        events = []

        @contextlib.contextmanager
        def lock(ready):
            self.assertEqual(ready, self.ready)
            events.append("lock")
            try:
                yield
            finally:
                events.append("unlock")

        def step(name):
            def call(*_, **__):
                self.assertEqual(events[0], "lock")
                self.assertNotIn("unlock", events)
                events.append(name)
            return call

        with patch.multiple(build, helper_cache_lock=lock, check_helpers=step("check"), place_helpers=step("place")):
            self.build_program("--only-app")
        self.assertEqual(events, ["lock", "check", "place", "unlock"])

    @patch.dict(os.environ)
    def test_only_app_rejects_helpers_if_the_call_engine_changed_during_the_build(self):
        calls = self.root / "core-xprojects/calls/build"
        active = calls / build.architecture()
        other = calls / ("arm64" if active.name == "x64" else "x64")
        self.write("packages/Films/Package.swift", 'let calls = ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"]')
        self.write(active / stamp.NAME, "libraries\nengine-a\n")
        self.write(active / "SHA256SUMS", "sums")
        self.write(other / stamp.NAME, "other")
        arguments = ["build.py", "--only-app", "--unchecked", "--engine", str(self.root / "engine"), "--scratch", str(self.ready.parent)]

        def start(change, expected, early=False):
            def engine(jobs=None):
                change(jobs)
                return active / "lib"

            build.tracked.cache_clear()
            run = Mock(return_value=self.version)
            launch = Mock(side_effect=SystemExit("building app"))
            record = self.ready.parent / "last-build.json"
            record.write_text("{}")
            with patch.object(sys, "argv", arguments), patch.object(build, "check_helpers", wraps=build.check_helpers) as check, \
                    patch.multiple(build, run=cargo_outputs(self.ready.parent, run), call_engine=Mock(side_effect=engine), build_app=launch, inputs=lambda *_: "inputs",
                                   app_information=lambda *_: {"SOURCE": "DEBUG"}, LIBRARY=self.root / "lib", windows_resource=lambda *_: "resource",
                                   place_helpers=Mock()), patch.object(build.unchanged, "finish") as finish:
                with self.assertRaisesRegex(SystemExit, expected) as stopped:
                    build.main()
                check.assert_called_once_with(self.ready)
                if early:
                    build.call_engine.assert_not_called()
                    self.assertFalse(any(call.args[0] == "cargo" for call in run.call_args_list))
                self.assertEqual(launch.call_count, int(expected == "building app"))
                build.place_helpers.assert_not_called()
                finish.assert_not_called()
                self.assertFalse(record.exists())
                return str(stopped.exception)

        with patch.object(build, "CALL_ENGINE", calls):
            if sys.platform == "win32":
                self.shared_windows_build()
            else:
                self.helpers()
            retry = r"--only-app.*call engine.*build.py.*without"
            start(lambda jobs: jobs or (active / stamp.NAME).write_text("libraries\nengine-b\n"), retry)
            (active / stamp.NAME).write_text("libraries\nengine-a\n")
            start(lambda jobs: jobs and (active / stamp.NAME).write_text("libraries\nengine-b\n"), retry)
            start(lambda _: None, "older: FilmService[.]", early=True)
            self.assertEqual(self.helpers(), ["FilmService"])
            start(lambda jobs: jobs or (active / stamp.UNFINISHED).touch(), retry)
            (active / stamp.UNFINISHED).unlink()
            message = start(lambda jobs: jobs or (active / stamp.NAME).unlink(), retry)
            self.assertIn(str(active), message)
            self.assertNotIn("Remove", message)
            self.assertEqual(stamp.saved(other), ["other"])
            active.rename(self.root / "saved")
            self.write(active / stamp.NAME, "libraries\nengine-c\n")
            self.assertEqual(self.helpers(), ["FilmService"])
            start(lambda _: (other / stamp.NAME).write_text("updated"), "building app")

    def test_active_architecture_stamp_decides_when_multiple_architectures_exist(self):
        self.write("packages/Films/Package.swift", 'let calls = ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"]')
        self.write("core-xprojects/calls/build/arm64/stamp", "arm-one")
        self.write("core-xprojects/calls/build/x64/stamp", "x64-one")
        with patch.object(build, "architecture", return_value="x64"):
            self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
            self.write("core-xprojects/calls/build/arm64/stamp", "arm-two")
            self.assertEqual(self.helpers(), [])
            self.check()
            calls_folder = re.escape(str(self.root / "core-xprojects/calls/build"))
            (self.root / "core-xprojects/calls/build/x64/stamp").unlink()
            with self.assertRaisesRegex(SystemExit, f"older: FilmService[.] Remove {calls_folder}, which nothing says what it was built from, and run build.py once without it"):
                self.check()
            self.write("core-xprojects/calls/build/x64/stamp", "x64-one")
            self.write("core-xprojects/calls/build/x64/unfinished", "")
            with self.assertRaisesRegex(SystemExit, "older: FilmService[.] Run build.py once without it"):
                self.check()
            (self.root / "core-xprojects/calls/build/x64/unfinished").unlink()
            self.write("core-xprojects/calls/build/arm64/unfinished", "")
            self.check()
            self.assertEqual(self.helpers(), [])

    def test_what_has_no_fingerprint_is_built_every_time(self):
        self.helpers()
        (self.root / "core-xprojects/films/build/x64/stamp").rename(self.root / "core-xprojects/films/build/x64/unfinished")
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.library("one")
        (self.root / "core-xprojects/films/build/x64/unfinished").unlink()
        self.helpers()
        self.write(".gitignore", "build\nbin\npackages/Films\n")
        self.git("rm", "-rq", "--cached", "packages/Films")
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual(self.helpers(), ["FilmService"])

    def test_a_build_names_a_native_folder_that_makes_it_build_helpers_every_time(self):
        self.helpers()
        (self.root / "core-xprojects/films/build/x64/stamp").unlink()
        for _ in range(2):
            self.built.clear()
            build.tracked.cache_clear()
            with contextlib.redirect_stdout(io.StringIO()) as log:
                build.build_helpers(self.output, 4, self.ready)
            self.assertEqual(self.built, ["PhotoService"])
            self.assertIn(f"PhotoService were built again, and will be on every run, because nothing says what {self.root / 'core-xprojects/films/build'} was built from. Remove it and run build.py once more", log.getvalue())
        self.write("core-xprojects/films/build/x64/unfinished", "")
        with contextlib.redirect_stdout(io.StringIO()) as log:
            build.build_helpers(self.output, 4, self.ready)
        self.assertNotIn("were built again", log.getvalue())

    def test_a_build_that_was_interrupted_is_not_ready(self):
        self.helpers()
        stamp.begin(self.ready / "FilmService")
        self.assertEqual(self.helpers(), ["FilmService"])

    def build_program(self, *options):
        arguments = ["build.py", "--unchecked", "--engine", str(self.root / "engine"), "--scratch", str(self.ready.parent), *options]
        self.built.clear()
        build.tracked.cache_clear()
        helper = build.run

        def run(*command, **kwargs):
            if command[0] == "swift":
                if "--show-bin-path" in command and "cwd" not in kwargs:
                    return str(self.output)
                return helper(*command, **kwargs)
            if command[0] == "cargo" and not self.built:
                self.built.append("cargo")

        def build_app(*_, **__):
            program = self.output / build.PROGRAM("Telegram")
            self.write(program, "app")
            program.chmod(0o755)

        with patch.dict(os.environ), patch.object(sys, "argv", arguments), contextlib.redirect_stdout(io.StringIO()), \
                patch.multiple(build, run=cargo_outputs(self.ready.parent, run), call_engine=lambda *_: self.root / "calls", LIBRARY=self.root / "lib",
                               app_information=lambda *_: {"SOURCE": "DEBUG"}, windows_resource=lambda *_: "resource",
                               build_app=build_app,
                               build_webkit=Mock(), copy_plane=Mock(), copy_data=Mock(), files=lambda *_: [],
                               inputs=lambda *_: "same", native_builds=lambda _: []):
            build.main()
        return self.built

    def test_window_lock_is_copied_inside_the_build_fixture(self):
        self.build_program()
        self.assertEqual((self.root / "rust/window/Cargo.lock").read_bytes(), b"fixture window lock")

    def check_ready_programs(self):
        record = self.ready.parent / "last-build.json"
        photo = build.PROGRAM("PhotoService")
        self.build_program()
        with patch.object(build, "fingerprints", side_effect=AssertionError):
            self.assertEqual(self.build_program("--only-app"), [])
        (self.ready / "PhotoService" / photo).unlink()
        self.assertTrue((self.output / photo).is_file())
        with self.assertRaisesRegex(SystemExit, "older: PhotoService[.]"):
            self.build_program("--only-app")
        self.assertEqual(self.built, [])
        self.assertFalse(record.exists())
        self.assertEqual(self.build_program(), ["cargo", "PhotoService"])
        record.unlink()
        self.assertEqual(self.build_program("--only-app"), ["cargo"])
        with patch.object(build, "fingerprints", side_effect=AssertionError):
            self.assertEqual(self.build_program("--only-app"), [])
        self.write(self.ready / "PhotoService" / stamp.NAME, "older")
        with self.assertRaisesRegex(SystemExit, "older: PhotoService"):
            self.build_program("--only-app")
        self.assertEqual(self.built, [])
        rebuilt = ["PhotoService", "FilmService"] if build.SYSTEM == "Windows" else ["PhotoService"]
        self.assertEqual(self.build_program(), ["cargo", *rebuilt])
        with patch.object(build, "fingerprints", side_effect=AssertionError):
            self.assertEqual(self.build_program(), [])

    def test_an_unchanged_app_still_needs_the_ready_helpers(self):
        self.check_ready_programs()

    @unittest.skipIf(sys.platform == "win32", "Unix execute bits")
    def test_only_app_rejects_a_cached_helper_that_cannot_run(self):
        self.build_program()
        self.assertEqual(self.build_program("--only-app"), [])
        cached = self.ready / "FilmService/FilmService"
        cached.chmod(0o644)
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.build_program("--only-app")
        self.assertEqual(self.built, [])
        self.assertFalse((self.ready.parent / "last-build.json").exists())
        self.assertTrue(os.access(self.output / "FilmService", os.X_OK))
        self.assertEqual(self.build_program(), ["cargo", "FilmService"])
        self.assertTrue(os.access(cached, os.X_OK))
        self.assertEqual(self.build_program("--only-app"), [])

    @unittest.skipIf(sys.platform == "win32", "Unix execute bits")
    def test_a_matching_build_record_still_needs_runnable_helpers(self):
        self.build_program()
        installed = self.output / "FilmService"
        cached = self.ready / "FilmService/FilmService"
        product = self.root / "packages/Films/bin/FilmService"
        run = build.run

        def relink(*command, **options):
            if "--product" in command:
                self.assertFalse(product.exists())
            return run(*command, **options)

        with patch.object(build.unchanged, "program", return_value=str(self.output / "Telegram")):
            installed.chmod(0o644)
            self.assertEqual(self.build_program("--only-app"), ["cargo"])
            self.assertTrue(os.access(installed, os.X_OK))
            cached.chmod(0o644)
            product.chmod(0o644)
            with patch.object(build, "run", relink):
                self.assertEqual(self.build_program(), ["cargo", "FilmService"])
        self.assertTrue(os.access(installed, os.X_OK))
        self.assertEqual(self.build_program(), [])

    @unittest.skipIf(sys.platform == "win32", "Unix execute bits")
    def test_a_build_without_execute_permission_keeps_the_installed_helper(self):
        self.build_program()
        installed = self.output / "FilmService"
        product = self.root / "packages/Films/bin/FilmService"
        before = installed.read_bytes()
        (self.ready / "FilmService/FilmService").chmod(0o644)
        run = build.run

        def build_without_permission(*command, **options):
            result = run(*command, **options)
            if "--product" in command:
                product.chmod(0o644)
            return result

        with patch.object(build, "run", build_without_permission), patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
            with self.assertRaisesRegex(SystemExit, "FilmService"):
                self.build_program()
            self.assertFalse(any(call.args[0] == product for call in copy.call_args_list))
        self.assertTrue((self.ready / "FilmService" / stamp.NAME).is_file())
        self.assertEqual(self.built, ["cargo", "FilmService"])
        self.assertFalse((self.ready.parent / "last-build.json").exists())
        self.assertEqual(installed.read_bytes(), before)
        self.assertTrue(os.access(installed, os.X_OK))

    def test_an_unchanged_windows_app_still_needs_the_ready_helpers(self):
        self.shared_windows_build()
        self.check_ready_programs()

    def test_windows_loom_app_host_uses_the_window_library_reported_by_cargo(self):
        self.shared_windows_build()
        name = "loom-app-host"
        self.write("packages/LoomApps/Package.swift", 'let library = Context.environment["LOOM_HOST_LIBRARY"]')
        self.write("packages/LoomApps/Sources/LoomAppHostCLI/code.swift", "one")
        self.git("add", "packages/LoomApps")
        answer = package("LoomApps", [("LoomAppHostCLI", [], [])])
        answer["products"] = [{"name": name, "targets": ["LoomAppHostCLI"]}]
        seen, run = [], build.run

        def describe(folder):
            seen.append(("describe", os.environ.get("LOOM_HOST_LIBRARY")))
            return self.describe(folder)

        def capture(*command, **options):
            if command[:2] == ("swift", "build") and options.get("cwd") == self.root / "packages/LoomApps":
                step = "products" if "--show-bin-path" in command else "build"
                seen.append((step, (os.environ | options).get("LOOM_HOST_LIBRARY")))
                if step == "build":
                    self.assertEqual(command.count("--disable-build-manifest-caching"), 1)
                    self.assertFalse((self.root / "shared/bin/loom-app-host.exe").exists())
            return run(*command, **options)

        selected = self.ready.parent.as_posix()
        last = self.ready.parent / "last-build.json"
        with patch.dict(PACKAGES, LoomApps=answer), patch.object(build, "HELPERS", {"LoomApps": [name]}), \
                patch.object(LinkedSources, "ask", staticmethod(describe)), patch.object(build, "run", capture), \
                patch.dict(os.environ, LOOM_HOST_LIBRARY="old"):
            self.assertEqual(self.build_program(), ["cargo", name])
            self.assertEqual(seen, [(step, selected) for step in ("describe", "products", "build")])
            self.assertTrue((self.ready.parent / "loom_gpui.lib").is_file())
            seen.clear()
            last.unlink()
            os.environ["LOOM_HOST_LIBRARY"] = "other"
            self.assertEqual(self.build_program("--only-app"), ["cargo"])
            self.assertEqual(seen, [("describe", selected)])
            archive = self.ready.parent / "loom_gpui.dll.lib"
            previous = archive.stat()
            archive.write_bytes(b"next")
            os.utime(archive, ns=(previous.st_atime_ns, previous.st_mtime_ns))
            with patch.object(build, "window_library", return_value=self.ready.parent):
                with self.assertRaisesRegex(SystemExit, "--only-app.*window library"):
                    self.build_program("--only-app")
                self.assertFalse(last.exists())
                self.assertEqual(self.build_program(), ["cargo", name])
                self.assertEqual(self.build_program(), [])
                archive.write_bytes(b"late")
                last.unlink()
                with self.assertRaisesRegex(SystemExit, "--only-app.*window library"):
                    self.build_program("--only-app")
                self.assertEqual(self.build_program(), ["cargo", name])
            last.unlink()
            moved = self.root / "new target/release"
            self.write(moved / "loom_gpui.dll.lib", "gpui")
            with patch.object(build, "window_library", return_value=moved):
                with self.assertRaisesRegex(SystemExit, "--only-app.*window library.*without"):
                    self.build_program("--only-app")
                self.assertFalse(last.exists())
                self.assertEqual(self.build_program(), ["cargo", name])
                self.assertEqual(seen[-1], ("build", moved.as_posix()))
                last.unlink()
                self.assertEqual(self.build_program(), ["cargo"])
                (self.ready / name / "window-library.json").unlink()
                with self.assertRaisesRegex(SystemExit, "--only-app.*window library.*without"):
                    self.build_program("--only-app")
                self.assertEqual(self.built, [])

    def test_windows_empty_cached_helper_does_not_replace_a_working_copy(self):
        self.shared_windows_build()
        self.build_program()
        installed = self.output / "FilmService.exe"
        cached = self.ready / "FilmService/FilmService.exe"
        before = installed.read_bytes()
        cached.write_bytes(b"")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.build_program("--only-app")
        self.assertEqual(self.built, [])
        self.assertEqual(installed.read_bytes(), before)
        self.assertEqual(self.build_program(), ["cargo", "FilmService"])
        self.assertTrue(cached.stat().st_size)
        self.assertEqual(installed.read_bytes(), cached.read_bytes())
        self.assertEqual(self.build_program("--only-app"), [])

    def test_windows_empty_installed_helper_is_restored_even_on_a_record_hit(self):
        self.shared_windows_build()
        installed = self.output / "FilmService.exe"
        before = installed.read_bytes()
        installed.write_bytes(b"")
        with patch.object(build.unchanged, "program", return_value=str(self.output / "Telegram.exe")):
            self.assertEqual(self.build_program("--only-app"), ["cargo"])
            self.assertEqual(installed.read_bytes(), before)
            self.assertEqual(self.build_program("--only-app"), [])

    def test_windows_empty_build_product_is_neither_reused_nor_published(self):
        self.shared_windows_build()
        product = self.root / "shared/bin/FilmService.exe"
        cached = self.ready / "FilmService/FilmService.exe"
        installed = self.output / "FilmService.exe"
        before = installed.read_bytes()
        self.write("packages/Films/Sources/FilmService/code.swift", "changed")
        product.write_bytes(b"")
        run = build.run

        def empty_build(*command, **options):
            if "--product" in command:
                self.assertFalse(product.exists())
                product.touch()
                return
            return run(*command, **options)

        with patch.object(build, "run", empty_build), self.assertRaisesRegex(SystemExit, "FilmService.exe"):
            self.helpers()
        self.assertEqual(cached.read_bytes(), before)
        self.assertEqual(installed.read_bytes(), before)

    def test_a_helper_without_a_fingerprint_keeps_the_app_from_skipping_the_next_build(self):
        (self.root / "core-xprojects/films/build/x64/stamp").unlink()
        self.build_program()
        self.assertEqual(self.build_program(), ["cargo", "PhotoService"])
        with self.assertRaisesRegex(SystemExit, "older: PhotoService"):
            self.build_program("--only-app")

    def test_the_host_prepares_each_native_library_once(self):
        with patch.object(build, "rust_library", return_value=True) as library:
            self.build_program()
        names = [name for _, name, _, _ in build.HELPER_LIBRARIES]
        self.assertCountEqual([call.args[1] for call in library.call_args_list], ["telegram_speech", *names])

    def test_packaging_the_helpers_directly_also_prepares_the_rust_bridge(self):
        with patch.object(build, "rust_library", return_value=True) as library:
            self.helpers()
        self.assertIn("loom_bridge", [call.args[1] for call in library.call_args_list])

    def test_only_the_app_needs_helpers_of_the_same_sources(self):
        with self.assertRaisesRegex(SystemExit, "PhotoService, FilmService"):
            self.check()
        self.helpers()
        self.check()
        self.write("packages/Films/Sources/FilmService/code.swift", "two")
        with self.assertRaisesRegex(SystemExit, "older: FilmService[.]"):
            self.check()
        self.helpers()
        with patch.object(build, "rust_library", lambda script, name, *_, **options: name != "tlottie"), self.assertRaisesRegex(SystemExit, "older: tlottie[.]"):
            self.check()
        with patch.object(build, "rust_library", lambda script, name, *_, **options: name != "loom_bridge"), self.assertRaisesRegex(SystemExit, "older: loom_bridge[.]"):
            self.check()

    def test_only_the_app_names_a_native_folder_that_nothing_says_how_it_was_built(self):
        self.helpers()
        folder = self.root / "core-xprojects/films/build"
        (folder / "x64/stamp").unlink()
        with self.assertRaisesRegex(SystemExit, f"older: PhotoService[.] Remove {re.escape(str(folder))}, which nothing says what it was built from, and run build.py once without it"):
            self.check()
        self.write("core-xprojects/films/build/x64/unfinished", "")
        with self.assertRaisesRegex(SystemExit, "older: PhotoService[.] Run build.py once without it"):
            self.check()

    def test_an_app_that_does_not_build_names_a_call_library_that_nothing_says_how_it_was_built(self):
        calls = self.root / "core-xprojects/calls/build" / build.architecture()
        self.write(f"{calls.relative_to(self.root)}/lib/libcall_engine.so", "old")
        with patch.object(build, "CALL_ENGINE", calls.parent), patch.object(build, "run", Mock(side_effect=subprocess.CalledProcessError(1, "swift"))):
            with self.assertRaises(SystemExit) as stop:
                build.build_app("swift", "build")
            self.assertIn(f"nothing says what {calls} was built from, so it may be older than its sources. Remove it", str(stop.exception))
            for name in (stamp.UNFINISHED, stamp.NAME):
                self.write(f"{calls.relative_to(self.root)}/{name}", "one")
                with self.assertRaises(subprocess.CalledProcessError):
                    build.build_app("swift", "build")

    def test_linux_stages_all_time_zone_resources(self):
        names = ("zoneinfo64.res", "metaZones.res", "timezoneTypes.res", "windowsZones.res")
        for name in names:
            self.write(f"packages/Loom/Devkit/desktop/zoneinfo/{name}", name)
        build.copy_zoneinfo(self.output)
        for name in names:
            self.assertEqual((self.output / "zoneinfo" / name).read_text(), name)

    def test_windows_release_stages_time_zone_data_beside_the_app(self):
        self.shared_windows_build()
        source = self.root / "packages/Loom/Devkit/desktop/zoneinfo"
        for file in source.iterdir():
            file.write_text(file.name)
        self.build_program("--configuration", "release")
        for file in source.iterdir():
            self.assertEqual((self.output / "zoneinfo" / file.name).read_text(), file.name)
        (self.output / "zoneinfo/windowsZones.res").unlink()
        self.build_program("--configuration", "release", "--only-app")
        self.assertEqual((self.output / "zoneinfo/windowsZones.res").read_text(), "windowsZones.res")

    def test_windows_release_rejects_incomplete_time_zone_data(self):
        self.shared_windows_build()
        (self.root / "packages/Loom/Devkit/desktop/zoneinfo/metaZones.res").unlink()
        with self.assertRaisesRegex(FileNotFoundError, "metaZones.res"):
            self.build_program("--configuration", "release")
        self.assertFalse((self.output / "zoneinfo").exists())

    def test_linux_preserves_cached_bundles_while_warned_helper_rebuilds(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Films/bin/Films_FilmService.bundle/words.txt", "one")
        self.helpers()
        products = self.root / "packages/Films/bin"
        products.rename(products.with_name("old-products"))
        (self.output / "Films_FilmService.bundle").unlink()
        (self.root / "core-xprojects/films/build/x64/stamp").unlink()
        self.built.clear()
        build.tracked.cache_clear()
        with contextlib.redirect_stdout(io.StringIO()) as log:
            build.build_helpers(self.output, 4, self.ready)
        self.assertEqual(self.built, ["PhotoService"])
        self.assertIn(f"PhotoService were built again, and will be on every run, because nothing says what {self.root / 'core-xprojects/films/build'} was built from. Remove it and run build.py once more", log.getvalue())
        self.assertEqual((self.output / "Films_FilmService.bundle/words.txt").read_text(), "one")

    def test_linux_restores_shared_bundles_without_swift_build_products(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        for suffix in ("bundle", "resources"):
            self.write(f"packages/Films/bin/Films_FilmService.{suffix}/words.txt", "one")
        self.helpers()
        products = self.root / "packages/Films/bin"
        for suffix in ("bundle", "resources"):
            self.assertEqual((self.output / f"Films_FilmService.{suffix}/words.txt").read_text(), "one")
        products.rename(products.with_name("old-products"))
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.check()
        self.assertEqual(self.helpers(), [])
        for suffix in ("bundle", "resources"):
            self.assertEqual((self.output / f"Films_FilmService.{suffix}/words.txt").read_text(), "one")
            self.assertEqual(len(list(self.ready.rglob(f"Films_FilmService.{suffix}"))), 1)

    def test_linux_refreshes_rebuilt_bundles_and_keeps_app_products(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Films/bin/Films_FilmService.bundle/removed.txt", "old")
        self.write("packages/Loom/Sources/Bytes/asset.txt", "bytes")
        self.write("packages/Loom/Sources/Interface/asset.txt", "interface")
        self.write("packages/Films/bin/Loom_Bytes.resources/owner.txt", "helper")
        self.write("packages/Films/bin/Loom_Interface.bundle/owner.txt", "helper")
        self.write("owned/Built.bundle/owner.txt", "app")
        (self.output / "Loom_Interface.bundle").symlink_to(self.root / "owned/Built.bundle", target_is_directory=True)
        self.write("bin/app/Loom_Bytes.resources/owner.txt", "app")
        self.helpers()
        self.write("packages/Films/Sources/FilmService/code.swift", "two")
        self.write("packages/Films/bin/Films_FilmService.bundle/words.txt", "new")
        (self.root / "packages/Films/bin/Films_FilmService.bundle/removed.txt").unlink()
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertEqual((self.output / "Films_FilmService.bundle/words.txt").read_text(), "new")
        self.assertFalse((self.output / "Films_FilmService.bundle/removed.txt").exists())
        self.assertEqual((self.output / "Loom_Bytes.resources/owner.txt").read_text(), "app")
        self.assertEqual((self.output / "Loom_Interface.bundle").resolve(), self.root / "owned/Built.bundle")

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_linux_helper_resources_follow_a_copied_scratch_folder(self):
        current, retired = "Films_FilmService.resources", "Photos_PhotoCore.bundle"
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Photos/Sources/PhotoCore/asset.txt", "photo")
        self.write(f"packages/Films/bin/{current}/asset", "original")
        self.write(f"packages/Photos/bin/{retired}/asset", "original")
        self.helpers()
        original = self.output.parent
        for case in ("relative", "legacy", "upgraded", "moved"):
            with self.subTest(case=case):
                if case != "relative":
                    for name in (current, retired):
                        link = self.output / name
                        link.unlink()
                        link.symlink_to(self.ready / "bundles" / name, target_is_directory=True)
                copied = self.root / f"copy {case}"
                shutil.copytree(original, copied, symlinks=True)
                if case == "upgraded":
                    build.place_helpers(self.output, self.ready)
                    self.assertFalse((self.output / current).readlink().is_absolute())
                source = original.rename(self.root / "moved") if case == "moved" else original
                ready, output = copied / "helpers", copied / "app"
                (ready / "bundles" / current / "asset").write_text("replacement")
                shutil.rmtree(ready / "bundles" / retired)
                for _ in range(2):
                    build.place_helpers(output, ready)
                    self.assertEqual((output / current / "asset").read_text(), "replacement")
                    self.assertFalse((output / current).readlink().is_absolute())
                    self.assertFalse(os.path.lexists(output / retired))
                for name in (current, retired):
                    self.assertEqual((source / "helpers/bundles" / name / "asset").read_text(), "original")

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_linux_restores_a_copied_bundle_after_the_original_retires_it(self):
        self.helpers()
        current, retired = "Films_FilmService.resources", "Photos_PhotoCore.bundle"
        for name in (retired, current):
            bundle = self.ready / "bundles" / name
            bundle.mkdir()
            (bundle / "asset").write_text("copied")
            (self.output / name).symlink_to(bundle, target_is_directory=True)
        copied = self.root / "copy"
        shutil.copytree(self.output.parent, copied, symlinks=True)
        shutil.rmtree(copied / "helpers/bundles" / retired)
        shutil.rmtree(self.ready / "bundles")
        build.place_helpers(self.output, self.ready)
        for name in (current, retired):
            self.assertFalse(os.path.lexists(self.output / name))
        output = copied / "app"
        build.place_helpers(output, copied / "helpers")
        self.assertEqual((output / current / "asset").read_text(), "copied")
        self.assertFalse((output / current).readlink().is_absolute())
        self.assertFalse(os.path.lexists(output / retired))

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_linux_converts_only_the_helper_cache_absolute_links(self):
        self.helpers()
        bundle = self.ready / "bundles/Films_FilmService.bundle"
        bundle.mkdir()
        link = self.output / bundle.name
        link.symlink_to(bundle, target_is_directory=True)
        other = self.output / "Other.resources"
        external = self.root / "unrelated/helpers/bundles" / other.name
        external.mkdir(parents=True)
        other.symlink_to(external, target_is_directory=True)
        (self.ready / "bundles" / other.name).mkdir()
        dangling = self.output / "Missing.bundle"
        missing = self.root / "gone/helpers/bundles" / dangling.name
        dangling.symlink_to(missing, target_is_directory=True)
        build.place_helpers(self.output, self.ready)
        self.assertEqual(dangling.readlink(), missing)
        self.assertFalse(link.readlink().is_absolute())
        self.assertEqual(link.resolve(), bundle)
        self.assertEqual(other.readlink(), external)

    def test_linux_rebuilds_an_old_or_incomplete_ready_cache(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Films/bin/Films_FilmService.bundle/words.txt", "one")
        self.helpers()
        bundles = self.ready / "bundles"
        for missing in (bundles, bundles / "Films_FilmService.bundle", bundles / "Films_FilmService.bundle/words.txt"):
            if missing.is_dir():
                shutil.rmtree(missing)
            elif missing.is_file():
                missing.unlink()
            with self.assertRaisesRegex(SystemExit, "Run build.py once without it"):
                self.check()
            self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
            self.check()
            self.assertEqual((self.output / "Films_FilmService.bundle/words.txt").read_text(), "one")

    def test_linux_drops_a_removed_bundle_without_losing_another_programs_resources(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Photos/Sources/PhotoCore/asset.txt", "photo")
        self.write("packages/Photos/bin/Photos_PhotoCore.bundle/word", "photo")
        self.write("packages/Films/bin/Films_FilmService.bundle/word", "film")
        self.helpers()
        (self.root / "packages/Films/Sources/FilmService/asset.txt").unlink()
        self.write("packages/Films/Sources/FilmService/code.swift", "two")
        self.helpers()
        self.assertTrue((self.root / "packages/Films/bin/Films_FilmService.bundle").is_dir())
        self.assertFalse((self.ready / "bundles/Films_FilmService.bundle").exists())
        self.assertFalse((self.output / "Films_FilmService.bundle").is_symlink())
        self.assertEqual((self.output / "Photos_PhotoCore.bundle/word").read_text(), "photo")
        self.assertEqual(self.helpers(), [])
        self.check()

    def test_linux_does_not_accept_an_interrupted_resource_copy(self):
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("packages/Films/bin/Films_FilmService.bundle/font", "one")
        self.helpers()
        self.write("packages/Films/Sources/FilmService/code.swift", "two")
        self.write("packages/Films/bin/Films_FilmService.bundle/font", "two")
        with patch.object(shutil, "copytree", side_effect=OSError("interrupted")), self.assertRaisesRegex(OSError, "interrupted"):
            self.helpers()
        with self.assertRaisesRegex(SystemExit, "Run build.py once without it"):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.assertEqual((self.output / "Films_FilmService.bundle/font").read_text(), "two")

    def test_linux_keeps_possible_plugin_bundles_but_not_unlinked_products(self):
        def describe(folder):
            answer = self.describe(folder)
            if folder.name == "Films":
                answer["targets"][0]["target_dependencies"].append("MakeAssets")
                answer["targets"].append({"name": "MakeAssets", "path": "Plugins/MakeAssets", "type": "plugin"})
            return answer

        self.write("packages/Films/Plugins/MakeAssets/plugin.swift", "tool")
        self.write("packages/Films/bin/Films_FilmService.bundle/generated", "one")
        self.write("packages/Films/bin/Other_Base.bundle/old", "old")
        with patch.object(LinkedSources, "ask", staticmethod(describe)):
            self.helpers()
            self.assertEqual((self.output / "Films_FilmService.bundle/generated").read_text(), "one")
            self.assertFalse((self.output / "Other_Base.bundle").exists())

    def shared_windows_build(self):
        def run(*command, **options):
            return self.run_command(*command, **(options | {"cwd": self.root / "shared"}))

        windows = {"SYSTEM": "Windows", "PROGRAM": "{}.exe".format, "run": run,
                   "short_folder": lambda _: contextlib.nullcontext([]), "copy_swift_runtime": lambda _: None}
        for name, value in windows.items():
            change = patch.object(build, name, value)
            change.start()
            self.addCleanup(change.stop)
        self.write("packages/Photos/Sources/PhotoCore/asset.txt", "one")
        self.write("shared/bin/Photos_PhotoCore.resources/asset.txt", "one")
        self.write("packages/Films/Sources/FilmService/asset.txt", "film")
        self.write("shared/bin/Films_FilmService.bundle/asset.txt", "film")
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])

    def test_interrupted_external_bridge_link_does_not_leave_a_reusable_product(self):
        self.shared_windows_build()
        self.write("packages/Films/Package.swift", 'let bridge = Context.environment["LOOM_RUST_LIBRARY"]')
        program = self.root / "shared/bin/FilmService.exe"
        run = build.run

        def interrupted(*command, **options):
            if "--product" in command:
                program.write_bytes(b"unfinished")
                raise OSError("interrupted")
            return run(*command, **options)

        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, LOOM_RUST_LIBRARY=folder):
            (Path(folder) / "loom_bridge.lib").write_bytes(b"one")
            with patch.object(build, "run", interrupted), self.assertRaisesRegex(OSError, "interrupted"):
                self.helpers()

        def retry(*command, **options):
            if "FilmService" in command:
                self.assertFalse(program.exists())
            return run(*command, **options)

        with patch.object(build, "run", retry):
            self.assertIn("FilmService", self.helpers())

    def test_external_bridge_replacement_relinks_only_the_consumer(self):
        self.shared_windows_build()
        self.write("packages/Films/Package.swift", 'let bridge = Context.environment["LOOM_RUST_LIBRARY"]')
        program = self.root / "shared/bin/FilmService.exe"
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, LOOM_RUST_LIBRARY=folder):
            archive = Path(folder) / "loom_bridge.lib"
            archive.write_bytes(b"one")
            self.assertEqual(self.helpers(), ["FilmService"])
            self.check()
            self.assertEqual(self.helpers(), [])
            previous = archive.stat()
            archive.write_bytes(b"two")
            os.utime(archive, ns=(previous.st_atime_ns, previous.st_mtime_ns))
            with self.assertRaisesRegex(SystemExit, "older: FilmService"):
                self.check()
            run = build.run

            def incremental(*command, **options):
                if "--product" in command:
                    self.assertFalse(program.exists())
                return run(*command, **options)

            with patch.object(build, "run", incremental):
                self.assertEqual(self.helpers(), ["FilmService"])
            self.assertEqual(self.helpers(), [])
        with patch.object(build, "run", incremental):
            self.assertEqual(self.helpers(), ["FilmService"])

    def test_windows_a_cached_helper_cannot_overwrite_a_rebuilt_helpers_resources(self):
        self.shared_windows_build()
        photo, film = Path("Photos_PhotoCore.resources/asset.txt"), Path("Films_FilmService.bundle/asset.txt")
        self.write("packages/Photos/Sources/PhotoCore/asset.txt", "two")
        self.write("shared/bin/Photos_PhotoCore.resources/asset.txt", "two")
        shutil.rmtree(self.root / "shared/bin" / film.parent)
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.assertEqual((self.output / photo).read_text(), "two")
        shutil.rmtree(self.root / "shared/bin")
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.check()
        build.place_helpers(self.output, self.ready)
        self.assertTrue((self.output / "PhotoService.exe").is_file())
        self.assertTrue((self.output / "FilmService.exe").is_file())
        for file, text in ((photo, "two"), (film, "film")):
            self.assertEqual((self.output / file).read_text(), text)
            self.assertFalse((self.output / file.parent).is_symlink())
            self.assertEqual(len(list(self.ready.rglob(file.parent.name))), 1)
        self.assertEqual(self.helpers(), [])

    def test_windows_reuses_swift_runtime_but_repairs_same_size_edits(self):
        import package

        self.write("runtime/swiftCore.dll", "core")
        self.write("runtime/Foundation.dll", "data")
        target = self.output / "Foundation.dll"
        with patch.object(build, "SYSTEM", "Windows"), patch.object(build, "swift_target", return_value=("x64", [self.root / "runtime"])), patch.object(package, "architecture_of", return_value="x64"):
            build.copy_swift_runtime(self.output)
            with patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
                build.copy_swift_runtime(self.output)
                copy.assert_not_called()
                before = target.stat()
                target.write_bytes(b"edit")
                os.utime(target, ns=(before.st_atime_ns, before.st_mtime_ns))
                build.copy_swift_runtime(self.output)
                copy.assert_called_once()
            self.assertEqual(target.read_bytes(), b"data")

    def test_windows_skips_identical_bundle_files_but_repairs_same_size_edits(self):
        self.shared_windows_build()
        asset = self.output / "Photos_PhotoCore.resources/asset.txt"
        before = asset.stat()
        asset.write_bytes(b"two")
        os.utime(asset, ns=(before.st_atime_ns, before.st_mtime_ns))
        with patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
            build.place_windows_bundles(self.output, self.ready)
            self.assertEqual(asset.read_bytes(), b"one")
            build.place_windows_bundles(self.output, self.ready)
            self.assertEqual([Path(call.args[1]) for call in copy.call_args_list], [asset])

    def test_windows_replaces_only_the_helpers_previous_files_in_a_reused_output(self):
        self.shared_windows_build()
        bundle = "Photos_PhotoCore.resources"
        extra = self.output / bundle / "app.txt"
        extra.write_text("app")
        for folder in (self.root / "shared/bin" / bundle, self.root / "packages/Photos/Sources/PhotoCore"):
            (folder / "asset.txt").rename(folder / "new.txt")
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.assertFalse((self.output / bundle / "asset.txt").exists())
        self.assertEqual((self.output / bundle / "new.txt").read_text(), "one")
        self.assertEqual(extra.read_text(), "app")
        self.assertEqual((self.output / "Films_FilmService.bundle/asset.txt").read_text(), "film")

    def test_windows_replaces_a_helper_file_with_a_directory(self):
        self.shared_windows_build()
        asset = Path("Photos_PhotoCore.resources/asset.txt")
        for file in (self.root / "packages/Photos/Sources/PhotoCore/asset.txt", self.root / "shared/bin" / asset):
            file.unlink()
            self.write(file / "data", "nested")
        self.assertEqual(self.helpers(), ["PhotoService"])
        self.assertEqual((self.output / asset / "data").read_text(), "nested")
        self.assertEqual(self.helpers(), [])

    def test_windows_replaces_a_helper_directory_only_when_its_files_are_still_ours(self):
        self.shared_windows_build()
        asset = Path("Films_FilmService.bundle/art")
        source, target = self.ready / "bundles" / asset, self.output / asset
        self.write(source / "images/cover", "one")
        build.place_helpers(self.output, self.ready)
        (source / "images/cover").unlink()
        (source / "images").rmdir()
        source.rmdir()
        source.write_text("two")
        self.write(target / "app.txt", "local")
        with self.assertRaises(OSError):
            build.place_helpers(self.output, self.ready)
        self.assertEqual((target / "app.txt").read_text(), "local")
        self.assertEqual((target / "images/cover").read_text(), "one")
        self.assertFalse((target / "art").exists())
        (target / "app.txt").unlink()
        build.place_helpers(self.output, self.ready)
        self.assertEqual(target.read_text(), "two")
        build.place_helpers(self.output, self.ready)
        self.assertEqual(target.read_text(), "two")

    def test_windows_keeps_edited_resources_when_a_directory_becomes_a_file(self):
        self.shared_windows_build()
        asset = Path("Photos_PhotoCore.resources/art")
        source, target = self.ready / "bundles" / asset, self.output / asset
        self.write(source / "cover", "one")
        build.place_helpers(self.output, self.ready)
        (source / "cover").unlink()
        source.rmdir()
        source.write_text("two")
        (target / "cover").write_text("edited")
        with self.assertRaises(OSError):
            build.place_helpers(self.output, self.ready)
        self.assertEqual((target / "cover").read_text(), "edited")

    def test_windows_tracks_helper_copies_per_output_and_keeps_replaced_files(self):
        self.shared_windows_build()
        other = self.root / "release"
        other.mkdir()
        build.place_helpers(other, self.ready)
        asset = Path("Photos_PhotoCore.resources/asset.txt")
        (other / asset).write_text("app replacement")
        (self.ready / "bundles" / asset).unlink()
        build.place_helpers(other, self.ready)
        build.place_helpers(self.output, self.ready)
        self.assertEqual((other / asset).read_text(), "app replacement")
        self.assertFalse((self.output / asset).exists())

    def test_windows_rejects_a_bundle_cache_from_before_target_filtering(self):
        self.shared_windows_build()
        bundles = self.ready / "bundles"
        self.write("bin/helpers/bundles/Old_Target.resources/asset.txt", "old")
        programs = sorted((package, name, stamp.saved(self.ready / name)) for package, names in build.HELPERS.items() for name in names)
        members = sorted(str(file.relative_to(bundles)) for folder in build.resource_bundles(bundles) for file in (folder, *folder.rglob("*")))
        stamp.finish(bundles, stamp.digest([], programs, members))
        with self.assertRaises(SystemExit):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.assertFalse((bundles / "Old_Target.resources").exists())
        self.check()

    def test_windows_retires_the_last_resource_on_a_partial_rebuild(self):
        self.shared_windows_build()
        film = "Films_FilmService.bundle"
        (self.root / "packages/Films/Sources/FilmService/asset.txt").unlink()
        shutil.rmtree(self.root / "shared/bin/Photos_PhotoCore.resources")
        self.assertEqual(self.helpers(), ["FilmService"])
        self.assertFalse((self.ready / "bundles" / film).exists())
        self.assertFalse((self.output / film).exists())
        shutil.rmtree(self.root / "shared/bin")
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.check()
        build.place_helpers(self.output, self.ready)
        self.assertFalse((self.output / film).exists())
        self.assertEqual((self.output / "Photos_PhotoCore.resources/asset.txt").read_text(), "one")

    def test_windows_drops_a_removed_resource_after_rebuilding_all_helpers(self):
        self.shared_windows_build()
        (self.root / "packages/Films/Sources/FilmService/asset.txt").unlink()
        shutil.rmtree(self.root / "shared/bin/Films_FilmService.bundle")
        self.write("packages/Loom/Sources/Bytes/code.swift", "two")
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.assertFalse((self.output / "Films_FilmService.bundle").exists())
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.check()
        build.place_helpers(self.output, self.ready)
        self.assertFalse((self.output / "Films_FilmService.bundle").exists())
        self.assertEqual((self.output / "Photos_PhotoCore.resources/asset.txt").read_text(), "one")

    def test_windows_rebuilds_an_old_incomplete_or_interrupted_bundle_cache(self):
        self.shared_windows_build()
        bundles = self.ready / "bundles"
        shutil.rmtree(bundles, ignore_errors=True)
        with self.assertRaises(SystemExit):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        (bundles / "Photos_PhotoCore.resources/asset.txt").unlink()
        with self.assertRaises(SystemExit):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.check()
        (self.ready / "PhotoService/PhotoService.exe").unlink()
        build_helper = build.build_helper

        def rebuild(*args):
            self.assertEqual(stamp.saved(bundles), [])
            return build_helper(*args)

        with patch.object(build, "build_helper", rebuild), patch.object(shutil, "copytree", side_effect=OSError("interrupted")), self.assertRaisesRegex(OSError, "interrupted"):
            self.helpers()
        self.assertEqual(stamp.saved(bundles), [])
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.write("bin/helpers/bundles/Obsolete.bundle/partial", "old")
        with self.assertRaises(SystemExit):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.assertFalse((self.output / "Obsolete.bundle").exists())
        self.assertEqual((self.output / "Photos_PhotoCore.resources/asset.txt").read_text(), "one")
        self.check()

    def test_windows_rejects_programs_updated_by_the_old_builder(self):
        self.shared_windows_build()
        self.write("packages/Photos/Sources/PhotoCore/asset.txt", "two")
        self.write("shared/bin/Photos_PhotoCore.resources/asset.txt", "two")
        build.tracked.cache_clear()
        stamp.finish(self.ready / "PhotoService", build.fingerprints()["Photos", "PhotoService"])
        self.write("bin/helpers/PhotoService/Photos_PhotoCore.resources/asset.txt", "two")
        with self.assertRaises(SystemExit):
            self.check()
        self.assertEqual(self.helpers(), ["PhotoService", "FilmService"])
        self.write("bin/helpers/FilmService/Photos_PhotoCore.resources/asset.txt", "stale")
        self.check()
        build.place_helpers(self.output, self.ready)
        self.assertEqual((self.output / "Photos_PhotoCore.resources/asset.txt").read_text(), "two")

    def test_the_resources_of_a_program_come_with_it(self):
        with patch.object(build, "SYSTEM", "Windows"), patch.object(build, "copy_swift_runtime", lambda output: None), patch.object(build, "short_folder", return_value=contextlib.nullcontext([])):
            self.write("packages/Films/Sources/FilmService/asset.txt", "one")
            self.write("packages/Films/bin/Films_FilmService.bundle/words.txt", "one")
            self.helpers()
            copied = self.output / "Films_FilmService.bundle/words.txt"
            copied.unlink()
            self.assertEqual(self.helpers(), [])
            self.assertEqual(copied.read_text(), "one")

    def test_helpers_describe_their_dependencies_together_and_share_one_answer(self):
        both = Barrier(2)
        asked = []

        def describe(folder):
            asked.append(folder.name)
            if folder.name in ("Screens", "Loom"):
                both.wait(timeout=5)
            return self.describe(folder)

        known = build.fingerprints(LinkedSources(describe))
        self.assertTrue(all(known.values()))
        self.assertCountEqual(asked, PACKAGES.keys())

    def test_a_failed_description_rebuilds_only_the_affected_helper(self):
        def describe(folder):
            if folder.name == "Screens":
                raise OSError("cannot describe Screens")
            return self.describe(folder)

        known = build.fingerprints(LinkedSources(describe))
        self.assertFalse(known["Photos", "PhotoService"])
        self.assertTrue(known["Films", "FilmService"])

    def test_a_dependency_that_is_no_folder_or_makes_nothing_is_an_error(self):
        sources = LinkedSources(self.describe)
        with self.assertRaises(LookupError):
            sources.of(self.root / "packages/Photos", "Missing")
        photos = sources.package(self.root / "packages/Photos")
        photos["targets"][1]["product_dependencies"] = ["Nobody"]
        with self.assertRaises(LookupError):
            sources.of(self.root / "packages/Photos", "PhotoService")
        photos["targets"][1]["product_dependencies"], photos["dependencies"][1]["type"] = ["Bytes"], "sourceControl"
        with self.assertRaises(LookupError):
            sources.of(self.root / "packages/Photos", "PhotoService")

    def test_cached_bundle_content_changes_invalidate_bundle_stamp(self):
        self.shared_windows_build()
        cached = self.ready / "bundles/Photos_PhotoCore.resources/asset.txt"
        cached.write_text("corrupted")
        with self.assertRaises(SystemExit):
            self.check()
        self.helpers()
        self.assertEqual((self.output / "Photos_PhotoCore.resources/asset.txt").read_text(), "one")


def write_strings(root, text):
    (root / "Telegram-Mac/en.lproj/Localizable.strings").write_text(f'"a" = "{text}";', encoding="utf-16")


class ResourceStagingTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="Telegram resources ")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "scratch/debug"
        self.output.mkdir(parents=True)

    def checkout(self, name, text):
        root = self.root / name
        for path in ("Telegram-Mac/en.lproj/Localizable.strings", "Resources/data/PhoneCountries.txt",
                     "Resources/data/builtin-wallpaper-svg/example.svg", "Resources/data/mime-types.txt",
                     "Resources/data/countries/flag.png", "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_64.png",
                     "Telegram-Mac/Assets.xcassets/PlaneLogoPlain.dataset/Contents.json",
                     "skins/OfficialSkins/default.skin", "submodules/libprisma/libprisma/grammars.dat"):
            file = root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text)
        write_strings(root, text)
        (root / "packages/TelegramHost").mkdir(parents=True)
        return root

    def start(self, root, *options, run=lambda *_, **__: None):
        arguments = ["build.py", "--engine", str(self.root / "engine"), "--unchecked", "--scratch", str(self.output.parent), *options]
        with patch.object(sys, "argv", arguments), patch.multiple(build, ROOT=root, PACKAGE=root / "packages/TelegramHost", **window_fixture(root),
                OFFICIAL_SKINS=root / "skins/OfficialSkins", GRAMMARS=root / "submodules/libprisma/libprisma/grammars.dat",
                LIBRARY=root / "packages/Loom/target/release", SYSTEM_HEADERS=self.root / "headers", SYSTEM="Linux", PROGRAM=str, run=cargo_outputs(self.output.parent, run), products=lambda *_, **__: self.output,
                call_engine=lambda *_, **__: root / "calls/lib", rust_library=lambda *_, **__: True,
                app_information=lambda *_, **__: {"SOURCE": "DEBUG"}, HELPERS={}, build_helpers=lambda *_, **__: True), contextlib.redirect_stdout(io.StringIO()) as printed:
            build.main()
        return printed.getvalue().splitlines()[-1]

    def test_reused_plane_dataset_matches_the_current_checkout(self):
        plane = Path("Assets.xcassets/PlaneLogoPlain.dataset")
        root = self.checkout("checkout", "original")
        source, target = root / "Telegram-Mac" / plane, self.output / plane
        with patch.object(build, "ROOT", root):
            with self.assertRaises(shutil.SameFileError):
                build.copy_plane(root / "Telegram-Mac")
            (source / "plane.tgs").write_bytes(b"first")
            build.copy_plane(self.output)
            other = target.parent / "other"
            other.write_text("keep")
            (source / "plane.tgs").rename(source / "new.tgs")
            (source / "Contents.json").write_text("updated")
            build.copy_plane(self.output)
            self.assertEqual({p.name for p in target.iterdir()}, {"Contents.json", "new.tgs"})
            self.assertEqual((target / "Contents.json").read_text(), "updated")
            for name in ("new.tgs", "Contents.json"):
                (source / name).unlink()
                build.copy_plane(self.output)
                self.assertFalse((target / name).exists())
            self.assertEqual(other.read_text(), "keep")

    def test_missing_plane_source_leaves_the_previous_dataset_intact(self):
        plane = Path("Assets.xcassets/PlaneLogoPlain.dataset")
        root = self.checkout("checkout", "original")
        source, target = root / "Telegram-Mac" / plane, self.output / plane
        with patch.object(build, "ROOT", root):
            build.copy_plane(self.output)
            source.rename(source.with_name("moved.dataset"))
            with self.assertRaises(FileNotFoundError):
                build.copy_plane(self.output)
            self.assertEqual((target / "Contents.json").read_text(), "original")
            source.touch()
            with self.assertRaises(NotADirectoryError):
                build.copy_plane(self.output)
            self.assertEqual((target / "Contents.json").read_text(), "original")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_plane_staging_refuses_linked_output_directories(self):
        root = self.checkout("checkout", "source")
        catalog = Path("Assets.xcassets")
        for path in (catalog, catalog / "PlaneLogoPlain.dataset"):
            with self.subTest(path=path), patch.object(build, "ROOT", root):
                output, outside = self.output / path.name, self.root / path.name
                outside.mkdir()
                (output / path).parent.mkdir(parents=True)
                (output / path).symlink_to(outside, target_is_directory=True)
                with self.assertRaises(OSError):
                    build.copy_plane(output)
                self.assertEqual(list(outside.iterdir()), [])

    def check_resources(self, root, text):
        link, texts = self.output / "PhoneCountries.txt", self.output / "en.lproj"
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.resolve(), root / "Resources/data/PhoneCountries.txt")
        self.assertEqual(link.read_text(), text)
        self.assertFalse(texts.is_symlink())
        self.assertEqual(plistlib.loads((texts / "Localizable.strings").read_bytes()), {"a": text})

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_reused_scratch_links_the_resources_of_the_current_checkout(self):
        old = self.checkout("first checkout", "original")
        self.start(old)
        self.check_resources(old, "original")
        current = self.checkout("second checkout", "updated")
        self.start(current)
        self.check_resources(current, "updated")
        self.assertEqual((old / "Telegram-Mac/en.lproj/Localizable.strings").read_text(encoding="utf-16"), '"a" = "original";')
        self.assertEqual((old / "Resources/data/PhoneCountries.txt").read_text(), "original")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_packing_a_reused_scratch_omits_retired_resources_from_the_previous_checkout(self):
        import package
        old = self.checkout("first checkout", "original")
        retired = old / "Resources/audio/sent.mp3"
        retired.parent.mkdir()
        retired.write_bytes(b"old sound")
        current = self.checkout("second checkout", "updated")
        sound = current / "Resources/audio/opening.m4a"
        sound.parent.mkdir()
        sound.write_bytes(b"new sound")
        foreign = self.root / "other/Resources/audio/custom.mp3"
        foreign.parent.mkdir(parents=True)
        foreign.write_bytes(b"custom")
        (self.output / foreign.name).symlink_to(foreign)
        for moved in (False, True):
            with self.subTest(moved=moved):
                self.start(old)
                self.assertTrue((self.output / retired.name).is_symlink())
                if moved:
                    old.rename(self.root / "moved")
                self.start(current)
                packed = self.root / f"packed-{moved}"
                packed.mkdir()
                package.copy_links(self.output, self.output.parent, packed)
                self.assertFalse((packed / retired.name).exists())
                self.assertEqual((packed / sound.name).read_bytes(), b"new sound")
                self.assertEqual((packed / foreign.name).read_bytes(), b"custom")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_moved_checkout_replaces_dangling_resource_links(self):
        old = self.checkout("old checkout", "original")
        self.start(old)
        current = old.rename(self.root / "moved checkout")
        link, texts = self.output / "PhoneCountries.txt", self.output / "en.lproj"
        self.assertTrue(link.is_symlink())
        self.assertFalse(link.exists())
        write_strings(current, "updated")
        (current / "Resources/data/PhoneCountries.txt").write_text("updated")
        shutil.rmtree(texts)
        texts.symlink_to(old / "Telegram-Mac/en.lproj", target_is_directory=True)
        self.start(current)
        self.check_resources(current, "updated")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_matching_links_and_existing_regular_resources_stay(self):
        current = self.checkout("checkout", "source")
        for system in ("Linux", "Darwin"):
            with self.subTest(system=system), patch.object(build, "SYSTEM", system):
                output = self.output / system
                output.mkdir()
                for name in ("PhoneCountries.txt", "en.lproj"):
                    source = current / ("Telegram-Mac" if name == "en.lproj" else "Resources/data") / name
                    target = output / name
                    relative = Path(os.path.relpath(source, output))
                    target.symlink_to(relative, target_is_directory=source.is_dir())
                    before = target.lstat()
                    build.place(source, output)
                    self.assertEqual(target.readlink(), relative)
                    self.assertEqual(target.lstat().st_ino, before.st_ino)
                    target.unlink()
                    if source.is_dir():
                        target.mkdir()
                        kept = target / "custom"
                    else:
                        kept = target
                    kept.write_text("keep")
                    build.place(source, output)
                    self.assertFalse(target.is_symlink())
                    self.assertEqual(kept.read_text(), "keep")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_a_resource_link_loop_is_replaced_without_touching_the_other_link(self):
        current = self.checkout("checkout", "source")
        source = current / "Resources/data/PhoneCountries.txt"
        target, other = self.output / source.name, self.root / "other link"
        with patch.object(build, "SYSTEM", "Linux"):
            target.symlink_to(target.name)
            build.place(source, self.output)
            self.assertEqual(target.readlink(), source)
            target.unlink()
            other.symlink_to(target)
            target.symlink_to(other)
            build.place(source, self.output)
            self.assertEqual(target.readlink(), source)
            self.assertEqual(other.readlink(), target)
            self.assertEqual(source.read_text(), "source")

    def test_windows_reuses_host_dlls_but_repairs_same_size_edits(self):
        window, engine = self.root / "loom_gpui.dll", self.root / "engine.DLL"
        window.write_bytes(b"window")
        engine.write_bytes(b"data")
        target = self.output / engine.name
        with patch.multiple(build, SYSTEM="Windows", files=lambda *_: [window, engine], resources=lambda: []):
            build.place_resources(None, None, self.output)
            with patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
                build.place_resources(None, None, self.output)
                copy.assert_not_called()
                self.assertEqual(build.package_files(self.output), [self.output / window.name, target])
                before = engine.stat()
                engine.write_bytes(b"edit")
                os.utime(engine, ns=(before.st_atime_ns, before.st_mtime_ns))
                build.place_resources(None, None, self.output)
                copy.assert_called_once_with(engine, target)
            self.assertEqual(target.read_bytes(), b"edit")

    def test_windows_only_recopies_changed_resource_files(self):
        source = self.checkout("checkout", "original") / "Resources/data"
        flat = source / "PhoneCountries.txt"
        folder = source / "countries"
        nested = folder / "flag.png"
        extra = self.output / folder.name / "custom.png"
        with patch.multiple(build, SYSTEM="Windows", files=lambda *_: [flat, folder]):
            build.place_resources(None, None, self.output)
            extra.write_bytes(b"keep")
            with patch.object(shutil, "copy2", wraps=shutil.copy2) as copy:
                build.place_resources(None, None, self.output)
                copy.assert_not_called()
                for file in (flat, nested):
                    target = self.output / file.relative_to(source)
                    before = file.stat()
                    file.write_bytes(b"modified")
                    os.utime(file, ns=(before.st_atime_ns, before.st_mtime_ns))
                    build.place_resources(None, None, self.output)
                    copy.assert_called_once_with(file, target)
                    self.assertEqual(target.read_bytes(), b"modified")
                    copy.reset_mock()
                (self.output / folder.name / nested.name).unlink()
                build.place_resources(None, None, self.output)
                copy.assert_called_once_with(nested, self.output / folder.name / nested.name)
            self.assertEqual(extra.read_bytes(), b"keep")

    def test_windows_resource_copies_keep_their_existing_behavior(self):
        current = self.checkout("checkout", "source")
        with patch.object(build, "SYSTEM", "Windows"):
            (self.output / "PhoneCountries.txt").write_text("old")
            (self.output / "en.lproj").mkdir()
            extra = self.output / "en.lproj/custom"
            extra.write_text("keep")
            build.place(current / "Resources/data/PhoneCountries.txt", self.output)
            build.place(current / "Telegram-Mac/en.lproj", self.output)
            self.assertEqual((self.output / "PhoneCountries.txt").read_text(), "source")
            self.assertEqual((self.output / "en.lproj/Localizable.strings").read_text(encoding="utf-16"), '"a" = "source";')
            self.assertEqual(extra.read_text(), "keep")

    def test_windows_official_skin_retirement_matches_fresh_staging(self):
        source = self.root / "OfficialSkins"
        source.mkdir()
        target = self.output / source.name
        fresh = self.root / "fresh"
        fresh.mkdir()
        for name in ("base.tgskin", "base.tgskin.sig", "old.tgskin", "old.tgskin.sig", "old.compiled", "base.compiled"):
            (source / name).write_text(name)
        with patch.multiple(build, SYSTEM="Windows", OFFICIAL_SKINS=source):
            build.place(source, self.output)
            (source / "old.tgskin").rename(source / "new.tgskin")
            for name in ("base.tgskin.sig", "old.tgskin.sig", "old.compiled", "base.compiled"):
                (source / name).unlink()
            with patch.object(shutil, "copytree", side_effect=OSError("copy failed")), self.assertRaises(OSError):
                build.place(source, self.output)
            self.assertTrue((target / "old.tgskin").exists())
            build.place(source, fresh)
            for _ in range(2):
                build.place(source, self.output)
                self.assertEqual({p.name: p.read_bytes() for p in target.iterdir()},
                                 {p.name: p.read_bytes() for p in (fresh / source.name).iterdir()})

    def test_windows_official_skin_retirement_requires_an_unchanged_copy(self):
        source = self.root / "OfficialSkins"
        source.mkdir()
        target = self.output / source.name
        with patch.multiple(build, SYSTEM="Windows", OFFICIAL_SKINS=source):
            for name in ("edited.tgskin", "linked.compiled", "missing.tgskin", "invalid.tgskin"):
                (source / name).write_bytes(b"skin")
            build.place(source, self.output)
            edited = target / "edited.tgskin"
            saved = edited.stat().st_mtime_ns
            edited.write_bytes(b"edit")
            os.utime(edited, ns=(saved, saved))
            outside = self.root / "outside"
            outside.hardlink_to(target / "linked.compiled")
            (target / "local.tgskin").write_bytes(b"mine")
            (source / "edited.tgskin").unlink()
            (source / "linked.compiled").unlink()
            build.place(source, self.output)
            self.assertEqual(edited.read_bytes(), b"edit")
            self.assertTrue(outside.samefile(target / "linked.compiled"))
            self.assertEqual((target / "local.tgskin").read_bytes(), b"mine")
            record = self.output / "host-skins.json"
            record.unlink()
            (source / "missing.tgskin").unlink()
            build.place(source, self.output)
            record.write_bytes(b"{")
            (source / "invalid.tgskin").unlink()
            build.place(source, self.output)
            for name in ("missing.tgskin", "invalid.tgskin"):
                self.assertEqual((target / name).read_bytes(), b"skin")

    def test_windows_official_skins_discard_only_missing_sidecars_of_copied_archives(self):
        source = self.root / "OfficialSkins"
        source.mkdir()
        for name in ("changed", "signed", "retired"):
            (source / (name + ".tgskin")).write_text("old")
            (source / (name + ".tgskin.sig")).write_text("old signature")
        target = self.output / source.name
        with patch.multiple(build, SYSTEM="Windows", OFFICIAL_SKINS=source):
            build.place(source, self.output)
            (source / "changed.tgskin").write_text("new")
            (source / "changed.tgskin.sig").unlink()
            (source / "signed.tgskin").write_text("new signed")
            (source / "signed.tgskin.sig").write_text("new signature")
            (source / "retired.tgskin").unlink()
            (source / "retired.tgskin.sig").unlink()
            (self.output / "host-skins.json").unlink()
            (source / "directory.tgskin").write_text("new")
            (target / "directory.tgskin.sig").mkdir()
            (target / "directory.tgskin.sig" / "keep").write_text("untouched")
            (target / "custom.txt").write_text("keep")
            build.place(source, self.output)
            self.assertEqual((target / "changed.tgskin").read_text(), "new")
            self.assertFalse((target / "changed.tgskin.sig").exists())
            self.assertEqual((target / "signed.tgskin.sig").read_text(), "new signature")
            self.assertEqual((target / "retired.tgskin").read_text(), "old")
            self.assertEqual((target / "retired.tgskin.sig").read_text(), "old signature")
            self.assertEqual((target / "directory.tgskin.sig/keep").read_text(), "untouched")
            self.assertEqual((target / "custom.txt").read_text(), "keep")

    @unittest.skipIf(sys.platform == "win32", "creating symlinks may require privileges on Windows")
    def test_windows_official_skin_sidecar_link_is_not_removed(self):
        source = self.root / "OfficialSkins"
        source.mkdir()
        (source / "linked.tgskin").write_text("new")
        archive = self.root / "outside.tgskin"
        archive.write_text("external archive")
        (source / "source-link.tgskin").symlink_to(archive)
        target = self.output / source.name
        target.mkdir()
        outside = self.root / "outside.sig"
        outside.write_text("untouched")
        sidecar = target / "linked.tgskin.sig"
        sidecar.symlink_to(outside)
        (target / "source-link.tgskin.sig").write_text("keep")
        with patch.multiple(build, SYSTEM="Windows", OFFICIAL_SKINS=source):
            build.place(source, self.output)
        self.assertTrue(sidecar.is_symlink())
        self.assertEqual(outside.read_text(), "untouched")
        self.assertEqual((target / "source-link.tgskin.sig").read_text(), "keep")


WINDOWS_FFMPEG_FILES = (
    *(f"include/lib{name}/{name}.h" for name in ("avformat", "avcodec", "swresample", "avutil")),
    *(f"lib/{name}.lib" for name in ("avformat", "avcodec", "swresample", "avutil", "vpx", "dav1d", "opus", "openh264")),
)


class SkinTests(unittest.TestCase):
    def commands(self, system, **options):
        settings = SimpleNamespace(**{"configuration": "release", "only_app": False, "test": False, "jobs": 4} | options)
        with tempfile.TemporaryDirectory() as folder:
            skins, self.output = Path(folder, "OfficialSkins"), Path(folder, "output")
            for file in (skins / "blue.compiled", self.output / "OfficialPages/old.loomc"):
                file.parent.mkdir(parents=True)
                file.touch()
            with patch.multiple(build, SYSTEM=system, OFFICIAL_SKINS=skins, run=Mock(return_value="products\n"), short_folder=Mock(return_value=contextlib.nullcontext([]))):
                build.pack_skins(settings, Path("scratch"), self.output)
                self.assertFalse((self.output / "OfficialPages").exists())
                return [call.args for call in build.run.call_args_list]

    def test_a_release_for_linux_and_windows_packs_the_skin_ready_to_show(self):
        for system in ("Linux", "Windows"):
            with self.subTest(system=system):
                *built, packed, pages = self.commands(system)
                self.assertEqual(built[0][:4], ("swift", "build", "--product", "loomc-telegram"))
                self.assertEqual(packed[-4:], ("--compiled", Path("scratch/skins"), "--tool", Path("products") / build.PROGRAM("loomc-telegram")))
                self.assertEqual(pages[:2], (packed[-1], "skin-pages"))
                self.assertEqual([Path(path).name for path in pages[2:]], ["blue.compiled", "output", "OfficialPages"])
                self.assertEqual(pages[4].parent, self.output)

    def test_other_builds_pack_the_skin_without_building_its_compiler(self):
        for system, options in (("Windows", {"configuration": "debug"}), ("Linux", {"only_app": True}), ("Windows", {"test": True}), ("Darwin", {})):
            with self.subTest(system=system, options=options):
                [packed] = self.commands(system, **options)
                self.assertEqual(packed[-1], "--official")


@unittest.skipIf(build.SYSTEM == "Windows", "the app of a Mac has links")
class MacTests(unittest.TestCase):
    def test_the_tests_run_beside_the_program_in_its_app(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(mac.subprocess, "check_output", return_value="/xcode/xctest\n"):
            output = Path(folder)
            programs = output / "Telegram gpui.app/Contents/MacOS"
            programs.mkdir(parents=True)
            bundles = [output / "DeviceNameTests.xctest", output / "TelegramTests.xctest"]
            for bundle in bundles:
                bundle.mkdir()
            commands = mac.tests(output / "Telegram gpui.app", output)
            self.assertEqual(commands, [(programs / "xctest", bundle) for bundle in bundles])
            self.assertEqual((programs / "xctest").readlink(), Path("/xcode/xctest"))


class CallPreflightTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "app"
        self.output.mkdir(parents=True)
        (self.root / "grammars.dat").write_text("words")
        self.jobs, self.checked, self.began = 4, [], []
        changed = {**window_fixture(self.root), "CALL_ENGINE": self.root / "core-xprojects/calls/build", "FFMPEG": self.root / "core-xprojects/ffmpeg/build",
                   "GRAMMARS": self.root / "grammars.dat", "PACKAGE": self.root / "packages/TelegramHost", "PROGRAM": str,
                   "run": cargo_outputs(self.output), "products": lambda *_, **__: self.output,
                   "app_information": lambda *_, **__: {"SOURCE": "DEBUG"}, "build_helpers": lambda *_, **__: None}
        for name, value in changed.items():
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for owner, name, value in ((build.requirements, "check", self.check), (build.requirements, "swift_linker_problem", lambda: None),
                                   (build, "call_engine", self.call_engine)):
            patcher = patch.object(owner, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def check(self, root, system, engine, unbuilt_calls, unbuilt_ffmpeg, *, needs_patch=False):
        self.checked.append((unbuilt_calls, unbuilt_ffmpeg))
        if unbuilt_calls or unbuilt_ffmpeg:
            sys.exit("the preflight stops the build")

    def call_engine(self, jobs=None):
        self.began.append(jobs)
        raise SystemExit("the call engine build began")

    def library(self, arch, name):
        file = self.root / f"core-xprojects/calls/build/{arch}/lib/{name}"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"engine")

    def calls_manifest(self, arch, *names):
        manifest = build.CALL_ENGINE / arch / "SHA256SUMS"
        manifest.write_text("".join(f"0  {name}\n" for name in names), encoding="utf-8")

    def headers(self):
        folder = self.root / f"core-xprojects/ffmpeg/build/{build.architecture()}"
        headers = ("libavformat/avformat.h", "libavcodec/avcodec.h")
        for header in headers:
            file = folder / "include" / header
            file.parent.mkdir(parents=True, exist_ok=True)
            file.touch()
        (folder / "HEADERS").write_text("\n".join(headers) + "\n", encoding="utf-8")
        library = folder / "lib/libavcodec.a"
        library.parent.mkdir()
        library.write_bytes(b"fixture archive")
        (folder / "SHA256SUMS").write_text("0  libavcodec.a\n", encoding="utf-8")
        return folder

    def avutil(self, arch=None):
        folder = self.root / f"core-xprojects/ffmpeg/build/{arch or build.architecture()}"
        for name in WINDOWS_FFMPEG_FILES:
            file = folder / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(b"fixture")

    def other(self):
        return "arm64" if build.architecture() == "x64" else "x64"

    def start(self, system, arch=None):
        arguments = ["build.py", "--engine", str(self.root / "engine"), "--jobs", str(self.jobs)]
        with patch.object(sys, "argv", arguments), patch.object(build, "SYSTEM", system), \
             patch.object(build, "architecture", (lambda: arch) if arch else build.architecture), \
             contextlib.redirect_stdout(io.StringIO()), self.assertRaises(SystemExit) as stopped:
            build.main()
        return str(stopped.exception)

    def test_a_library_of_another_architecture_keeps_the_calls_unbuilt(self):
        self.library(self.other(), "call_engine.dll")
        self.avutil()
        self.assertEqual(self.start("Windows"), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_the_selected_architecture_decides_which_library_counts(self):
        self.library(build.architecture(), "call_engine.dll")
        self.avutil(self.other())
        self.assertEqual(self.start("Windows", arch=self.other()), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_without_any_library_the_preflight_reports_it_before_any_build(self):
        self.avutil()
        self.assertEqual(self.start("Windows"), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_a_matching_library_passes_the_preflight_and_the_build_begins(self):
        self.library(build.architecture(), "call_engine.dll")
        self.calls_manifest(build.architecture(), "call_engine.dll")
        self.avutil()
        self.assertEqual(self.start("Windows"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_libraries_of_both_architectures_pass_when_the_selected_one_is_there(self):
        for arch in (build.architecture(), self.other()):
            self.library(arch, "call_engine.dll")
            self.calls_manifest(arch, "call_engine.dll")
        self.avutil()
        self.assertEqual(self.start("Windows"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_a_linux_library_of_another_architecture_keeps_the_calls_unbuilt(self):
        self.library(self.other(), "libcall_engine.so")
        self.headers()
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_linux_calls_preflight_requires_a_complete_cache_for_the_selected_architecture(self):
        main, neighbor = "libcall_engine.so", "libcall_media.so"
        selected, other = self.other(), build.architecture()
        for arch in (selected, other):
            for name in (main, neighbor):
                self.library(arch, name)
            self.calls_manifest(arch, main, neighbor)
        with patch.object(build, "architecture", lambda: selected):
            self.headers()
        libraries = build.CALL_ENGINE / selected / "lib"

        def stop(*args, **kwargs):
            self.check(*args, **kwargs)
            sys.exit("preflight passed")

        with patch.object(build.requirements, "check", stop):
            for state, empty, missing in (
                ("intact", None, None),
                ("empty main", main, None),
                ("missing main", None, main),
                ("empty neighbor", neighbor, None),
            ):
                with self.subTest(state=state):
                    for name in (main, neighbor):
                        path = libraries / name
                        if name == missing:
                            path.unlink(missing_ok=True)
                        else:
                            path.write_bytes(b"" if name == empty else b"engine")
                    self.checked.clear()
                    incomplete = bool(empty or missing)
                    self.assertEqual(self.start("Linux", arch=selected),
                                     "the preflight stops the build" if incomplete else "preflight passed")
                    self.assertEqual(self.checked, [([build.CALL_ENGINE] if incomplete else [], [])])
                    self.assertEqual(self.began, [])

    def test_on_linux_the_dot_so_of_the_selected_architecture_is_what_counts(self):
        self.library(build.architecture(), "libcall_engine.so")
        self.calls_manifest(build.architecture(), "libcall_engine.so")
        self.headers()
        self.assertEqual(self.start("Linux"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])
        (self.root / f"core-xprojects/calls/build/{build.architecture()}/lib/libcall_engine.so").unlink()
        self.library(build.architecture(), "call_engine.dll")
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([], []), ([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_on_linux_avutil_alone_does_not_count(self):
        self.library(build.architecture(), "libcall_engine.so")
        self.calls_manifest(build.architecture(), "libcall_engine.so")
        file = self.root / f"core-xprojects/ffmpeg/build/{build.architecture()}/include/libavutil/avutil.h"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"avutil")
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([], [build.FFMPEG])])

    def test_on_linux_a_missing_recorded_header_keeps_ffmpeg_unbuilt(self):
        self.library(build.architecture(), "libcall_engine.so")
        self.calls_manifest(build.architecture(), "libcall_engine.so")
        folder = self.headers()
        (folder / "include/libavcodec/avcodec.h").unlink()
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([], [build.FFMPEG])])
        self.assertEqual(self.began, [])

    def test_mac_records_the_environment_passed_to_the_build(self):
        def key(**environment):
            arguments = ["build.py", "--engine", str(self.root / "engine")]
            with patch.dict(os.environ, environment, clear=True), patch.object(sys, "argv", arguments), \
                 patch.multiple(build, SYSTEM="Darwin", ROOT=self.root, SYSTEM_HEADERS=self.root / "headers"), \
                 patch.object(build.unchanged, "program", return_value="Telegram") as lookup, contextlib.redirect_stdout(io.StringIO()):
                build.main()
                return lookup.call_args.args[1]

        before = key()
        self.assertIsNotNone(before)
        self.assertEqual(key(MACOSX_DEPLOYMENT_TARGET="12.0", LOOM_PORTABLE="0", CARGO_PROFILE_RELEASE_STRIP="symbols"), before)
        self.assertNotEqual(key(RUSTFLAGS="-Cdebuginfo=1"), before)

    def test_mac_passes_the_preflight_without_any_call_engine(self):
        arguments = ["build.py", "--engine", str(self.root / "engine")]
        with patch.dict(os.environ), patch.object(sys, "argv", arguments), patch.object(build, "SYSTEM", "Darwin"), \
             patch.object(build, "files", lambda *_: []), patch.object(build, "copy_data", lambda *_, **__: None), \
             patch.object(build, "copy_plane", lambda output: None), patch.object(build.mac, "bundle", lambda *_, **__: self.output), \
             contextlib.redirect_stdout(io.StringIO()):
            build.main()
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [])


class FfmpegPreflightTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "app"
        self.output.mkdir(parents=True)
        (self.root / "grammars.dat").write_text("words")
        self.jobs, self.began, self.films, self.commands = 4, [], [], []
        self.machine, self.present = "AMD64", {"git", "swift", "cargo"}
        self.engine = self.root / "engine"
        for path in ("engine/Package.swift", "engine/native/Cargo.toml", "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml", "packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox/Package.swift", "submodules/tlottie/Cargo.toml", "submodules/tinyasr/Cargo.toml", "submodules/libprisma/libprisma/grammars.dat"):
            self.write(path)
        changed = {"ROOT": self.root, **window_fixture(self.root), "CALL_ENGINE": self.root / "core-xprojects/calls/build", "FFMPEG": self.root / "core-xprojects/ffmpeg/build",
                   "GRAMMARS": self.root / "grammars.dat", "PACKAGE": self.root / "packages/TelegramHost", "PROGRAM": str,
                   "run": cargo_outputs(self.output, self.run_command), "products": lambda *_, **__: self.output, "app_information": lambda *_, **__: {"SOURCE": "DEBUG"},
                   "build_helpers": lambda *_, **__: None, "check_helpers": self.check_helpers, "build_ffmpeg": self.build_ffmpeg}
        for name, value in changed.items():
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for owner, name, value in ((build, "call_engine", self.call_engine), (requirements, "windows_sdk_problems", lambda: [])):
            patcher = patch.object(owner, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def call_engine(self, jobs=None):
        self.began.append(jobs)
        raise SystemExit("the call engine build began")

    def write(self, path):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"fixture")

    def run_command(self, *command, cwd=None, output=None, **environment):
        self.commands.append(command[0])

    def check_helpers(self, ready):
        raise SystemExit("only-app went past the preflight")

    def build_ffmpeg(self, jobs):
        self.films.append(jobs)

    def which(self, tool, path=None):
        return str(self.root / "tools" / f"{tool}.exe") if tool in self.present else None

    def answer(self, *command):
        return {"swift": "Swift version 6.2", "cargo": "cargo 1.96.1"}.get(command[0], "1.0")

    def arch(self):
        return "x64" if self.machine == "AMD64" else "arm64"

    def other(self):
        return "arm64" if self.machine == "AMD64" else "x64"

    def library(self, arch=None):
        folder = f"core-xprojects/calls/build/{arch or self.arch()}"
        self.write(f"{folder}/lib/call_engine.dll")
        (self.root / folder / "SHA256SUMS").write_text("0  call_engine.dll\n")

    def ffmpeg_header(self, arch=None):
        folder = f"core-xprojects/ffmpeg/build/{arch or self.arch()}"
        for name in WINDOWS_FFMPEG_FILES:
            self.write(f"{folder}/{name}")

    def telegram_ios(self):
        (self.root / "submodules/telegram-ios/submodules").mkdir(parents=True, exist_ok=True)

    def call_checkouts(self):
        self.telegram_ios()
        for path in ("submodules/tg_owt/CMakeLists.txt", "submodules/tg_owt/src/api/audio_codecs/audio_decoder_factory.h", "submodules/tgcalls/tgcalls", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt"):
            self.write(path)

    def preflight_probe(self, command, *, capture_output, **options):
        if command[:2] == [self.which("swift"), "build"]:
            self.assertEqual(command[-2:], ["-Xswiftc", "-use-ld=lld"])
            self.assertEqual(options, {"stdin": subprocess.DEVNULL, "text": True, "timeout": 120})
        else:
            self.assertEqual(command[:2], ["pkg-config", "--exists"])
        return subprocess.CompletedProcess(command, 0, "", "")

    def start(self, *arguments, system="Windows"):
        probes = patch.object(subprocess, "run", self.preflight_probe) if system == "Linux" else contextlib.nullcontext()
        with probes, patch.object(sys, "argv", ["build.py", "--engine", str(self.engine), "--jobs", str(self.jobs), *arguments]), \
             patch.object(build, "SYSTEM", system), patch.object(platform, "machine", lambda: self.machine), \
             patch.object(shutil, "which", self.which), patch.object(requirements, "answer", self.answer), \
             contextlib.redirect_stdout(io.StringIO()), self.assertRaises(SystemExit) as stopped:
            build.main()
        return str(stopped.exception)

    def test_missing_ffmpeg_and_its_tools_stop_the_build_before_it_starts(self):
        self.library()
        self.telegram_ios()
        message = self.start()
        self.assertEqual(message, "Telegram can't be built here yet:\n"
                                  "- put make, meson, ninja, nasm on PATH, see core-xprojects/ffmpeg/README.md\n"
                                  "--unchecked builds without this check")
        self.assertEqual(self.commands, [])
        self.assertEqual(self.began, [])
        self.assertEqual(self.films, [])

    def test_a_ready_ffmpeg_cache_needs_no_build_tools(self):
        self.library()
        self.ffmpeg_header()
        self.assertEqual(self.start(), "the call engine build began")
        self.assertEqual(self.began, [self.jobs])
        self.assertEqual(self.films, [])

    def test_incomplete_windows_call_cache_needs_tools_before_building(self):
        self.call_checkouts()
        for machine, tools in (("AMD64", "cmake, make, meson, ninja, nasm"), ("ARM64", "cmake, make, meson, ninja")):
            self.machine = machine
            self.ffmpeg_header()
            self.library(self.other())
            folder = build.CALL_ENGINE / self.arch()
            for damage in ("intact", "missing", "empty", "directory", "missing manifest"):
                with self.subTest(machine=machine, damage=damage):
                    self.library()
                    manifest = folder / "SHA256SUMS"
                    neighbor = folder / "lib/call_media.dll"
                    manifest.write_text("0  call_engine.dll\n0  call_media.dll\n")
                    if damage == "empty":
                        neighbor.touch()
                    elif damage == "directory":
                        neighbor.mkdir()
                    elif damage != "missing":
                        neighbor.write_bytes(b"fixture")
                    if damage == "missing manifest":
                        manifest.unlink()
                    self.commands.clear()
                    self.began.clear()
                    try:
                        if damage == "intact":
                            self.assertEqual(self.start(), "the call engine build began")
                            self.assertEqual(self.began, [self.jobs])
                        else:
                            self.assertIn(f"put {tools} on PATH, see core-xprojects/calls/README.md", self.start())
                            self.assertEqual(self.commands, [])
                            self.assertEqual(self.began, [])
                    finally:
                        if neighbor.is_dir():
                            neighbor.rmdir()
                        else:
                            neighbor.unlink(missing_ok=True)

    def test_incomplete_windows_ffmpeg_cache_needs_tools_before_building(self):
        self.telegram_ios()
        for machine, tools in (("AMD64", "make, meson, ninja, nasm"), ("ARM64", "make, meson, ninja")):
            self.machine = machine
            self.library()
            for name in WINDOWS_FFMPEG_FILES:
                for damage in ("missing", "empty", "directory"):
                    with self.subTest(machine=machine, name=name, damage=damage):
                        self.ffmpeg_header()
                        damaged = self.root / f"core-xprojects/ffmpeg/build/{self.arch()}" / name
                        damaged.unlink()
                        if damage == "empty":
                            damaged.touch()
                        elif damage == "directory":
                            damaged.mkdir()
                        self.began.clear()
                        self.commands.clear()
                        try:
                            self.assertIn(f"put {tools} on PATH", self.start())
                            self.assertEqual(self.began, [])
                            self.assertEqual(self.commands, [])
                        finally:
                            if damaged.is_dir():
                                damaged.rmdir()

    def test_engine_from_another_checkout_stops_before_building(self):
        self.library()
        self.ffmpeg_header()
        services = self.root / "packages/PlatformServices"
        other = self.root / "other checkout/packages/PlatformServices"
        services.mkdir(parents=True)
        other.mkdir(parents=True)
        manifest = self.engine / "Package.swift"
        manifest.write_text(f'let servicesPackage = "{other.as_posix()}"\n', encoding="utf-8")
        for arguments in ((), ("--only-app",)):
            with self.subTest(arguments=arguments):
                message = self.start(*arguments)
                self.assertIn(str(other), message)
                self.assertIn(str(services), message)
                self.assertIn("tools/engine/stage.py", message)
                self.assertEqual(self.began, [])
                self.assertEqual(self.commands, [])
        manifest.write_text(f'let servicesPackage = "{services.as_posix()}"\n', encoding="utf-8")
        self.assertEqual(self.start("--only-app"), "only-app went past the preflight")

    @unittest.skipIf(sys.platform == "win32", "quotes and backslashes in directory names")
    def test_escaped_engine_checkout_paths(self):
        with patch.object(sys, "path", [str(Path(__file__).resolve().parents[2] / "tools/engine"), *sys.path]):
            import stage
        manifest = self.engine / "Package.swift"
        for name in (r"Release\new", r'Проект \"next"', "a\tb\nc", r"literal\u{a}", "a\u0085b\u2028c"):
            with self.subTest(name=name), patch.object(shutil, "which", self.which), patch.object(requirements, "answer", self.answer):
                checkout = self.root / name
                self.write(checkout / "packages/Loom/Devkit/gpui/Cargo.toml")
                self.write(checkout / "third-party/widget-sandbox/Package.swift")
                for path in ("submodules/tg_owt/src/api/audio_codecs/audio_decoder_factory.h", "submodules/tgcalls/tgcalls", "submodules/telegram-ios/submodules/README.md",
                             "submodules/telegram-ios/third-party/td/td/CMakeLists.txt", *requirements.mac_libraries()):
                    self.write(checkout / path)
                services = checkout / "packages/PlatformServices"
                services.mkdir()
                with patch.object(stage, "SERVICES", services):
                    manifest.write_text(stage.manifest(), encoding="utf-8")
                requirements.check(checkout, "Darwin", self.engine, [], [])
                with self.assertRaises(SystemExit) as stopped:
                    requirements.check(self.root, "Darwin", self.engine, [], [])
                self.assertIn(f"the engine uses {services} but this checkout uses", str(stopped.exception))

    def test_interrupted_engine_staging_stops_both_builds_until_restaged(self):
        self.library()
        self.ffmpeg_header()
        marker = self.engine / "cache/unfinished"
        self.write(marker)
        for arguments in ((), ("--only-app",)):
            with self.subTest(arguments=arguments):
                message = self.start(*arguments)
                self.assertIn(f'Run python -B tools/engine/stage.py "{self.engine}"', message)
                self.assertIn("submodules/telegram-ios", message)
                self.assertEqual(self.commands, [])
        marker.unlink()
        self.assertEqual(self.start(), "the call engine build began")
        self.assertEqual(self.start("--only-app"), "only-app went past the preflight")

    def test_interrupted_ffmpeg_cache_needs_tools_even_with_the_header(self):
        self.library()
        self.ffmpeg_header()
        self.telegram_ios()
        self.write(f"core-xprojects/ffmpeg/build/{self.arch()}/unfinished")
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put make, meson, ninja, nasm on PATH, see core-xprojects/ffmpeg/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.commands, [])

    def test_interrupted_ffmpeg_cache_with_tools_can_be_rebuilt_by_the_builder(self):
        self.library()
        self.telegram_ios()
        self.write(f"core-xprojects/ffmpeg/build/{self.arch()}/unfinished")
        self.present.update(("make", "meson", "ninja", "nasm"))
        self.assertEqual(self.start(), "the call engine build began")

    def test_an_ffmpeg_cache_of_another_architecture_does_not_count(self):
        self.library()
        self.ffmpeg_header(self.other())
        self.telegram_ios()
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put make, meson, ninja, nasm on PATH, see core-xprojects/ffmpeg/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_an_ffmpeg_marker_of_another_architecture_is_ignored_when_the_selected_one_is_ready(self):
        self.library()
        self.ffmpeg_header()
        self.ffmpeg_header(self.other())
        self.assertEqual(self.start(), "the call engine build began")
        self.assertEqual(self.began, [self.jobs])

    def test_linux_ffmpeg_header_of_another_architecture_needs_tools(self):
        self.machine = "x86_64"
        self.present.update(("rustup", "cc", "nm", "pkg-config"))
        self.write("core-xprojects/calls/build/x64/lib/libcall_engine.so")
        (build.CALL_ENGINE / "x64" / "SHA256SUMS").write_text("0  libcall_engine.so\n", encoding="utf-8")
        self.write("core-xprojects/ffmpeg/build/arm64/include/libavformat/avformat.h")
        self.telegram_ios()
        message = self.start(system="Linux")
        self.assertIn("missing programs: clang-18, clang++-18, ld.lld-18", message)
        self.assertEqual(self.began, [])
        self.assertEqual(self.commands, [])
        self.assertEqual(self.films, [])

    def test_linux_interrupted_ffmpeg_arm64_header_needs_tools(self):
        self.machine = "aarch64"
        self.present.update(("rustup", "cc", "nm", "pkg-config"))
        self.write("core-xprojects/calls/build/arm64/lib/libcall_engine.so")
        (build.CALL_ENGINE / "arm64" / "SHA256SUMS").write_text("0  libcall_engine.so\n", encoding="utf-8")
        self.write("core-xprojects/ffmpeg/build/arm64/include/libavformat/avformat.h")
        (self.root / "core-xprojects/ffmpeg/build/arm64/HEADERS").write_text("libavformat/avformat.h\n", encoding="utf-8")
        self.write("core-xprojects/ffmpeg/build/arm64/unfinished")
        self.telegram_ios()
        message = self.start(system="Linux")
        self.assertIn("missing programs: clang-18, clang++-18, ld.lld-18", message)
        self.assertIn("is left from a build that stopped before its end", message)
        self.assertEqual(self.began, [])
        self.assertEqual(self.commands, [])

    def linux_ffmpeg_archive(self):
        self.machine = "x86_64"
        self.present.update(("rustup", "cc", "nm", "pkg-config", "patch"))
        self.telegram_ios()
        self.write("core-xprojects/calls/build/x64/lib/libcall_engine.so")
        (build.CALL_ENGINE / "x64" / "SHA256SUMS").write_text("0  libcall_engine.so\n", encoding="utf-8")
        folder = self.root / "core-xprojects/ffmpeg/build/x64"
        self.write(folder / "include/libavformat/avformat.h")
        (folder / "HEADERS").write_text("libavformat/avformat.h\n", encoding="utf-8")
        (folder / "SHA256SUMS").write_text("0  libavcodec.a\n", encoding="utf-8")
        self.write("core-xprojects/ffmpeg/build/arm64/unfinished")
        archive = folder / "lib/libavcodec.a"
        self.write(archive)
        return archive

    def test_linux_matching_ffmpeg_header_ignores_other_architecture_marker(self):
        self.linux_ffmpeg_archive()
        self.assertEqual(self.start(system="Linux"), "the call engine build began")
        self.assertEqual(self.began, [self.jobs])

    def test_linux_ffmpeg_preflight_requires_the_selected_archives(self):
        archive = self.linux_ffmpeg_archive()
        with patch.object(requirements, "swift_linker_problem", return_value=None):
            self.assertEqual(self.start("--only-app", system="Linux"), "only-app went past the preflight")
        archive.write_bytes(b"")
        for state in ("empty", "missing"):
            with self.subTest(state=state), patch.object(requirements, "swift_linker_problem", return_value=None):
                if state == "missing":
                    archive.unlink()
                message = self.start("--only-app", system="Linux")
                self.assertIn("missing programs: clang-18, clang++-18, ld.lld-18", message)
                self.assertEqual(self.began, [])
                self.assertEqual(self.films, [])

    def test_only_the_call_tools_are_asked_when_only_calls_are_missing(self):
        self.ffmpeg_header()
        self.call_checkouts()
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put cmake, make, meson, ninja, nasm on PATH, see core-xprojects/calls/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_both_missing_asks_for_every_tool_once(self):
        self.call_checkouts()
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put cmake, make, meson, ninja, nasm on PATH, see core-xprojects/calls/README.md and core-xprojects/ffmpeg/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_the_arm64_ffmpeg_build_does_not_ask_for_nasm(self):
        self.machine = "ARM64"
        self.library()
        self.telegram_ios()
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put make, meson, ninja on PATH, see core-xprojects/ffmpeg/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_the_arm64_call_build_does_not_ask_for_nasm(self):
        self.machine = "ARM64"
        self.ffmpeg_header()
        self.call_checkouts()
        self.assertEqual(self.start(), "Telegram can't be built here yet:\n"
                                       "- put cmake, make, meson, ninja on PATH, see core-xprojects/calls/README.md\n"
                                       "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_only_app_does_not_need_the_ffmpeg_tools(self):
        self.library()
        self.assertEqual(self.start("--only-app"), "only-app went past the preflight")
        self.assertEqual(self.began, [])
        self.assertEqual(self.films, [])

    def test_tests_discard_the_build_record_without_querying_the_compilers_for_it(self):
        self.library()
        self.write("scratch/last-build.json")
        scratch = self.root / "scratch"
        self.assertEqual(self.start("--test", "--only-app", "--scratch", str(scratch)), "only-app went past the preflight")
        self.assertFalse((scratch / "last-build.json").exists())
        self.assertEqual(self.commands, [])

    def test_only_app_still_needs_the_call_tools(self):
        self.ffmpeg_header()
        self.call_checkouts()
        self.assertEqual(self.start("--only-app"), "Telegram can't be built here yet:\n"
                                                    "- put cmake, make, meson, ninja, nasm on PATH, see core-xprojects/calls/README.md\n"
                                                    "--unchecked builds without this check")
        self.assertEqual(self.began, [])

    def test_unchecked_skips_the_whole_preflight(self):
        checked = []
        with patch.object(requirements, "check", lambda *_, **__: checked.append(1)):
            self.assertEqual(self.start("--unchecked"), "the call engine build began")
        self.assertEqual(checked, [])
        self.assertEqual(self.began, [self.jobs])

    def test_window_lock_is_copied_inside_the_preflight_fixture(self):
        self.assertEqual(self.start("--unchecked"), "the call engine build began")
        self.assertEqual((self.root / "rust/window/Cargo.lock").read_bytes(), b"fixture window lock")

    def test_a_ready_windows_checkout_passes_the_preflight_without_any_build_tool(self):
        self.library()
        self.ffmpeg_header()
        with patch.object(platform, "machine", lambda: self.machine), patch.object(shutil, "which", self.which), \
             patch.object(requirements, "answer", self.answer):
            self.assertIsNone(requirements.check(self.root, "Windows", self.engine, [], []))


class ChannelTests(unittest.TestCase):
    def test_cargo_archive_relinks_app_and_tests_independently(self):
        with tempfile.TemporaryDirectory() as temporary, patch.dict(os.environ):
            os.environ.pop("CLIENT_NATIVE_LIBRARY", None)
            scratch = Path(temporary).resolve()
            folder = scratch / "target/triple/release"
            folder.mkdir(parents=True)
            archive = folder / "client_native.lib"
            archive.write_bytes(b"one")
            program = scratch / "Telegram.exe"
            tests = scratch / "TelegramHostPackageTests.xctest.exe"
            linked = []

            def link(*command, **environment):
                self.assertEqual(environment["CLIENT_NATIVE_LIBRARY"], folder.as_posix())
                for file in [program, tests] if "--build-tests" in command else [program]:
                    if not file.exists():
                        linked.append(file)
                        file.write_bytes(archive.read_bytes())

            def run(*options):
                linked.clear()
                args = ["build.py", "--unchecked", "--engine", temporary, "--scratch", temporary, *options]
                with patch.object(sys, "argv", args), contextlib.redirect_stdout(io.StringIO()):
                    build.main()
                return list(linked)

            with patch.multiple(build, SYSTEM="Windows", PROGRAM="{}.exe".format, GRAMMARS=Path(__file__), **window_fixture(scratch),
                                run=cargo_outputs(folder), call_engine=lambda *_: scratch, rust_library=lambda *_, **__: True,
                                windows_resource=lambda *_: "resource", short_folder=lambda _: contextlib.nullcontext([]),
                                app_information=lambda *_: {"SOURCE": "DEBUG"}, products=lambda *_, **__: scratch, build_app=link,
                                inputs=lambda *_: "same", build_helpers=Mock(), copy_data=Mock(), copy_zoneinfo=Mock(),
                                place_resources=Mock(), copy_plane=Mock()):
                self.assertEqual(run("--test"), [program, tests])
                self.assertEqual(run("--test"), [])
                archive.write_bytes(b"two")
                self.assertEqual(run(), [program])
                self.assertEqual(program.read_bytes(), b"two")
                self.assertEqual(tests.read_bytes(), b"one")
                self.assertEqual(run("--test"), [tests])
                self.assertEqual(tests.read_bytes(), b"two")
                self.assertEqual(run("--test"), [])

                def interrupted(*command, **environment):
                    link(*command, **environment)
                    raise InterruptedError

                archive.write_bytes(b"new")
                with patch.object(build, "build_app", interrupted), self.assertRaises(InterruptedError):
                    run()
                archive.write_bytes(b"two")
                self.assertEqual(run(), [program])
                self.assertEqual(program.read_bytes(), b"two")
                self.assertEqual(run("--test"), [])

                with patch.object(build, "build_app", side_effect=lambda *a, **k: archive.write_bytes(b"end")):
                    run()
                self.assertFalse((scratch / "last-build.json").exists())
                self.assertEqual(run(), [program])
                self.assertEqual(program.read_bytes(), b"end")

                cargo = build.run

                def replace_import(*command, **kwargs):
                    result = cargo(*command, **kwargs)
                    if command[:2] == ("cargo", "rustc"):
                        library = folder / "loom_gpui.dll.lib"
                        previous = library.stat()
                        library.write_bytes(b"next")
                        os.utime(library, ns=(previous.st_atime_ns, previous.st_mtime_ns))
                    return result

                self.assertEqual(run("--test"), [tests])
                with patch.object(build, "run", replace_import):
                    self.assertEqual(run(), [program])
                    self.assertEqual(run(), [])
                    self.assertEqual(run("--test"), [tests])
                    self.assertEqual(run("--test"), [])

                    with patch.object(build, "build_app", side_effect=lambda *a, **k: (folder / "loom_gpui.lib").write_bytes(b"race")):
                        run()
                    self.assertFalse((scratch / "last-build.json").exists())
                    self.assertEqual(run(), [program])

    def app_build(self, system, configuration):
        arguments = ["build.py", "--engine", "engine", "--unchecked", "--configuration", configuration]
        scripts = []

        def library(script, *args, **kwargs):
            scripts.append(script)
            return True

        with tempfile.TemporaryDirectory() as temporary, patch.dict(os.environ), patch.object(sys, "argv", arguments + ["--scratch", temporary]), \
                patch.multiple(build, SYSTEM=system, GRAMMARS=Path(__file__), **window_fixture(Path(temporary)),
                               call_engine=lambda *_: build.CALL_ENGINE, rust_library=library, bash=library,
                               windows_resource=lambda *_: "Telegram.res", short_folder=lambda _: contextlib.nullcontext([]),
                               products=lambda *_, **__: Path(temporary)), \
                patch.object(build, "inputs", return_value=None), patch.object(build, "run", cargo_outputs(Path(temporary))), \
                patch.object(build, "build_app", side_effect=InterruptedError) as swift, self.assertRaises(InterruptedError):
            build.main()
        command = swift.call_args.args
        self.assertEqual(command[:2], ("swift", "build"))
        return command, scripts

    def test_the_tools_have_their_own_rust_library_before_the_app_builds(self):
        for system in ("Linux", "Windows", "Darwin"):
            with self.subTest(system=system):
                command, scripts = self.app_build(system, "debug")
                self.assertEqual(scripts.count("../rust/app/build.sh"), 1)
                self.assertNotIn("-lloom_bridge", command)
                if system == "Darwin":
                    self.assertIn(build.ROOT / "rust/app/build", command)

    def conditions(self, system, configuration):
        command, _ = self.app_build(system, configuration)
        return [flag for option, flag in zip(command, command[1:]) if option == "-Xswiftc"]

    def test_the_packages_of_a_release_know_the_channel_and_those_of_a_debug_build_do_not(self):
        for system in ("Linux", "Windows", "Darwin"):
            with self.subTest(system=system):
                self.assertIn("-DSTABLE", self.conditions(system, "release"))
                self.assertNotIn("-DSTABLE", self.conditions(system, "debug"))


class RecordTests(unittest.TestCase):
    def test_a_record_holds_until_a_source_or_a_product_changes(self):
        with tempfile.TemporaryDirectory() as folder:
            source, product, record = Path(folder, "sources/Chat.swift"), Path(folder, "sources/products/Telegram"), Path(folder, "last-build.json")
            product.parent.mkdir(parents=True)
            source.write_text("one")
            for file in (source, product):
                product.write_text("made")
                product.chmod(0o755)
                build.unchanged.finish(record, build.unchanged.inputs([source.parent], [product.parent]), [product.parent], product)
                self.assertEqual(build.unchanged.program(record, build.unchanged.inputs([source.parent], [product.parent])), str(product))
                file.write_text("another")
                self.assertIsNone(build.unchanged.program(record, build.unchanged.inputs([source.parent], [product.parent])))

    def test_mac_tracks_only_the_services_copied_from_the_other_app(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            app = root / "Telegram.app"
            service = app / "Contents/XPCServices/Decode.xpc/Contents/MacOS/Decode"
            service.parent.mkdir(parents=True)
            service.write_bytes(b"one")
            options = SimpleNamespace(services=None, configuration="debug", sample_account=False)

            def inputs():
                return build.inputs(options, root / "engine", root / "scratch")

            with patch.multiple(build, SYSTEM="Darwin", ROOT=root / "checkout", SYSTEM_HEADERS=root / "headers", run=Mock(return_value="version")):
                without = inputs()
                options.services = app
                before = inputs()
                self.assertNotEqual(before, without)
                for name in ("Resources/Icon", "MacOS/Telegram"):
                    file = app / "Contents" / name
                    file.parent.mkdir()
                    file.write_bytes(b"unrelated")
                self.assertEqual(inputs(), before)
                service.write_bytes(b"updated")
                self.assertNotEqual(inputs(), before)

    def test_mac_rejects_missing_services_even_with_a_cached_app(self):
        with tempfile.TemporaryDirectory() as folder:
            arguments = ["build.py", "--unchecked", "--engine", folder, "--services", str(Path(folder) / "Missing.app")]
            with patch.object(sys, "argv", arguments), patch.object(build, "SYSTEM", "Darwin"), \
                 patch.object(build, "inputs", return_value="same"), patch.object(build.unchanged, "program", return_value="Telegram"), \
                 self.assertRaisesRegex(SystemExit, "XPCServices"):
                build.main()


class FootprintTests(unittest.TestCase):
    def test_child_directories_are_reopened_only_where_the_scan_lists_old_times(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            child = root / "Sources"
            child.mkdir()
            (child / "Page.swift").write_text("one")
            with patch.object(os, "stat", wraps=os.stat) as lookup, patch.object(os, "lstat", wraps=os.lstat) as reopened:
                before = build.unchanged.footprint([root])
            self.assertNotIn(str(child), [call.args[0] for call in lookup.call_args_list])
            self.assertEqual(os.name == "nt", str(child) in [call.args[0] for call in reopened.call_args_list])
            info = child.stat()
            os.utime(child, ns=(info.st_atime_ns, info.st_mtime_ns - 2_000_000_000))
            self.assertNotEqual(before, build.unchanged.footprint([root]))

    def test_the_run_after_a_build_finds_the_footprint_that_the_build_left(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            products = root / "Products"
            products.mkdir()
            info = products.stat()
            os.utime(products, ns=(info.st_atime_ns, info.st_mtime_ns - 2_000_000_000))
            (products / "Telegram").write_text("made")
            left = build.unchanged.footprint([root])
            self.assertEqual(left, build.unchanged.footprint([root]))

    def test_removed_child_during_scan_disables_reuse(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            child = root / "Sources"
            child.mkdir()
            scan = os.scandir

            def remove_after_listing(folder):
                if folder == str(root):
                    with scan(folder) as entries:
                        listed = list(entries)
                        self.assertTrue(listed[0].is_dir())
                    child.rmdir()
                    return contextlib.nullcontext(listed)
                return scan(folder)

            with patch.object(os, "scandir", remove_after_listing):
                self.assertIsNone(build.unchanged.inputs([root], []))


@unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
class UnchangedTests(unittest.TestCase):
    checkout, start = ResourceStagingTests.checkout, ResourceStagingTests.start

    def setUp(self):
        ResourceStagingTests.setUp(self)
        self.tree, self.compiler, self.builds, self.during = self.checkout("checkout", "one"), "Swift 6", 0, lambda: None
        self.source = self.write(self.tree / "packages/ChatUI/Sources/ChatUI/Chat.swift")
        self.added = self.source.with_name("Added.swift")
        (self.tree / "packages/Loom").symlink_to(self.root / "Loom")
        for path in ("Loom/Sources/Loom/Loom.swift", "engine/Sources/Postbox/Postbox.swift", "headers/zlib.h", "checkout/core-xprojects/ffmpeg/build/libavcodec.a"):
            self.write(self.root / path)
        self.assertTrue(self.is_built())
        self.check_builds_once()

    def write(self, path, text="one"):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def run_command(self, *command, **_):
        if command[1] == "--version":
            return self.compiler
        if command[:2] == ("swift", "build"):
            self.builds += 1
            self.during()
            self.write(self.output / "Telegram", self.source.read_text()).chmod(0o755)
            for made in ("core-xprojects/ffmpeg/build/libavcodec.a", "packages/Loom/target/release/libloom_gpui.so", "skins/OfficialSkins/default.tgskin"):
                self.write(self.tree / made)

    def is_built(self, *options):
        before = self.builds
        self.assertEqual(self.start(self.tree, *options, run=self.run_command), str(self.output / "Telegram"))
        return self.builds > before

    def check_builds_once(self, *options):
        self.assertTrue(self.is_built(*options))
        self.assertFalse(self.is_built(*options))

    def same_size_and_date(self):
        date = self.source.stat().st_mtime_ns
        self.source.write_text(self.source.read_text()[::-1])
        os.utime(self.source, ns=(date, date))

    def test_window_build_ignores_standalone_package_mode(self):
        with patch.dict(os.environ, TELEGRAM_RUST_STANDALONE="1"):
            self.during = lambda: self.assertIsNone(os.environ.get("TELEGRAM_RUST_STANDALONE"))
            self.source.write_text("changed")
            self.check_builds_once()

    def test_packing_the_first_skin_does_not_make_the_next_build_stale(self):
        skins = self.tree / "skins/OfficialSkins"
        archive = skins / "default.tgskin"
        archive.unlink()
        font = self.write(skins / "Fonts/Example.ttf")
        self.check_builds_once()
        self.assertTrue(archive.is_file())
        self.write(font, "changed")
        self.check_builds_once()
        archive.unlink()
        self.check_builds_once()

    def test_whatever_a_build_reads_or_makes_is_built_again_once_it_changed(self):
        recipe = self.write(self.tree / "core-xprojects/ffmpeg/build.sh")
        self.check_builds_once()
        changes = {
            "source": lambda: self.write(self.source, "three"),
            "source of the same size and date": self.same_size_and_date,
            "new source": lambda: self.write(self.added),
            "removed source": lambda: self.added.unlink(),
            "source with another name beside a build folder": lambda: recipe.rename(recipe.with_name("make.sh")),
            "package behind a link": lambda: self.write(self.root / "Loom/Sources/Loom/Loom.swift", "three"),
            "engine": lambda: self.write(self.root / "engine/Sources/Postbox/Postbox.swift", "three"),
            "header of the system": lambda: self.write(self.root / "headers/zlib.h", "three"),
            "native library": lambda: self.write(self.tree / "core-xprojects/ffmpeg/build/libavcodec.a", "three"),
            "compiler": lambda: setattr(self, "compiler", "Swift 7"),
            "program": lambda: (self.output / "Telegram").unlink(),
            "resource beside the program": lambda: (self.output / "PhoneCountries.txt").unlink(),
            "record": lambda: self.write(self.output.parent / "last-build.json", "{"),
        }
        for name, change in changes.items():
            with self.subTest(name):
                change()
                self.check_builds_once()

    def test_external_client_library_relinks_the_app_even_with_unchanged_sources(self):
        external = self.root / "external library"
        archive = self.write(external / "libclient_native.a", "one")
        executable = self.output / "Telegram"
        self.during = lambda: self.assertFalse(executable.exists())
        with patch.dict(os.environ, CLIENT_NATIVE_LIBRARY=str(external)):
            self.check_builds_once()
            self.write(archive, "two")
            self.check_builds_once()
            self.write(external / "unrelated.txt", "not a library")
            self.assertFalse(self.is_built())
            archive.unlink()
            self.assertTrue(self.is_built())
            self.assertTrue(self.is_built())
            self.write(archive, "three")
            self.check_builds_once()
        self.check_builds_once()
        self.during = lambda: self.assertTrue(executable.exists())
        self.write(self.source, "four")
        self.check_builds_once()

    def test_a_copied_build_folder_cannot_return_the_original_program(self):
        other = self.root / "other scratch"
        shutil.copytree(self.output.parent, other, symlinks=True)
        (other / "debug/Telegram").unlink()
        self.assertFalse(self.is_built())
        self.output = other / "debug"
        self.check_builds_once()

    def test_options_and_the_environment_count_but_not_the_shell_that_calls(self):
        for options in (["--configuration", "release"], ["--sample-account"], []):
            self.check_builds_once(*options)
        with patch.dict(os.environ, LOOM_PORTABLE="1"):
            self.check_builds_once()
        self.check_builds_once()
        with patch.dict(os.environ, OLDPWD="/elsewhere", SSH_CLIENT="another"):
            self.assertFalse(self.is_built())

    def test_an_edit_that_came_and_went_while_it_was_building_is_built_again(self):
        def edit():
            self.write(self.source, "two")
            self.write(self.source, "one")

        for during in (edit, lambda: self.write(self.added).unlink()):
            self.compiler += "."
            self.during = during
            self.assertTrue(self.is_built())
            self.during = lambda: None
            self.check_builds_once()

    def test_a_failed_build_leaves_nothing_to_take(self):
        def fail():
            raise subprocess.CalledProcessError(1, "swift")

        self.compiler, self.during = "Swift 7", fail
        with self.assertRaises(subprocess.CalledProcessError):
            self.is_built()
        self.compiler, self.during = "Swift 6", lambda: None
        self.check_builds_once()

    def test_tests_always_build(self):
        self.assertTrue(self.is_built("--test"))
        self.assertTrue(self.is_built("--test"))
        self.check_builds_once()

    def test_sources_that_cannot_be_read_are_built_every_time(self):
        footprint = build.unchanged.footprint

        def unreadable(folders, *left_out):
            if self.tree in folders:
                raise PermissionError
            return footprint(folders, *left_out)

        with patch.object(build.unchanged, "footprint", unreadable):
            self.assertTrue(self.is_built())
            self.assertTrue(self.is_built())


class LinkedSourcesTests(unittest.TestCase):
    def test_helpers_share_one_header_scan_of_a_linked_clang_target(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            app = package("App", [("Reader", ["Core"], []), ("Writer", ["Core"], []), ("Core", [], []), ("Unused", [], [])])
            core = root / "Sources/Core"
            for name in ("public.h/Local.HH", ".build/cache.h", "Assets/copy.h"):
                file = core / name
                file.parent.mkdir(parents=True)
                file.touch()
            app["targets"][2].update(module_type="ClangTarget", sources=["core.c"], resources=[{"path": str(core / "Assets")}])
            app["targets"][3].update(module_type="ClangTarget")
            linked = LinkedSources(describe=lambda _: app)
            with patch.object(os, "scandir", wraps=os.scandir) as scan:
                for product in ("Reader", "Writer"):
                    _, folders, resources = linked.of(root, product)
                    self.assertEqual(folders[core], {"core.c", "public.h/Local.HH"})
                    self.assertEqual(resources, {core / "Assets"})
                self.assertCountEqual([Path(call.args[0]) for call in scan.call_args_list], [core, core / "public.h"])

    def test_distinct_products_resolve_the_same_dependency_once_per_walk(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            calls = []

            class DependencyPath:
                def __fspath__(self):
                    calls.append(library)
                    return str(library)

            app = package("App", [("App", [], ["Reader", "Writer"])], dependencies=["Library"])
            app["dependencies"][0]["path"] = DependencyPath()
            packages = {root: app}
            linked = LinkedSources(describe=packages.__getitem__)
            for library in (root / "Library", root / "Moved"):
                library.mkdir()
                packages[library] = package("Library", [("Reader", [], []), ("Writer", [], [])], ["Reader", "Writer"])
                calls.clear()
                _, folders, _ = linked.of(root, "App")
                self.assertEqual(set(folders), {root / "Sources/App", library / "Sources/Reader", library / "Sources/Writer"})
                self.assertEqual(calls, [library])

    def test_of_resolves_the_root_package_once_for_linked_targets(self):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        described = {
            "name": "Demo",
            "products": [{"name": "App", "targets": ["App"]}],
            "targets": [
                {"name": "App", "path": "Sources/App", "sources": ["main.swift"], "target_dependencies": ["Core"], "product_dependencies": []},
                {"name": "Core", "path": "Sources/Core", "sources": ["core.swift"], "target_dependencies": [], "product_dependencies": []},
            ],
            "dependencies": [],
        }
        resolve = Path.resolve
        calls = []

        def record(path, *args, **kwargs):
            calls.append(path)
            return resolve(path, *args, **kwargs)

        with patch.object(Path, "resolve", record):
            manifests, folders, resources = LinkedSources(describe=lambda _: described).of(root, "App")
        self.assertEqual(calls, [root])
        self.assertEqual(manifests, [root.resolve() / "Package.swift"])
        self.assertEqual(folders, {root.resolve() / "Sources/App": frozenset({"main.swift"}), root.resolve() / "Sources/Core": frozenset({"core.swift"})})
        self.assertEqual(resources, set())

    def test_of_indexes_targets_once_and_caches_product_providers(self):
        root = Path(tempfile.mkdtemp())
        dep = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        self.addCleanup(shutil.rmtree, dep)
        iterated = 0

        class CountingList(list):
            def __iter__(self):
                nonlocal iterated
                for item in super().__iter__():
                    iterated += 1
                    yield item

        chain = [
            {
                "name": f"T{i}",
                "path": f"Sources/T{i}",
                "sources": [f"t{i}.swift"],
                "target_dependencies": [f"T{i + 1}"] if i < 99 else [],
                "product_dependencies": ["Lib"],
            }
            for i in range(100)
        ]
        packages = {
            root.resolve(): {
                "name": "Demo",
                "products": [{"name": "App", "targets": ["T0"]}],
                "targets": CountingList(chain),
                "dependencies": [{"identity": "lib", "type": "fileSystem", "path": str(dep)}],
            },
            dep.resolve(): {
                "name": "LibPkg",
                "products": [{"name": "Lib", "targets": ["Lib"]}],
                "targets": [{"name": "Lib", "path": "Sources/Lib", "sources": ["lib.swift"], "target_dependencies": [], "product_dependencies": []}],
                "dependencies": [],
            },
        }
        resolve = Path.resolve
        dep_resolves = 0

        def record(path, *args, **kwargs):
            nonlocal dep_resolves
            if path == dep:
                dep_resolves += 1
            return resolve(path, *args, **kwargs)

        with patch.object(Path, "resolve", record):
            manifests, folders, _ = LinkedSources(describe=packages.__getitem__).of(root, "App")
        self.assertEqual(iterated, 100)
        self.assertEqual(dep_resolves, 1)
        self.assertEqual(len(folders), 101)
        self.assertEqual(manifests, sorted([root.resolve() / "Package.swift", dep.resolve() / "Package.swift"]))


class SwiftTempDirectoryTests(unittest.TestCase):
    def test_scoped_fallback_and_cleanup(self):
        real = tempfile.TemporaryDirectory
        used = []
        with real() as fallback:
            def temporary(*args, **kwargs):
                used.append(kwargs["dir"])
                if kwargs["dir"] == "/tmp":
                    raise PermissionError("unavailable")
                return real(prefix=kwargs.get("prefix"), dir=fallback)
            captured = []
            def run(command, **kwargs):
                captured.append(kwargs["env"]["TMPDIR"])
                self.assertTrue(Path(captured[-1]).is_dir())
                return subprocess.CompletedProcess(command, 0, stdout="ok")
            with patch.object(build, "SYSTEM", "Linux"), patch.object(build.tempfile, "TemporaryDirectory", side_effect=temporary), patch.object(build.subprocess, "run", side_effect=run):
                self.assertEqual(build.run("swift", "--version", TMPDIR="/путь"), "ok")
            self.assertEqual(used, ["/tmp", "/var/tmp"])
            self.assertTrue(Path(captured[0]).name.startswith("telegram-swift-"))
            self.assertEqual(Path(captured[0]).parent, Path(fallback))
            self.assertFalse(Path(captured[0]).exists())

    def test_no_ascii_directory_reports_failure(self):
        with patch.object(build, "SYSTEM", "Linux"), patch.object(build.tempfile, "TemporaryDirectory", side_effect=PermissionError), patch.object(build.subprocess, "run") as run:
            with self.assertRaisesRegex(SystemExit, "neither /tmp nor /var/tmp"):
                build.run("swift", "--version", TMPDIR="/путь")
            run.assert_not_called()

    def test_ascii_tmpdir_and_other_commands_are_preserved(self):
        captured = []
        def run(command, **kwargs):
            captured.append(kwargs["env"]["TMPDIR"])
            return subprocess.CompletedProcess(command, 0, stdout="ok")
        with patch.object(build, "SYSTEM", "Linux"), patch.object(build.subprocess, "run", side_effect=run):
            build.run("swift", "--version", TMPDIR="/var/tmp")
            build.run("python", "--version", TMPDIR="/путь")
        self.assertEqual(captured, ["/var/tmp", "/путь"])


if __name__ == "__main__":
    unittest.main()
