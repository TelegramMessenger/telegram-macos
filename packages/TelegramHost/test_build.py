import contextlib
import io
import json
import os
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
        for target in answer["targets"]:
            resource = folder / target["path"] / "asset.txt"
            if resource.is_file():
                target["resources"] = [{"path": str(resource)}]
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

    def start(self, root, *options, run=lambda *_, **__: None):
        arguments = ["build.py", "--engine", str(self.root / "engine"), "--unchecked", "--scratch", str(self.output.parent), *options]
        with patch.object(sys, "argv", arguments), patch.multiple(build, ROOT=root, PACKAGE=root / "packages/TelegramHost",
                OFFICIAL_SKINS=root / "skins/OfficialSkins", GRAMMARS=root / "submodules/libprisma/libprisma/grammars.dat",
                LIBRARY=root / "packages/Loom/target/release", SYSTEM_HEADERS=self.root / "headers", SYSTEM="Linux", PROGRAM=str, run=run, products=lambda *_, **__: self.output,
                call_engine=lambda *_, **__: root / "calls/lib", rust_library=lambda *_, **__: True,
                app_information=lambda *_, **__: {}, build_helpers=lambda *_, **__: None), contextlib.redirect_stdout(io.StringIO()) as printed:
            build.main()
        return printed.getvalue().splitlines()[-1]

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
        self.assertEqual(self.start("Windows"), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_the_selected_architecture_decides_which_library_counts(self):
        self.library(build.architecture(), "call_engine.dll")
        self.assertEqual(self.start("Windows", arch=self.other()), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_without_any_library_the_preflight_reports_it_before_any_build(self):
        self.assertEqual(self.start("Windows"), "the preflight stops the build")
        self.assertEqual(self.checked, [([build.CALL_ENGINE], [])])
        self.assertEqual(self.began, [])

    def test_a_matching_library_passes_the_preflight_and_the_build_begins(self):
        self.library(build.architecture(), "call_engine.dll")
        self.assertEqual(self.start("Windows"), "the call engine build began")
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [self.jobs])

    def test_libraries_of_both_architectures_pass_when_the_selected_one_is_there(self):
        self.library(build.architecture(), "call_engine.dll")
        self.library(self.other(), "call_engine.dll")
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

    def test_mac_passes_the_preflight_without_any_call_engine(self):
        arguments = ["build.py", "--engine", str(self.root / "engine")]
        with patch.dict(os.environ), patch.object(sys, "argv", arguments), patch.object(build, "SYSTEM", "Darwin"), \
             patch.object(build, "files", lambda engine: []), patch.object(build, "copy_data", lambda *_, **__: None), \
             patch.object(build, "copy_plane", lambda output: None), patch.object(build.mac, "bundle", lambda *_, **__: self.output), \
             contextlib.redirect_stdout(io.StringIO()):
            build.main()
        self.assertEqual(self.checked, [([], [])])
        self.assertEqual(self.began, [])


class RecordTests(unittest.TestCase):
    def test_a_record_holds_until_a_source_or_a_product_changes(self):
        with tempfile.TemporaryDirectory() as folder:
            source, product, record = Path(folder, "sources/Chat.swift"), Path(folder, "sources/products/Telegram"), Path(folder, "last-build.json")
            product.parent.mkdir(parents=True)
            source.write_text("one")
            for file in (source, product):
                product.write_text("made")
                build.unchanged.finish(record, build.unchanged.inputs([source.parent], [product.parent]), [product.parent], product)
                self.assertEqual(build.unchanged.program(record, build.unchanged.inputs([source.parent], [product.parent])), str(product))
                file.write_text("another")
                self.assertIsNone(build.unchanged.program(record, build.unchanged.inputs([source.parent], [product.parent])))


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
            self.write(self.output / "Telegram", self.source.read_text())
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


if __name__ == "__main__":
    unittest.main()
