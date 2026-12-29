import os
import re
import shlex
import sys
import tempfile
import unittest
from contextlib import ExitStack
from types import SimpleNamespace
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ffmpeg_windows as windows
import calls
import calls_windows


class FFmpegWindowsTests(unittest.TestCase):
    headers = [f"include/lib{name}/{name}.h" for name in ("avformat", "avcodec", "swresample", "avutil")]
    archives = [f"lib/{name}" for libraries in windows.LIBRARIES.values() for name in libraries.values()]

    def licence_sources(self, output):
        for path in calls.FFMPEG_LICENCES.values():
            file = output / "build" / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.touch()

    def setUp(self):
        self.mac = windows.PINS["ffmpeg"].read_text()

    def ready_outputs(self, output):
        for name in self.headers + self.archives:
            path = output / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"fixture")

    def test_it_has_every_decoder_of_the_mac(self):
        flags = shlex.split(windows.components(self.mac))
        names = {kind: set(value.split(",")) for kind, value in (flag.removeprefix("--enable-").split("=") for flag in flags)}
        self.assertEqual(set(names), set(windows.COMPONENTS))
        for kind in windows.COMPONENTS:
            mac = set(re.search(rf"--enable-{kind}=(\S+)", self.mac)[1].split(","))
            self.assertEqual({windows.WITHOUT_APPLE.get(name, name) for name in mac}, names[kind])
        self.assertFalse([name for name in set().union(*names.values()) if name.endswith("_at") or "videotoolbox" in name])

    def test_a_copy_has_unix_line_endings_and_the_same_binary_files(self):
        with tempfile.TemporaryDirectory() as folder:
            source, target = Path(folder, "source"), Path(folder, "target")
            (source / "inside").mkdir(parents=True)
            (source / ".git").write_text("gitdir")
            (source / "inside/configure").write_bytes(b"#!/bin/sh\r\nexit 0\r\n")
            (source / "clip.bin").write_bytes(b"\0\r\n\1")
            windows.copy(source, target)
            self.assertEqual((target / "inside/configure").read_bytes(), b"#!/bin/sh\nexit 0\n")
            self.assertEqual((target / "clip.bin").read_bytes(), b"\0\r\n\1")
            self.assertFalse((target / ".git").exists())

    def test_every_recipe_has_its_libraries_and_headers(self):
        self.assertEqual(set(windows.RECIPES), set(windows.LIBRARIES))
        self.assertEqual(set(windows.RECIPES), set(windows.HEADERS))
        known = {"jobs": 4, "output": "C:/out", "c": windows.C_FLAGS, "components": windows.components(self.mac)}
        for arch in ("x64", "arm64"):
            for line in windows.recipes(arch)["ffmpeg"] + windows.recipes(arch)["vpx"]:
                self.assertIn(shlex.split(line.format(**known))[0], windows.TOOLS)

    def test_arm64_differs_only_in_the_processor(self):
        x64, arm64 = windows.recipes("x64"), windows.recipes("arm64")
        self.assertEqual(set(x64), set(arm64))
        self.assertEqual({name for name in x64 if x64[name] != arm64[name]}, {"vpx", "opus", "ffmpeg"})
        self.assertFalse([line for lines in arm64.values() for line in lines if re.search("x86|nasm|win64 ", line)])
        self.assertEqual(shlex.split(x64["ffmpeg"][0].replace("=x86_64", "=aarch64")), shlex.split(arm64["ffmpeg"][0]))

    def test_it_encodes_films_and_sounds(self):
        flags = shlex.split(windows.RECIPES["ffmpeg"][0])
        self.assertIn("--enable-encoder=aac,libopenh264", flags)
        used = {name for name in windows.RECIPES if f"--enable-lib{name}" in flags}
        self.assertEqual(used, set(windows.RECIPES) - {"ffmpeg"})
        for name in used:
            self.assertIn(f"-l{name}", re.search(rf"--libs\*{name}\*\) (.*) ;;", windows.PKG_CONFIG)[1])
            self.assertEqual(list(windows.LIBRARIES[name].values()), [f"{name}.lib"])

    def test_the_graphics_card_decodes_h264_hevc_and_av1(self):
        flags = shlex.split(windows.RECIPES["ffmpeg"][0])
        self.assertIn("--enable-d3d11va", flags)
        chosen = next(flag for flag in flags if flag.startswith("--enable-hwaccel=")).split("=")[1].split(",")
        self.assertEqual(sorted(chosen), sorted(f"{codec}_{kind}" for codec in ("h264", "hevc", "av1") for kind in ("d3d11va", "d3d11va2")))

    def test_a_build_interrupted_after_avutil_h_is_rebuilt(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            source, output = root / "source", root / "output"
            for name in ("avformat", "avcodec", "swresample", "avutil"):
                directory = source / f"lib{name}"
                directory.mkdir(parents=True)
                (directory / f"{name}.lib").write_bytes(b"library")
                (directory / f"{name}.h").write_text("header")
            (source / "libavutil/zz_after.h").write_text("another header")
            real_build, real_copy = windows.build, windows.shutil.copy

            def build(name, *args):
                if name == "ffmpeg":
                    real_build(name, *args)
                    self.licence_sources(output)

            def copy_then_stop(source, target, *args, **kwargs):
                result = real_copy(source, target, *args, **kwargs)
                if Path(source).name == "avutil.h":
                    raise InterruptedError("stopped after copying the ready header")
                return result

            with patch.object(windows.sys, "platform", "win32"), patch.object(windows.sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", "x64", "--jobs", "1"]), \
                    patch.object(windows, "TREES", {"ffmpeg": source}), patch.object(windows, "digests", return_value=("known",)), \
                    patch.object(windows, "visual_studio"), patch.object(windows, "clean_environment", return_value={"PATH": ""}), \
                    patch.object(windows, "compilers", return_value={}), patch.object(windows, "recipes", return_value={"ffmpeg": []}), \
                    patch.object(windows.shutil, "which", return_value=str(root / "tool")), patch.object(windows, "build", build), patch("builtins.print"), patch.dict(os.environ):
                with patch.object(windows.shutil, "copy", copy_then_stop), self.assertRaises(InterruptedError):
                    windows.main()
                self.assertTrue((output / "include/libavutil/avutil.h").is_file())
                self.assertTrue((output / windows.stamp.UNFINISHED).is_file())
                self.assertFalse((output / windows.stamp.NAME).exists())
                partial = output / "build/temporary/partial"
                partial.touch()
                windows.main()
                self.assertFalse(partial.exists())
                self.assertFalse((output / windows.stamp.UNFINISHED).exists())
                self.assertEqual(windows.stamp.saved(output), ["known"])
                self.assertEqual((output / "include/libavutil/zz_after.h").read_text(), "another header")

    def toolchain(self, folder, arch, *, swift=True, missing_swift_tool=None, target="aarch64-pc-windows-msvc"):
        studio, swift_bin, git = (folder.resolve() / name for name in ("VisualStudio", "Swift", "Git"))
        for directory in (studio, swift_bin, git / "cmd", git / "usr/bin"):
            directory.mkdir(parents=True)
        for directory, names in ((studio, windows.TOOLS), (swift_bin, ("swiftc", "clang", "clang-cl")), (git / "cmd", ("git",)), (git / "usr/bin", ("perl", "sh"))):
            if directory == swift_bin and not swift:
                continue
            for name in names:
                if directory != swift_bin or name != missing_swift_tool:
                    (directory / (name + ".exe")).touch()
        path = ";".join(str(directory) for directory in (studio, swift_bin, git / "cmd"))
        output = folder / "output"
        commands, builds = [], []
        def which(name, path=None):
            for directory in (path or os.environ["PATH"]).split(";"):
                found = Path(directory) / (name + ".exe")
                if found.is_file():
                    return str(found)
            return None
        def probe(name, flag, *, env, **options):
            self.assertFalse(builds)
            commands.append((name, flag, env["PATH"], os.environ["PATH"]))
            return SimpleNamespace(stdout=target if name == "clang" else f"Target: {target}\n")
        def build(name, destination, known, env, actual_arch):
            compilers = [Path(which(tool, env["PATH"])).parent for tool in ("clang", "clang-cl")]
            builds.append((name, actual_arch, env["PATH"], os.environ["PATH"], compilers))
            for library in windows.LIBRARIES[name].values():
                (destination / "lib" / library).write_bytes(b"fixture")
            if name == "ffmpeg":
                for name in self.headers:
                    header = destination / name
                    header.parent.mkdir(parents=True, exist_ok=True)
                    header.write_bytes(b"fixture")
                self.licence_sources(destination)
        stack = ExitStack()
        self.addCleanup(stack.close)
        for replacement in (
            patch.object(sys, "platform", "win32"),
            patch.object(sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", arch, "--jobs", "1"]),
            patch.object(os, "pathsep", ";"),
            patch.dict(os.environ, {"PATH": str(studio)}),
            patch.object(windows, "visual_studio", return_value={"PATH": path}),
            patch.object(windows, "digests", return_value=("new",)),
            patch.object(calls_windows, "unix_path", return_value="/repo/perl"),
            patch.object(calls_windows, "run", side_effect=probe),
            patch.object(windows.shutil, "which", side_effect=which),
            patch.object(windows, "build", side_effect=build),
            patch("builtins.print"),
        ):
            stack.enter_context(replacement)
        return stack, output, swift_bin, git / "usr/bin", commands, builds

    def test_fresh_build_selects_swift_tools_and_native_arm64_before_building(self):
        for arch in ("x64", "arm64"):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as folder:
                stack, output, swift, unix, commands, builds = self.toolchain(Path(folder), arch)
                with stack:
                    windows.main()
                    self.assertEqual(len(builds), 5)
                    self.assertEqual({name for name, *_ in builds}, set(windows.RECIPES))
                    self.assertTrue(all(actual_arch == arch for _, actual_arch, *_ in builds))
                    self.assertTrue(all(compilers == [swift, swift] for *_, compilers in builds), builds)
                    for _, _, child, parent, _ in builds:
                        self.assertEqual(child, parent)
                        self.assertEqual(Path(child.split(";")[0]), swift)
                        self.assertIn(str(unix), child.split(";"))
                    expected = [("clang", "-dumpmachine"), ("clang-cl", "--version")] if arch == "arm64" else []
                    self.assertEqual([(name, flag) for name, flag, *_ in commands], expected)
                    self.assertTrue(all(child == parent == builds[0][2] for _, _, child, parent in commands))

    def test_missing_swift_fails_before_replacing_the_previous_build(self):
        with tempfile.TemporaryDirectory() as folder:
            stack, output, _, _, commands, builds = self.toolchain(Path(folder), "x64", swift=False)
            with stack:
                output.mkdir()
                (output / windows.stamp.NAME).write_text("old")
                (output / "keep").write_text("old files")
                with self.assertRaisesRegex(SystemExit, "Swift for Windows toolchain"):
                    windows.main()
                self.assertEqual((output / "keep").read_text(), "old files")
                self.assertEqual(windows.stamp.saved(output), ["old"])
                self.assertEqual(commands, [])
                self.assertEqual(builds, [])

    def test_incomplete_swift_clang_pair_never_falls_back_to_visual_studio(self):
        for arch in ("x64", "arm64"):
            for missing in ("clang", "clang-cl"):
                with self.subTest(arch=arch, missing=missing), tempfile.TemporaryDirectory() as folder:
                    stack, output, _, _, commands, builds = self.toolchain(Path(folder), arch, missing_swift_tool=missing)
                    with stack:
                        output.mkdir()
                        (output / windows.stamp.NAME).write_text("old")
                        (output / "keep").write_text("old files")
                        with self.assertRaisesRegex(SystemExit, "clang and clang-cl from the Swift for Windows toolchain"):
                            windows.main()
                        self.assertEqual((output / "keep").read_text(), "old files")
                        self.assertEqual(windows.stamp.saved(output), ["old"])
                        self.assertEqual(commands, [])
                        self.assertEqual(builds, [])

    def test_wrong_arm64_target_fails_before_replacing_the_previous_build(self):
        with tempfile.TemporaryDirectory() as folder:
            stack, output, _, _, commands, builds = self.toolchain(Path(folder), "arm64", target="x86_64-pc-windows-msvc")
            with stack:
                output.mkdir()
                (output / windows.stamp.NAME).write_text("old")
                (output / "keep").write_text("old files")
                with self.assertRaisesRegex(SystemExit, "native ARM64 Swift clang and clang-cl"):
                    windows.main()
                self.assertEqual((output / "keep").read_text(), "old files")
                self.assertEqual(windows.stamp.saved(output), ["old"])
                self.assertEqual(len(commands), 2)
                self.assertEqual(builds, [])

    def test_current_build_does_not_query_or_require_a_toolchain(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "output"
            self.ready_outputs(output)
            (output / windows.stamp.NAME).write_text("known")
            self.licence_sources(output)
            with patch.object(sys, "platform", "win32"), patch.object(sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", "arm64"]), \
                    patch.object(windows, "digests", return_value=("known",)), patch.object(windows, "visual_studio") as studio:
                windows.main()
                studio.assert_not_called()
            self.assertEqual(windows.stamp.saved(output), ["known"])

    def test_a_completed_cache_with_a_damaged_library_or_header_is_rebuilt(self):
        for arch in ("x64", "arm64"):
            for name in self.headers + self.archives:
                for damage in ("missing", "empty", "directory"):
                    with self.subTest(arch=arch, name=name, damage=damage), tempfile.TemporaryDirectory() as folder:
                        stack, output, _, _, _, builds = self.toolchain(Path(folder), arch)
                        self.ready_outputs(output)
                        (output / windows.stamp.NAME).write_text("new")
                        self.licence_sources(output)
                        calls.publish_ffmpeg_licences(output, "new")
                        damaged = output / name
                        damaged.unlink()
                        if damage == "empty":
                            damaged.touch()
                        elif damage == "directory":
                            damaged.mkdir()
                        with stack:
                            windows.main()
                            with patch.object(windows, "visual_studio") as studio:
                                windows.main()
                                studio.assert_not_called()
                        self.assertEqual(len(builds), 5)
                        self.assertEqual({name for name, *_ in builds}, set(windows.RECIPES))
                        self.assertEqual(damaged.read_bytes(), b"fixture")
                        self.assertEqual(windows.stamp.saved(output), ["new"])
                        self.assertFalse((output / windows.stamp.UNFINISHED).exists())

    def test_a_completed_cache_with_missing_or_wrong_licences_is_rebuilt(self):
        for arch in ("x64", "arm64"):
            for damage in ("missing", "stamp"):
                with self.subTest(arch=arch, damage=damage), tempfile.TemporaryDirectory() as folder:
                    stack, output, _, _, _, builds = self.toolchain(Path(folder), arch)
                    self.ready_outputs(output)
                    self.licence_sources(output)
                    windows.stamp.finish(output, "new")
                    calls.publish_ffmpeg_licences(output, "new")
                    missing = output / "licenses" / calls.FFMPEG_LICENCES["ffmpeg"]
                    if damage == "missing":
                        missing.unlink()
                    else:
                        windows.stamp.finish(output / "licenses", "wrong")
                    with self.assertRaises(SystemExit):
                        calls.ffmpeg_licences(output, calls.FFMPEG)
                    with stack:
                        windows.main()
                        self.assertEqual(len(builds), 5)
                        self.assertEqual({name for name, *_ in builds}, set(windows.RECIPES))
                        self.assertEqual(calls.ffmpeg_licences(output, calls.FFMPEG), {name: b"" for name in calls.FFMPEG})
                        self.assertEqual(windows.stamp.saved(output / "licenses"), ["new"])
                        self.assertFalse((output / windows.stamp.UNFINISHED).exists())
                        builds.clear()
                        windows.main()
                        self.assertEqual(builds, [])

    def test_default_arch_accepts_both_arm64_and_aarch64(self):
        for machine, expected in (("ARM64", "arm64"), ("aarch64", "arm64"), ("AMD64", "x64")):
            with self.subTest(machine=machine), tempfile.TemporaryDirectory() as folder:
                output = Path(folder) / "output"
                self.ready_outputs(output)
                (output / windows.stamp.NAME).write_text("known")
                self.licence_sources(output)
                calls.publish_ffmpeg_licences(output, "known")
                with patch.object(sys, "platform", "win32"), patch.object(sys, "argv", ["ffmpeg_windows.py", str(output)]), \
                        patch.object(windows.platform, "machine", return_value=machine), \
                        patch.object(windows, "digests", return_value=("known",)) as digests, \
                        patch.object(windows, "visual_studio") as studio:
                    windows.main()
                    self.assertEqual(digests.call_args.args[2], expected)
                    studio.assert_not_called()

    def test_a_folder_outside_the_windows_code_page_can_hold_the_build(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder).resolve() / "\u041d"
            def build(*_):
                self.licence_sources(output)

            with patch.object(windows.sys, "platform", "win32"), patch.object(windows.sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", "x64"]), \
                    patch.object(windows, "visual_studio"), patch.object(windows, "clean_environment", return_value={"PATH": ""}), \
                    patch.object(windows.shutil, "which", return_value=str(output.parent / "tool")), patch.object(windows, "build", build), patch("builtins.print"), patch.dict(os.environ), \
                    patch("io.text_encoding", lambda encoding, stacklevel=2: encoding or "cp1252"):
                windows.main()
            self.assertIn(output.as_posix(), (output / "pkg-config").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
