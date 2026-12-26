import contextlib
import io
import json
import os
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build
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
        changed = {"ROOT": self.root, "HELPERS": {"Photos": ["PhotoService"], "Films": ["FilmService"]}, "GRAMMARS": self.root / "grammars.dat", "SYSTEM": "Linux", "PROGRAM": str, "run": self.run_command, "build_ffmpeg": lambda jobs: None, "rust_library": lambda *_, **__: True}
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
        return answer

    def run_command(self, *command, cwd=None, output=None, **environment):
        if command[1] == "--version":
            return self.version
        folder = cwd / "bin"
        if "--show-bin-path" in command:
            return f"{folder}\n"
        name = command[command.index("--product") + 1]
        folder.mkdir(exist_ok=True)
        (folder / name).write_text(f"{name} {len(self.built)}")
        self.built.append(name)

    def helpers(self):
        self.built.clear()
        build.tracked.cache_clear()
        with contextlib.redirect_stdout(io.StringIO()):
            build.build_helpers(self.output, 4, self.ready)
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

    def test_a_build_that_was_interrupted_is_not_ready(self):
        self.helpers()
        stamp.begin(self.ready / "FilmService")
        self.assertEqual(self.helpers(), ["FilmService"])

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

    def test_only_the_app_names_a_native_folder_that_nothing_says_how_it_was_built(self):
        self.helpers()
        (self.root / "core-xprojects/films/build/x64/stamp").unlink()
        with self.assertRaisesRegex(SystemExit, "older: PhotoService[.] Remove .*core-xprojects/films/build, which nothing says what it was built from, and run build.py once without it"):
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

    def test_the_resources_of_a_program_come_with_it(self):
        with patch.object(build, "SYSTEM", "Windows"), patch.object(build, "copy_swift_runtime", lambda output: None), patch.object(build, "short_folder", return_value=contextlib.nullcontext([])):
            self.write("packages/Films/bin/Films_FilmService.bundle/words.txt", "one")
            self.helpers()
            copied = self.output / "Films_FilmService.bundle/words.txt"
            copied.unlink()
            self.assertEqual(self.helpers(), [])
            self.assertEqual(copied.read_text(), "one")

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
        (root / "packages/TelegramHost").mkdir(parents=True)
        return root

    def start(self, root):
        arguments = ["build.py", "--engine", str(self.root / "engine"), "--unchecked", "--scratch", str(self.output.parent)]
        with patch.object(sys, "argv", arguments), patch.multiple(build, ROOT=root, PACKAGE=root / "packages/TelegramHost",
                OFFICIAL_SKINS=root / "skins/OfficialSkins", GRAMMARS=root / "submodules/libprisma/libprisma/grammars.dat",
                SYSTEM="Linux", PROGRAM=str, run=lambda *_, **__: None, products=lambda *_, **__: self.output,
                call_engine=lambda *_, **__: root / "calls/lib", rust_library=lambda *_, **__: True,
                app_information=lambda *_, **__: {}, build_helpers=lambda *_, **__: None), contextlib.redirect_stdout(io.StringIO()):
            build.main()

    def check_resources(self, root, text):
        link, texts = self.output / "PhoneCountries.txt", self.output / "en.lproj"
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.resolve(), root / "Resources/data/PhoneCountries.txt")
        self.assertEqual(link.read_text(), text)
        self.assertFalse(texts.is_symlink())
        self.assertEqual(plistlib.loads((texts / "Localizable.strings").read_bytes()), text)

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_reused_scratch_links_the_resources_of_the_current_checkout(self):
        old = self.checkout("first checkout", "original")
        self.start(old)
        self.check_resources(old, "original")
        current = self.checkout("second checkout", "updated")
        self.start(current)
        self.check_resources(current, "updated")
        self.assertEqual((old / "Telegram-Mac/en.lproj/Localizable.strings").read_text(), "original")
        self.assertEqual((old / "Resources/data/PhoneCountries.txt").read_text(), "original")

    @unittest.skipIf(sys.platform == "win32", "non-Windows symlink staging")
    def test_moved_checkout_replaces_dangling_resource_links(self):
        old = self.checkout("old checkout", "original")
        self.start(old)
        current = old.rename(self.root / "moved checkout")
        link, texts = self.output / "PhoneCountries.txt", self.output / "en.lproj"
        self.assertTrue(link.is_symlink())
        self.assertFalse(link.exists())
        (current / "Telegram-Mac/en.lproj/Localizable.strings").write_text("updated")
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
            self.assertEqual((self.output / "en.lproj/Localizable.strings").read_text(), "source")
            self.assertEqual(extra.read_text(), "keep")


class CallPreflightTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "app"
        self.output.mkdir(parents=True)
        (self.root / "grammars.dat").write_text("words")
        self.jobs, self.checked, self.began = 4, [], []
        changed = {"CALL_ENGINE": self.root / "core-xprojects/calls/build", "FFMPEG": self.root / "core-xprojects/ffmpeg/build",
                   "GRAMMARS": self.root / "grammars.dat", "PACKAGE": self.root / "packages/TelegramHost", "PROGRAM": str,
                   "run": lambda *_, **__: None, "products": lambda *_, **__: self.output,
                   "app_information": lambda *_, **__: {}, "build_helpers": lambda *_, **__: None}
        for name, value in changed.items():
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for owner, name, value in ((build.requirements, "check", self.check), (build, "call_engine", self.call_engine)):
            patcher = patch.object(owner, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def check(self, root, system, engine, unbuilt_calls, unbuilt_ffmpeg):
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

    def headers(self):
        file = self.root / f"core-xprojects/ffmpeg/build/{build.architecture()}/include/libavformat/avformat.h"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"avformat")

    def avutil(self, arch=None):
        file = self.root / f"core-xprojects/ffmpeg/build/{arch or build.architecture()}/include/libavutil/avutil.h"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"avutil")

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
        self.avutil()
        self.assertEqual(self.start("Windows"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_libraries_of_both_architectures_pass_when_the_selected_one_is_there(self):
        self.library(build.architecture(), "call_engine.dll")
        self.library(self.other(), "call_engine.dll")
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

    def test_on_linux_the_dot_so_of_the_selected_architecture_is_what_counts(self):
        self.library(build.architecture(), "libcall_engine.so")
        self.headers()
        self.assertEqual(self.start("Linux"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])
        (self.root / f"core-xprojects/calls/build/{build.architecture()}/lib/libcall_engine.so").unlink()
        self.library(build.architecture(), "call_engine.dll")
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([], []), ([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_on_linux_only_the_avformat_header_still_counts(self):
        self.library(build.architecture(), "libcall_engine.so")
        file = self.root / f"core-xprojects/ffmpeg/build/{build.architecture()}/include/libavutil/avutil.h"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b"avutil")
        self.assertEqual(self.start("Linux"), "the preflight stops the build")
        self.assertEqual(self.checked, [([], [build.FFMPEG])])

    def test_mac_passes_the_preflight_without_any_call_engine(self):
        arguments = ["build.py", "--engine", str(self.root / "engine")]
        with patch.dict(os.environ), patch.object(sys, "argv", arguments), patch.object(build, "SYSTEM", "Darwin"), \
             patch.object(build, "files", lambda engine: []), patch.object(build, "copy_data", lambda *_, **__: None), \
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
        self.machine, self.present = "AMD64", {"git", "swift", "cargo", "plutil"}
        self.engine = self.root / "engine"
        for path in ("engine/Package.swift", "engine/native/Cargo.toml", "packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox/Package.swift"):
            self.write(path)
        changed = {"ROOT": self.root, "CALL_ENGINE": self.root / "core-xprojects/calls/build", "FFMPEG": self.root / "core-xprojects/ffmpeg/build",
                   "GRAMMARS": self.root / "grammars.dat", "PACKAGE": self.root / "packages/TelegramHost", "PROGRAM": str,
                   "run": self.run_command, "products": lambda *_, **__: self.output, "app_information": lambda *_, **__: {},
                   "build_helpers": lambda *_, **__: None, "check_helpers": self.check_helpers, "build_ffmpeg": self.build_ffmpeg}
        for name, value in changed.items():
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for owner, name, value in ((build, "call_engine", self.call_engine),):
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
        return {"swift": "Swift version 6.2", "cargo": "cargo 1.88"}.get(command[0], "1.0")

    def arch(self):
        return "x64" if self.machine == "AMD64" else "arm64"

    def other(self):
        return "arm64" if self.machine == "AMD64" else "x64"

    def library(self, arch=None):
        self.write(f"core-xprojects/calls/build/{arch or self.arch()}/lib/call_engine.dll")

    def ffmpeg_header(self, arch=None):
        self.write(f"core-xprojects/ffmpeg/build/{arch or self.arch()}/include/libavutil/avutil.h")

    def telegram_ios(self):
        (self.root / "submodules/telegram-ios/submodules").mkdir(parents=True, exist_ok=True)

    def call_checkouts(self):
        self.telegram_ios()
        for path in ("submodules/tg_owt/CMakeLists.txt", "submodules/tgcalls/tgcalls", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt"):
            self.write(path)

    def start(self, *arguments):
        with patch.object(sys, "argv", ["build.py", "--engine", str(self.engine), "--jobs", str(self.jobs), *arguments]), \
             patch.object(build, "SYSTEM", "Windows"), patch.object(platform, "machine", lambda: self.machine), \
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

    def test_a_ready_windows_checkout_passes_the_preflight_without_any_build_tool(self):
        self.library()
        self.ffmpeg_header()
        with patch.object(platform, "machine", lambda: self.machine), patch.object(shutil, "which", self.which), \
             patch.object(requirements, "answer", self.answer):
            self.assertIsNone(requirements.check(self.root, "Windows", self.engine, [], []))


if __name__ == "__main__":
    unittest.main()
