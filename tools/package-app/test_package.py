import contextlib
import io
import json
import os
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import package

X64, ARM64 = 0x8664, 0xAA64
START, SECTION = 0x1000, 0x400


def windows_program(machine, imports=(), delayed=()):
    data = bytearray(4096)
    names, place = {}, 2048
    for name in (*imports, *delayed):
        names[name] = START + place
        data[place:place + len(name)] = name.encode()
        place += len(name) + 1
    for table, stride, field, listed in ((0, 20, 12, imports), (1024, 32, 4, delayed)):
        for index, name in enumerate(listed):
            struct.pack_into("<I", data, table + index * stride + field, names[name])
    directories = [(0, 0)] * 16
    directories[1] = (START, 20) if imports else (0, 0)
    directories[13] = (START + 1024, 32) if delayed else (0, 0)
    optional = struct.pack("<H106xI", 0x20B, 16) + b"".join(struct.pack("<II", *entry) for entry in directories)
    header = b"MZ" + bytes(58) + struct.pack("<I", 0x80) + bytes(64)
    header += b"PE\0\0" + struct.pack("<HHIIIHH", machine, 1, 0, 0, 0, len(optional), 0) + optional
    header += struct.pack("<8sIIII16x", b".rdata", len(data), START, len(data), SECTION)
    return header.ljust(SECTION, b"\0") + data


def png(width, height, colour, rows, chunk_size=9, padding=b""):
    compressed = zlib.compress(rows) + padding
    chunks = [(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, colour, 0, 0, 0))]
    chunks.extend((b"IDAT", compressed[i:i + chunk_size]) for i in range(0, len(compressed), chunk_size))
    chunks.append((b"IEND", b""))
    return b"\x89PNG\r\n\x1a\n" + b"".join(struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data)) for kind, data in chunks)


