import contextlib
import io
import json
import os
import shutil
import struct
import subprocess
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
REPOSITORY = Path(__file__).resolve().parents[2]
HOST = REPOSITORY / "packages/TelegramHost"


def linux_program(folders, tag=package.DT_RUNPATH, base=0x400000):
    strings = b"\0" + folders.encode() + b"\0"
    header = b"\x7fELF\x02\x01\x01".ljust(32, b"\0") + struct.pack("<Q", 64) + bytes(14) + struct.pack("<HH", 56, 2) + bytes(6)
    dynamic, names = 64 + 2 * 56, 64 + 2 * 56 + 3 * 16
    size = names + len(strings)
    segments = struct.pack("<IIQQQQQQ", package.PT_LOAD, 0, 0, base, base, size, size, 1)
    segments += struct.pack("<IIQQQQQQ", package.PT_DYNAMIC, 0, dynamic, base + dynamic, base + dynamic, 48, 48, 8)
    entries = struct.pack("<qQqQqQ", package.DT_STRTAB, base + names, tag, 1, 0, 0)
    return header + segments + entries + strings


def ldd(*lines):
    return "".join(f"\t{line} (0x00007f0000000000)\n" for line in lines)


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


class CallEngineArchitectureTests(unittest.TestCase):
    def setUp(self):
        with patch.object(sys, "path", [str(HOST), *sys.path]):
            self.build = package.load(HOST / "build.py")

    def test_selects_or_builds_only_the_requested_architecture(self):
        for system, filename in (("Windows", "call_engine.dll"), ("Linux", "libcall_engine.so")):
            for machine, arch in (("AMD64", "x64"), ("x86_64", "x64"), ("ARM64", "arm64"), ("aarch64", "arm64")):
                for cache in ("empty", "requested", "opposite", "both"):
                    with self.subTest(system=system, machine=machine, cache=cache), tempfile.TemporaryDirectory() as scratch:
                        root = Path(scratch)
                        opposite = "arm64" if arch == "x64" else "x64"
                        target = root / arch / "lib" / filename
                        other = root / opposite / "lib" / filename

                        def put(path):
                            path.parent.mkdir(parents=True, exist_ok=True)
                            path.touch()

                        if cache in ("opposite", "both"):
                            put(other)
                        if cache in ("requested", "both"):
                            put(target)

                        def build_library(*command):
                            flags = list(command)
                            chosen = flags[flags.index("--arch") + 1] if "--arch" in flags else arch
                            put(root / chosen / "lib" / filename)

                        with patch.object(self.build, "CALL_ENGINE", root), patch.object(self.build.platform, "machine", return_value=machine), patch.object(self.build, "run", side_effect=build_library) as run:
                            selected = self.build.call_engine(system, 3)
                            self.assertEqual(selected, target.parent)
                            if cache in ("requested", "both"):
                                run.assert_not_called()
                            else:
                                script = self.build.CALLS.with_name("calls_windows.py") if system == "Windows" else self.build.CALLS
                                run.assert_called_once_with(sys.executable, "-B", script, root, "--jobs", 3, "--arch", arch)
                            if cache in ("opposite", "both"):
                                self.assertTrue(other.is_file())

    def test_unsupported_machine_does_not_run_a_builder(self):
        with patch.object(self.build.platform, "machine", return_value="riscv64"), patch.object(self.build, "run") as run:
            with self.assertRaisesRegex(SystemExit, "Unsupported call engine architecture"):
                self.build.call_engine("Linux", 3)
            run.assert_not_called()

    def test_reports_missing_requested_library_after_builder(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(self.build, "CALL_ENGINE", Path(scratch)), patch.object(self.build.platform, "machine", return_value="AMD64"), patch.object(self.build, "run") as run:
            with self.assertRaisesRegex(SystemExit, "Call engine library not found"):
                self.build.call_engine("Windows", 3)
            run.assert_called_once()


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


class TelegramPackageTests(unittest.TestCase):
    def test_the_app_and_every_helper_of_the_build_script_are_packed(self):
        app = package.App(HOST)
        helpers = package.load(HOST / "build.py").HELPERS
        self.assertEqual(app.programs, [package.PROGRAM(name) for name in ("Telegram", *(name for names in helpers.values() for name in names))])
        for folder, names in helpers.items():
            root = REPOSITORY / "packages" / folder
            manifest = (root / "Package.swift").read_text("utf-8")
            for name in names:
                clients = [source for source in (root / "Sources").rglob("*.swift") if source.parent.name != name and f'"{name}"' in source.read_text("utf-8")]
                self.assertIn(f'"{name}"', manifest, f"{folder} builds no program {name}")
                self.assertTrue(clients, f"nothing in {folder} starts a program called {name}")

    def test_every_file_the_description_names_is_there(self):
        app = package.App(HOST)
        build = package.load(app.script)
        sources = [(HOST / source).resolve() for source in app.licenses.values()]
        ffmpeg = build.FFMPEG.resolve()
        for codec in package.load(build.CALLS).FFMPEG:
            self.assertTrue(any(source.is_relative_to(ffmpeg) and f"/build/{codec}/" in source.as_posix() for source in sources), f"no license of {codec}")
        submodules = ("packages/Loom", "submodules/telegram-ios", "submodules/telegram-ios/third-party/td/td", "submodules/tg_owt", "submodules/tgcalls", "submodules/tinyasr", "submodules/tlottie")
        later = [ffmpeg, build.CALL_ENGINE.resolve(), *(folder for folder in map(REPOSITORY.joinpath, submodules) if not folder.is_dir() or not any(folder.iterdir()))]
        here = [source for source in sources if not any(source.is_relative_to(folder) for folder in later)]
        for source in (app.script, app.engine, *here, HOST / app.desktop["entry"], HOST / app.desktop["icon"]):
            self.assertTrue(source.is_file(), source)
        with tempfile.TemporaryDirectory() as scratch:
            output = Path(scratch)
            loom = (REPOSITORY / "packages/Loom/LICENSE").is_file()
            for pattern in app.data:
                if loom or not pattern.startswith("../Loom/"):
                    package.copy_data(HOST, pattern, output)
            self.assertEqual((output / "zoneinfo/zoneinfo64.res").is_file(), loom)
            self.assertGreater((output / "en.lproj/Localizable.strings").stat().st_size, 0)
            self.assertEqual({path.name for path in output.glob("*.lproj")}, {path.parent.name for path in (REPOSITORY / "Telegram-Mac").glob("*.lproj/Localizable.strings")})

    def test_the_build_script_finds_its_neighbours_when_it_is_loaded_from_elsewhere(self):
        path = [entry for entry in sys.path if Path(entry).resolve() != HOST]
        self.addCleanup(os.chdir, os.getcwd())
        with tempfile.TemporaryDirectory() as elsewhere, patch.object(sys, "path", path), patch.dict(sys.modules):
            sys.modules.pop("mac", None)
            os.chdir(elsewhere)
            self.assertEqual(package.load(HOST / "build.py").mac.__file__, str(HOST / "mac.py"))
            os.chdir(REPOSITORY)

    def test_the_engine_is_staged_and_the_build_script_runs(self):
        app = package.App(HOST)
        with patch.object(package, "SYSTEM", "Linux"), patch.object(package, "run") as run, patch.dict(os.environ, {"TELEGRAM_ENGINE": ""}):
            products = app.build("release")[0]
        engine = (HOST / ".build/engine").resolve()
        self.assertEqual(products, HOST / ".build/release")
        self.assertEqual([call.args[2:] for call in run.call_args_list], [(app.engine, engine), (app.script, "--configuration", "release", "--engine", engine)])


class WindowsPackageTests(unittest.TestCase):
    def test_the_program_its_helpers_and_the_files_of_the_script_are_collected(self):
        with tempfile.TemporaryDirectory(prefix="Telegram package ") as scratch:
            root = Path(scratch).resolve()
            for name in ("app/LICENSE", "engine/engine.dll", "app/data/en.lproj/Localizable.strings", "app/data/duck.tgs", "app/data/de.lproj/Localizable.strings",
                         "products/Telegram.exe", "products/Helper.exe", "products/loom-screens.exe", "products/Some_Some.resources/screen.loomb"):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_bytes(b"x")
            description = {"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "data": ["data/*.lproj/Localizable.strings"],
                           "licenses": {"LICENSE.txt": "LICENSE"}, "desktop": {"entry": "telegram.desktop", "icon": "logo.png"}, "smoke": []}
            (root / "app/package.json").write_text(json.dumps(description))
            (root / "app/build.py").write_text("""from pathlib import Path
HELPERS = {"Helpers": ["Helper"]}
ROOT = Path(__file__).resolve().parents[1]


def variables(engine):
    return {"TELEGRAM_ENGINE": str(engine)}


def products(configuration, **variables):
    return ROOT / "products"


def files(engine):
    return [engine / "engine.dll", ROOT / "app/data/en.lproj", ROOT / "app/data/duck.tgs"]


def build_helpers(output, jobs):
    (output / "Fonts_Fonts.resources").mkdir()
    (output / "Fonts_Fonts.resources/math.otf").write_bytes(b"x")
""")
            output = root / "output"
            output.mkdir()
            with patch.object(package, "SYSTEM", "Windows"), patch.object(package, "PROGRAM", "{}.exe".format), patch.object(package, "run"), \
                    patch.dict(os.environ, {"TELEGRAM_ENGINE": str(root / "engine")}):
                app = package.App(root / "app")
                app.collect(output, *app.build("release"))
            self.assertEqual({path.relative_to(output).as_posix() for path in output.rglob("*") if path.is_file()},
                             {"Telegram.exe", "Helper.exe", "engine.dll", "LICENSE.txt", "duck.tgs", "en.lproj/Localizable.strings", "de.lproj/Localizable.strings",
                              "Some_Some.resources/screen.loomb", "Fonts_Fonts.resources/math.otf"})


@unittest.skipIf(os.name == "nt", "links and shell scripts of a Linux package")
class LinuxPackageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="Telegram package ")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "output"
        self.output.mkdir()

    def put(self, name, content=b"x"):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
        return path

    def link(self, name, target):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(self.root / target, target_is_directory=(self.root / target).is_dir())

    def test_the_listed_programs_and_real_files_are_collected(self):
        description = {"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "data": ["data/*.lproj/Localizable.strings", "data/zoneinfo"],
                       "licenses": {"LICENSE.txt": "LICENSE"}, "desktop": {"entry": "telegram.desktop", "icon": "logo.png"}, "smoke": []}
        self.put("app/package.json", json.dumps(description))
        self.put("app/build.py", 'HELPERS = {"Helpers": ["Helper"]}\ndef build_helpers(output, jobs):\n    pass\n')
        for name in ("app/LICENSE", "app/telegram.desktop", "app/logo.png", "app/.build/debug/Telegram", "app/.build/debug/Helper", "app/.build/debug/loom-screens",
                     "app/.build/debug/Some_Some.bundle/screen.loomb", "app/.build/modules/Some.h", "app/data/en.lproj/Localizable.strings", "app/data/en.lproj/MainMenu.xib",
                     "Helpers/.build/release/Fonts_Fonts.resources/math.otf", "Helpers/.build/release/Some_Some.bundle/other.loomb",
                     "app/data/de.lproj/Localizable.strings", "app/data/duck.tgs", "app/data/zoneinfo/zones.res"):
            self.put(name)
        self.link("app/.build/debug/en.lproj", "app/data/en.lproj")
        self.link("app/.build/debug/duck.tgs", "app/data/duck.tgs")
        self.link("app/.build/debug/Some.h", "app/.build/modules/Some.h")
        with patch.object(package, "SYSTEM", "Linux"), patch.object(package, "run"):
            app = package.App(self.root / "app")
            app.collect(self.output, self.root / "app/.build/debug", None)
        self.assertEqual({path.relative_to(self.output).as_posix() for path in self.output.rglob("*") if path.is_file()},
                         {"Telegram.bin", "Helper", "LICENSE.txt", "duck.tgs", "en.lproj/Localizable.strings", "de.lproj/Localizable.strings",
                          "zoneinfo/zones.res", "Some_Some.bundle/screen.loomb", "Fonts_Fonts.resources/math.otf", "telegram.desktop", "telegram.png", "add-to-menu"})
        self.assertEqual([path for path in self.output.rglob("*") if path.is_symlink()], [])

    def test_a_new_helper_and_its_data_come_from_the_build_script(self):
        script = (
            'HELPERS = {"Code": ["Colours"]}\n'
            'def build_helpers(output, jobs):\n'
            '    (output / "Colours").write_bytes(b"program")\n'
            '    (output / "grammars.dat").write_bytes(b"grammars")\n'
        )
        self.put("app/build.py", script)
        self.put("app/package.json", json.dumps({"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "licenses": {}, "smoke": []}))
        with patch.object(package, "SYSTEM", "Linux"):
            app = package.App(self.root / "app")
            app.copy_helper_files(self.output)
        self.assertEqual(app.programs, [package.PROGRAM("Telegram"), package.PROGRAM("Colours")])
        self.assertEqual({path.name: path.read_bytes() for path in self.output.iterdir() if path.name != package.PROGRAM("Colours")}, {"grammars.dat": b"grammars"})

    def test_a_data_pattern_that_finds_nothing_is_named(self):
        with self.assertRaisesRegex(SystemExit, "data/nothing in package.json names no file"):
            package.copy_data(self.root, "data/nothing", self.output)

    def test_library_folders_are_read_and_moved_into_the_package(self):
        program = self.put("output/App", linux_program("/usr/lib/swift/linux:$ORIGIN:/src/build/release"))
        outside = self.put("output/lib/libwindow.so", linux_program("/src/window/target/release"))
        inside = self.put("output/lib/libswiftCore.so", linux_program("$ORIGIN"))
        self.put("output/lib/sound/libasound.so.2", b"\x7fELF\x02\x01".ljust(128, b"\0"))
        self.put("output/notes.txt", "text")
        self.assertEqual(package.library_folders(program), ["/usr/lib/swift/linux", "$ORIGIN", "/src/build/release"])
        self.assertEqual(package.library_folders(self.output / "notes.txt"), [])
        unchanged = inside.read_bytes()
        package.relocate(self.output, ["App"])
        self.assertEqual(package.library_folders(program), ["$ORIGIN", "$ORIGIN/lib"])
        self.assertEqual(package.library_folders(outside), ["$ORIGIN"])
        self.assertEqual(inside.read_bytes(), unchanged)
        data = program.read_bytes()
        self.assertEqual([struct.unpack_from("<q", data, at)[0] for at, _ in package.search_paths(data)], [package.DT_RPATH])

    def test_library_folder_without_room_is_named(self):
        self.put("output/App", linux_program("/short"))
        with self.assertRaisesRegex(SystemExit, "App has no room"):
            package.relocate(self.output, ["App"])

    def refused(self, *lines):
        with patch.object(package, "run") as run, self.assertRaises(SystemExit) as stopped:
            run.return_value.stdout = ldd(*lines)
            package.check_package(self.output, ["App"])
        return str(stopped.exception)

    def test_a_package_that_needs_nothing_outside_passes(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib", package.DT_RPATH))
        with patch.object(package, "run") as run:
            run.return_value.stdout = ldd(f"libwindow.so => {self.output}/lib/libwindow.so", "libc.so.6 => /usr/lib/libc.so.6",
                                          "libasound.so.2 => /usr/lib/libasound.so.2", "/lib64/ld-linux-x86-64.so.2")
            package.check_package(self.output, ["App"])

    def test_links_and_paths_outside_the_package_are_found(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        self.assertIn("App would load libwindow.so from /src/target/libwindow.so", self.refused("libwindow.so => /src/target/libwindow.so"))
        self.assertIn("App would load libwindow.so from not found", self.refused("libwindow.so => not found"))
        library = self.put("output/lib/libwindow.so", linux_program("$ORIGIN:/src/target"))
        self.assertIn("lib/libwindow.so looks for libraries in /src/target", self.refused())
        library.unlink()
        self.put("outside.tgs")
        self.link("output/duck.tgs", "outside.tgs")
        self.assertIn("duck.tgs is a link", self.refused())

    def menu(self, folder):
        for name in ("app/telegram.desktop", "app/logo.png"):
            self.put(name, "[Desktop Entry]\nType=Application\nName=Telegram\nExec=Telegram %u\nIcon=telegram\n")
        target = self.root / folder
        target.mkdir()
        package.add_menu_entry(self.root / "app", {"entry": "telegram.desktop", "icon": "logo.png"}, target)
        return subprocess.run(["sh", str(target / "add-to-menu")], env=os.environ | {"XDG_DATA_HOME": str(self.root / "data")}, capture_output=True, text=True)

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_the_menu_entry_points_into_the_folder_where_it_lies(self):
        self.assertEqual(self.menu("Telegram for Linux").returncode, 0)
        folder = self.root / "Telegram for Linux"
        self.assertEqual((self.root / "data/applications/telegram.desktop").read_text(),
                         f'[Desktop Entry]\nType=Application\nName=Telegram\nExec="{folder}/Telegram" %u\nIcon={folder}/telegram.png\n')

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("gio"), "requires GLib's desktop launcher")
    def test_the_desktop_opens_the_launcher_in_a_folder_with_reserved_characters(self):
        link = "tg://resolve?domain=telegram&post=42"
        for folder in ("100% done", 'a "quote" and $5', "one\\two", "with`ticks`", "a=b", "a=b 50%", "one\ttwo", "one\\two\tthree"):
            with self.subTest(folder=folder):
                installed = self.menu(folder)
                self.assertEqual(installed.returncode, 0, installed.stderr)
                self.put(f"{folder}/Telegram", '#!/bin/sh\nprintf "%s\\n" "$0" "$#" "$@"\n').chmod(0o755)
                entry = self.root / "data/applications/telegram.desktop"
                icon = str(self.root / folder / "telegram.png").replace("\\", "\\\\").replace("\t", "\\t")
                self.assertIn(f"Icon={icon}", entry.read_text().splitlines())
                launched = subprocess.run(["gio", "launch", entry, link], capture_output=True, text=True, timeout=5)
                self.assertEqual(launched.returncode, 0, launched.stderr)
                self.assertEqual(launched.stdout.splitlines(), [str(self.root / folder / "Telegram"), "1", link])

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_a_folder_with_a_line_break_is_refused(self):
        result = self.menu("two\nlines")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "data").exists())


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


class ResourceTests(unittest.TestCase):
    def test_the_icon_lists_every_picture_where_it_lies(self):
        pictures = [png(size, size, 6, b"") for size in (16, 256)]
        data = package.icon(pictures)
        self.assertEqual(struct.unpack_from("<HHH", data), (0, 1, 2))
        for index, (picture, side) in enumerate(zip(pictures, (16, 0))):
            width, height, _, _, planes, bits, size, start = struct.unpack_from("<BBBBHHII", data, 6 + 16 * index)
            self.assertEqual((width, height, planes, bits), (side, side, 1, 32))
            self.assertEqual(data[start:start + size], picture)

    def test_the_program_gets_the_version_and_the_icon_of_the_app(self):
        app = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
        information = {"CFBundleShortVersionString": "13.5", "CFBundleVersion": "283875"}
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            folder = Path(scratch, "resource")
            self.assertEqual(package.windows_resource(app, folder, information), folder / "Telegram.res")
            script = (folder / "Telegram.rc").read_text("ascii")
            self.assertEqual(struct.unpack_from("<HHH", (folder / "Telegram.ico").read_bytes()), (0, 1, 5))
        self.assertEqual(run.call_args.args[0], "llvm-rc")
        self.assertIn("FILEVERSION 13,5,0,0\n", script)
        self.assertIn('VALUE "FileVersion", "13.5 (283875)"', script)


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

    def test_the_app_starts_without_a_network_where_unshare_can(self):
        for allowed, prefix in ((True, ["unshare", "-rn"]), (False, [])):
            with self.subTest(allowed=allowed), tempfile.TemporaryDirectory() as scratch, patch.object(package, "SYSTEM", "Linux"), patch("shutil.which", return_value="unshare"), patch("subprocess.run") as run:
                run.side_effect = lambda command, **options: subprocess.CompletedProcess(command, 0 if allowed and command[-1] == "true" else 1, b"", b"")
                Path(scratch, "Telegram-test").mkdir()
                with self.assertRaises(SystemExit):
                    package.smoke(Path(scratch, "Telegram-test"), "App", [])
                started = run.call_args.args[0]
                self.assertEqual(started[:len(prefix)], prefix)
                self.assertEqual(started[len(prefix) + 1], "--root")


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
