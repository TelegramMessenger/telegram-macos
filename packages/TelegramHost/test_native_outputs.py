import json
import os
import plistlib
import tempfile
import time
import unittest
from pathlib import Path
from threading import Barrier
from types import SimpleNamespace
from unittest.mock import patch

import build
import unchanged


class NativeOutputTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(temporary.cleanup)
        base = Path(temporary.name).resolve()
        self.root, self.engine, self.scratch = base / "checkout", base / "engine", base / "scratch"
        self.rust = self.root / "rust"
        self.archive, self.target = self.rust / "app/build/loom_bridge.lib", self.rust / "target/release/intermediate"
        self.source = self.rust / "app/src/lib.rs"
        self.lock = self.rust / "Cargo.lock"
        self.window = self.root / "packages/Loom/Devkit/gpui"
        self.skins = self.root / "skins/OfficialSkins"
        for folder in (self.source.parent, self.window, self.skins, self.engine, self.scratch):
            folder.mkdir(parents=True, exist_ok=True)
        self.source.write_text("one")
        self.lock.write_text("locked")
        self.program = self.scratch / "Telegram.exe"
        self.program.write_bytes(b"fixture")
        self.program.chmod(0o755)
        self.record = self.scratch / "last.json"
        self.options = SimpleNamespace(services=None, configuration="debug", sample_account=False)
        patches = patch.multiple(build, ROOT=self.root, WINDOW=self.window,
                                 LIBRARY=self.window / "target/release",
                                 WINDOW_WITH_APP=self.rust / "window/Cargo.toml",
                                 SYSTEM_HEADERS=base / "no-system-headers",
                                 OFFICIAL_SKINS=self.skins, run=lambda *a, **k: "fixture compiler version")
        patches.start()
        self.addCleanup(patches.stop)

    def settled(self, fingerprint):
        previous = fingerprint()
        for _ in range(10):
            time.sleep(0.02)
            current = fingerprint()
            if current == previous:
                return current
            previous = current
        self.fail("fixture fingerprint did not settle")

    def inputs(self):
        return self.settled(lambda: build.inputs(self.options, self.engine, self.scratch))

    def test_external_bridge_is_part_of_the_whole_build_key(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, LOOM_RUST_LIBRARY=folder):
            archive = Path(folder) / ("loom_bridge.lib" if build.SYSTEM == "Windows" else "libloom_bridge.a")
            archive.write_bytes(b"one")
            before = self.inputs()
            self.assertIsNotNone(before)
            archive.write_bytes(b"two")
            self.assertNotEqual(self.inputs(), before)
            archive.unlink()
            self.assertIsNone(self.inputs())

    def generated(self):
        for path in (self.archive, self.target):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"generated")

    def record_build(self, before):
        outputs = build.native_builds(self.engine)
        self.settled(lambda: unchanged.footprint(outputs))
        unchanged.finish(self.record, before, outputs, self.program)

    def test_windows_cached_media_needs_the_runtime_dll_as_well_as_the_import_library(self):
        with patch.object(build, "SYSTEM", "Windows"), patch.object(build.stamp, "digest", return_value="sources"):
            for script, name, sources, _ in build.MEDIA_LIBRARIES:
                with self.subTest(name=name):
                    inside = "windows" if name == "tinyasr" else ""
                    folder = (self.root / "core-xprojects" / script).parent / "build" / inside
                    folder.mkdir(parents=True)
                    library, runtime = folder / (name + ".lib"), folder / (name + ".dll")
                    library.touch()
                    runtime.touch()
                    build.stamp.finish(folder, "sources")
                    self.assertTrue(build.rust_library(script, name, sources, inside=inside, build=False))
                    later = (folder / build.stamp.NAME).stat().st_mtime_ns + 2_000_000_000
                    os.utime(runtime, ns=(later, later))
                    self.assertFalse(build.rust_library(script, name, sources, inside=inside, build=False))
                    runtime.unlink()
                    self.assertFalse(build.rust_library(script, name, sources, inside=inside, build=False))
                    with patch.object(build, "bash", side_effect=lambda *_: runtime.write_bytes(b"rebuilt")) as rebuild:
                        build.rust_library(script, name, sources, inside=inside)
                        rebuild.assert_called_once_with(script)
                    build.place(runtime, self.scratch)
                    self.assertEqual((self.scratch / runtime.name).read_bytes(), b"rebuilt")
                    self.assertTrue(build.rust_library(script, name, sources, inside=inside, build=False))

    def test_static_rust_libraries_do_not_need_a_runtime_dll(self):
        with patch.object(build.stamp, "digest", return_value="sources"):
            for system, script, name, filename in (("Windows", build.BRIDGE[0], "loom_bridge", "loom_bridge.lib"),
                                                   ("Linux", "tlottie/build.sh", "tlottie", "libtlottie.a")):
                with self.subTest(system=system), patch.object(build, "SYSTEM", system):
                    folder = (self.root / "core-xprojects" / script).parent.resolve() / "build"
                    folder.mkdir(parents=True)
                    (folder / filename).touch()
                    build.stamp.finish(folder, "sources")
                    if script == build.BRIDGE[0]:
                        self.assertFalse(build.rust_library(script, name, "", build=False))
                        build.stamp.finish(folder, "sources", "bridge-v1:" + "a" * 64)
                    self.assertTrue(build.rust_library(script, name, "", build=False))

    def test_window_metadata_filters_native_mac_and_linux_dependencies(self):
        (self.window / "Cargo.lock").write_text("locked")
        build.WINDOW_WITH_APP.parent.mkdir()
        explicit = "x86_64-apple-darwin"
        folder = build.LIBRARY.parent / "native" / "release"
        folder.mkdir(parents=True)
        for system, target, expected in (("Darwin", None, "host-tuple"), ("Darwin", explicit, None),
                                         ("Linux", None, "host-tuple"), ("Windows", None, None)):
            library = folder / {"Linux": "libloom_gpui.so", "Windows": "loom_gpui.dll", "Darwin": "libloom_gpui.dylib"}[system]
            library.touch()
            artifact = json.dumps({"reason": "compiler-artifact", "manifest_path": str(build.WINDOW_WITH_APP), "filenames": [str(library)]})
            environment = {"CARGO_BUILD_TARGET": target} if target else {}
            with self.subTest(system=system, target=target), patch.dict(os.environ, environment, clear=True), \
                 patch.object(build, "SYSTEM", system), patch.object(build, "run", return_value=artifact) as run:
                self.assertEqual(build.window_library(2), folder)
                metadata, rustc = run.call_args_list
                flags = ("--filter-platform", expected) if expected else ()
                self.assertEqual(metadata.args, ("cargo", "metadata", "--format-version", "1", "--manifest-path", build.WINDOW_WITH_APP, *flags))
                self.assertEqual(rustc.args[:3], ("cargo", "rustc", "--locked"))

    def test_mac_bundle_copies_the_selected_window_over_a_stale_flat_build(self):
        selected = build.LIBRARY.parent / "aarch64-apple-darwin/release"
        for folder in (build.LIBRARY, selected, self.root / "Telegram-Mac", self.root / "Telegram.xcodeproj",
                       self.scratch / "en.lproj", self.scratch / "Assets.xcassets"):
            folder.mkdir(parents=True)
        (self.root / "Telegram-Mac/Info.plist").write_bytes(plistlib.dumps({}))
        (self.root / "Telegram.xcodeproj/project.pbxproj").write_text("MARKETING_VERSION = 1.0;")
        (build.LIBRARY / "libloom_gpui.dylib").write_bytes(b"stale")
        (selected / "libloom_gpui.dylib").write_bytes(b"current")
        with patch.object(build.mac, "run"), patch.object(build.mac.subprocess, "check_output", return_value="27.0"), patch.object(Path, "symlink_to"):
            app = build.mac.bundle(self.root, self.scratch, selected, [], "release", None)
        self.assertEqual((app / "Contents/Frameworks/libloom_gpui.dylib").read_bytes(), b"current")

    def test_compiler_versions_and_the_source_scan_can_run_together(self):
        ready = Barrier(3, timeout=5)

        def version(tool, flag, output):
            ready.wait()
            return tool

        def sources(*args):
            ready.wait()
            return "sources"

        with patch.object(unchanged, "footprint", return_value="sources"):
            expected = unchanged.inputs([], [], str(self.scratch), "debug", False, ["swift", "rustc"])
        with patch.object(build, "run", version), patch.object(unchanged, "footprint", sources):
            self.assertEqual(build.inputs(self.options, self.engine, self.scratch), expected)

    def test_unreadable_sources_do_not_hide_a_missing_compiler(self):
        def version(tool, flag, output):
            if tool == "rustc":
                raise FileNotFoundError(tool)
            return tool

        with patch.object(unchanged, "footprint", side_effect=PermissionError), patch.object(build, "run", version):
            with self.assertRaises(FileNotFoundError):
                build.inputs(self.options, self.engine, self.scratch)

    def test_changing_either_compiler_invalidates_the_record(self):
        versions = {"swift": "Swift 6", "rustc": "Rust 1"}
        with patch.object(build, "run", lambda tool, flag, output: versions[tool]):
            self.record_build(self.inputs())
            self.assertEqual(unchanged.program(self.record, self.inputs()), str(self.program))
            for tool in versions:
                with self.subTest(tool=tool):
                    with patch.dict(versions, {tool: "new"}):
                        self.assertIsNone(unchanged.program(self.record, self.inputs()))

    def test_only_the_engine_cache_directory_date_can_change_when_restaging(self):
        cache = self.engine / "cache"
        cache.mkdir()
        marker = cache / "unfinished"
        package = self.engine / "Package.swift"
        package.write_text("one")
        os.utime(cache, (1, 1))
        self.record_build(self.inputs())
        marker.touch()
        self.assertIsNone(unchanged.program(self.record, self.inputs()))
        marker.unlink()
        self.assertEqual(unchanged.program(self.record, self.inputs()), str(self.program))
        package.write_text("two")
        self.assertIsNone(unchanged.program(self.record, self.inputs()))

    def test_first_native_build_does_not_change_source_fingerprint(self):
        before = self.inputs()
        self.assertIsNotNone(before)
        self.generated()
        self.assertEqual(self.inputs(), before)
        self.record_build(before)
        self.assertEqual(unchanged.program(self.record, self.inputs()), str(self.program))

    def test_generated_files_are_checked_as_outputs_not_inputs(self):
        self.generated()
        before = self.inputs()
        self.record_build(before)
        self.assertEqual(unchanged.program(self.record, before), str(self.program))
        self.archive.write_bytes(b"changed output")
        self.assertEqual(self.inputs(), before)
        self.assertIsNone(unchanged.program(self.record, self.inputs()))
        self.record_build(before)
        self.target.unlink()
        self.assertEqual(self.inputs(), before)
        self.assertIsNone(unchanged.program(self.record, self.inputs()))

    def test_external_client_archive_is_a_link_input_not_a_source_directory(self):
        outside = self.root.parent / "external library"
        outside.mkdir()
        for system, name in (("Linux", "libclient_native.a"), ("Darwin", "libclient_native.a"),
                             ("Windows", "client_native.lib")):
            with self.subTest(system=system), patch.object(build, "SYSTEM", system), \
                    patch.dict(os.environ, CLIENT_NATIVE_LIBRARY=str(outside)):
                archive = outside / name
                archive.write_bytes(b"first!")
                initial = self.inputs()
                self.assertIsNotNone(initial)
                self.record_build(initial)
                self.assertEqual(unchanged.program(self.record, self.inputs()), str(self.program))
                (outside / "unrelated.txt").write_text("no effect")
                self.assertEqual(self.inputs(), initial)
                time = archive.stat().st_mtime_ns
                archive.write_bytes(b"second")
                os.utime(archive, ns=(time, time))
                changed = self.inputs()
                self.assertIsNotNone(changed)
                self.assertNotEqual(changed, initial)
                self.assertIsNone(unchanged.program(self.record, changed))
                self.record_build(changed)
                self.assertEqual(unchanged.program(self.record, self.inputs()), str(self.program))
                archive.unlink()
                self.assertIsNone(self.inputs())

    def test_rust_source_lock_and_new_file_are_still_inputs(self):
        self.generated()
        before = self.inputs()
        self.source.write_text("longer source")
        changed = self.inputs()
        self.assertNotEqual(before, changed)
        self.lock.write_text("a new lock")
        relocked = self.inputs()
        self.assertNotEqual(changed, relocked)
        (self.source.parent / "new.rs").write_text("new")
        self.assertNotEqual(relocked, self.inputs())
        self.record_build(relocked)
        self.assertIsNone(unchanged.program(self.record, self.inputs()))


if __name__ == "__main__":
    unittest.main()