class LinuxLibraryTests(unittest.TestCase):
    def test_library_paths_with_spaces_are_preserved(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run, patch("shutil.copy2") as copy:
            output = Path(scratch)
            library = "/opt/SDK Linux (debug)/libexample.so.1"
            sound = "/usr/lib/libasound.so.2"
            run.return_value.stdout = (
                f"\tlibexample.so.1 => {library} (0x00007f4d6395e000)\n"
                f"\tlibasound.so.2 => {sound} (0x00007f4d6396e000)\n"
                "\tlibc.so.6 => /usr/lib/libc.so.6 (0x00007f4d6397e000)\n"
            )
            package.collect_libraries(output, ["App", "Helper"], ["libwindow.so"])
            copy.assert_any_call(library, output / "lib/libexample.so.1")
            copy.assert_any_call(sound, output / "lib/sound/libasound.so.2")
            self.assertEqual(copy.call_count, 2)

    def test_missing_library_is_named(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            run.return_value.stdout = "\tlibmissing.so.1 => not found\n"
            with self.assertRaises(SystemExit) as stopped:
                package.collect_libraries(Path(scratch), ["App"], [])
            self.assertEqual(str(stopped.exception), "App needs libmissing.so.1")


class RuntimeTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        for name in ("output", "swift", "visual", "other", "system"):
            (self.root / name).mkdir()
        self.put("swift/swiftCore.dll", X64, ["KERNEL32.dll", "VCRUNTIME140.dll"])
        self.put("swift/Foundation.dll", X64, ["swiftCore.dll", "MSVCP140.dll"])
        self.put("visual/vcruntime140.dll", X64, ["api-ms-win-crt-heap-l1-1-0.dll"])
        self.put("visual/msvcp140.dll", X64, ["vcruntime140.dll", "vcruntime140_1.dll"])
        self.put("visual/vcruntime140_1.dll", X64)
        self.put("visual/concrt140.dll", X64)
        self.put("system/kernel32.dll", X64)
        self.put("output/ClientApp.exe", X64, ["Foundation.dll", "loom_gpui.dll"], ["kernel32.dll"])
        self.put("output/loom_gpui.dll", X64, ["kernel32.dll"])

    def put(self, name, machine, imports=(), delayed=()):
        path = self.root / name
        path.write_bytes(windows_program(machine, imports, delayed))
        return path

    def collect(self, architecture="x64", visual=("visual",)):
        package.collect_runtime(self.root / "output", architecture, [self.root / "other", self.root / "swift"], [self.root / name for name in visual], self.root / "system")

    def refused(self, **options):
        with self.assertRaises(SystemExit) as stopped:
            self.collect(**options)
        return str(stopped.exception)

    def test_imports_and_machine_are_read(self):
        self.assertEqual(package.executable(self.root / "output/ClientApp.exe"), ("x64", {"foundation.dll", "loom_gpui.dll", "kernel32.dll"}))
        self.assertEqual(package.executable(self.put("other/a.dll", ARM64)), ("arm64", set()))
        script = self.root / "script.exe"
        script.write_text("#!/bin/sh\n")
        with self.assertRaises(ValueError):
            package.executable(script)

    def test_swift_and_needed_visual_cpp_libraries_are_copied(self):
        self.collect()
        self.assertEqual({path.name for path in (self.root / "output").iterdir()},
                         {"ClientApp.exe", "loom_gpui.dll", "swiftCore.dll", "Foundation.dll", "vcruntime140.dll", "msvcp140.dll", "vcruntime140_1.dll"})

    def test_library_of_another_architecture_is_passed_over(self):
        self.put("other/swiftCore.dll", ARM64)
        self.put("other/vcruntime140.dll", ARM64)
        self.put("swift/vcruntime140_1.dll", ARM64)
        self.put("swift/unused.dll", ARM64)
        self.collect(visual=("other", "visual"))
        self.assertEqual({package.executable(path)[0] for path in (self.root / "output").iterdir()}, {"x64"})

    def test_missing_parts_are_named(self):
        self.assertIn("swiftCore.dll for arm64", self.refused(architecture="arm64"))
        self.assertIn("vcruntime140.dll for x64", self.refused(visual=("other",)))
        self.put("output/helper.exe", X64, ["zlib1.dll"])
        self.assertIn("helper.exe needs zlib1.dll", self.refused())
        self.put("output/helper.exe", ARM64)
        self.assertIn("helper.exe is built for arm64", self.refused())

    def test_newest_visual_cpp_runtime_of_the_architecture_comes_first(self):
        installation = self.root / "Visual Studio"
        for version in ("14.9.1", "14.44.35112", "v143"):
            for architecture in ("x64", "arm64"):
                (installation / "VC/Redist/MSVC" / version / architecture / "Microsoft.VC143.CRT").mkdir(parents=True)
        finder = self.root / "Microsoft Visual Studio/Installer/vswhere.exe"
        finder.parent.mkdir(parents=True)
        finder.touch()
        with patch.object(os, "environ", {"ProgramFiles(x86)": str(self.root), "SYSTEMROOT": str(self.root), "VCToolsRedistDir": ""}), patch.object(package, "run") as run:
            run.return_value.stdout = f"{installation}\n"
            folders = package.visual_cpp_folders("arm64")
        self.assertEqual([folder.relative_to(self.root).as_posix() for folder in folders],
                         [*(f"Visual Studio/VC/Redist/MSVC/{version}/arm64/Microsoft.VC143.CRT" for version in ("14.44.35112", "14.9.1")), "System32"])

    def test_swift_target_gives_the_architecture(self):
        for triple, architecture in {"aarch64-unknown-windows-msvc": "arm64", "x86_64-unknown-windows-msvc": "x64"}.items():
            with patch.object(package, "run") as run:
                run.return_value.stdout = f'{{"target": {{"triple": "{triple}"}}, "paths": {{"runtimeLibraryPaths": ["C:/Swift"]}}}}'
                self.assertEqual(package.swift_target(), (architecture, ["C:/Swift"]))


class DescriptionTests(unittest.TestCase):
    DESCRIPTION = {
        "programs": ["App", "Helper"], "crates": {"NATIVE_LIBRARY": "native"}, "window": {"variable": "WINDOW_LIBRARY", "crate": "window", "library": "window"},
        "assembled": "native", "rust": "Cargo.toml", "resources": "screens", "licenses": {"license.txt": "LICENSE"},
        "prebuilt": {"CALLS_LIBRARY": {"libraries": ["calls"], "linux": {"libraries": ["parts"], "programs": ["PartsService"]}}}, "smoke": [],
    }

    def app(self, system, **environment):
        names = {"Windows": ("{}.dll", "{}.exe"), "Darwin": ("lib{}.dylib", "{}"), "Linux": ("lib{}.so", "{}")}[system]
        with tempfile.TemporaryDirectory() as scratch:
            Path(scratch, "package.json").write_text(json.dumps(self.DESCRIPTION))
            with patch.object(package, "SYSTEM", system), patch.object(package, "LIBRARY", names[0].format), patch.object(package, "PROGRAM", names[1].format), patch.dict(os.environ, environment, clear=True):
                app = package.App(Path(scratch))
                return app.programs, app.libraries()

    def test_names_follow_the_system(self):
        self.assertEqual(self.app("Windows"), (["App.exe", "Helper.exe"], ["window.dll"]))
        self.assertEqual(self.app("Darwin"), (["App", "Helper"], ["libwindow.dylib"]))

    def test_prebuilt_libraries_come_along_only_when_they_are_named(self):
        self.assertEqual(self.app("Linux"), (["App", "Helper"], ["libwindow.so"]))
        self.assertEqual(self.app("Linux", CALLS_LIBRARY="/calls"), (["App", "Helper", "PartsService"], ["libwindow.so", "libcalls.so", "libparts.so"]))
        self.assertEqual(self.app("Windows", CALLS_LIBRARY="C:/calls"), (["App.exe", "Helper.exe"], ["window.dll", "calls.dll"]))


class InformationTests(unittest.TestCase):
    def tree(self, debug="1.2.3", release="1.2.3", build="<string>77</string>", source="SOURCE = STABLE\n"):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        root = Path(scratch.name)
        configurations = "".join(f"\t\t{one} /* {name} */ = {{\n\t\t\tbuildSettings = {{\n{f'MARKETING_VERSION = {version};' if version else ''}\n\t\t\t}};\n\t\t}};\n"
                                 for one, name, version in (("AA", "Debug", debug), ("BB", "Release", release), ("CC", "Debug", "9.9")))
        lists = "".join(f'\t\t{one} /* Build configuration list for PBXNativeTarget "{target}" */ = {{\n\t\t\tbuildConfigurations = (\n{listed}\t\t\t);\n\t\t}};\n'
                        for one, target, listed in (("DD", "TelegramShare", "CC /* Debug */,\n"), ("EE", "Telegram", "AA /* Debug */,\nBB /* Release */,\n")))
        key = f"<key>CFBundleVersion</key>{build}" if build else ""
        contents = (f'<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>{key}</dict></plist>', source,
                    f'\t\t\tbuildConfigurationList = EE /* Build configuration list for PBXNativeTarget "Telegram" */;\n{configurations}{lists}')
        for name, content in zip(package.INFORMATION, contents):
            path = root / name.format("Release")
            path.parent.mkdir(exist_ok=True)
            path.write_text(content, "utf-8")
        return root

    def refused(self, **options):
        with self.assertRaises(SystemExit) as stopped:
            package.app_information(self.tree(**options))
        return str(stopped.exception)

    def test_values_are_read_at_the_tree_or_above_it(self):
        root = self.tree()
        expected = {"CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "77", "SOURCE": "STABLE"}
        self.assertEqual(package.app_information(root), expected)
        self.assertEqual(package.app_information(root / "packages/App"), expected)

    def test_missing_and_differing_values_stop_the_packaging(self):
        self.assertIn("MARKETING_VERSION for the Telegram target, and it gives '1.2.3', '1.3'", self.refused(release="1.3"))
        self.assertIn("it gives no value, '1.2.3'", self.refused(release=""))
        self.assertIn("MARKETING_VERSION", self.refused(debug="", release=""))
        self.assertIn("CFBundleVersion, and it gives no value", self.refused(build=""))
        self.assertIn("'$(CURRENT_PROJECT_VERSION)'", self.refused(build="<string>$(CURRENT_PROJECT_VERSION)</string>"))
        self.assertIn("SOURCE, and it gives no value", self.refused(source="TYPE = -D'STABLE'\n"))
        self.assertIn("it gives 'BETA', 'STABLE'", self.refused(source="SOURCE = STABLE\nSOURCE = BETA\n"))

    def test_a_tree_without_the_files_is_named(self):
        root = self.tree()
        (root / package.INFORMATION[2]).unlink()
        with self.assertRaisesRegex(SystemExit, "project.pbxproj, which is missing"):
            package.app_information(root)
        (root / package.INFORMATION[0]).unlink()
        with self.assertRaisesRegex(SystemExit, "in no folder at or above"):
            package.app_information(root)

    def test_the_files_of_the_app_are_read(self):
        app = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
        for build, source in (("Release", "STABLE"), ("Debug", "DEBUG")):
            information = package.app_information(app, build)
            self.assertRegex(information["CFBundleShortVersionString"], r"^\d+(\.\d+)+$")
            self.assertRegex(information["CFBundleVersion"], r"^\d+$")
            self.assertEqual(information["SOURCE"], source)


class ToolTests(unittest.TestCase):
    def test_missing_tool_is_named(self):
        for missing in package.TOOLS:
            with patch.object(sys, "argv", ["package.py", "never made"]), patch("shutil.which", side_effect=lambda name: None if name == missing else name), self.assertRaises(SystemExit) as stopped:
                package.main()
            self.assertIn(f"{missing} is not on PATH", str(stopped.exception))

    def test_only_x86_64_needs_nasm(self):
        for host, found, stops in (("x86_64-unknown-linux-gnu", None, True), ("x86_64-pc-windows-msvc", None, True), ("x86_64-apple-darwin", None, True), ("x86_64-unknown-linux-gnu", "nasm", False), ("aarch64-pc-windows-msvc", None, False)):
            with patch.object(package, "run") as run, patch("shutil.which", return_value=found), self.assertRaises(SystemExit) if stops else contextlib.nullcontext() as stopped:
                run.return_value.stdout = f"rustc 1.96.1\nhost: {host}\nrelease: 1.96.1\n"
                package.check_assembler(Path("crate"))
            if stops:
                self.assertIn("nasm is not on PATH", str(stopped.exception))

    def test_paths_swift_cannot_use_are_named_on_windows(self):
        with patch.object(package, "SYSTEM", "Windows"):
            package.check_paths("C:/Program Files/client", Path("C:/client"))
            for path in ("C:/Клиент", "C:/José"):
                with self.assertRaises(SystemExit) as stopped:
                    package.check_paths("C:/client", path)
                self.assertIn(path, str(stopped.exception))
        with patch.object(package, "SYSTEM", "Linux"):
            package.check_paths("/Клиент")

    def rust(self, architecture, host, release="1.100.0"):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            Path(scratch, "engine").mkdir()
            Path(scratch, "engine/Cargo.toml").write_text('[workspace.package]\nrust-version = "1.96.1"\n')
            run.return_value.stdout = f"rustc {release}\nhost: {host}\nrelease: {release}\n"
            package.check_rust(architecture, Path(scratch), Path(scratch, "engine/Cargo.toml"))

    def test_old_rust_is_refused(self):
        for release in ("1.96.1", "1.97.0-nightly", "2.0.0"):
            self.rust("x64", "x86_64-pc-windows-msvc", release)
        for release in ("1.96.0", "1.9.9"):
            with self.assertRaises(SystemExit) as stopped:
                self.rust("x64", "x86_64-pc-windows-msvc", release)
            self.assertIn("needs 1.96.1: run rustup update stable", str(stopped.exception))

    def test_rust_for_another_system_is_refused(self):
        for host, architecture in (("x86_64-pc-windows-msvc", "x64"), ("aarch64-pc-windows-msvc", "arm64"), ("x86_64-pc-windows-gnu", None)):
            for wanted in ("x64", "arm64"):
                if wanted == architecture:
                    self.rust(wanted, host)
                else:
                    with self.assertRaises(SystemExit) as stopped:
                        self.rust(wanted, host)
                    self.assertIn(f"for {host}: run rustup set default-host", str(stopped.exception))


class PictureTests(unittest.TestCase):
    def test_paeth_ties_and_wraparound_in_rgba(self):
        above = bytes((10, 10, 250, 255, 8, 14, 250, 255))
        left = bytes((14, 8, 255, 255))
        rows = b"\0" + above + b"\4" + bytes((4, 254, 5, 0, 0, 0, 2, 0))
        _, _, pixels = package.picture(png(2, 2, 6, rows, chunk_size=1))
        self.assertCountEqual(pixels.elements(), [above[:4], above[4:], left, bytes((14, 14, 1, 255))])

    def test_unknown_filter_is_refused(self):
        with self.assertRaisesRegex(ValueError, "PNG filter 5"):
            package.picture(png(1, 1, 2, b"\5\0\0\0"))

    def test_chunk_boundaries_are_independent_of_scanlines(self):
        red, blue = b"\xff\0\0", b"\0\0\xff"
        row = (red + blue) * 1024
        rows = b"\0" + row + (b"\2" + bytes(len(row))) * 3
        for size in (1, 7, 65536):
            with self.subTest(chunk_size=size):
                self.assertEqual(package.picture(png(2048, 4, 2, rows, size)), (2048, 4, {red: 4096, blue: 4096}))

    def test_unused_bytes_after_the_compressed_stream_are_ignored(self):
        image = png(1, 1, 2, b"\0\x01\x02\x03", chunk_size=64, padding=b"\0\0")
        self.assertEqual(package.picture(image), (1, 1, {b"\x01\x02\x03": 1}))

    def test_partial_or_extra_scanlines_are_refused(self):
        for rows in (b"\0\x01\x02", b"\0\x01\x02\x03" * 2):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                package.picture(png(1, 1, 2, rows))

    def test_every_filter_is_undone(self):
        plain = [bytes([10, 20, 30, 40, 50, 60]), bytes([11, 22, 33, 44, 55, 66]), bytes([1, 2, 3, 4, 5, 6]), bytes([200, 100, 50, 25, 12, 6]), bytes([9, 9, 9, 250, 250, 250])]
        rows = [bytes([0]) + plain[0]]
        for method, (above, line) in enumerate(zip(plain, plain[1:]), 1):
            coded = bytearray([method])
            for index, value in enumerate(line):
                left, up, corner = (line[index - 3], above[index], above[index - 3]) if index > 2 else (0, above[index], 0)
                near = {1: left, 2: up, 3: (left + up) // 2, 4: min((left, up, corner), key=lambda one: abs(left + up - corner - one))}[method]
                coded.append((value - near) % 256)
            rows.append(bytes(coded))
        width, height, pixels = package.picture(png(2, 5, 2, b"".join(rows)))
        self.assertEqual((width, height, sorted(pixels.elements())), (2, 5, sorted(line[start:start + 3] for line in plain for start in (0, 3))))

    def test_invisible_rgb_does_not_make_a_blank_screenshot_colourful(self):
        for alpha, colours in ((0, 1), (128, 64), (255, 64)):
            with self.subTest(alpha=alpha):
                rows = b"".join(b"\0" + b"".join(bytes((x, y, 0, alpha)) for x in range(8)) for y in range(8))
                _, _, pixels = package.picture(png(8, 8, 6, rows))
                self.assertEqual(len(pixels), colours)
                self.assertEqual(sum(pixels.values()), 64)

    def test_other_files_are_refused(self):
        for data in (b"JFIF", png(1, 1, 0, b"\0\0")):
            with self.assertRaises(ValueError):
                package.picture(data)


class CleanPathTests(unittest.TestCase):
    def test_windows_package_starts_with_only_system_folders_on_path(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "SYSTEM", "Windows"), patch.object(os, "environ", {"SYSTEMROOT": scratch}), patch("subprocess.run") as run:
            run.return_value.returncode = 1
            Path(scratch, "Telegram-test").mkdir()
            with self.assertRaises(SystemExit):
                package.smoke(Path(scratch, "Telegram-test"), "App.exe", [])
        self.assertEqual(run.call_args.kwargs["env"]["PATH"].split(os.pathsep), [str(Path(scratch, "System32")), scratch])


@unittest.skipIf(sys.platform == "win32", "starts a shell script")
class SmokeTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.folder = Path(scratch.name, "Telegram-test")
        self.folder.mkdir()

    def smoke(self, script, rows=None):
        if rows:
            (self.folder / "ready.png").write_bytes(png(8, 8, 6, rows))
        program = self.folder / "App"
        program.write_text(f"#!/bin/sh\n{script}\n")
        program.chmod(0o755)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            package.smoke(self.folder, "App", ["--sample", "--wait", "10"])
        return output.getvalue()

    def test_drawn_window_passes(self):
        rows = b"".join(b"\0" + bytes(range(row * 32, row * 32 + 32)) for row in range(8))
        self.assertIn("64 colours in 8x8", self.smoke('[ "$3" = --sample ] && cp "$(dirname "$0")/ready.png" "$7"', rows))

    def test_blank_and_failed_starts_are_reported(self):
        for script, rows, message in (('cp "$(dirname "$0")/ready.png" "$7"', (b"\0" + bytes(32)) * 8, "is blank"), ("echo no display >&2; exit 3", None, "no display"), ("exit 0", None, "no screenshot")):
            with self.subTest(message), self.assertRaises(SystemExit) as stopped:
                self.smoke(script, rows)
            self.assertIn(message, str(stopped.exception))


if __name__ == "__main__":
    unittest.main()
