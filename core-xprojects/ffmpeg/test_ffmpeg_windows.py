import re
import shlex
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ffmpeg_windows as windows


class FFmpegWindowsTests(unittest.TestCase):
    def setUp(self):
        self.mac = windows.PINS["ffmpeg"].read_text()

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

            def copy_then_stop(source, target, *args, **kwargs):
                result = real_copy(source, target, *args, **kwargs)
                if Path(source).name == "avutil.h":
                    raise InterruptedError("stopped after copying the ready header")
                return result

            with patch.object(windows.sys, "platform", "win32"), patch.object(windows.sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", "x64", "--jobs", "1"]), \
                    patch.object(windows, "TREES", {"ffmpeg": source}), patch.object(windows, "digests", return_value=("known",)), \
                    patch.object(windows, "visual_studio"), patch.object(windows, "clean_environment", return_value={"PATH": ""}), \
                    patch.object(windows, "compilers", return_value={}), patch.object(windows, "recipes", return_value={"ffmpeg": []}), \
                    patch.object(windows.shutil, "which", return_value="tool"), patch.object(windows, "build", build), patch("builtins.print"):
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

    def test_a_folder_outside_the_windows_code_page_can_hold_the_build(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder).resolve() / "\u041d"
            with patch.object(windows.sys, "platform", "win32"), patch.object(windows.sys, "argv", ["ffmpeg_windows.py", str(output), "--arch", "x64"]), \
                    patch.object(windows, "visual_studio"), patch.object(windows, "clean_environment", return_value={"PATH": ""}), \
                    patch.object(windows.shutil, "which", return_value="tool"), patch.object(windows, "build"), patch("builtins.print"), \
                    patch("io.text_encoding", lambda encoding, stacklevel=2: encoding or "cp1252"):
                windows.main()
            self.assertIn(output.as_posix(), (output / "pkg-config").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
