import contextlib
import io
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import files
import generated
import stage

SECTION = b"--- a/one.swift\n+++ b/one.swift\n@@ -3,5 +3,5 @@\n three\n four\n-five\n+FIVE\n six\n seven\n"
NUMBERS = b"one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n"
CHANGED = NUMBERS.replace(b"five", b"FIVE")


class FolderTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)

    def put(self, name, data=b""):
        path = self.root / name
        files.extended(path).parent.mkdir(parents=True, exist_ok=True)
        files.extended(path).write_bytes(data)
        return path

    def git(self, *arguments):
        identity = ("-c", "user.name=test", "-c", "user.email=", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false")
        return subprocess.run(["git", *identity, *arguments], cwd=self.root, check=True, capture_output=True).stdout.decode().strip()


class NewlineTests(FolderTests):
    def test_text_gets_unix_newlines_and_binary_data_stays(self):
        self.assertEqual(files.unix_newlines(b"a\r\nb\rc\n"), b"a\nb\rc\n")
        self.assertEqual(files.unix_newlines(b"\x89PNG\r\n\0"), b"\x89PNG\r\n\0")

    def test_reading_and_writing_never_adds_carriage_returns(self):
        path = self.put("strings", "\ufeffключ\r\n".encode("utf-16-le"))
        self.assertEqual(path.read_bytes(), "\ufeffключ\r\n".encode("utf-16-le"))
        files.write(path, "а\nб\n")
        self.assertEqual(path.read_bytes(), "а\nб\n".encode())
        self.put("windows", b"a\r\nb")
        self.assertEqual(files.read(self.root / "windows"), "a\nb")

    def test_folder_written_by_another_script_gets_unix_newlines(self):
        self.put("app/deep/a.loom", b"a\r\nb\r\n")
        self.put("app/b.png", b"\r\n\0")
        files.use_unix_newlines(self.root / "app")
        self.assertEqual([(self.root / "app" / name).read_bytes() for name in ("deep/a.loom", "b.png")], [b"a\nb\n", b"\r\n\0"])


class CopyTests(FolderTests):
    def test_native_libraries_and_camera_bridge_use_the_same_host_revision(self):
        source = f"cache/loom-{stage.HOST_COMMIT}/Devkit"
        for path in ("gpui/Cargo.toml", "media/Cargo.toml", "desktop/Sources/CLoomHost/include/loom_host.h",
                     "desktop/Sources/HostInput/CameraFrames.swift", "desktop/Sources/LinuxPortal/HostCamera.swift"):
            self.put(f"{source}/{path}", b"host\n")
        base = self.root / "tree"
        self.put("tree/Sources/ClientApp/Desktop/Screen.swift", b"ui\n")
        stage.build_host(base, self.root / "cache")
        for path in ("host/gpui/Cargo.toml", "host/media/Cargo.toml", "Sources/CLoomHost/include/loom_host.h", "Sources/HostInput/CameraFrames.swift"):
            self.assertEqual((base / path).read_bytes(), b"host\n")
        self.assertEqual((base / "Sources/ClientApp/Desktop/Screen.swift").read_bytes(), b"ui\n")
        self.assertEqual((base / "Sources/ClientApp/Desktop/LinuxPortal+HostCamera.swift").read_bytes(), b"#if os(Linux)\nhost\n#endif\n")

    def test_copy_skips_build_products_and_notes(self):
        for name in ("Sources/a.swift", ".build/x", "target/x", "BUILD", "build.rs", "Package.swift", "README.md", "extra/keep.txt"):
            self.put(f"from/{name}", b"x\r\n")
        files.copy(self.root / "from", self.root / "to", excluded=("extra",))
        self.assertEqual(files.listed(self.root / "to"), {"Sources/a.swift", "build.rs"})
        self.assertEqual((self.root / "to/Sources/a.swift").read_bytes(), b"x\n")

    def test_links_checked_out_as_text_are_followed(self):
        self.put("repo/shared/a.h", b"header")
        link = self.put("repo/include/a.h", b"../shared/a.h")
        folder = self.put("repo/include/all", b"../shared")
        files.copy(self.root / "repo/include", self.root / "to", linked={link, folder})
        self.assertEqual((self.root / "to/a.h").read_bytes(), b"header")
        self.assertEqual((self.root / "to/all/a.h").read_bytes(), b"header")

    def test_staging_follows_its_links_and_exclusions(self):
        link = self.put("part/a.h", b"../shared/a.h")
        for name in ("shared/a.h", "part/b.h", "part/left out"):
            self.put(name, name.encode())
        with patch.object(stage, "LINKED", {link}), patch.dict(stage.EXCLUDED, {"part": ("left out",)}):
            stage.copy(self.root / "part", self.root / "to")
        self.assertEqual({name: (self.root / "to" / name).read_bytes() for name in files.listed(self.root / "to")}, {"a.h": b"shared/a.h", "b.h": b"part/b.h"})

    def test_links_come_from_the_index(self):
        self.git("init", "-q")
        blob = self.git("hash-object", "-w", str(self.put("target.txt", b"a.txt")))
        self.git("update-index", "--add", "--cacheinfo", f"120000,{blob},folder/link")
        self.assertEqual(files.links(self.root, self.root / "folder"), {self.root / "folder/link"})

    def test_mirror_replaces_changed_files_and_keeps_build_folders(self):
        for name, data in {"new/a": b"1", "new/b/c": b"2", "new/d": b"3", "old/a": b"0", "old/b": b"file", "old/d/e": b"folder", "old/gone": b"", "old/native/target/lib": b"built", "new/native/src": b"4"}.items():
            self.put(name, data)
        same = self.put("old/same", b"5")
        self.put("new/same", b"5")
        os.utime(same, (1, 1))
        files.mirror(self.root / "new", self.root / "old", kept=files.BUILT)
        self.assertEqual({name: (self.root / "old" / name).read_bytes() for name in files.listed(self.root / "old")}, {"a": b"1", "b/c": b"2", "d": b"3", "native/src": b"4", "same": b"5"})
        self.assertEqual((self.root / "old/native/target/lib").read_bytes(), b"built")
        self.assertEqual(same.stat().st_mtime, 1)

    @unittest.skipIf(sys.platform == "win32", "links need a privilege on Windows")
    def test_mirror_leaves_the_target_of_a_link_alone(self):
        self.put("mine/notes")
        self.put("new/a/b", b"1")
        (self.root / "old").mkdir()
        (self.root / "old/a").symlink_to(self.root / "mine")
        files.mirror(self.root / "new", self.root / "old")
        self.assertEqual((files.listed(self.root / "mine"), files.listed(self.root / "old")), ({"notes"}, {"a/b"}))

    def test_paths_past_the_windows_limit(self):
        name = "/".join(["long folder name" * 5] * 5) + "/a.swift"
        self.put(f"from/{name}", b"x")
        files.copy(self.root / "from", self.root / "to")
        files.mirror(self.root / "to", self.root / "mirror")
        self.assertEqual(files.listed(self.root / "mirror"), {name})
        for folder in ("from", "to", "mirror"):
            files.remove(files.extended(self.root / folder))
        self.assertEqual(os.listdir(self.root), [])

    @unittest.skipUnless(sys.platform == "win32", "Windows paths")
    def test_extended_paths_on_windows(self):
        self.assertEqual(str(files.extended("C:/a/../b")), "\\\\?\\C:\\b")
        self.assertEqual(str(files.extended("//server/share/a")), "\\\\?\\UNC\\server\\share\\a")
        self.assertEqual(files.extended(files.extended("C:/a")), files.extended("C:/a"))


class ArchiveTests(FolderTests):
    def test_unpacked_history_ignores_the_checkout_settings(self):
        self.git("init", "-q")
        self.put("Sources/deep/a.swift", b"a\nb\n")
        self.put("Other/b.swift", b"b\n")
        self.git("add", "Sources", "Other")
        self.git("commit", "-q", "-m", "first")
        self.git("config", "core.autocrlf", "true")
        self.put("out/tree.partial/left over", b"")
        files.unpack(self.root, "HEAD", self.root / "out/tree", "Sources")
        self.assertEqual(files.listed(self.root / "out"), {"tree/Sources/deep/a.swift"})
        self.assertEqual((self.root / "out/tree/Sources/deep/a.swift").read_bytes(), b"a\nb\n")

    def test_rename_waits_for_a_scanner_on_windows(self):
        self.put("from/a", b"a")
        busy = [PermissionError(), PermissionError(), None]
        with patch.object(Path, "rename", side_effect=busy) as rename, patch("time.sleep") as sleep, patch("sys.platform", "win32"), patch.object(files, "extended", Path):
            files.rename(self.root / "from", self.root / "to")
        self.assertEqual((rename.call_count, sleep.call_count), (3, 2))
        with patch.object(Path, "rename", side_effect=PermissionError()), patch("sys.platform", "linux"), self.assertRaises(PermissionError):
            files.rename(self.root / "from", self.root / "to")


class PatchTests(FolderTests):
    def test_sections_are_read_with_either_newline(self):
        second = SECTION.replace(b"one.swift", b"two.swift")
        self.assertEqual(files.sections((SECTION + second).replace(b"\n", b"\r\n")), {"one.swift": SECTION, "two.swift": second})
        with self.assertRaises(ValueError):
            files.sections(b"@@ -1 +1 @@\n-a\n+b\n")

    def test_hunk_applies_in_place_shifted_and_with_changed_context(self):
        self.assertEqual(files.applied(NUMBERS, SECTION), CHANGED)
        self.assertEqual(files.applied(b"zero\n" * 9 + NUMBERS, SECTION), b"zero\n" * 9 + CHANGED)
        self.assertEqual(files.applied(NUMBERS.replace(b"three", b"3"), SECTION), CHANGED.replace(b"three", b"3"))

    def test_change_at_an_end_of_the_file_stays_there(self):
        for old, new, moved in ((NUMBERS, NUMBERS + b"nine\n", NUMBERS + b"end\n"), (NUMBERS, b"zero\n" + NUMBERS, b"start\n" + NUMBERS)):
            self.put("base/a", old)
            self.put("tree/a", new)
            section = files.difference(self.root, "a", old, new)
            self.assertEqual(files.applied(old, section), new)
            with self.assertRaises(ValueError):
                files.applied(moved, section)

    def test_hunk_that_does_not_fit_is_refused(self):
        for text in (NUMBERS.replace(b"five", b"5"), CHANGED, b""):
            with self.assertRaises(ValueError):
                files.applied(text, SECTION)
        with self.assertRaises(ValueError):
            files.applied(NUMBERS, SECTION[:-8])

    def test_creation_refuses_an_existing_file(self):
        section = files.sections(stage.PATCH.read_bytes())["host/media/src/photo.rs"]
        photo = files.applied(None, section)
        self.assertTrue(photo)
        for content in (b"", photo, b"upstream\n"):
            with self.subTest(size=len(content)), self.assertRaises(ValueError):
                files.applied(content, section)

    def test_difference_applies_back(self):
        cases = {
            "edited": (NUMBERS, CHANGED),
            "added": (None, b"a\nb\n"),
            "removed": (b"a\nb\n", None),
            "added empty": (None, b""),
            "removed empty": (b"", None),
            "emptied": (b"a\n", b""),
            "filled": (b"", b"b\n"),
            "no final newline": (b"a\nb", b"a\nb\n"),
            "final newline dropped": (b"a\nb\n", b"a\nc"),
            "several hunks": (NUMBERS * 9, b"first\n" + (NUMBERS * 9).replace(b"seven", b"7", 8)),
            "words like headers": (b"-- a/x\n++ b/x\n", b"-- a/y\n++ b/y\n"),
        }
        for name, (old, new) in cases.items():
            with self.subTest(name):
                for side, data in (("base", old), ("tree", new)):
                    if data is not None:
                        self.put(f"{side}/{name}", data)
                section = files.difference(self.root, name, old, new)
                self.assertEqual(files.applied(old, files.sections(section)[name]), new)

    def test_binary_changes_are_refused(self):
        with self.assertRaises(ValueError):
            files.difference(self.root, "a.png", b"\0", b"\0\1")


class SaveTests(FolderTests):
    def save(self, recorded):
        target = self.put("client.patch", recorded)
        with patch.object(stage, "PATCH", target), patch.object(stage, "REPO", self.root), contextlib.redirect_stdout(io.StringIO()):
            stage.save(self.root / "base", self.root / "tree")
        return target.read_bytes()

    def test_recorded_sections_stay_byte_for_byte(self):
        self.put("base/one.swift", b"zero\n" + NUMBERS)
        self.put("tree/one.swift", b"zero\n" + CHANGED)
        self.assertEqual(self.save(SECTION), SECTION)
        self.assertEqual(self.save(SECTION.replace(b"\n", b"\r\n")), SECTION)

    def test_new_edits_are_recorded_and_undone_ones_dropped(self):
        self.put("base/one.swift", NUMBERS)
        self.put("tree/one.swift", NUMBERS)
        self.put("base/two.swift", NUMBERS)
        self.put("tree/two.swift", CHANGED.replace(b"\n", b"\r\n"))
        self.put("tree/Package.swift", b"ours")
        self.put("tree/Sources/ClientDownloads/ChatPhotoBatchWriter.swift", b"shared")
        self.put("tree/empty.swift")
        self.put("tree/.DS_Store", b"\0")
        found = files.sections(self.save(SECTION))
        self.assertEqual(list(found), ["empty.swift", "two.swift"])
        self.assertEqual(found["two.swift"].count(b"\n-"), 1)
        self.assertEqual(files.applied(NUMBERS, found["two.swift"]), CHANGED)

    def test_cargo_settings_are_not_an_edit_of_the_engine(self):
        self.assertTrue(stage.shimmed(".cargo/config.toml"))
        self.assertFalse(stage.shimmed("engine/.cargo/config.toml"))

    def test_patch_restores_the_tree(self):
        for side in ("base", "copy"):
            self.put(f"{side}/one.swift", NUMBERS)
            self.put(f"{side}/gone.swift", b"a\n")
            self.put(f"{side}/remove-empty.swift")
            self.put(f"{side}/clear.swift", b"value\n")
            self.put(f"{side}/fill.swift")
        self.put("tree/one.swift", CHANGED)
        self.put("tree/new/two.swift", b"b\n")
        self.put("tree/new/empty.swift")
        self.put("tree/clear.swift")
        self.put("tree/fill.swift", b"filled\n")
        recorded = self.save(b"")
        self.assertEqual(self.save(recorded), recorded)
        with patch.object(stage, "PATCH", self.root / "client.patch"):
            stage.patch(self.root / "copy")
        tree, copy = self.root / "tree", self.root / "copy"
        self.assertEqual(files.listed(copy), files.listed(tree))
        for name in files.listed(tree):
            self.assertEqual((copy / name).read_bytes(), (tree / name).read_bytes(), name)

    def test_failed_patch_leaves_the_previous_base_and_tree_together(self):
        self.put("base/one.swift", NUMBERS)
        self.put("tree/one.swift", CHANGED)
        for side in ("base", "tree"):
            self.put(f"{side}/other.swift", b"old\n")
        target = self.put("client.patch", SECTION)

        def build(base, cache):
            (base / "one.swift").write_bytes(b"incompatible\n")
            (base / "other.swift").write_bytes(b"new\n")

        with patch.object(stage, "PATCH", target), patch.object(stage, "build_base", build), patch("shutil.which", return_value="tool"), patch.object(sys, "argv", ["stage.py", str(self.root)]):
            with self.assertRaisesRegex(SystemExit, "does not apply to one.swift"):
                stage.main()
        self.assertEqual(self.save(target.read_bytes()), SECTION)

    def test_saving_without_a_staged_tree_is_refused(self):
        self.put("base/one.swift", NUMBERS)
        for folder in (self.root, self.root / "elsewhere"):
            with patch.object(sys, "argv", ["stage.py", str(folder), "--save"]), patch.object(stage, "save") as save, self.assertRaises(SystemExit) as refused:
                stage.main()
            self.assertIn("no staged tree", str(refused.exception))
            save.assert_not_called()
        self.assertFalse((self.root / "elsewhere").exists())

    def test_recorded_patch_is_readable(self):
        for name, section in files.sections(stage.PATCH.read_bytes()).items():
            with self.subTest(name):
                self.assertTrue(list(files.hunks(section)))


class IconTests(unittest.TestCase):
    def test_every_icon_has_a_drawing(self):
        self.assertEqual([icon["file"] for icon in stage.ICONS.values() if not stage.drawing(icon["file"]).is_file()], [])

    def test_the_newest_messages_button_has_its_arrow(self):
        icon = stage.ICONS["icon.chatNavigation.scroller"]
        self.assertEqual(icon["tint"], "palette.text")
        self.assertIn(b"M9.5 16l9 9 9-9", stage.drawing(icon["file"]).read_bytes())


class EngineTests(FolderTests):
    def stage(self, *names, arguments=("--engine",), recorded=b""):
        def build(base, cache):
            for name in names:
                (base / name).parent.mkdir(parents=True, exist_ok=True)
                (base / name).write_bytes(NUMBERS)

        with patch.object(stage, "PATCH", self.put("client.patch", recorded)), patch.object(stage, "build_engine", build), patch("shutil.which", return_value="tool"), patch.object(sys, "argv", ["stage.py", *arguments, str(self.root / "out")]), contextlib.redirect_stdout(io.StringIO()) as printed:
            stage.main()
        return printed.getvalue().strip()

    def test_engine_is_a_package_at_the_top_of_the_folder(self):
        names = {".cargo/config.toml", "Sources/TelegramCore/a.swift", "engine/crates/a.rs", "native/src/lib.rs"}
        for name in ("cache/generated.stamp", "tree/Package.swift", "notes.txt"):
            self.put(f"out/{name}", b"mine")
        self.assertEqual(self.stage(*names, "Sources/TelegramCore/old.swift"), str((self.root / "out").resolve()))
        self.put("out/.build/debug/a.o", b"built")
        self.put("out/native/target/release/a.a", b"built")
        self.stage(*names)
        self.assertEqual(files.listed(self.root / "out"), {*names, "Package.swift", "cache/generated.stamp", "tree/Package.swift", "notes.txt"})
        self.assertEqual({(self.root / "out" / name).read_bytes() for name in (".build/debug/a.o", "native/target/release/a.a")}, {b"built"})
        self.assertEqual(files.read(self.root / "out/Package.swift"), stage.engine_manifest(["TelegramCore"]))

    def test_folder_with_another_package_is_refused_untouched(self):
        for name, data in (("Package.swift", b"let package = Package(name: \"Mine\")\n"), ("Package.swift", files.read(stage.HERE / "Package.swift").encode()), ("Sources/main.swift", b"mine")):
            with self.subTest(name=name, data=data):
                self.put(f"out/{name}", data)
                with self.assertRaisesRegex(SystemExit, "choose another folder"):
                    self.stage(".cargo/config.toml", "Sources/a.swift", "engine/a.rs", "native/a.rs")
                self.assertEqual({name: (self.root / "out" / name).read_bytes() for name in files.listed(self.root / "out")}, {name: data})
                files.remove(self.root / "out")

    def test_engine_takes_only_its_part_of_the_patch(self):
        engine = SECTION.replace(b"one.swift", b"Sources/Postbox/one.swift")
        added = files.difference(self.root, "Sources/Postbox/new/two.swift", None, b"b\n")
        client = SECTION.replace(b"one.swift", b"Sources/ClientApp/one.swift") + SECTION.replace(b"one.swift", b"host/gpui/one.swift")
        self.stage(".cargo/config.toml", "Sources/Postbox/one.swift", "engine/crates/a.rs", "native/a.rs", recorded=engine + added + client)
        self.assertEqual((self.root / "out/Sources/Postbox/one.swift").read_bytes(), CHANGED)
        self.assertEqual((self.root / "out/Sources/Postbox/new/two.swift").read_bytes(), b"b\n")
        self.assertFalse((self.root / "out/host").exists() or (self.root / "out/Sources/ClientApp").exists())
        with self.assertRaisesRegex(SystemExit, "does not apply to Sources/Postbox/one.swift"):
            self.stage(".cargo/config.toml", "Sources/Postbox/other.swift", "engine/crates/a.rs", "native/a.rs", recorded=engine)

    def test_engine_and_save_exclude_each_other(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.stage(arguments=("--engine", "--save"))

    def test_manifest_has_every_engine_module_the_packages_take(self):
        shims = {shim.name for shim in (stage.HERE / "Shims").iterdir() if shim.is_dir()} - stage.CLIENT_SHIMS
        modules = shims | set(stage.SWIFT_SOURCES) | {Path(name).name for name in stage.TREES if name.startswith("Sources/")} | {"FlatSerialization", "LeanSyncCoreC", "TelegramApi"}
        text = stage.engine_manifest(modules)
        self.assertEqual(set(re.findall(r'"(\w+)"', text.partition(stage.ENGINE_MODULES)[2].partition("]")[0])), modules)
        targets = set(re.findall(r'^        (?:module\(|\.target\(\s*name: )"(\w+)"', text, re.M))
        self.assertEqual(modules - targets, set())
        needed = {name for module, names in re.findall(r'^        module\("(\w+)", \[(.*?)\]', text, re.M | re.S) if module in modules for name in re.findall(r'"(\w+)"', names)}
        self.assertEqual(needed - modules, set())
        self.assertIn(f'let servicesPackage = "{(stage.PACKAGES / "PlatformServices").resolve().as_posix()}"\n', text)
        for package in ("FoundationUtils", "InAppSettings", "Localization", "SharedCore", "TelegramMediaResources", "ThemeSettings"):
            manifest = files.read(stage.PACKAGES / package / "Package.swift")
            listed = re.search(r"let engineModules = \[(.*?)\]", manifest, re.S)
            used = set(re.findall(r'name: "(\w+)", package: (?:portableOnly \? )?"TelegramEngine"', manifest)) | set(re.findall(r'"(\w+)"', listed.group(1) if listed else ""))
            with self.subTest(package):
                self.assertTrue(used)
                self.assertEqual(used - modules, set())


class CredentialTests(unittest.TestCase):
    PUBLIC = 'static var apiId: Int32 {\n Int32(environment("TELEGRAM_API_ID")) ?? 9 }\nstatic var apiHash: String {\n environment("TELEGRAM_API_HASH") }'

    def test_public_checkout_reads_the_environment(self):
        self.assertEqual(stage.credentials(self.PUBLIC, {"TELEGRAM_API_ID": "17", "TELEGRAM_API_HASH": "abc"}), ["17", "abc"])
        with contextlib.redirect_stderr(io.StringIO()) as warning:
            self.assertEqual(stage.credentials(self.PUBLIC, {}), ["9", ""])
        self.assertIn("--sample", warning.getvalue())

    def test_values_in_the_source_win(self):
        source = 'static var apiId: Int32 {\n return 5 }\nstatic var apiHash: String {\n return "abc" }'
        self.assertEqual(stage.credentials(source, {"TELEGRAM_API_ID": "17"}), ["5", "abc"])

    def test_unusable_values_are_refused(self):
        for environment in ({"TELEGRAM_API_ID": "x"}, {"TELEGRAM_API_HASH": 'a"b'}):
            with self.assertRaises(SystemExit):
                stage.credentials(self.PUBLIC, environment)


class SchemeTests(FolderTests):
    def setUp(self):
        super().setUp()
        self.seen = []
        (self.root / "cache/generator").mkdir(parents=True)

    def generate(self, emit=True):
        def run(*command, **options):
            if "--show-bin-path" in command:
                return subprocess.CompletedProcess(command, 0, stdout=f"{self.root}\n")
            if command[0] != "swift":
                self.seen.append(command[1].read_bytes())
                if emit:
                    (command[2] / "Api.swift").write_bytes(b"api")
                    (command[2] / "Api1.swift").write_bytes(b"types")

        with patch.object(stage, "SUB", self.root / "sources"), patch.object(stage, "run", run):
            return stage.generated_api(self.root / "cache")[0]

    def test_generator_gets_unix_newlines_and_runs_once_per_scheme(self):
        for data in (b"a = A;\r\nb = B;\r\n", b"a = A;\nb = B;\n", b"c = C;\n"):
            self.put("sources/TelegramApi/swift_scheme.tl", data)
            self.generate()
        self.assertEqual(self.seen, [b"a = A;\nb = B;\n", b"c = C;\n"])

    def test_generator_without_output_is_retried(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        with self.assertRaisesRegex(SystemExit, "SwiftTL"):
            self.generate(emit=False)
        self.assertEqual((self.generate() / "Api.swift").read_bytes(), b"api")

    def test_api_is_regenerated_when_cached_sources_are_missing_or_empty(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        output = self.generate()
        for path in (output / "Api.swift", output):
            with self.subTest(path):
                files.remove(path)
                self.assertEqual(files.listed(self.generate()), {"Api.swift", "Api1.swift"})
        for contents in (b"", b"ap"):
            self.put("cache/api/Api.swift", contents)
            self.assertEqual((self.generate() / "Api.swift").read_bytes(), b"api")


class ToolTests(FolderTests):
    def test_missing_tool_is_named_before_any_work(self):
        with patch.object(sys, "argv", ["stage.py", str(self.root / "out")]), patch("shutil.which", side_effect=lambda name: name if name == "git" else None), self.assertRaises(SystemExit) as refused:
            stage.main()
        self.assertIn("swift is not on PATH", str(refused.exception))
        self.assertFalse((self.root / "out").exists())

    @unittest.skipIf(sys.platform == "win32", "starts a shell script")
    def test_downloaded_tool_is_the_program_and_not_a_folder_of_that_name(self):
        folder = f"lean-{generated.LEAN}/release"
        for name in ("include", "lib", "share", "src"):
            self.put(f"{folder}/{name}/lean/Init.lean")
        program = self.put(f"{folder}/bin/lean", f"#!/bin/sh\necho 'Lean (version {generated.LEAN}, x86_64, Release)'\n".encode())
        with patch.dict(os.environ, {"LEAN_TOOLCHAIN": ""}), patch("shutil.which", return_value=None), patch.object(Path, "home", return_value=self.root):
            self.assertEqual(generated.tool("lean", self.root), program)
            program.write_text(f"#!/bin/sh\necho 'Lean (version {generated.LEAN}-rc1, x86_64, Release)'\n")
            with self.assertRaises(SystemExit):
                generated.tool("lean", self.root)


class GeneratedTests(FolderTests):
    def test_missing_outputs_invalidate_the_generated_sources_cache(self):
        cache = self.root / "cache"
        cache.mkdir()
        names = ("SyncCore/src/Core.c", "SyncCore/src/Other.c", "SyncCore/include/Core.h", "TelegramCore/SyncCoreBindings.swift", "Postbox/SyncIndexBindings.swift")

        def generate(output):
            for name in names:
                (output / name).parent.mkdir(parents=True, exist_ok=True)
                (output / name).write_bytes(b"core")

        def flat(models, cache, output):
            (output / "Model_generated.swift").write_bytes(b"flat")

        with patch.object(generated, "flat_serialization", flat), patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = generate
            output = generated.generated_sources(self.root, cache)
            generated.generated_sources(self.root, cache)
            core.assert_called_once()
            expected = {*names, "FlatSerialization/Model_generated.swift"}
            for name in ("FlatSerialization", *names, "."):
                with self.subTest(name):
                    files.remove(output / name)
                    generated.generated_sources(self.root, cache)
                    self.assertEqual(files.listed(output), expected)
            for name in sorted(expected):
                with self.subTest(empty=name):
                    self.put(f"cache/generated/{name}")
                    generated.generated_sources(self.root, cache)
                    self.assertTrue((output / name).read_bytes())

    def test_inputs_are_the_same_with_either_newline(self):
        self.put("unix/a.lean", b"a\nb\n")
        self.put("windows/a.lean", b"a\r\nb\r\n")
        self.assertEqual(generated.fingerprint(self.root / "unix"), generated.fingerprint(self.root / "windows"))
        self.put("windows/a.lean", b"a\r\nc\r\n")
        self.assertNotEqual(generated.fingerprint(self.root / "unix"), generated.fingerprint(self.root / "windows"))

    def test_download_with_another_checksum_is_refused(self):
        for host in ("Windows", "Linux-x86_64"):
            system, _, machine = host.partition("-")
            address = self.put("archive.zip", b"changed").as_uri()
            with patch.dict(generated.DOWNLOADS["flatc"], {host: (address, "0" * 64)}), patch("platform.system", return_value=system), patch("platform.machine", return_value=machine or "AMD64"):
                with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as refused:
                    generated.download("flatc", self.root / "cache")
                self.assertIn("checksum", str(refused.exception))
                self.assertEqual(files.listed(self.root / "cache"), set())

    def test_missing_download_names_the_tool(self):
        with patch("platform.system", return_value="Darwin"), self.assertRaises(SystemExit) as refused:
            generated.download("lean", self.root)
        self.assertIn("put it on PATH", str(refused.exception))


if __name__ == "__main__":
    unittest.main()
