import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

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

    def test_the_resources_of_a_program_come_with_it(self):
        with patch.object(build, "SYSTEM", "Windows"), patch.object(build, "copy_swift_runtime", lambda output: None):
            self.write("packages/Films/bin/Films_FilmService.resources/words.txt", "one")
            self.helpers()
            copied = self.output / "Films_FilmService.resources/words.txt"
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


if __name__ == "__main__":
    unittest.main()
