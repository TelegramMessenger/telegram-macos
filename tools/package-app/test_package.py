import contextlib
import io
import json
import os
import plistlib
import re
import shutil
import struct
import stat
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import MagicMock, call, patch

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


def linux_needing(*libraries, weak=(), base=0x400000):
    strings, names = bytearray(b"\0"), {}
    for name in (*(name for _, versions in libraries for name in versions), *(library for library, _ in libraries)):
        names[name] = len(strings)
        strings += name.encode() + b"\0"
    records = bytearray()
    for index, (library, versions) in enumerate(libraries):
        following = 0 if index == len(libraries) - 1 else 16 * (len(versions) + 1)
        records += struct.pack("<HHIII", 1, len(versions), names[library], 16, following)
        for place, name in enumerate(versions):
            records += struct.pack("<IHHII", 0, 2 if name in weak else 0, 2, names[name], 0 if place == len(versions) - 1 else 16)
    header = b"\x7fELF\x02\x01\x01".ljust(32, b"\0") + struct.pack("<Q", 64) + bytes(14) + struct.pack("<HH", 56, 2) + bytes(6)
    dynamic, table = 64 + 2 * 56, 64 + 2 * 56 + 4 * 16
    needed = table + len(strings)
    size = needed + len(records)
    segments = struct.pack("<IIQQQQQQ", package.PT_LOAD, 0, 0, base, base, size, size, 1)
    segments += struct.pack("<IIQQQQQQ", package.PT_DYNAMIC, 0, dynamic, base + dynamic, base + dynamic, 64, 64, 8)
    entries = struct.pack("<qQqQqQqQ", package.DT_STRTAB, base + table, package.DT_VERNEED, base + needed, package.DT_VERNEEDNUM, len(libraries), 0, 0)
    return header + segments + entries + bytes(strings) + bytes(records)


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

    def test_asks_only_for_the_architecture_of_the_machine(self):
        for system, filename in (("Windows", "call_engine.dll"), ("Linux", "libcall_engine.so")):
            for machine, arch in (("AMD64", "x64"), ("x86_64", "x64"), ("ARM64", "arm64"), ("aarch64", "arm64")):
                for cache in ("empty", "unfinished", "requested", "opposite", "both"):
                    with self.subTest(system=system, machine=machine, cache=cache), tempfile.TemporaryDirectory() as scratch:
                        root = Path(scratch)
                        opposite = "arm64" if arch == "x64" else "x64"
                        target = root / arch / "lib" / filename
                        other = root / opposite / "lib" / filename

                        def put(path, finished=True):
                            path.parent.mkdir(parents=True, exist_ok=True)
                            path.touch()
                            if finished:
                                (path.parents[1] / "SHA256SUMS").touch()

                        if cache in ("opposite", "both"):
                            put(other)
                        if cache in ("unfinished", "requested", "both"):
                            put(target, finished=cache != "unfinished")

                        def build_library(*command):
                            flags = list(command)
                            chosen = flags[flags.index("--arch") + 1] if "--arch" in flags else arch
                            put(root / chosen / "lib" / filename)

                        with patch.object(self.build, "CALL_ENGINE", root), patch.object(self.build, "SYSTEM", system), patch.object(self.build.platform, "machine", return_value=machine), patch.object(self.build, "run", side_effect=build_library) as run:
                            selected = self.build.call_engine(3)
                            self.assertEqual(selected, target.parent)
                            script = self.build.CALLS.with_name("calls_windows.py") if system == "Windows" else self.build.CALLS
                            run.assert_called_once_with(sys.executable, "-B", script, root, "--jobs", 3, "--arch", arch)
                            if cache in ("opposite", "both"):
                                self.assertTrue(other.is_file())
                            self.assertEqual(self.build.call_engine(), target.parent)
                            run.assert_called_once()

    def test_unsupported_machine_does_not_run_a_builder(self):
        with patch.object(self.build.platform, "machine", return_value="riscv64"), patch.object(self.build, "run") as run:
            with self.assertRaisesRegex(SystemExit, "Unsupported call engine architecture"):
                self.build.call_engine(3)
            run.assert_not_called()

    def test_reports_missing_requested_library_after_builder(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(self.build, "CALL_ENGINE", Path(scratch)), patch.object(self.build.platform, "machine", return_value="AMD64"), patch.object(self.build, "run") as run:
            with self.assertRaisesRegex(SystemExit, "Call engine library not found"):
                self.build.call_engine(3)
            run.assert_called_once()


class LinuxLibraryTests(unittest.TestCase):
    def test_only_the_loader_is_system_by_absolute_name(self) -> None:
        self.assertTrue(package.system_library("/lib64/ld-linux-x86-64.so.2"))
        self.assertTrue(package.system_library("libc.so.6"))
        self.assertFalse(package.system_library("/usr/lib/libc.so.6"))
        self.assertFalse(package.system_library("libswiftCore.so"))

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_package_dependency_check_ignores_preloaded_libraries(self):
        with tempfile.TemporaryDirectory(prefix="telegram-preload-", dir="/tmp") as scratch:
            root = Path(scratch)
            output = root / "packed"
            output.mkdir()
            library = root / "libpackaging-preload.so"
            program = output / "program"
            subprocess.run(["cc", "-shared", "-fPIC", "-x", "c", "-", "-o", library],
                           input="int packaging_probe(void) { return 0; }\n", text=True, check=True)
            subprocess.run(["cc", "-x", "c", "-", "-o", program],
                           input="int main(void) { return 0; }\n", text=True, check=True)
            environment = os.environ | {"LD_PRELOAD": str(library)}
            dependencies = subprocess.check_output(["ldd", program], env=environment, text=True)
            self.assertIn(str(library), dependencies)
            command = "import sys; from pathlib import Path; import package; package.check_package(Path(sys.argv[1]), ['program'])"
            checked = subprocess.run([sys.executable, "-B", "-c", command, output],
                                     cwd=Path(package.__file__).parent, env=environment, capture_output=True, text=True)
            self.assertEqual(checked.returncode, 0, checked.stderr)

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_library_collection_ignores_preload_but_keeps_required_dependencies(self):
        with tempfile.TemporaryDirectory(prefix="telegram-collect-") as scratch:
            root = Path(scratch)
            library = root / "libpackaging-dependency.so"
            subprocess.run(["cc", "-shared", "-fPIC", f"-Wl,-soname,{library.name}", "-x", "c", "-", "-o", library],
                           input="int packaging_dependency(void) { return 0; }\n", text=True, check=True)
            environment = os.environ | {"LD_PRELOAD": library.name, "LD_LIBRARY_PATH": str(root)}
            command = (
                "import sys; from pathlib import Path; import package; "
                "package.collect_libraries(Path(sys.argv[1]), ['program'], [])"
            )
            for required in (False, True):
                with self.subTest(required=required):
                    output = root / ("required" if required else "preload-only")
                    output.mkdir()
                    program = output / "program"
                    source = ("int packaging_dependency(void);\nint main(void) { return packaging_dependency(); }\n"
                              if required else "int main(void) { return 0; }\n")
                    libraries = ["-x", "none", library] if required else []
                    subprocess.run(["cc", "-x", "c", "-", *libraries, "-o", program],
                                   input=source, text=True, check=True)
                    dependencies = subprocess.check_output(["ldd", program], env=environment, text=True)
                    self.assertIn(f"{library.name} => {library}", dependencies)
                    subprocess.run([sys.executable, "-B", "-c", command, output],
                                   cwd=Path(package.__file__).parent, env=environment, check=True)
                    self.assertEqual((output / "lib" / library.name).is_file(), required)

    def test_launcher_uses_only_the_main_programs_multiarch_directories(self):
        for interpreter, folders in (
            ("/lib64/ld-linux-x86-64.so.2", ["/lib/x86_64-linux-gnu", "/usr/lib/x86_64-linux-gnu"]),
            ("/lib/ld-linux-aarch64.so.1", ["/lib/aarch64-linux-gnu", "/usr/lib/aarch64-linux-gnu"]),
            ("/lib/ld-linux-other.so.1", []),
        ):
            with self.subTest(interpreter=interpreter), tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
                output = Path(scratch)
                run.side_effect = [
                    subprocess.CompletedProcess([], 0, f"{interpreter} (0x1234)\n"),
                    subprocess.CompletedProcess([], 0, "/lib64/ld-linux-x86-64.so.2 => /usr/lib/ld-linux-x86-64.so.2 (0x1234)\n"),
                ]
                package.collect_libraries(output, ["App", "Helper"], [])
                lines = (line.strip() for line in (output / "Telegram").read_text().splitlines())
                line = next(line for line in lines if line.startswith("for folder in "))
                self.assertEqual(line.removeprefix("for folder in ").removesuffix("; do").split(), ["/lib", "/usr/lib", "/lib64", "/usr/lib64", *folders])

    def test_launcher_only_runs_a_system_loader_of_the_sound_consumer(self):
        for interpreter, expected in (
            ("/lib64/ld-linux-x86-64.so.2", "/lib64/ld-linux-x86-64.so.2"),
            ("/lib/ld-linux-aarch64.so.1", "/lib/ld-linux-aarch64.so.1"),
            ("/build/lib/ld-linux-x86-64.so.2", "''"),
        ):
            with self.subTest(interpreter=interpreter), tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run, patch("shutil.copy2"):
                output = Path(scratch)
                run.side_effect = [
                    subprocess.CompletedProcess([], 0, "/lib64/ld-linux-x86-64.so.2 (0x1234)\n"),
                    subprocess.CompletedProcess([], 0, f"libasound.so.2 => /lib/libasound.so.2 (0x1)\n{interpreter} (0x2)\n"),
                ]
                package.collect_libraries(output, ["App", "Helper"], [])
                launcher = (output / "Telegram").read_text()
                self.assertIn(f"loader={expected}\n", launcher)
                self.assertIn('consumer="$here"/Helper\n', launcher)

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_launcher_uses_a_sound_library_its_helper_can_load(self):
        def build(target, source, *arguments):
            subprocess.run(["cc", "-x", "c", "-", "-x", "none", "-o", target, *arguments], input=source, text=True, check=True)

        libc = Path(subprocess.check_output(["cc", "-print-file-name=libc.so.6"], text=True).strip())
        if not libc.is_file():
            self.skipTest("needs the glibc loader")
        with tempfile.TemporaryDirectory(prefix="Telegram sound ") as scratch:
            root = Path(scratch)
            output, host, caller = root / "app", root / "system sound", root / "caller path"
            for folder in (output / "runtime", host, caller):
                folder.mkdir(parents=True)
            (output / "runtime/libc.so.6").symlink_to(libc.resolve())
            sound = host / "libasound.so.2"

            def build_sound(value):
                build(sound, f'const char *snd_asoundlib_version(void) {{ return "@{value}"; }}',
                      "-shared", "-fPIC", "-Wl,-soname,libasound.so.2")

            build_sound(31)
            build(output / "App", "#include <unistd.h>\nint main(int argc, char **argv) { if (argc > 1) execv(argv[1], argv + 1); return 1; }")
            build(caller / "libaudio-test-plugin.so", "int plugin(void) { return 0; }", "-shared", "-fPIC")
            helper = output / "Helper"
            build(helper, "#include <stdlib.h>\n#include <dlfcn.h>\nconst char *snd_asoundlib_version(void);\n"
                  'int main(void) { if (!dlopen("libaudio-test-plugin.so", RTLD_NOW)) return 1; '
                  "const char *v = snd_asoundlib_version(); return v[0] == '@' ? atoi(v + 1) : 9; }",
                  sound, "-ldl", "-Wl,-z,nodefaultlib,-rpath,$ORIGIN/runtime")
            with patch.dict(os.environ, {"LD_LIBRARY_PATH": str(host)}):
                package.collect_libraries(output, ["App", "Helper"], [])
            build_sound(47)

            def launch(arguments, path):
                return subprocess.run(arguments, capture_output=True, text=True, env={**os.environ, "LD_LIBRARY_PATH": path})

            direct = launch([helper, caller], str(caller))
            if direct.returncode == 127:
                self.assertIn("libasound.so.2", direct.stderr)
            else:
                self.assertEqual(direct.returncode, 9, direct.stderr)
            for path, expected in ((str(caller), 31 if direct.returncode == 127 else 9), (os.pathsep.join(map(str, (host, caller))), 47)):
                with self.subTest(path=path):
                    result = launch([output / "Telegram", helper, caller], path)
                    self.assertEqual(result.returncode, expected, result.stderr)
            helper.write_text('#!/bin/sh\n[ "$LD_LIBRARY_PATH" = "$1" ]\n')
            unknown = launch([output / "Telegram", helper, caller], str(caller))
            self.assertEqual(unknown.returncode, 0, unknown.stderr)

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
            shipped = package.collect_libraries(output, ["App", "Helper"], ["libwindow.so"])
            self.assertEqual(sorted(shipped), ["libasound.so.2", "libexample.so.1"])
            copy.assert_any_call(library, output / "lib/libexample.so.1")
            copy.assert_any_call(sound, output / "lib/sound/libasound.so.2")
            self.assertEqual(copy.call_count, 2)

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_programs_needing_different_files_of_the_same_library_are_refused(self):
        with tempfile.TemporaryDirectory(prefix="Telegram libraries ") as scratch:
            root = Path(scratch)
            output = root / "app"
            output.mkdir()
            for name, value in (("App", 101), ("Helper", 202)):
                folder = root / name
                folder.mkdir()
                source = folder / "fixture.c"
                source.write_text(f"int fixture(void) {{ return {value}; }}\n")
                library = folder / "libfixture.so.1"
                subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-soname,libfixture.so.1", str(source), "-o", str(library)], check=True)
                source.write_text(f"int fixture(void);\nint main(void) {{ return fixture() != {value}; }}\n")
                subprocess.run(["cc", str(source), str(library), f"-Wl,-rpath,{folder}", "-o", str(output / name)], check=True)
                subprocess.run([str(output / name)], check=True)
            with self.assertRaises(SystemExit) as stopped:
                package.collect_libraries(output, ["App", "Helper"], [])
            for name in ("App", "Helper"):
                self.assertIn(name, str(stopped.exception))
                self.assertIn(str(root / name / "libfixture.so.1"), str(stopped.exception))
            self.assertFalse(any((output / "lib").glob("*.so*")))

    @unittest.skipIf(os.name == "nt", "ldd reports absolute Unix paths")
    def test_identical_library_files_can_come_from_different_folders(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            root = Path(scratch)
            first, second = root / "first/libfixture.so.1", root / "second/libfixture.so.1"
            for file in (first, second):
                file.parent.mkdir()
                file.write_bytes(b"the same library")
            for kind in ("copy", "hard link", "symlink"):
                output = root / kind
                output.mkdir()
                if kind != "copy":
                    second.unlink()
                    (os.link if kind == "hard link" else os.symlink)(first, second)
                run.side_effect = [subprocess.CompletedProcess([], 0, f"libfixture.so.1 => {file} (0x123)\n") for file in (first, second)]
                shipped = package.collect_libraries(output, ["App", "Helper"], [])
                self.assertEqual(shipped, {"libfixture.so.1": str(second)})
                self.assertEqual((output / "lib/libfixture.so.1").read_bytes(), b"the same library")

    @unittest.skipIf(os.name == "nt", "ldd reports absolute Unix paths")
    def test_system_libraries_are_not_compared_but_the_sound_fallback_is(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            root = Path(scratch)
            for name in ("first", "second"):
                folder = root / name
                folder.mkdir()
                for library in ("libc.so.6", "libasound.so.2"):
                    (folder / library).write_text(name)
            for library, refused in (("libc.so.6", False), ("libasound.so.2", True)):
                output = root / library
                output.mkdir()
                run.side_effect = [subprocess.CompletedProcess([], 0, f"{library} => {root / name / library} (0x123)\n") for name in ("first", "second")]
                if refused:
                    with self.assertRaisesRegex(SystemExit, re.escape(library)):
                        package.collect_libraries(output, ["App", "Helper"], [])
                    self.assertFalse((output / "lib/sound" / library).exists())
                else:
                    self.assertEqual(package.collect_libraries(output, ["App", "Helper"], []), {})

    def test_missing_library_is_named(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "run") as run:
            run.return_value.stdout = "\tlibmissing.so.1 => not found\n"
            with self.assertRaises(SystemExit) as stopped:
                package.collect_libraries(Path(scratch), ["App"], [])
            self.assertEqual(str(stopped.exception), "App needs libmissing.so.1")


class BoundedReader(io.BufferedReader):
    def read(self, size=-1):
        if size < 0:
            raise AssertionError(f"reading all of {self.name}")
        return super().read(size)


def no_whole_file_reads():
    return patch.object(Path, "open", lambda path, mode: BoundedReader(io.FileIO(path, mode)))


class OldestSystemTests(unittest.TestCase):
    OLDEST = {"GLIBC": "2.35", "GLIBCXX": "3.4.30", "CXXABI": "1.3.13"}

    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.output = Path(scratch.name)
        (self.output / "lib").mkdir()

    def put(self, name, *libraries, **options):
        (self.output / name).write_bytes(linux_needing(*libraries, **options))

    def refused(self):
        with self.assertRaises(SystemExit) as stopped:
            package.check_versions(self.output, self.OLDEST)
        return str(stopped.exception).splitlines()

    def test_package_checks_do_not_read_whole_linux_binaries(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_2.35"]))
        library = self.output / "lib/example.so"
        library.write_bytes(linux_program("$ORIGIN"))
        with no_whole_file_reads():
            package.check_versions(self.output, self.OLDEST)
            self.assertEqual(package.library_folders(library), ["$ORIGIN"])

    def test_versions_of_every_needed_library_are_read(self):
        data = linux_needing(("libc.so.6", ["GLIBC_2.2.5", "GLIBC_2.34"]), ("libstdc++.so.6", ["GLIBCXX_3.4.30"]))
        self.assertEqual(list(package.needed_versions(data)), ["GLIBC_2.2.5", "GLIBC_2.34", "GLIBCXX_3.4.30"])
        self.assertEqual(list(package.needed_versions(linux_program("$ORIGIN"))), [])

    def test_the_promised_versions_and_older_ones_pass(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_2.35", "GLIBC_2.2.5", "GLIBC_PRIVATE"]), ("libstdc++.so.6", ["GLIBCXX_3.4.30", "CXXABI_1.3.13", "CXXABI_1.3.9", "CXXABI_TM_1"]))
        self.put("lib/libold.so", ("libc.so.6", ["GLIBC_2.4"]))
        (self.output / "Info.plist").write_text("not a program")
        package.check_versions(self.output, self.OLDEST)

    def test_each_file_that_needs_more_is_named_with_its_newest_version(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_2.38", "GLIBC_2.39", "GLIBC_2.4"]))
        self.put("lib/libnew.so", ("libstdc++.so.6", ["GLIBCXX_3.4.31", "GLIBCXX_3.4.9"]))
        self.assertEqual(self.refused(), [
            "Telegram.bin asks for GLIBC_2.39, and the package promises to start with GLIBC_2.35",
            "lib/libnew.so asks for GLIBCXX_3.4.31, and the package promises to start with GLIBCXX_3.4.30",
        ])

    def test_compact_relocations_need_glibc_2_36(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_ABI_DT_RELR", "GLIBC_2.4"]))
        self.assertEqual(self.refused(), ["Telegram.bin asks for GLIBC_ABI_DT_RELR, and the package promises to start with GLIBC_2.35"])

    def test_marked_x86_64_plt_needs_glibc_2_43(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_ABI_DT_X86_64_PLT", "GLIBC_2.2.5"]))
        for ceiling in ("2.35", "2.42"):
            with self.subTest(ceiling=ceiling), self.assertRaises(SystemExit) as stopped:
                package.check_versions(self.output, {"GLIBC": ceiling})
            self.assertEqual(str(stopped.exception),
                             f"Telegram.bin asks for GLIBC_ABI_DT_X86_64_PLT, and the package promises to start with GLIBC_{ceiling}")
        package.check_versions(self.output, {"GLIBC": "2.43"})

    def test_x86_64_gnu2_tls_needs_glibc_2_43(self):
        self.put("tls.so", ("libc.so.6", ["GLIBC_ABI_GNU2_TLS", "GLIBC_2.2.5"]))
        for ceiling in ("2.35", "2.42"):
            with self.subTest(ceiling=ceiling):
                with self.assertRaises(SystemExit) as stopped:
                    package.check_versions(self.output, {"GLIBC": ceiling})
                self.assertEqual(str(stopped.exception),
                                 f"tls.so asks for GLIBC_ABI_GNU2_TLS, and the package promises to start with GLIBC_{ceiling}")
        package.check_versions(self.output, {"GLIBC": "2.43"})

    def test_a_weak_version_does_not_stop_the_loader(self):
        self.put("Telegram.bin", ("libc.so.6", ["GLIBC_2.39", "GLIBC_2.34"]), ("libstdc++.so.6", ["CXXABI_1.3.15"]), weak=("GLIBC_2.39", "CXXABI_1.3.15"))
        package.check_versions(self.output, self.OLDEST)

    def test_newer_cxxabi_alone_stops_the_host_package(self):
        oldest = json.loads((HOST / "package.json").read_text("utf-8"))["oldest"]
        for file, version in (("Telegram.bin", "1.3.14"), ("lib/helper.so", "1.3.15")):
            self.put(file, ("libc.so.6", ["GLIBC_2.34"]), ("libstdc++.so.6", ["GLIBCXX_3.4.30", "CXXABI_" + version]))
        package.check_versions(self.output, {family: limit for family, limit in oldest.items() if family != "CXXABI"})
        with self.assertRaises(SystemExit) as stopped:
            package.check_versions(self.output, oldest)
        self.assertEqual(str(stopped.exception).splitlines(), [
            "Telegram.bin asks for CXXABI_1.3.14, and the package promises to start with CXXABI_1.3.13",
            "lib/helper.so asks for CXXABI_1.3.15, and the package promises to start with CXXABI_1.3.13",
        ])

    def test_the_app_promises_debian_12_and_ubuntu_22_04(self):
        self.assertEqual(json.loads((HOST / "package.json").read_text("utf-8"))["oldest"], self.OLDEST)


class LicenceTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.output = self.root / "output"
        self.output.mkdir()
        for name, content in (("doc/libthing1/copyright", "Files: *\nSee /usr/share/common-licenses/LGPL-2.1.\n"), ("common/LGPL-2.1", "the LGPL"),
                              ("toolchain/usr/share/swift/LICENSE.txt", "Apache"), ("toolchain/usr/lib/swift/linux/libswiftCore.so", "x"), ("output/LICENSE-window.txt", "MIT")):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).write_text(content)

    def add(self, found, own):
        def dpkg(command, **options):
            owned = command[-1].endswith("libthing.so.1")
            return subprocess.CompletedProcess(command, 0 if owned else 1, "libthing1:amd64: " + command[-1] if owned else "")

        with patch.object(package, "DOCUMENTS", self.root / "doc"), patch.object(package, "COMMON_LICENCES", self.root / "common"), \
                patch("shutil.which", return_value="dpkg"), patch("subprocess.run", dpkg):
            package.library_licences(self.output, found, own)

    def test_a_licence_path_that_is_a_directory_is_reported(self) -> None:
        directory = self.root / "LICENSE"
        directory.mkdir()
        with self.assertRaisesRegex(SystemExit, "cannot read licence") as failure:
            package.licence_text(self.root, directory.name)
        self.assertIn(str(directory), str(failure.exception))

    def test_a_licence_is_read_by_name_glob_or_comment_marker(self) -> None:
        source = self.root / "LICENSE"
        source.write_bytes(b"licence text")
        self.assertEqual(package.licence_text(self.root, source.name), b"licence text")
        self.assertEqual(package.licence_text(self.root, "LIC*"), b"licence text")
        source.write_bytes(b"marker /* embedded licence */ end")
        self.assertEqual(package.licence_text(self.root, "LIC*#marker"), b"/* embedded licence */\n")

    def test_pacman_matches_one_partial_search_by_resolved_path(self):
        first = self.root / "lib first.so"
        alias = self.root / "subdir" / ".." / first.name
        second = self.root / "second.so"
        missing = self.root / "missing.so"
        lines = f"{second} is owned by second-lib 2-1\n{first} is owned by first-lib 1:3-1\n"
        with patch("shutil.which", return_value="pacman"), patch("subprocess.run") as search:
            search.return_value = subprocess.CompletedProcess([], 1, lines)
            owners = package.pacman_owners([first, alias, missing, second])
        self.assertEqual(owners, {first: "first-lib", alias: "first-lib", second: "second-lib"})
        search.assert_called_once()
        self.assertEqual(search.call_args.args[0], ["pacman", "--color", "never", "-Qo", "--",
                                                    str(first), str(missing), str(second)])
        self.assertEqual(search.call_args.kwargs["env"]["LC_ALL"], "C")

    def test_pacman_reads_plain_licence_fields_even_when_colour_is_configured(self):
        def query(command, **options):
            self.assertEqual(command[:3], ["pacman", "--color", "never"])
            return subprocess.CompletedProcess(command, 0, "Licenses        : GPL2  LGPL3" if "-Qi" in command else "")

        notice = Path("/usr/share/licenses/spdx/GPL-2.0-or-later.txt")
        with patch("subprocess.run", side_effect=query), patch.object(package, "pacman_spdx_files", return_value=[notice]) as lookup, \
                patch("shutil.copy2"):
            self.assertTrue(package.copy_pacman_licences("libidn2", self.output, set()))
        self.assertEqual([entry.args[0] for entry in lookup.call_args_list], ["GPL2", "LGPL3"])

    def test_pacman_resolves_legacy_names_and_requires_the_spdx_exception(self):
        common = self.root / "spdx"
        exception = common / "exceptions/Linux-syscall-note.txt"
        exception.parent.mkdir(parents=True)
        gpl = common / "GPL-2.0-or-later.txt"
        lgpl = common / "LGPL-3.0-or-later.txt"
        for path in (gpl, lgpl, exception):
            path.touch()
        self.assertEqual(package.pacman_spdx_files("GPL2", common), [gpl])
        self.assertEqual(package.pacman_spdx_files("LGPL3", common), [lgpl])
        self.assertEqual(package.pacman_spdx_files("GPL2 AND LGPL3", common), [gpl, lgpl])
        self.assertEqual(package.pacman_spdx_files("GPL-2.0-or-later WITH Linux-syscall-note", common), [gpl, exception])
        for invalid in ("MIT", "GPL-2.0-or-later WITH Missing", "GPL-2.0-or-later WITH ../unknown"):
            with self.subTest(identifier=invalid):
                self.assertEqual(package.pacman_spdx_files(invalid, common), [])

    def test_pacman_requires_every_text_of_spdx_expressions(self):
        common = self.root / "spdx"
        exception = common / "exceptions/Linux-syscall-note.txt"
        exception.parent.mkdir(parents=True)
        lgpl = common / "LGPL-2.1-only.txt"
        mpl = common / "MPL-1.1.txt"
        gpl = common / "GPL-2.0-or-later.txt"
        for path in (lgpl, mpl, gpl, exception):
            path.touch()
        self.assertEqual(package.pacman_spdx_files("LGPL-2.1-only OR MPL-1.1", common), [lgpl, mpl])
        self.assertEqual(package.pacman_spdx_files("LGPL-2.1-only OR GPL-2.0-or-later WITH Linux-syscall-note", common),
                         [lgpl, gpl, exception])
        self.assertEqual(package.pacman_spdx_files("LGPL-2.1-only AND GPL-2.0-or-later WITH Linux-syscall-note OR MPL-1.1", common),
                         [lgpl, gpl, exception, mpl])
        self.assertEqual(package.pacman_spdx_files("LGPL-2.1-only AND (MPL-1.1)", common), [lgpl, mpl])
        self.assertEqual(package.pacman_spdx_files("LGPL-2.1-only AND (MPL-1.1 OR (GPL2 WITH Linux-syscall-note))", common),
                         [lgpl, mpl, gpl, exception])
        for invalid in ("LGPL-2.1-only OR Missing", "LGPL-2.1-only OR ", "LGPL-2.1-only OR ../MPL-1.1",
                        "LGPL-2.1-only AND Missing", "LGPL-2.1-only AND ", "LGPL-2.1-only AND (MPL-1.1",
                        "LGPL-2.1-only (MPL-1.1)", "(LGPL-2.1-only AND )", "LGPL-2.1-only AND ()", "MPL-1.1)",
                        "LGPL-2.1-only AND GPL-2.0-or-later WITH Missing", "LGPL-2.1-only OR (MPL-1.1 AND MPL-2.0)"):
            with self.subTest(expression=invalid):
                self.assertEqual(package.pacman_spdx_files(invalid, common), [])

    def test_telegram_supplies_the_libcom_err_notice(self):
        description = json.loads((HOST / "package.json").read_text("utf-8"))
        name = "LICENSE-libcom_err.txt"
        notice = package.licence_text(HOST, description["licenses"][name])
        self.assertIn(b"MIT Student Information Processing Board", notice)
        self.assertIn(b"Redistributions in binary form must reproduce", notice)
        (self.output / name).write_bytes(notice)
        package.library_licences(self.output, {"libcom_err.so.2": "/usr/lib/libcom_err.so.2"}, description["libraries"])

    def test_every_packed_library_gets_its_licence(self):
        swift = self.root / "toolchain/usr/lib/swift/linux/libswiftCore.so"
        self.add({"libthing.so.1": "/usr/lib/libthing.so.1", "libswiftCore.so": str(swift), "libwindow.so": "/build/libwindow.so"}, {"libwindow.so": ["LICENSE-window.txt"]})
        self.assertEqual({path.relative_to(self.output / "licenses").as_posix(): path.read_text() for path in (self.output / "licenses").rglob("*") if path.is_file()},
                         {"libthing1.txt": (self.root / "doc/libthing1/copyright").read_text(), "Swift.txt": "Apache", "common-licenses/LGPL-2.1": "the LGPL"})

    def test_one_search_matches_owners_by_path_and_prefers_the_resolved_name(self):
        first, second = self.root / "libfirst.so", self.root / "libsecond.so"
        files = {"first": "first notice", "second": "second notice"}
        for owner, text in files.items():
            source = self.root / "doc" / owner / "copyright"
            source.parent.mkdir()
            source.write_text(text)
        alias = self.root / "subdir" / ".." / first.name
        other = self.root / "subdir" / ".." / second.name
        owners = {str(second): "second:amd64", str(alias): "other", str(first): "first:amd64"}

        def dpkg(command, **options):
            names = command[2:]
            lines = [f"{owner}: {path}" for path, owner in owners.items() if path in names]
            return subprocess.CompletedProcess(command, int(len(lines) != len(names)), "\n".join(lines))

        with patch.object(package, "DOCUMENTS", self.root / "doc"), patch("shutil.which", return_value="dpkg"), \
                patch("subprocess.run", side_effect=dpkg) as search:
            package.library_licences(self.output, {"first": str(alias), "second": str(other)}, {})
        search.assert_called_once()
        for owner, text in files.items():
            self.assertEqual((self.output / "licenses" / f"{owner}.txt").read_text(), text)

    def test_a_library_without_a_licence_stops_the_packaging(self):
        with self.assertRaisesRegex(SystemExit, "no licence for libstranger.so from /opt/libstranger.so"):
            self.add({"libstranger.so": "/opt/libstranger.so"}, {})
        with self.assertRaisesRegex(SystemExit, "libwindow.so has no licence: LICENSE-absent.txt"):
            self.add({"libwindow.so": "/build/libwindow.so"}, {"libwindow.so": ["LICENSE-absent.txt"]})

    def test_the_licence_files_of_linked_crates_are_copied_and_the_others_listed(self):
        def crate(name, kind="lib", license_file=None):
            return {"id": name, "name": name, "version": "1.0.0", "license": "MIT", "license_file": license_file,
                    "manifest_path": str(self.root / name / "Cargo.toml"), "targets": [{"kind": [kind]}]}

        for file in ("app/Cargo.toml", "used/LICENSE-MIT", "used/lib.rs", "bare/lib.rs", "macro/LICENSE", "tool/LICENSE"):
            (self.root / file).parent.mkdir(exist_ok=True)
            (self.root / file).write_text(file)
        dependency = lambda name, kind=None: {"pkg": name, "dep_kinds": [{"kind": kind}]}
        metadata = {"packages": [crate("app"), crate("used"), crate("bare"), crate("macro", "proc-macro"), crate("tool")],
                    "resolve": {"root": "app", "nodes": [{"id": "app", "deps": [dependency("used"), dependency("bare"), dependency("macro"), dependency("tool", "build")]},
                                                         *({"id": name, "deps": []} for name in ("used", "bare", "macro", "tool"))]}}

        def cargo(*command, **options):
            return subprocess.CompletedProcess(command, 0, "host: here\n" if command[0] == "rustc" else json.dumps(metadata))

        with patch.object(package, "run", cargo):
            package.rust_licences(self.output, [self.root / "app"])
        notices = self.output / "licenses/rust"
        self.assertEqual(sorted(path.relative_to(notices).as_posix() for path in notices.rglob("*") if path.is_file()), ["CRATES.txt", "used-1.0.0/LICENSE-MIT"])
        self.assertEqual((notices / "CRATES.txt").read_text(), "app-1.0.0: MIT, the crate holds no licence file\nbare-1.0.0: MIT, the crate holds no licence file\nused-1.0.0: MIT\n")

    def test_the_unicode_licence_goes_with_the_icu_library_of_swift(self):
        app = package.App(HOST)
        name, = app.library_licences.get("lib_FoundationICU.so", [None])
        self.assertIsNotNone(name)
        self.assertIn(b"UNICODE LICENSE V3", package.licence_text(HOST, app.licenses[name]))

    def test_the_libraries_of_telegram_name_files_of_the_package(self):
        app = package.App(HOST)
        self.assertTrue(app.library_licences)
        for name, files in app.library_licences.items():
            self.assertTrue(files and set(files) <= set(app.licenses), name)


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

    def test_imports_do_not_read_the_whole_program(self):
        with no_whole_file_reads():
            self.assertEqual(package.executable(self.root / "output/ClientApp.exe")[1],
                             {"foundation.dll", "loom_gpui.dll", "kernel32.dll"})

    def test_imports_and_machine_are_read(self):
        self.assertEqual(package.executable(self.root / "output/ClientApp.exe"), ("x64", {"foundation.dll", "loom_gpui.dll", "kernel32.dll"}))
        self.assertEqual(package.executable(self.put("other/a.dll", ARM64)), ("arm64", set()))
        script = self.root / "script.exe"
        script.write_text("#!/bin/sh\n")
        with self.assertRaises(ValueError):
            package.executable(script)

    def test_machine_lookup_does_not_read_the_dll_body(self):
        check = self.assertTrue

        class HeaderOnly(io.BytesIO):
            def read(self, size=-1):
                check(0 < size <= 64)
                return super().read(size)

        stream = HeaderOnly(windows_program(X64, [], []))
        self.assertEqual(package.windows_header(stream)[0], "x64")

    def test_selecting_the_runtime_reads_only_headers(self):
        self.put("other/swiftCore.dll", ARM64)
        self.put("swift/unused.dll", ARM64)
        with patch.object(package, "executable", side_effect=AssertionError("imports read during selection")):
            core = package.copy_swift_libraries(self.root / "output", "x64", [self.root / "other", self.root / "swift"])
        self.assertEqual(core, self.root / "swift/swiftCore.dll")
        self.assertFalse((self.root / "output/unused.dll").exists())
        self.assertEqual(package.executable(self.root / "output/Foundation.dll")[1], {"swiftcore.dll", "msvcp140.dll"})

    def test_machine_check_follows_the_header_offset(self):
        library = self.root / "other/swiftCore.dll"
        data = bytearray(windows_program(ARM64, [], []))
        struct.pack_into("<I", data, 0x3c, 8192)
        library.write_bytes(data[:128].ljust(8192, b"\0") + data[128:])
        self.assertEqual(package.matching([library.parent], library.name, "arm64"), library)
        library.write_bytes(library.read_bytes()[:8197])
        with self.assertRaises(ValueError):
            package.matching([library.parent], library.name, "arm64")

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

    def copy_for_build(self, triple, compiler_folders, path):
        build = package.load(HOST / "build.py")
        with patch.object(package, "run") as run, patch.object(os, "get_exec_path", return_value=[str(folder) for folder in path]):
            run.return_value.stdout = json.dumps({"target": {"triple": triple}, "paths": {"runtimeLibraryPaths": [str(folder) for folder in compiler_folders]}})
            build.copy_swift_runtime(self.root / "output")

    def test_build_passes_over_the_other_architecture_and_copies_only_matching_libraries(self):
        self.put("other/swiftCore.dll", ARM64)
        self.put("swift/unused.dll", ARM64)
        self.copy_for_build("x86_64-unknown-windows-msvc", [self.root / "other"], [self.root / "other", self.root / "swift"])
        output = self.root / "output"
        self.assertEqual(package.executable(output / "swiftCore.dll")[0], "x64")
        self.assertEqual((output / "Foundation.dll").read_bytes(), (self.root / "swift/Foundation.dll").read_bytes())
        self.assertFalse((output / "unused.dll").exists())

    def test_build_uses_the_compilers_runtime_for_arm64_even_without_it_on_path(self):
        self.put("output/ClientApp.exe", ARM64, ["Foundation.dll", "loom_gpui.dll"])
        self.put("output/loom_gpui.dll", ARM64)
        self.put("other/swiftCore.dll", ARM64)
        self.put("other/Foundation.dll", ARM64)
        self.put("other/unused.dll", X64)
        self.copy_for_build("aarch64-unknown-windows-msvc", [self.root / "other"], [self.root / "swift"])
        output = self.root / "output"
        self.assertEqual(package.executable(output / "swiftCore.dll")[0], "arm64")
        self.assertEqual((output / "Foundation.dll").read_bytes(), (self.root / "other/Foundation.dll").read_bytes())
        self.assertFalse((output / "unused.dll").exists())

    def test_build_names_the_missing_matching_runtime_before_copying(self):
        self.put("other/swiftCore.dll", ARM64)
        with self.assertRaisesRegex(SystemExit, "swiftCore.dll for x64"):
            self.copy_for_build("x86_64-unknown-windows-msvc", [self.root / "other"], [self.root / "other"])
        self.assertFalse((self.root / "output/swiftCore.dll").exists())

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

    def test_direct_builds_only_pass_a_job_count_when_requested(self):
        with tempfile.TemporaryDirectory() as scratch:
            tree = Path(scratch)
            (tree / "package.json").write_text(json.dumps(self.DESCRIPTION))
            for jobs in (None, 8):
                with self.subTest(jobs=jobs), patch.object(package, "SYSTEM", "Linux"), patch.object(package, "LINK", "-soname,"), \
                        patch.dict(os.environ, {}, clear=True), \
                        patch.object(package, "run", return_value=subprocess.CompletedProcess([], 0, scratch)) as run:
                    package.App(tree, jobs=jobs).build()
                    crates, window, app, helper, products = [call.args for call in run.call_args_list]
                expected = () if jobs is None else ("--jobs", jobs)
                for command in (crates, window[:window.index("--")], app, helper):
                    flags = command[command.index("--jobs"):command.index("--jobs") + 2] if "--jobs" in command else ()
                    self.assertEqual(flags, expected, command)
                self.assertNotIn("--jobs", window[window.index("--") + 1:])
                self.assertNotIn("--jobs", products)


class TelegramPackageTests(unittest.TestCase):
    def test_bad_program_lists_are_reported_before_missing_tools(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            manifest = root / "package.json"
            for fields in ({"script": "build.py", "engine": "stage.py"},
                           {"assembled": "app", "crates": {}, "prebuilt": {}, "resources": [], "rust": "rust", "window": {}}):
                for programs in ("Telegram", None, [], ["Telegram", 1], [""]):
                    with self.subTest(fields=fields, programs=programs):
                        manifest.write_text(json.dumps(dict(fields, programs=programs, licenses={}, smoke=[])))
                        with patch.object(sys, "argv", ["package.py", "--tree", str(root), str(root / "output")]), \
                                patch("shutil.which", return_value=None), self.assertRaises(SystemExit) as error:
                            package.main()
                        self.assertEqual(str(error.exception), f"cannot read package manifest {manifest}: programs must be a non-empty list of non-empty strings")
            self.assertFalse((root / "output").exists())

    def test_another_projects_manifest_is_rejected_before_packaging(self):
        tree = REPOSITORY / "tools/voxel-clash"
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "output"
            result = subprocess.run([sys.executable, "-B", str(REPOSITORY / "tools/package-app/package.py"), str(output)],
                                    cwd=tree, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn(f"cannot read package manifest {tree / 'package.json'}: missing required fields", result.stderr)
            self.assertIn("programs", result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            self.assertFalse(output.exists())

    def test_script_manifest_names_the_missing_engine_field(self):
        description = json.loads((HOST / "package.json").read_text("utf-8"))
        del description["engine"]
        with tempfile.TemporaryDirectory() as folder:
            tree = Path(folder).resolve()
            manifest, output = tree / "package.json", tree / "output"
            manifest.write_text(json.dumps(description), "utf-8")
            result = subprocess.run([sys.executable, "-B", str(REPOSITORY / "tools/package-app/package.py"),
                                     "--tree", str(tree), str(output)], cwd=tree, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, f"cannot read package manifest {manifest}: missing required fields engine\n")
            self.assertFalse(output.exists())

    @unittest.skipUnless(sys.platform == "linux", "Linux package output")
    def test_filesystem_root_is_rejected_as_package_output(self):
        result = subprocess.run([sys.executable, "-B", str(REPOSITORY / "tools/package-app/package.py"),
                                 "/", "--tree", str(HOST)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr.strip(), "/ is already there: move it away or name a new folder")

    def test_missing_tree_reports_manifest_without_creating_output(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            tree, output = root / "missing", root / "output"
            result = subprocess.run([sys.executable, str(REPOSITORY / "tools/package-app/package.py"),
                                     "--tree", str(tree), str(output)], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn(f"package manifest not found: {tree / 'package.json'}", result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            self.assertFalse(output.exists())

    def test_unreadable_manifest_reports_error_without_creating_output(self):
        for contents in (b"{", b"\xff", b"[]", None):
            with self.subTest(contents=contents), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                manifest, output = root / "package.json", root / "output"
                if contents is None:
                    manifest.mkdir()
                else:
                    manifest.write_bytes(contents)
                result = subprocess.run([sys.executable, "-B", str(REPOSITORY / "tools/package-app/package.py"),
                                         "--tree", str(root), str(output)], cwd=root, capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"cannot read package manifest {manifest}:", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertFalse(output.exists())

    @unittest.skipUnless(sys.platform == "linux", "Linux desktop resources")
    def test_linux_desktop_files_are_checked_before_build(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            app = object.__new__(package.App)
            app.tree, app.source_data = root, []
            app.desktop = {"entry": "telegram.desktop", "icon": "logo.png"}
            entry = root / app.desktop["entry"]
            icon = root / app.desktop["icon"]
            entry.write_text("[Desktop Entry]\n")
            with self.assertRaisesRegex(SystemExit, "desktop icon is not a file"):
                app.check_source_data()
            icon.write_bytes(b"icon")
            app.check_source_data()
            entry.unlink()
            with self.assertRaisesRegex(SystemExit, "desktop entry is not a file"):
                app.check_source_data()
            app.desktop = None
            app.check_source_data()

    def test_localization_directory_is_rejected_before_collection(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            localization = root / "en.lproj/Localizable.strings"
            localization.mkdir(parents=True)
            with self.assertRaisesRegex(SystemExit, "needs a regular localization file"):
                package.data_files(root, "*.lproj/Localizable.strings")
            resources = root / "zoneinfo"
            resources.mkdir()
            self.assertEqual(package.data_files(root, "zoneinfo"), [resources])

    def test_english_fallback_is_ready_for_binary_lookup(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            source, output = root / "en.lproj", root / "products"
            source.mkdir()
            output.mkdir()
            strings = source / "Localizable.strings"
            text = '"Window" = "Window";'.encode("utf-16")
            strings.write_bytes(text)
            if os.name != "nt":
                (output / source.name).symlink_to(source)
            package.copy_data(root, "en.lproj/Localizable.strings", output)
            self.assertEqual(strings.read_bytes(), text)
            data = (output / source.name / strings.name).read_bytes()
            self.assertEqual(plistlib.loads(data, fmt=plistlib.FMT_BINARY), {"Window": "Window"})

    def test_english_strings_are_read_without_plutil(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            source, output = root / "en.lproj", root / "products"
            source.mkdir()
            output.mkdir()
            strings = source / "Localizable.strings"
            strings.write_bytes(('// a comment\r\n/* "no" = "entry"; */\r\n"a" = "1\\n2\\t\\"3\\" \\\\ \\U00e9";\r\n'
                                 'bare.key = "two\r\nlines";\r\n').encode("utf-16"))
            package.copy_data(root, "en.lproj/Localizable.strings", output)
            data = (output / "en.lproj/Localizable.strings").read_bytes()
            self.assertEqual(plistlib.loads(data, fmt=plistlib.FMT_BINARY), {"a": '1\n2\t"3" \\ \u00e9', "bare.key": "two\r\nlines"})

            strings.write_bytes('"a" = "1";\n"b" = "2"\n"c" = "3";\n'.encode("utf-16"))
            with self.assertRaises(SystemExit) as stopped:
                package.copy_data(root, "en.lproj/Localizable.strings", output)
            self.assertIn("Localizable.strings:2:", str(stopped.exception.code))

    @unittest.skipUnless(package.SYSTEM == "Linux", "WebKitGTK runs on Linux")
    def test_webkit_is_packed_as_an_executable_beside_telegram(self):
        script = package.load(HOST / "build.py")
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            products, output = root / ".build/debug", root / "output"
            products.mkdir(parents=True)
            output.mkdir()
            target = "x86_64-unknown-linux-gnu"
            helper = root / "webkit/target" / target / "release/loom-webkit"
            helper.parent.mkdir(parents=True)
            helper.write_bytes(b"stub")
            helper.chmod(0o755)
            with patch.object(script, "WINDOW", root / "gpui"), patch.object(script, "run", return_value=f"host: {target}\n"):
                script.build_webkit(products, 1)
            package.copy_links(products, root / ".build", output)
            self.assertFalse((output / helper.name).is_symlink())
            self.assertTrue(os.access(output / helper.name, os.X_OK))

    def test_sent_and_call_sounds_are_packed_beside_the_app(self):
        with tempfile.TemporaryDirectory() as folder:
            products, output = Path(folder) / "products", Path(folder) / "output"
            products.mkdir()
            output.mkdir()
            for source in package.load(HOST / "build.py").resources():
                if source.parent == REPOSITORY / "Resources/audio":
                    (products / source.name).symlink_to(source)
            package.copy_links(products, products, output)
            for name in ("sent.mp3", "opening.m4a", "voip_connecting.mp3", "voip_busy.caf", "voip_end.caf", "voip_fail.caf", "voip_ringback.caf"):
                self.assertEqual((output / name).read_bytes(), (REPOSITORY / "Resources/audio" / name).read_bytes())

    @unittest.skipIf(os.name == "nt", "Linux resource symlinks")
    def test_linux_packages_current_resources_when_a_restored_build_has_regular_copies(self):
        build = package.load(HOST / "build.py")
        with tempfile.TemporaryDirectory(prefix="Linux resources ") as folder:
            root = Path(folder)
            (root / "package.json").write_text(json.dumps({"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "licenses": {}, "smoke": []}))
            countries, skins, sound = root / "PhoneCountries.txt", root / "OfficialSkins", root / "sent.mp3"
            skins.mkdir()
            countries.write_bytes(b"current countries")
            (skins / "day.tgskin").write_bytes(b"current skin")
            sound.write_bytes(b"sound")
            internal = root / ".build/helper"
            with patch.multiple(build, SYSTEM="Linux", HELPERS={}, helper_files=lambda: [], resources=lambda: [countries, skins, sound, internal]), \
                    patch.multiple(package, SYSTEM="Linux", load=lambda _: build, run=MagicMock()):
                app = package.App(root)
                products, output = root / ".build/release", root / "packed"
                (products / skins.name).mkdir(parents=True)
                output.mkdir()
                (products / "Telegram").write_bytes(b"program")
                (products / countries.name).write_bytes(b"stale")
                (products / skins.name / "local").write_bytes(b"keep")
                (products / "unrelated").write_bytes(b"private")
                internal.write_bytes(b"internal")
                (products / internal.name).write_bytes(b"restored")
                (products / "internal").symlink_to(internal)
                build.place_resources(None, None, products)
                app.collect(output, *app.build("release"))
            self.assertEqual({p.relative_to(output).as_posix() for p in output.rglob("*") if p.is_file()},
                             {"Telegram.bin", "PhoneCountries.txt", "OfficialSkins/day.tgskin", "sent.mp3"})
            self.assertEqual((output / countries.name).read_bytes(), countries.read_bytes())
            self.assertEqual((output / skins.name / "day.tgskin").read_bytes(), b"current skin")
            self.assertEqual((products / countries.name).read_bytes(), b"stale")
            self.assertEqual((products / skins.name / "local").read_bytes(), b"keep")

    def test_the_app_and_every_helper_of_the_build_script_are_packed(self):
        app = package.App(HOST)
        self.assertIn(package.PROGRAM("DocumentRecognitionService"), app.programs)
        helpers = package.load(HOST / "build.py").HELPERS
        self.assertEqual(app.programs, [package.PROGRAM(name) for name in ("Telegram", *(name for names in helpers.values() for name in names))])
        for folder, names in helpers.items():
            root = REPOSITORY / "packages" / folder
            manifest = (root / "Package.swift").read_text("utf-8")
            for name in names:
                clients = [source for source in (root / "Sources").rglob("*.swift") if source.parent.name != name and f'"{name}"' in source.read_text("utf-8")]
                self.assertIn(f'"{name}"', manifest, f"{folder} builds no program {name}")
                self.assertTrue(clients, f"nothing in {folder} starts a program called {name}")

    @unittest.skipUnless(sys.platform == "linux", "the Linux helper cache")
    def test_linux_helper_readiness_rejects_an_empty_executable(self):
        cache = os.environ.get("TELEGRAM_TEST_HELPER_CACHE")
        if not cache:
            self.skipTest("requires TELEGRAM_TEST_HELPER_CACHE with a finished build")
        build = package.load(HOST / "build.py")
        cache = Path(cache)
        selected = "CallAudioService"
        names = {name for helpers in build.HELPERS.values() for name in helpers}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            ready, output = root / "helpers", root / "release"
            ready.mkdir()
            output.mkdir()
            for name in names - {selected}:
                (ready / name).symlink_to(cache / name, target_is_directory=True)
                (output / name).symlink_to(cache / name / name)
            folder = ready / selected
            folder.mkdir()
            program = Path(shutil.copy2(cache / selected / selected, folder))
            published = Path(shutil.copy2(program, output))
            marker = Path(shutil.copy2(cache / selected / build.stamp.NAME, folder))
            stamp_bytes = marker.read_bytes()
            known, = build.stamp.saved(folder)

            def result():
                return build.is_ready(folder, selected, known), build.helpers_can_run(ready, output)

            with self.subTest(state="intact cache and output"):
                self.assertEqual(result(), (True, True))
            program.write_bytes(b"")
            self.assertTrue(os.access(program, os.X_OK))
            with self.subTest(state="empty cache"):
                self.assertEqual(result(), (False, False))
            program.unlink()
            with self.subTest(state="absent cache"):
                self.assertEqual(result(), (False, False))
            shutil.copy2(cache / selected / selected, program)
            published.write_bytes(b"")
            self.assertTrue(os.access(published, os.X_OK))
            with self.subTest(state="empty output"):
                self.assertEqual(result(), (True, False))
            published.unlink()
            with self.subTest(state="absent output"):
                self.assertEqual(result(), (True, False))
            self.assertEqual(marker.read_bytes(), stamp_bytes)

    def test_packing_uses_the_current_helper_files_without_building_again(self):
        app = package.App(HOST)
        build = package.load(app.script)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            bundles = root / ".build/helpers/bundles"
            fonts = bundles / "Fonts_Fonts.resources"
            shared = bundles / "Shared.bundle"
            retired = root / ".build/helpers-build/release/Retired.bundle"
            for path in (fonts, shared, retired):
                path.mkdir(parents=True)
            (retired / "old").touch()
            (fonts / "math.otf").write_bytes(b"font")
            (shared / "helper").write_bytes(b"page")
            grammars = root / "grammars.dat"
            with patch.object(package, "load", return_value=build), patch.object(build, "PACKAGE", root), \
                    patch.object(build, "GRAMMARS", grammars), patch.object(build, "build_helpers") as rebuild:
                for name in ("first", "next"):
                    grammars.write_text(name)
                    output = root / name
                    (output / shared.name).mkdir(parents=True)
                    (output / shared.name / "app").touch()
                    app.copy_helper_files(output)
                    rebuild.assert_not_called()
                    expected = {"Shared.bundle/app": b"", "Shared.bundle/helper": b"page", "grammars.dat": name.encode()}
                    if name == "first":
                        expected["Fonts_Fonts.resources/math.otf"] = b"font"
                        shutil.rmtree(fonts)
                    self.assertEqual({file.relative_to(output).as_posix(): file.read_bytes() for file in output.rglob("*") if file.is_file()}, expected)

    def test_every_file_the_description_names_is_there(self):
        app = package.App(HOST)
        build = package.load(app.script)
        sources = [(HOST / source.partition("#")[0]).resolve() for source in app.licenses.values()]
        self.assertCountEqual(app.ffmpeg_licenses.values(), package.load(build.CALLS).FFMPEG)
        submodules = ("packages/Loom", "submodules/telegram-ios", "submodules/telegram-ios/third-party/td/td", "submodules/tg_owt", "submodules/tgcalls", "submodules/tinyasr", "submodules/tlottie")
        later = [build.CALL_ENGINE.resolve(), *(folder for folder in map(REPOSITORY.joinpath, submodules) if not folder.is_dir() or not any(folder.iterdir()))]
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
            if loom and package.SYSTEM == "Linux":
                products = output / "products"
                products.mkdir()
                build.copy_zoneinfo(products)
                build.copy_zoneinfo(products)
                for file in sorted((output / "zoneinfo").iterdir()):
                    placed = products / "zoneinfo" / file.name
                    self.assertFalse(placed.is_symlink())
                    self.assertEqual(placed.read_bytes(), file.read_bytes(), file.name)
            self.assertGreater((output / "en.lproj/Localizable.strings").stat().st_size, 0)
            self.assertEqual({path.name for path in output.glob("*.lproj")}, {path.parent.name for path in (REPOSITORY / "Telegram-Mac").glob("*.lproj/Localizable.strings")})

    def test_chat_list_animations_are_bundled_by_name(self):
        build = package.load(HOST / "build.py")
        files = {path.name: path for path in build.resources()}
        swipes = HOST.parent / "ChatListUI/Sources/ChatListUI/Loom/chatlist.swipes.loom"
        names = {name for name in swipes.read_text("utf-8").split('"') if name.startswith("anim_")}
        self.assertTrue(names)
        for name in names:
            with self.subTest(name=name):
                self.assertGreater(files[name + ".json"].stat().st_size, 0)
        self.assertTrue(json.loads(files["archiveAvatar.json"].read_bytes())["layers"])

    def test_animation_names_cannot_hide_each_other(self):
        build = package.load(HOST / "build.py")
        with tempfile.TemporaryDirectory() as scratch, patch.object(build, "ROOT", Path(scratch)):
            for name in ("tgs/example.tgs", "lottie/Example.tgs"):
                file = build.ROOT / "Resources" / name
                file.parent.mkdir(parents=True)
                file.touch()
            with self.assertRaisesRegex(SystemExit, "Duplicate resource name"):
                build.resources()

    def test_the_build_script_finds_its_neighbours_when_it_is_loaded_from_elsewhere(self):
        path = [entry for entry in sys.path if Path(entry).resolve() != HOST]
        self.addCleanup(os.chdir, os.getcwd())
        with tempfile.TemporaryDirectory() as elsewhere, patch.object(sys, "path", path), patch.dict(sys.modules):
            sys.modules.pop("mac", None)
            os.chdir(elsewhere)
            self.assertEqual(package.load(HOST / "build.py").mac.__file__, str(HOST / "mac.py"))
            os.chdir(REPOSITORY)

    def test_linux_and_windows_build_the_app_with_the_voice_codec_of_the_call_engine(self):
        build = package.load(HOST / "build.py")
        for system, codec in (("Linux", "calls/x64"), ("Windows", "calls/x64"), ("Darwin", None)):
            with self.subTest(system), patch.object(build, "SYSTEM", system), patch.object(build, "call_engine", return_value=Path("calls/x64/lib")):
                self.assertEqual(build.variables("engine").get("VOICE_OPUS_LIBRARY"), codec)
                libraries = {"call_media.dll", "loom_media.dll", "tinyasr.dll", "tlottie.dll"}
                self.assertEqual(libraries & {file.name for file in build.files(Path("window"), Path("engine"))}, libraries if system == "Windows" else set())

    def test_the_engine_is_staged_and_the_build_script_runs(self):
        app = package.App(HOST)
        with tempfile.TemporaryDirectory() as folder, patch.object(package, "SYSTEM", "Linux"), patch.dict(os.environ, {"TELEGRAM_ENGINE": ""}), \
                patch.object(package, "run") as run, patch.object(subprocess, "Popen") as start, contextlib.redirect_stdout(io.TextIOWrapper(io.BytesIO())):
            program = Path(folder).resolve() / "Telegram"
            program.touch()
            process = start.return_value.__enter__.return_value
            process.stdout = io.BytesIO(os.fsencode(f"{program}\n"))
            process.wait.return_value = 0
            products = app.build("release")[0]
        engine = (HOST / ".build/engine").resolve()
        self.assertEqual(products, program.parent)
        run.assert_called_once_with(sys.executable, "-B", app.engine, engine)
        self.assertEqual(start.call_args.args[0], [sys.executable, "-B", str(app.script), "--configuration", "release", "--engine", str(engine)])

    def test_foreign_cargo_target_is_rejected_before_building(self):
        build = package.load(HOST / "build.py")
        for system, host, target in (("Windows", "x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc"),
                                     ("Darwin", "aarch64-apple-darwin", "x86_64-apple-darwin")):
            with self.subTest(system=system), patch.object(build, "SYSTEM", system), patch.object(sys, "argv", ["build.py", "--engine", str(HOST), "--unchecked"]), \
                    patch.dict(os.environ, {"CARGO_BUILD_TARGET": target}), patch.object(build, "run", return_value=f"host: {host}\n") as run:
                with self.assertRaisesRegex(SystemExit, f"{system}.*{target}.*{host}"):
                    build.main()
                run.assert_called_once_with("cargo", "-vV", cwd=build.WINDOW, output=subprocess.PIPE)

    def test_cargo_outputs_stay_where_swift_and_packaging_look_for_them(self):
        build = package.load(HOST / "build.py")

        class ReachedSwift(Exception):
            pass

        with tempfile.TemporaryDirectory(prefix="Telegram cargo ") as scratch:
            engine = Path(scratch).resolve() / "staged engine"
            engine.mkdir()
            (engine / "Package.swift").touch()
            grammars = engine / "grammars.dat"
            grammars.touch()
            for system, host in (("Linux", "x86_64-unknown-linux-gnu"), ("Windows", "x86_64-pc-windows-msvc"), ("Darwin", "aarch64-apple-darwin")):
                host_library = engine / "gpui/target/release"
                cases = [(environment, "", "") for environment in ({}, {"CARGO_TARGET_DIR": str(engine / "external target")},
                         {"CARGO_TARGET_DIR": "relative target"}, {"CARGO_BUILD_TARGET": host}, {"CARGO_BUILD_TARGET": "host-tuple"})]
                cases += [({}, host, host), ({}, host, ""), ({}, "", host), ({"CLIENT_NATIVE_LIBRARY": str(engine / "custom")}, host, host)]
                native = engine / "native"
                for environment, window_target, engine_target in cases:
                    with self.subTest(system=system, environment=environment, window=window_target, engine=engine_target):
                        outputs, variables = {}, {}
                        selected = host_library.parent / window_target / "release"
                        selected_native = native / "target" / engine_target / "release"

                        def run(*command, **options):
                            if command == ("cargo", "-vV"):
                                return f"host: {host}\n"
                            if command[:2] == ("cargo", "metadata"):
                                return ""
                            if command[0] == "cargo":
                                cargo = command[:command.index("--")] if "--" in command else command
                                destination = cargo[cargo.index("--target-dir") + 1]
                                cwd = Path(options["cwd"])
                                target = os.environ.get("CARGO_BUILD_TARGET", engine_target if cwd == native else window_target)
                                output = (cwd / destination / target / "release").resolve()
                                outputs[cwd] = output
                                if "--message-format=json-render-diagnostics" in cargo:
                                    if cwd == native:
                                        manifest = native / "Cargo.toml"
                                        filename = "client_native.lib" if system == "Windows" else "libclient_native.a"
                                    else:
                                        manifest = build.WINDOW_WITH_APP
                                        filename = {"Windows": "loom_gpui.dll", "Darwin": "libloom_gpui.dylib", "Linux": "libloom_gpui.so"}[system]
                                    artifact = output / filename
                                    artifact.parent.mkdir(parents=True, exist_ok=True)
                                    artifact.touch()
                                    if filename == "loom_gpui.dll":
                                        (output / "loom_gpui.dll.lib").write_bytes(b"import library")
                                    return json.dumps({"reason": "compiler-artifact", "manifest_path": str(manifest), "filenames": [str(artifact)]})
                            elif command[:2] == ("swift", "build"):
                                variables.update(options)
                                raise ReachedSwift()
                            else:
                                self.fail(f"Unexpected command: {command}")

                        def stage(source, destination):
                            if destination.name == "loom_gpui.lib":
                                destination.write_bytes(source.read_bytes())

                        with patch.dict(os.environ, environment, clear=True), patch.object(sys, "argv", ["build.py", "--engine", str(engine), "--scratch", scratch, "--jobs", "1", "--unchecked"]), \
                                patch.object(build, "SYSTEM", system), patch.object(build, "run", side_effect=run), \
                                patch.object(build, "LIBRARY", host_library), \
                                patch.object(build, "inputs", return_value=None), patch.object(build, "GRAMMARS", grammars), patch.object(build, "rust_library"), \
                                patch.object(build, "bash") as bash, \
                                patch.object(build, "call_engine", return_value=engine / "calls/lib"), patch.object(build, "app_information", return_value={"SOURCE": "DEBUG"}), \
                                patch.object(build, "windows_resource", return_value=engine / "Telegram.res"), \
                                patch.object(build, "short_folder", return_value=contextlib.nullcontext([])), \
                                patch.object(build.shutil, "copyfile", side_effect=stage) as copy, \
                                self.assertRaises(ReachedSwift):
                            build.main()
                        self.assertEqual(outputs, {native: selected_native, build.WINDOW: selected})
                        if "CLIENT_NATIVE_LIBRARY" not in environment:
                            self.assertEqual(Path(variables["CLIENT_NATIVE_LIBRARY"]), selected_native)
                        else:
                            self.assertNotIn("CLIENT_NATIVE_LIBRARY", variables)
                        self.assertEqual(Path(variables["TELEGRAM_ENGINE"]), engine)
                        self.assertEqual(Path(variables["LOOM_HOST_LIBRARY"]), selected)
                        self.assertEqual(bash.call_args_list, [call("../rust/app/build.sh")] if system == "Darwin" else [])
                        expected = [call(build.WINDOW / "Cargo.lock", build.WINDOW_WITH_APP.with_name("Cargo.lock"))]
                        if system == "Windows":
                            expected.append(call(selected / "loom_gpui.dll.lib", selected / "loom_gpui.lib"))
                        self.assertEqual(copy.call_args_list, expected)

    def test_windows_package_uses_only_dlls_from_the_selected_outputs(self):
        app = package.App(HOST)
        build = package.load(app.script)
        with tempfile.TemporaryDirectory(prefix="Telegram DLLs ") as scratch:
            root = Path(scratch)
            products = root / "release"
            products.mkdir()
            window = root / "gpui/target/x86_64-pc-windows-msvc/release"
            engine = root / "engine"
            native = engine / "native/target/x86_64-pc-windows-msvc/release"
            with patch.multiple(build, ROOT=root, SYSTEM="Windows", LIBRARY=root / "gpui/target/release",
                                resources=lambda: [], call_engine=lambda: root / "calls"):
                for path in (build.LIBRARY / "loom_gpui.dll", engine / "native/target/release/engine.dll",
                             products / "old.dll", products / "loom_gpui.dll"):
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"stale")
                native.mkdir(parents=True)
                (native / "engine.dll").write_bytes(b"engine")
                for path in build.files(window, native):
                    if not path.exists():
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.write_bytes(b"current")
                build.place_resources(window, native, products)
            script = package.load(app.script)
            with patch.multiple(script, SYSTEM="Windows", resources=lambda: [], call_engine=lambda: root / "calls",
                                products=lambda *_, **__: products), \
                 patch.multiple(package, SYSTEM="Windows", load=lambda _: script, run=MagicMock()), \
                 patch.dict(os.environ, TELEGRAM_ENGINE=str(engine)):
                app.build("release")
            packed = {p.name: p.read_bytes() for p in app.files}
            self.assertEqual(packed["loom_gpui.dll"], b"current")
            self.assertEqual(packed["engine.dll"], b"engine")
            self.assertNotIn("old.dll", packed)


class WindowsPackageTests(unittest.TestCase):
    def test_the_program_its_helpers_and_the_files_of_the_script_are_collected(self):
        with tempfile.TemporaryDirectory(prefix="Telegram package ") as scratch:
            root = Path(scratch).resolve()
            for name in ("app/LICENSE", "engine/engine.dll", "app/data/en.lproj/Localizable.strings", "app/data/duck.tgs", "app/data/de.lproj/Localizable.strings",
                         "products/Telegram.exe", "products/Helper.exe", "products/loom-screens.exe", "products/Some_Some.resources/screen.loomb",
                         "products/OfficialPages/page.loomc", "app/.build/helpers-build/release/Retired_Helper.resources/old.loomb", "app/.build/helpers-build/release/Fonts_Fonts.resources/old.otf"):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_bytes(b"x")
            (root / "app/data/en.lproj/Localizable.strings").write_text('"a" = "b";', encoding="utf-16")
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
    (output / "vcruntime140_1.dll").write_bytes(b"the Swift runtime for arm64 brings the one for x64")
    (output / "helper-jobs.txt").write_text(str(jobs))
""")
            for jobs, cpus, helper_jobs in ((None, 12, 12), (None, None, 1), (8, 12, 8)):
                with self.subTest(jobs=jobs, cpus=cpus), patch.object(package, "SYSTEM", "Windows"), patch.object(package, "PROGRAM", "{}.exe".format), \
                        patch.object(package, "run") as run, patch.object(os, "cpu_count", return_value=cpus), \
                        patch.dict(os.environ, {"TELEGRAM_ENGINE": str(root / "engine")}):
                    output = root / f"output-{jobs}-{cpus}"
                    output.mkdir()
                    app = package.App(root / "app", jobs=jobs)
                    app.collect(output, *app.build("release"))
                    stage, build = (call.args for call in run.call_args_list[:2])
                self.assertEqual(stage, (sys.executable, "-B", app.engine, root / "engine",
                                         *(("--jobs", jobs) if jobs is not None else ())))
                self.assertEqual(build, (sys.executable, "-B", app.script, "--configuration", "release", "--engine", root / "engine",
                                         *(("--jobs", jobs) if jobs is not None else ())))
                self.assertEqual((output / "helper-jobs.txt").read_text(), str(helper_jobs))
                self.assertEqual({path.relative_to(output).as_posix() for path in output.rglob("*") if path.is_file()},
                                 {"Telegram.exe", "Helper.exe", "engine.dll", "LICENSE.txt", "duck.tgs", "en.lproj/Localizable.strings", "de.lproj/Localizable.strings",
                                  "Some_Some.resources/screen.loomb", "Fonts_Fonts.resources/math.otf", "OfficialPages/page.loomc", "helper-jobs.txt"})


def packing_run(output, stop, *arguments):
    windows = "--setup" in arguments
    system, ending = ("Windows", "zip") if windows else ("Linux", "tar.gz")

    def reach(step):
        if step == stop:
            os._exit(9)

    def collect(folder, *_):
        folder.with_name(f"{folder.name}-symbols").mkdir()
        (folder / "Telegram").write_bytes(b"program")
        reach("collect")

    def archive(base, *_):
        Path(f"{base}.{ending}").write_bytes(b"wh")
        reach("archive")
        Path(f"{base}.{ending}").write_bytes(b"whole")
        if stop == "locked":
            files.callback(os.close, os.open(f"{base}.{ending}", os.O_RDONLY))
        if stop == "late":
            Path(f"{output}.{ending}").write_bytes(b"other build")
        return f"{base}.{ending}"

    def setup(tree, script, folder, *_):
        folder.with_name(f"{folder.name}-setup.exe").write_bytes(b"se")
        reach("setup")
        if stop == "refused":
            sys.exit("ISCC failed")
        folder.with_name(f"{folder.name}-setup.exe").write_bytes(b"setup")

    def smoke(*_):
        reach("smoke")
        if stop == "blank":
            sys.exit(f"the screenshot of new.{ending} is blank")

    steps = ("check_paths", "collect_libraries", "relocate", "check_package", "check_assembler", "check_rust", "collect_runtime", "visual_cpp_folders", "system_folder", "setup_compiler")
    with patch.object(package, "SYSTEM", system), patch.object(package, "swift_target", return_value=("x64", [])), patch.object(package, "windows_setup", setup), patch.object(package, "App") as app, patch.multiple(package, **{name: MagicMock() for name in steps}), \
            patch.object(package, "app_information", return_value={"CFBundleShortVersionString": "13.5"}), patch.object(package, "smoke", smoke), \
            patch.object(sys, "argv", ["package.py", output, *arguments]), patch("shutil.which"), patch("shutil.make_archive", archive):
        made = app.return_value
        made.script, made.resources, made.programs, made.library_licences = None, None, ["Telegram"], None
        made.tree, made.setup, made.crates, made.window = Path(output).parent, "telegram.iss", {}, {"crate": "window"}
        made.build.return_value = (None, None)
        made.collect = collect
        with contextlib.ExitStack() as files:
            package.main()


class WholePackageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="Telegram package ")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()

    def pack(self, stop: str, *arguments: str, output: "Path | None" = None) -> subprocess.CompletedProcess[str]:
        command = "import sys, test_package; test_package.packing_run(*sys.argv[1:])"
        return subprocess.run([sys.executable, "-B", "-X", "utf8", "-c", command, str(output or self.root / "new"), stop, *arguments],
                              cwd=Path(__file__).parent, capture_output=True, encoding="utf-8", check=False)

    def test_file_as_output_parent_reports_error_before_build(self) -> None:
        parent = self.root / "blocked"
        parent.write_text("keep")
        result = self.pack("never", output=parent / "new")
        self.assertEqual(result.returncode, 1)
        self.assertIn("cannot prepare output directory", result.stderr)
        self.assertIn(str(parent), result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(parent.read_text(), "keep")
        self.assertEqual(list(self.root.iterdir()), [parent])

    def published(self):
        return [name for name in ("new", "new-symbols", "new.tar.gz", "new.zip", "new-setup.exe") if (self.root / name).exists()]

    @unittest.skipUnless(hasattr(os, "pathconf"), "needs the filesystem name limit")
    def test_output_name_lengths_include_only_requested_paths(self):
        limit = os.pathconf(self.root, "PC_NAME_MAX")
        if limit < 8:
            self.skipTest("needs a finite filesystem name limit")
        parent = self.root / "missing"
        for character in ("x", "é"):
            for size in (limit - 8, limit - 7):
                with self.subTest(character=character, size=size):
                    count, rest = divmod(size, len(os.fsencode(character)))
                    name = character * count + "x" * rest
                    output = parent / name
                    archive = parent / f"{name}.tar.gz"
                    symbols = parent / f"{name}-symbols"
                    package.check_output_name_lengths(parent, [output, archive])
                    if size == limit - 8:
                        package.check_output_name_lengths(parent, [output, archive, symbols])
                    else:
                        with self.assertRaisesRegex(SystemExit, "too long for the output filesystem"):
                            package.check_output_name_lengths(parent, [output, archive, symbols])
                    self.assertFalse(parent.exists())

    def test_invalid_job_counts_are_rejected_before_packaging(self):
        script = str(Path(package.__file__).resolve())
        for value, error in (("0", "positive integer"), ("-1", "positive integer"), ("many", "invalid int value")):
            with self.subTest(value=value):
                result = subprocess.run([sys.executable, "-B", script, "new", "--jobs", value], cwd=self.root, capture_output=True, text=True)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn(error, result.stderr)
                self.assertEqual(list(self.root.iterdir()), [])

    def test_a_killed_run_puts_nothing_under_the_names_of_a_package(self):
        for stop in ("collect", "archive", "smoke"):
            with self.subTest(stop):
                self.assertEqual(self.pack(stop, "--smoke").returncode, 9)
                self.assertEqual(self.published(), [])
        done = self.pack("never", "--smoke")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.published(), ["new", "new-symbols", "new.tar.gz"])
        self.assertEqual((self.root / "new.tar.gz").read_bytes(), b"whole")

    def test_the_setup_program_takes_its_name_with_the_package(self):
        for stop, code in (("setup", 9), ("refused", 1), ("blank", 1)):
            with self.subTest(stop):
                self.assertEqual(self.pack(stop, "--setup", "--smoke").returncode, code)
                self.assertEqual(self.published(), [])
        done = self.pack("never", "--setup")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.published(), ["new", "new-symbols", "new.zip", "new-setup.exe"])
        self.assertEqual((self.root / "new-setup.exe").read_bytes(), b"setup")
        self.assertIn(str(self.root / "new-setup.exe"), done.stdout)

    def test_a_package_that_does_not_start_is_not_handed_out(self):
        self.assertIn("is blank", self.pack("blank", "--smoke").stderr)
        self.assertEqual(list(self.root.glob("*new*")), [])

    @unittest.skipUnless(os.name == "nt", "an open file blocks renaming on Windows")
    def test_a_locked_zip_leaves_no_package_and_the_next_run_succeeds(self):
        failed = self.pack("locked", "--setup")
        self.assertIn("WinError 32", failed.stderr)
        self.assertEqual(self.published(), [])
        done = self.pack("never", "--setup")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.published(), ["new", "new-symbols", "new.zip", "new-setup.exe"])

    def test_an_archive_that_appears_during_the_build_is_left_alone(self):
        failed = self.pack("late")
        self.assertEqual((self.root / "new.tar.gz").read_bytes(), b"other build")
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(self.published(), ["new.tar.gz"])
        recovered, = self.root.glob("unfinished-*/new/Telegram")
        self.assertEqual(recovered.read_bytes(), b"program")
        self.assertIn(str(recovered.parent.parent), failed.stderr)

    def test_an_older_archive_or_setup_program_is_not_overwritten(self):
        for name, arguments in (("new.tar.gz", ()), ("new-setup.exe", ("--setup",))):
            with self.subTest(name):
                older = self.root / name
                older.write_bytes(b"older")
                self.assertIn(f"{name} is already there", self.pack("never", *arguments).stderr)
                self.assertEqual(older.read_bytes(), b"older")
                self.assertEqual(list(self.root.glob("*new*")), [older])
                older.unlink()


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

    def test_linux_packs_the_products_reported_by_telegram_host(self):
        tree = self.root / "Café build/packages/TelegramHost"
        products = tree / ".build/x86_64-unknown-linux-gnu/debug"
        alias, old = tree / ".build/debug", tree / ".build/old/debug"
        self.put(tree / "package.json", json.dumps({"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "licenses": {}, "smoke": []}))
        log = f"Nothing changed since the last build\n{products / 'Telegram'}\n"
        self.put(tree / "build.py", f"""import sys
HELPERS = {{"Code": ["Helper"]}}
def helper_files():
    return []
if __name__ == "__main__":
    sys.stdout.buffer.write("✓".encode())
    print({log!r}, end="")
""")
        for folder, data in ((products, b"current"), (old, b"old")):
            for name in ("Telegram", "Helper", "Some.bundle/screen.loomb"):
                self.put(folder / name, data).chmod(0o755)
        for case in ("missing", "healthy", "stale", "copy"):
            stdout = io.TextIOWrapper(io.BytesIO(), encoding="ascii" if case == "healthy" else "utf-8")
            with self.subTest(case=case), patch.object(package, "SYSTEM", "Linux"), patch.object(package, "run"), \
                    patch.object(sys, "path", sys.path.copy()), patch.dict(os.environ, PYTHONIOENCODING="latin-1"), contextlib.redirect_stdout(stdout):
                if alias.is_symlink():
                    alias.unlink()
                if case == "copy":
                    shutil.copytree(old, alias)
                elif case != "missing":
                    alias.symlink_to(products if case == "healthy" else old)
                app = package.App(tree, jobs=2)
                output = self.output / case
                output.mkdir()
                app.collect(output, *app.build("debug"))
                for name in ("Telegram.bin", "Helper", "Some.bundle/screen.loomb"):
                    self.assertEqual((output / name).read_bytes(), b"current")
                self.assertEqual(stdout.buffer.getvalue(), ("✓" + log).encode())

    def test_linux_requires_a_successful_telegram_host_build_and_program(self):
        tree = self.root / "packages/TelegramHost"
        self.put(tree / "package.json", json.dumps({"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "licenses": {}, "smoke": []}))
        stale = self.put(tree / ".build/release/Telegram")
        for status, message in ((0, "no products"), (7, str(stale))):
            self.put(tree / "build.py", f"HELPERS = {{}}\nif __name__ == '__main__':\n    print({message!r})\n    raise SystemExit({status})\n")
            with self.subTest(status=status), patch.object(package, "SYSTEM", "Linux"), patch.object(package, "run"), \
                    patch.object(sys, "path", sys.path.copy()), contextlib.redirect_stdout(io.TextIOWrapper(io.BytesIO())) as stdout:
                with self.assertRaises(subprocess.CalledProcessError if status else SystemExit) as error:
                    package.App(tree).build()
                if status:
                    self.assertEqual(error.exception.returncode, status)
                self.assertEqual(stdout.buffer.getvalue(), os.fsencode(message + "\n"))

    def test_a_missing_data_link_is_reported_before_copying_any_matches(self):
        self.put("data/first.res", b"resource")
        self.link("data/zoneinfo.res", "absent.res")
        with self.assertRaisesRegex(SystemExit, "points to a missing resource: .*zoneinfo.res"):
            package.copy_data(self.root, "data/*.res", self.output)
        self.assertEqual(list(self.output.iterdir()), [])

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("readlink"), "requires Linux and readlink")
    def test_launcher_preserves_newlines_at_the_end_of_its_directory(self):
        script = package.LAUNCHER.replace("@PROGRAM@", "readlink").replace("@MULTIARCH@", "")
        for suffix in ("", "\n", "\n\n"):
            folder = f"Release{suffix}"
            launcher = self.put(f"{folder}/Telegram", script)
            launcher.chmod(0o755)
            binary = launcher.with_name("readlink")
            shutil.copy2(shutil.which("readlink"), binary)
            link = self.root / f"link-{len(suffix)}"
            link.symlink_to(launcher.relative_to(self.root))
            for invocation in (str(launcher), f"./{folder}/Telegram", f"./{link.name}"):
                with self.subTest(invocation=invocation):
                    result = subprocess.run([invocation, "-f", "/proc/self/exe"], cwd=self.root, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout, str(binary) + "\n")

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_checks_the_manifest_beside_its_own_script(self):
        manifest = self.put(f"Release/{package.FILES}", "Telegram\n")
        neighbor = self.put("Release/Telegram", "keep this file")
        self.assertFalse((neighbor.parent / "add-to-menu").exists())
        for folder in ("Release\n", "Release\n\n"):
            self.output = self.root / folder
            self.put(f"{folder}/uninstall", package.UNINSTALL.replace("@FILES@", package.FILES))
            result = self.script("uninstall")
            with self.subTest(folder=folder):
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"{self.output / package.FILES} is missing", result.stderr)
                self.assertEqual(manifest.read_text(), "Telegram\n")
                self.assertEqual(neighbor.read_text(), "keep this file")

    @unittest.skipUnless(sys.platform == "linux", "needs a Linux helper script")
    def test_uninstall_rejects_a_symlinked_helper_before_leaving_the_package(self):
        entry = self.installed()
        outside = self.root / "outside"
        outside.mkdir()
        for name in ("add-to-menu", "uninstall", "telegram.desktop", "telegram.png"):
            shutil.copy2(self.output / name, outside / name)
        (outside / "sentinel").write_text("keep this file")
        (outside / package.FILES).write_text("sentinel\nadd-to-menu\nuninstall\npackage-files\n")
        helper = self.output / "uninstall"
        helper.unlink()
        helper.symlink_to(outside / "uninstall")

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must be a regular file", result.stderr)
        self.assertTrue((outside / "sentinel").exists())
        self.assertTrue(entry.exists() and self.output.exists())

        helper.unlink()
        helper.write_bytes((outside / "uninstall").read_bytes())
        helper.chmod(0o755)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists() or entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "needs a Linux launcher script")
    def test_add_to_menu_rejects_a_symlinked_helper_before_writing(self):
        self.assertEqual(self.menu("Release").returncode, 0)
        self.output = self.root / "Release"
        entry = self.root / "data/applications/telegram.desktop"
        original = entry.read_bytes()
        outside = self.root / "outside"
        outside.mkdir()
        for name in ("add-to-menu", "telegram.desktop"):
            shutil.copy2(self.root / "Release" / name, outside / name)
        helper = self.root / "Release/add-to-menu"
        helper.unlink()
        helper.symlink_to(outside / "add-to-menu")

        result = self.script("add-to-menu", "--moved")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must be a regular file", result.stderr)
        self.assertEqual(entry.read_bytes(), original)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_unrepresentable_menu_path_allows_only_a_noop_remove(self):
        self.assertEqual(self.menu("Release").returncode, 0)
        entry = self.root / "data/applications/telegram.desktop"
        links = self.put("config/mimeapps.list", "[Default Applications]\nx-scheme-handler/tg=telegram.desktop;\n")
        autostart = self.put(f"config/autostart/{package.AUTOSTART_ENTRY}.desktop", f"[Desktop Entry]\nTryExec={self.root / 'Release'}/Telegram\n")
        original = {file: file.read_bytes() for file in (entry, links, autostart)}
        self.output = self.root / "Release\n"
        self.assertEqual(self.menu(self.output.name).returncode, 1)
        self.assertEqual(self.script("add-to-menu", "--moved").returncode, 1)
        self.assertEqual(self.script("add-to-menu", "--remove").returncode, 0)
        self.output = self.root / "Other release"
        self.output.mkdir()
        package.add_menu_entry(self.root / "app", {"entry": "telegram.desktop", "icon": "logo.png"}, self.output)
        self.assertEqual(self.script("add-to-menu", "--remove").returncode, 0)
        for file, content in original.items():
            self.assertEqual(file.read_bytes(), content)

    def test_the_listed_programs_and_real_files_are_collected(self):
        description = {"script": "build.py", "engine": "stage.py", "programs": ["Telegram"], "data": ["data/*.lproj/Localizable.strings", "data/zoneinfo"],
                       "licenses": {"LICENSE.txt": "LICENSE"}, "desktop": {"entry": "telegram.desktop", "icon": "logo.png"}, "smoke": []}
        self.put("app/package.json", json.dumps(description))
        self.put("app/build.py", 'HELPERS = {"Helpers": ["Helper"]}\ndef build_helpers(output, jobs):\n    bundle = output / "Fonts_Fonts.resources"\n    bundle.mkdir()\n    (bundle / "math.otf").write_bytes(b"x")\n')
        for name in ("app/LICENSE", "app/telegram.desktop", "app/logo.png", "app/.build/debug/Telegram", "app/.build/debug/Helper", "app/.build/debug/loom-screens",
                     "app/.build/debug/Some_Some.bundle/screen.loomb", "app/.build/modules/Some.h", "app/data/en.lproj/Localizable.strings", "app/data/en.lproj/MainMenu.xib",
                     "app/.build/helpers-build/release/Fonts_Fonts.resources/math.otf", "app/.build/helpers-build/release/Some_Some.bundle/other.loomb",
                     "app/.build/helpers-build/release/Retired_Helper.bundle/old.loomb", "app/.build/helpers-build/release/Fonts_Fonts.resources/old.otf",
                     "app/data/de.lproj/Localizable.strings", "app/data/duck.tgs", "app/data/zoneinfo/zones.res"):
            self.put(name)
        (self.root / "app/data/en.lproj/Localizable.strings").write_text('"a" = "b";', encoding="utf-16")
        package.load(HOST / "build.py").copy_plane(self.root / "app/.build/debug")
        self.link("app/.build/debug/en.lproj", "app/data/en.lproj")
        self.link("app/.build/debug/duck.tgs", "app/data/duck.tgs")
        self.link("app/.build/debug/Some.h", "app/.build/modules/Some.h")
        with patch.object(package, "SYSTEM", "Linux"), patch.object(package, "run") as run:
            app = package.App(self.root / "app")
            app.collect(self.output, self.root / "app/.build/debug", None)
        built, symbols = self.root / "app/.build/debug", self.root / "output-symbols"
        self.assertEqual([call.args for call in run.call_args_list if "--only-keep-debug" in call.args],
                         [("objcopy", "--only-keep-debug", "--compress-debug-sections=zlib", built / name, symbols / f"{name}.debug") for name in ("Telegram", "Helper")])
        self.assertEqual({path.relative_to(self.output).as_posix() for path in self.output.rglob("*") if path.is_file()},
                         {"Telegram.bin", "Helper", "LICENSE.txt", "duck.tgs", "en.lproj/Localizable.strings", "de.lproj/Localizable.strings",
                          "Assets.xcassets/PlaneLogoPlain.dataset/Contents.json", "Assets.xcassets/PlaneLogoPlain.dataset/PlaneLogoPlain.tgs",
                          "zoneinfo/zones.res", "Some_Some.bundle/screen.loomb", "Fonts_Fonts.resources/math.otf", "telegram.desktop", "telegram.png", "add-to-menu", "uninstall"})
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

    def test_the_symbols_stay_beside_the_package_and_older_ones_are_not_overwritten(self):
        output, symbols = self.root / "new", self.root / "new-symbols"
        steps = ("app_information", "check_paths", "collect_libraries", "relocate", "check_package", "check_assembler")
        with patch.object(package, "SYSTEM", "Linux"), patch.object(package, "App") as app, patch.multiple(package, **{name: MagicMock() for name in steps}), \
                patch.object(sys, "argv", ["package.py", str(output)]), patch("shutil.which"), patch("shutil.make_archive", return_value="new.tar.gz"), \
                contextlib.redirect_stdout(io.StringIO()) as printed:
            package.app_information.return_value = {}
            app.return_value.script, app.return_value.resources, app.return_value.library_licences, app.return_value.programs = None, None, None, ["Telegram"]
            app.return_value.build.return_value = (self.root, None)
            app.return_value.collect.side_effect = lambda folder, *_: folder.with_name("new-symbols").mkdir()
            package.main()
            self.assertIn(f"keep {symbols}: crash reports of this package can only be read with it", printed.getvalue())
            shutil.rmtree(output)
            with self.assertRaisesRegex(SystemExit, "new-symbols is already beside the new folder"):
                package.main()
        self.assertFalse(output.exists())

    def test_a_licence_that_stands_in_a_source_file_is_taken_unchanged(self):
        source = self.root / "amalgamation.c"
        source.write_bytes(b"/* Another part\n*/\n/***** Begin file cipher.c *****/\n/*\n** Copyright (c) 2008, Them\n*/\nint a; /* code */\n")
        self.assertEqual(package.licence_text(self.root, "amalgamation.c#Begin file cipher.c"), b"/*\n** Copyright (c) 2008, Them\n*/\n")
        with self.assertRaisesRegex(SystemExit, "no comment after Begin file other.c"):
            package.licence_text(self.root, "amalgamation.c#Begin file other.c")

    def test_a_failed_run_leaves_nothing_behind_and_can_be_repeated(self):
        output, symbols, archive = self.root / "new", self.root / "new-symbols", self.root / "new.tar.gz"
        steps = ("app_information", "check_paths", "collect_libraries", "relocate", "check_package", "check_assembler")

        def cut_short(base, *_):
            Path(f"{base}.tar.gz").write_bytes(b"half")
            raise OSError("no space left")

        with patch.object(package, "SYSTEM", "Linux"), patch.object(package, "App") as app, patch.multiple(package, **{name: MagicMock() for name in steps}), \
                patch.object(sys, "argv", ["package.py", str(output)]), patch("shutil.which"), patch("shutil.make_archive", side_effect=cut_short):
            package.app_information.return_value = {}
            app.return_value.script, app.return_value.resources, app.return_value.library_licences, app.return_value.programs = None, None, None, []
            app.return_value.build.return_value = (self.root, None)
            app.return_value.collect.side_effect = lambda folder, *_: folder.with_name("new-symbols").mkdir()
            for _ in range(2):
                with self.assertRaisesRegex(SystemExit, "could not archive new: no space left"):
                    package.main()
                self.assertEqual(list(self.root.glob("*new*")), [])
            output.mkdir()
            (output / "mine").write_bytes(b"x")
            with self.assertRaisesRegex(SystemExit, "new is already there"):
                package.main()
        self.assertTrue((output / "mine").is_file())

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

    def test_relocation_keeps_the_rest_of_a_large_program(self):
        original = linux_program("/build/temporary/library/path")
        program = self.put("output/App", original + bytes(1024 * 1024))
        expected = bytearray(program.read_bytes())
        (at, start), = package.search_paths(original)
        struct.pack_into("<q", expected, at, package.DT_RPATH)
        replacement = package.BESIDE.encode() + b"\0"
        expected[start:start + len(replacement)] = replacement
        with patch.object(Path, "read_bytes", side_effect=AssertionError("whole file read")), \
                patch.object(Path, "write_bytes", side_effect=AssertionError("whole file write")):
            package.relocate(self.output, ["App"])
        self.assertEqual(program.read_bytes(), expected)

    def test_relocation_checks_every_path_before_changing_any(self):
        data = bytearray(linux_program("/long/enough/for/the/new/path\0/x"))
        (at, start), = package.search_paths(data)
        struct.pack_into("<qQ", data, at + 16, package.DT_RPATH, len(data) - start - 2)
        program = self.put("output/App", bytes(data))
        with self.assertRaisesRegex(SystemExit, "App has no room"):
            package.relocate(self.output, ["App"])
        self.assertEqual(program.read_bytes(), data)

    def test_library_folder_without_room_is_named(self):
        self.put("output/App", linux_program("/short"))
        with self.assertRaisesRegex(SystemExit, "App has no room"):
            package.relocate(self.output, ["App"])

    def refused(self, *lines):
        with patch.object(package, "run") as run, self.assertRaises(SystemExit) as stopped:
            run.return_value.stdout = ldd(*lines)
            package.check_package(self.output, ["App"])
        return str(stopped.exception)

    def native(self, name, text, *arguments):
        source = self.put(f"{name}.c", text)
        binary = self.output / name
        binary.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["cc", str(source), *map(str, arguments), "-o", str(binary)], check=True)
        return binary

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_missing_library_is_reported_before_its_undefined_symbols(self):
        library = self.native("lib/libfixture.so.1", "int fixture(void) { return 1; }", "-shared", "-fPIC", "-Wl,-soname,libfixture.so.1")
        program = self.native("App", "int fixture(void); int main(void) { return fixture() != 1; }", library, "-Wl,-rpath,$ORIGIN/lib")
        package.check_package(self.output, ["App"])
        library.unlink()
        report = subprocess.run(["ldd", "-r", str(program)], capture_output=True, text=True, check=True).stdout
        self.assertIn("libfixture.so.1 => not found", report)
        self.assertIn("undefined symbol: fixture", report)
        with self.assertRaisesRegex(SystemExit, "needs libfixture.so.1, which was not found"):
            package.check_package(self.output, ["App"])

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("ldd"), "needs Linux and ldd")
    def test_a_failed_ldd_names_the_program_and_reports_the_error(self) -> None:
        program = self.put("output/App", b"\x7fEL")
        program.chmod(0o755)
        checks = ((package.collect_libraries, ([],)), (package.check_package, ()))
        for check, options in checks:
            with self.subTest(check=check.__name__):
                with self.assertRaises(SystemExit) as stopped:
                    check(self.output, ["App"], *options)
                self.assertIn(f"cannot inspect libraries of {program}: ldd: not a dynamic executable", str(stopped.exception))

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_the_package_refuses_a_library_missing_a_required_symbol(self):
        library = self.native("lib/libfixture.so.1", "int fixture(void) { return 1; }", "-shared", "-fPIC", "-Wl,-soname,libfixture.so.1")
        program = self.native("App", "int fixture(void); int main(void) { return fixture() != 1; }", library, "-Wl,-rpath,$ORIGIN/lib")
        subprocess.run([str(program)], check=True)
        package.check_package(self.output, ["App"])
        self.native("lib/libfixture.so.1", "int unrelated(void) { return 1; }", "-shared", "-fPIC", "-Wl,-soname,libfixture.so.1")
        self.assertNotEqual(subprocess.run([str(program)], capture_output=True).returncode, 0)
        self.assertEqual(subprocess.run(["ldd", str(program)], capture_output=True).returncode, 0)
        with self.assertRaisesRegex(SystemExit, "undefined symbol: fixture"):
            package.check_package(self.output, ["App"])

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_the_package_refuses_a_library_missing_a_required_version(self):
        source = "int fixture(void) { return 1; }"
        newer = self.put("new.map", "FIXTURE_2 { global: fixture; };\n")
        older = self.put("old.map", "FIXTURE_1 { global: fixture; };\n")
        flags = ["-shared", "-fPIC", "-Wl,-soname,libfixture.so.1"]
        library = self.native("lib/libfixture.so.1", source, *flags, f"-Wl,--version-script={newer}")
        program = self.native("App", "int fixture(void); int main(void) { return fixture() != 1; }", library, "-Wl,-rpath,$ORIGIN/lib")
        subprocess.run([str(program)], check=True)
        package.check_package(self.output, ["App"])
        self.native("lib/libfixture.so.1", source, *flags, f"-Wl,--version-script={older}")
        self.assertNotEqual(subprocess.run([str(program)], capture_output=True).returncode, 0)
        self.assertEqual(subprocess.run(["ldd", str(program)], capture_output=True).returncode, 0)
        with self.assertRaisesRegex(SystemExit, r"version [`']FIXTURE_2' not found"):
            package.check_package(self.output, ["App"])

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("cc") and shutil.which("ldd"), "needs Linux and a C compiler")
    def test_optional_weak_symbols_and_plugins_are_not_rejected(self):
        plugin = self.native("lib/plugin.so", "int host(void); int answer(void) { return host(); }", "-shared", "-fPIC")
        program = self.native("App", """
#include <dlfcn.h>
int host(void) { return 1; }
extern void optional(void) __attribute__((weak));
int main(int argc, char **argv) {
    if (optional) optional();
    void *plugin = dlopen(argv[1], RTLD_NOW);
    if (!plugin) return 1;
    int (*answer)(void) = (int (*)(void)) dlsym(plugin, "answer");
    return !answer || answer() != 1;
}
""", "-Wl,--export-dynamic", "-ldl", "-Wl,-rpath,$ORIGIN/lib")
        subprocess.run([str(program), str(plugin)], check=True)
        package.check_package(self.output, ["App"])

    def test_loader_errors_from_either_stream_are_refused_even_with_status_zero(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        messages = ("undefined symbol: fixture\t(App)", f"{self.output / 'App'}: libfixture.so.1: version `FIXTURE_2' not found (required by App)")
        for message in messages:
            for stream in ("stdout", "stderr"):
                with self.subTest(message=message, stream=stream), patch.object(package, "run") as run:
                    text = ldd("libc.so.6 => /usr/lib/libc.so.6")
                    run.return_value = subprocess.CompletedProcess([], 0, text + (message if stream == "stdout" else ""), message if stream == "stderr" else "")
                    with self.assertRaisesRegex(SystemExit, re.escape(message)):
                        package.check_package(self.output, ["App"])
                    self.assertEqual(run.call_args.args[:2], ("ldd", "-r"))
                    self.assertEqual(run.call_args.kwargs["env"]["LC_ALL"], "C")

    def test_a_nonfatal_loader_version_warning_is_not_a_relocation_error(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        with patch.object(package, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 0, ldd("libc.so.6 => /usr/lib/libc.so.6"),
                                                           "App: libfixture.so.1: no version information available (required by App)")
            package.check_package(self.output, ["App"])

    def test_a_package_that_needs_nothing_outside_passes(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib", package.DT_RPATH))
        with patch.object(package, "run") as run:
            run.return_value.stdout = ldd(f"libwindow.so => {self.output}/lib/libwindow.so", "libc.so.6 => /usr/lib/libc.so.6",
                                          "libasound.so.2 => /usr/lib/libasound.so.2", "/lib64/ld-linux-x86-64.so.2")
            package.check_package(self.output, ["App"])

    def test_direct_library_paths_must_stay_in_the_package(self):
        external = "/opt/Builder SDK/libexample.so"
        for line in (external, f"{external} => {external}"):
            with self.subTest(line=line):
                self.assertIn(f"App would load {external} from {external}", self.refused(line))
        with patch.object(package, "run") as run, patch("shutil.copy2") as copy:
            run.return_value.stdout = ldd(f"{external} => {external}", "/lib64/ld-linux-x86-64.so.2")
            self.assertEqual(package.collect_libraries(self.output, ["App"], []), {})
            copy.assert_not_called()
            run.return_value.stdout = ldd(str(self.output / "lib/libexample.so"), "/lib64/ld-linux-x86-64.so.2")
            package.check_package(self.output, ["App"])

    def test_links_and_paths_outside_the_package_are_found(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        self.assertIn("App would load libwindow.so from /src/target/libwindow.so", self.refused("libwindow.so => /src/target/libwindow.so"))
        self.assertIn("App needs libwindow.so, which was not found", self.refused("libwindow.so => not found"))
        library = self.put("output/lib/libwindow.so", linux_program("$ORIGIN:/src/target"))
        self.assertIn("lib/libwindow.so looks for libraries in /src/target", self.refused())
        library.unlink()
        self.put("outside.tgs")
        self.link("output/duck.tgs", "outside.tgs")
        self.assertIn("duck.tgs is a link", self.refused())

    def test_origin_paths_inside_the_package_remain_unchanged(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        for name, folder in (
            ("lib/libwindow.so", "$ORIGIN/../lib"),
            ("lib/libwindow.so", "$ORIGIN/./child/.."),
            ("lib/sound/libsound.so", "$ORIGIN/../../lib"),
            ("lib/sound/libsound.so", "$ORIGIN/../.."),
        ):
            with self.subTest(name=name, folder=folder):
                library = self.put("output/" + name, linux_program(folder))
                original = library.read_bytes()
                package.relocate(self.output, ["App"])
                with patch.object(package, "run") as run:
                    run.return_value.stdout = ""
                    package.check_package(self.output, ["App"])
                self.assertEqual(library.read_bytes(), original)
                library.unlink()

    def test_origin_paths_that_escape_the_package_are_refused(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        for folder in ("$ORIGIN/../../outside", "$ORIGIN/../../output/lib",
                       "$ORIGIN//../../outside", "$ORIGIN-other"):
            with self.subTest(folder=folder):
                library = self.put("output/lib/libwindow.so", linux_program(folder))
                package.relocate(self.output, ["App"])
                self.assertEqual(package.library_folders(library), [folder])
                self.assertIn(f"lib/libwindow.so looks for libraries in {folder}", self.refused())

    def test_an_origin_path_does_not_make_a_symlink_acceptable(self):
        self.put("output/App", linux_program("$ORIGIN:$ORIGIN/lib"))
        self.put("output/lib/libwindow.so", linux_program("$ORIGIN/zzoutside"))
        (self.root / "outside").mkdir()
        self.link("output/lib/zzoutside", "outside")
        self.assertIn("lib/zzoutside is a link", self.refused())

    def menu(self, folder):
        for name in ("app/telegram.desktop", "app/logo.png"):
            self.put(name, "[Desktop Entry]\nType=Application\nName=Telegram\nExec=Telegram %u\nIcon=telegram\n")
        target = self.root / folder
        target.mkdir()
        package.add_menu_entry(self.root / "app", {"entry": "telegram.desktop", "icon": "logo.png"}, target)
        return subprocess.run(["sh", str(target / "add-to-menu")], env=os.environ | {"XDG_DATA_HOME": str(self.root / "data")}, capture_output=True, text=True)

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_the_menu_keeps_a_foreign_entry_with_the_same_name(self):
        for name in ("Other", "Telegram"):
            with self.subTest(name=name):
                other = self.put("other/Telegram", "#!/bin/sh\n")
                other.chmod(0o755)
                foreign = self.put("data/applications/telegram.desktop", f"[Desktop Entry]\nType=Application\nName={name}\nTryExec={other}\nExec={other} %u\nMimeType=x-scheme-handler/tg;\n")
                original = foreign.read_bytes()
                self.output = self.root / "Telegram for Linux"
                shutil.rmtree(self.output, ignore_errors=True)

                result = self.menu(self.output.name)
                self.assertEqual(result.returncode, 0)
                self.assertIn("Kept the existing", result.stderr)

                self.assertEqual(foreign.read_bytes(), original)
                self.assertEqual(self.script("add-to-menu", "--remove").returncode, 0)
                self.assertEqual(foreign.read_bytes(), original)
                foreign.unlink()

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_the_menu_migrates_an_unmarked_entry_after_the_old_release_is_gone(self):
        old = self.root / "Old Telegram" / "Telegram"
        self.put("Old Telegram/add-to-menu", "#!/bin/sh\n")
        self.put("Old Telegram/uninstall", "#!/bin/sh\n")
        foreign = self.put("data/applications/telegram.desktop", f"[Desktop Entry]\nType=Application\nName=Telegram\nTryExec={old}\nExec=\"{old}\" %u\n")
        self.assertEqual(self.menu("Telegram for Linux").returncode, 0)
        self.assertNotEqual(foreign.read_text().find("X-Telegram-Managed=true"), -1)
        self.assertIn("TryExec=" + str(self.root / "Telegram for Linux" / "Telegram"), foreign.read_text())

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_the_menu_migrates_a_stale_entry_after_the_old_folder_is_removed(self):
        stale = self.root / "Other Telegram" / "Telegram"
        foreign = self.put("data/applications/telegram.desktop", f"[Desktop Entry]\nType=Application\nName=Telegram\nTryExec={stale}\nExec=\"{stale}\" %u\n")
        original = foreign.read_bytes()
        result = self.menu("Telegram for Linux")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stderr, "")
        self.assertNotEqual(foreign.read_bytes(), original)
        self.assertIn("X-Telegram-Managed=true", foreign.read_text())
        self.assertIn("TryExec=" + str(self.root / "Telegram for Linux" / "Telegram"), foreign.read_text())

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_the_menu_entry_points_into_the_folder_where_it_lies(self):
        self.assertEqual(self.menu("Telegram for Linux").returncode, 0)
        folder = self.root / "Telegram for Linux"
        self.assertEqual((self.root / "data/applications/telegram.desktop").read_text(),
                         f'[Desktop Entry]\nType=Application\nName=Telegram\nX-Telegram-Managed=true\nExec="{folder}/Telegram" %u\nTryExec={folder}/Telegram\nIcon={folder}/telegram.png\n')

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("gio"), "requires GLib's desktop launcher")
    def test_the_desktop_opens_the_launcher_in_a_folder_with_reserved_characters(self):
        link = "tg://resolve?domain=telegram&post=42"
        normalized_link = link.replace("?", "/?", 1)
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
                arguments = launched.stdout.splitlines()
                self.assertEqual(len(arguments), 3)
                self.assertEqual(arguments[:2], [str(self.root / folder / "Telegram"), "1"])
                self.assertIn(arguments[2], (link, normalized_link))

    @unittest.skipUnless(sys.platform == "linux", "the menu of a Linux desktop")
    def test_a_folder_with_a_line_break_is_refused(self):
        result = self.menu("two\nlines")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "data").exists())

    @unittest.skipUnless(sys.platform == "linux", "an uninstall manifest for Linux")
    def test_a_file_with_a_line_break_is_refused_before_writing_the_uninstall_manifest(self):
        self.put("output/notes\nbackup")
        with self.assertRaisesRegex(SystemExit, "package file name contains a line break"):
            package.list_files(self.output)
        self.assertFalse((self.output / package.FILES).exists())

    def test_manifest_retry_after_permission_denial_does_not_duplicate_itself(self):
        self.put("output/Telegram")
        self.put(f"output/lib/{package.FILES}")
        package.list_files(self.output)
        manifest = self.output / package.FILES
        original = manifest.read_bytes()
        self.assertCountEqual(manifest.read_text().splitlines(), [f"lib/{package.FILES}", "lib/", "Telegram", package.FILES])
        with patch.object(Path, "replace", side_effect=PermissionError), self.assertRaises(PermissionError):
            package.list_files(self.output)
        self.assertEqual(manifest.read_bytes(), original)
        self.assertEqual(list(self.output.glob(f".{package.FILES}.*")), [])

        package.list_files(self.output)
        self.assertEqual(manifest.read_bytes(), original)
        package.list_files(self.output)
        self.assertEqual(manifest.read_bytes(), original)

    @unittest.skipUnless(sys.platform == "linux", "an uninstall manifest for Linux")
    def test_uninstall_manifest_is_readable_under_a_restrictive_umask(self):
        entry = self.installed()
        manifest = self.output / package.FILES
        manifest.unlink()
        previous = os.umask(0o777)
        try:
            package.list_files(self.output)
        finally:
            os.umask(previous)

        self.assertEqual(stat.S_IMODE(manifest.stat().st_mode), 0o644)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists() or entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "an uninstall manifest for Linux")
    def test_interrupted_manifest_write_keeps_the_previous_file_and_can_retry(self):
        entry = self.installed()
        manifest = self.output / package.FILES
        original = manifest.read_bytes()

        @contextlib.contextmanager
        def interrupted(fd, mode):
            with open(fd, mode) as file:
                def write(text):
                    file.write(text[:8])
                    raise OSError("disk full")

                yield MagicMock(write=write)

        with patch.object(os, "fdopen", interrupted), self.assertRaisesRegex(OSError, "disk full"):
            package.list_files(self.output)

        self.assertEqual(manifest.read_bytes(), original)
        self.assertEqual(list(self.output.glob(f".{package.FILES}.*")), [])
        package.list_files(self.output)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists() or entry.exists())

    def script(self, name, *arguments):
        return subprocess.run(["sh", str(self.output / name), *arguments], env=os.environ | {"XDG_DATA_HOME": str(self.root / "data"), "XDG_CONFIG_HOME": str(self.root / "config")}, capture_output=True, text=True)

    def installed(self, name="Telegram for Linux"):
        self.root = self.root.resolve()
        self.output = self.root / name
        self.assertEqual(self.menu(name).returncode, 0)
        self.put(f"{name}/Telegram", f'#!/bin/sh\necho "$@" >> "{self.root}/started"\n[ ! -e "{self.root}/refuses" ]\n').chmod(0o755)
        self.put(f"{name}/en.lproj/Localizable.strings")
        self.put(f"{name}/lib/sound/lib with space.so")
        package.list_files(self.output)
        return self.root / "data/applications/telegram.desktop"

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_a_copy_in_a_folder_with_reserved_characters_knows_its_own_entry(self):
        for name in ("100% done", "a 'quote' and $5", "one\\two", "a=b", "one\ttwo", "-rf"):
            with self.subTest(folder=name):
                entry = self.installed(name)
                written = entry.read_text()
                self.script("add-to-menu", "--moved")
                self.assertEqual(entry.read_text(), written)
                self.assertEqual(self.script("uninstall").stderr, "")
                self.assertFalse(self.output.exists() or entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_links_no_longer_open_a_removed_app_and_keep_their_other_apps(self):
        handler, tg = "org.telegram.LinkHandler.tg.desktop", "x-scheme-handler/tg"
        for name, listed, left in (
            ("Telegram for Linux", f"[Default Applications]\ntext/html=web.desktop;\n{tg}=telegram.desktop;\n\n[Added Associations]\n{tg}=telegram.desktop;\n", "[Default Applications]\ntext/html=web.desktop;\n\n[Added Associations]\n"),
            ("100% done", f"[Default Applications]\n{tg}={handler};other.desktop;\n\n[Added Associations]\n{tg}=other.desktop;{handler}\n", f"[Default Applications]\n{tg}=other.desktop;\n\n[Added Associations]\n{tg}=other.desktop;\n"),
        ):
            for owner in (None, "/opt/Telegram"):
                with self.subTest(folder=name, owner=owner):
                    (self.root / "data/applications/telegram.desktop").unlink(missing_ok=True)
                    (self.root / "data/applications/org.telegram.LinkHandler.tg.desktop").unlink(missing_ok=True)
                    entry = self.installed(name)
                    links = self.put("config/mimeapps.list", listed)
                    own = self.put(f"data/applications/{handler}", f"[Desktop Entry]\nTryExec={owner or self.output}/Telegram\n")
                    if owner:
                        entry.write_text(f"[Desktop Entry]\nTryExec={owner}/Telegram\n")
                    self.assertEqual(self.script("uninstall").stderr, "")
                    self.assertEqual((entry.exists(), own.exists()), (bool(owner), bool(owner)))
                    self.assertEqual(links.read_text(), listed if owner else left)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_removing_the_app_takes_its_send_files_entry_and_keeps_another_apps(self):
        share = "org.telegram.ShareFiles.desktop"
        for owner in (None, "/opt/Telegram"):
            with self.subTest(owner=owner):
                entry = self.installed()
                own = self.put(f"data/applications/{share}", f"[Desktop Entry]\nTryExec={owner or self.output}/Telegram\n")
                if owner:
                    entry.write_text(f"[Desktop Entry]\nTryExec={owner}/Telegram\n")
                self.assertEqual(self.script("uninstall").stderr, "")
                self.assertEqual(own.exists(), bool(owner))
                own.unlink(missing_ok=True)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_takes_the_start_with_the_computer_entry_of_this_folder_and_no_other(self):
        for folder in ("Telegram for Linux", "100% done"):
            for owner in (None, "/opt/Telegram"):
                with self.subTest(folder=folder, owner=owner):
                    self.installed(folder)
                    own = self.put(f"config/autostart/{package.AUTOSTART_ENTRY}.desktop", f"[Desktop Entry]\nTryExec={owner or self.output}/Telegram\nExec=\"{owner or self.output}/Telegram\" --hidden\n")
                    other = self.put("config/autostart/telegramdesktop.desktop", "[Desktop Entry]\nTryExec=telegram-desktop\nExec=telegram-desktop -autostart\n")
                    self.assertEqual(self.script("uninstall").stderr, "")
                    self.assertEqual((own.exists(), other.exists()), (bool(owner), True))
                    own.unlink(missing_ok=True)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_remove_reads_the_autostart_tryexec_with_spaces_around_equals(self):
        self.output = self.root / "Telegram for Linux"
        self.output.mkdir()
        desktop = json.loads((HOST / "package.json").read_text(encoding="utf-8"))["desktop"]
        package.add_menu_entry(HOST, desktop, self.output)
        owned = f"TryExec = {self.output}/Telegram"
        foreign = "TryExec = /opt/other/Telegram"
        for label, keys, removed in (
            ("canonical", f"TryExec={self.output}/Telegram", True),
            ("spaces", owned, True),
            ("foreign", foreign, False),
            ("action", f"{foreign}\n[Desktop Action Other]\n{owned}", False),
            ("duplicate", f"{owned}\nTryExec=", False),
            ("duplicate group", f"{owned}\n[Desktop Entry]\n{foreign}", False),
            ("absent", None, True),
        ):
            with self.subTest(entry=label):
                entry = self.root / "config/autostart" / f"{package.AUTOSTART_ENTRY}.desktop"
                entry.unlink(missing_ok=True)
                if keys is not None:
                    original = f"[Desktop Entry]\n{keys}\n"
                    self.put(str(entry.relative_to(self.root)), original)
                result = self.script("add-to-menu", "--remove")
                self.assertEqual(result.returncode, 0, result.stderr)
                if removed:
                    self.assertFalse(entry.exists())
                else:
                    self.assertEqual(entry.read_text(encoding="utf-8"), original)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_reads_the_menu_tryexec_with_spaces_around_equals(self):
        entry = self.installed()
        entry.write_text(f"[Desktop Entry]\nTryExec = {self.output}/Telegram\n")

        result = self.script("uninstall")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.output.exists())
        self.assertFalse(entry.exists())

    def test_the_start_entry_the_app_writes_is_the_one_uninstall_removes(self):
        source = (REPOSITORY / "packages/TelegramHost/Sources/TelegramDesktop/Launcher.swift").read_text("utf-8")
        self.assertEqual(re.search(r'autostartEntry = "([^"]+)"', source).group(1), package.AUTOSTART_ENTRY)

    def test_the_list_of_entries_to_remove_holds_every_entry_the_app_writes(self):
        sources = "".join(path.read_text() for path in (REPOSITORY / "packages/TelegramHost/Sources/TelegramDesktop").glob("*.swift"))
        written = set(re.findall(r'"(org\.telegram\.[A-Za-z]+\.desktop)"', sources))
        written.add(re.search(r'"(org\.telegram\.LinkHandler)\.\\\(scheme\)\.desktop"', sources).group(1) + ".tg.desktop")
        self.assertEqual(written, set(package.OWN_ENTRIES))

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_keeps_similar_handler_ids_and_the_users_opt_out(self):
        self.installed()
        handler, other = "org.telegram.LinkHandler.tg.desktop", "org.telegram.LinkHandler-tg.desktop"
        self.put(f"data/applications/{handler}", f"[Desktop Entry]\nTryExec={self.output}/Telegram\n")
        tg = "x-scheme-handler/tg"
        removed = f"[Removed Associations]\n{tg}=telegram.desktop;\n"
        links = self.put("config/mimeapps.list", f"[Default Applications]\n{tg}={other};{handler};\n"
                         f"[Added Associations]\n{tg}={handler};{handler};{other};\n{removed}")
        self.assertEqual(self.script("uninstall").returncode, 0)
        self.assertEqual(links.read_text(), f"[Default Applications]\n{tg}={other};\n"
                         f"[Added Associations]\n{tg}={other};\n{removed}")

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("gio"), "requires GLib on Linux")
    def test_remove_forgets_its_default_in_the_current_desktops(self):
        release = os.environ.get("TELEGRAM_TEST_RELEASE")
        if not release:
            self.skipTest("requires TELEGRAM_TEST_RELEASE")
        self.output = self.root / "Release with spaces"
        self.output.mkdir()
        shutil.copy2(Path(release) / "Telegram", self.output / "Telegram")
        desktop = json.loads((HOST / "package.json").read_text(encoding="utf-8"))["desktop"]
        package.add_menu_entry(HOST, desktop, self.output)
        env = os.environ | {"HOME": str(self.root), "XDG_CURRENT_DESKTOP": "Unlisted:KDE",
                            "XDG_CONFIG_HOME": str(self.root / "config"), "XDG_CONFIG_DIRS": str(self.root / "system-config"),
                            "XDG_DATA_HOME": str(self.root / "data"), "XDG_DATA_DIRS": str(self.root / "system-data"),
                            "LC_ALL": "C"}
        tg = "x-scheme-handler/tg"
        other = self.put("data/applications/other.desktop",
                         f"[Desktop Entry]\nType=Application\nName=Other\nExec=/bin/sh\nMimeType={tg};\n")
        foreign = self.put("data/applications/org.telegram.LinkHandler.tg.desktop",
                           "[Desktop Entry]\nType=Application\nName=Foreign\nExec=/bin/sh\nTryExec=/bin/sh\n")
        generic = self.put("config/mimeapps.list", f"[Default Applications]\n{tg}=other.desktop;\n")
        desktop_default = "[Default Applications]\n"
        preserved = "text/plain=telegram.desktop;\n[Added Associations]\n" + f"{tg}=telegram.desktop;\n"
        original = desktop_default + f"{tg}=telegram.desktop;other.desktop;\n" + preserved
        kde = self.put("config/kde-mimeapps.list", original)
        archived = self.put("data/applications/kde-mimeapps.list", original)
        inactive = self.put("config/gnome-mimeapps.list", original)
        protected = {file: file.read_bytes() for file in (other, foreign, generic, inactive)}

        def run(*command):
            return subprocess.run(command, env=env, capture_output=True, text=True, timeout=5, check=True).stdout

        def default():
            return run("gio", "mime", tg).splitlines()[0].rsplit(" ", 1)[-1]

        run(self.output / "add-to-menu")
        before = default()
        run(self.output / "add-to-menu", "--remove")
        removed = default()
        run(self.output / "add-to-menu")
        reinstalled = default()
        self.assertEqual((before, removed, reinstalled), ("telegram.desktop", "other.desktop", "other.desktop"))
        for file in (kde, archived):
            self.assertEqual(file.read_text(), desktop_default + f"{tg}=other.desktop;\n" + preserved)
        for file, contents in protected.items():
            self.assertEqual(file.read_bytes(), contents)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_can_retry_a_failed_mimeapps_update(self):
        entry = self.installed("Телеграм для Linux")
        original = "[Default Applications]\nx-scheme-handler/tg=telegram.desktop;another.desktop;\n"
        links = self.put("config/mimeapps.list", original)
        mode = stat.S_IMODE(links.parent.stat().st_mode)
        links.parent.chmod(0o555)
        try:
            if os.access(links.parent, os.W_OK):
                self.skipTest("directory permissions do not prevent writes")
            self.assertNotEqual(self.script("uninstall").returncode, 0)
            self.assertTrue(entry.exists(), "на повторе нужно определить владельца ярлыка")
            self.assertEqual(links.read_text(), original)
        finally:
            links.parent.chmod(mode)

        self.assertEqual(self.script("uninstall").returncode, 0)
        self.assertFalse(entry.exists() or self.output.exists())
        self.assertEqual(links.read_text(), original.replace("telegram.desktop;", ""))

    @unittest.skipUnless(sys.platform == "linux", "a Linux desktop launcher")
    def test_uninstall_can_retry_a_failed_menu_entry_removal(self):
        entry = self.installed("Телеграм для Linux")
        original = "[Default Applications]\nx-scheme-handler/tg=telegram.desktop;another.desktop;\n"
        links = self.put("config/mimeapps.list", original)
        applications = self.root / "data/applications"
        mode = stat.S_IMODE(applications.stat().st_mode)
        applications.chmod(0o555)
        try:
            if os.access(applications, os.W_OK):
                self.skipTest("directory permissions do not prevent removal")
            result = self.script("uninstall")
            self.assertNotEqual(result.returncode, 0)
            self.assertTrue(entry.exists())
            self.assertEqual(links.read_text(), original)
        finally:
            applications.chmod(mode)

        self.assertEqual(self.script("uninstall").returncode, 0)
        self.assertFalse(entry.exists() or self.output.exists())
        self.assertEqual(links.read_text(), original.replace("telegram.desktop;", ""))

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_removes_a_final_handler_from_a_crlf_list(self):
        self.installed()
        tg = "x-scheme-handler/tg"
        default = f"[Default Applications]\r\n{tg}="
        added = f"[Added Associations]\r\n{tg}="
        kept = f"[Removed Associations]\r\n{tg}=telegram.desktop\r\n"
        links = self.put("config/mimeapps.list", "")
        links.write_bytes(f"{default}other.desktop;telegram.desktop\r\n"
                          f"{added}telegram.desktop\r\n{kept}".encode())
        self.assertEqual(self.script("uninstall").returncode, 0)
        self.assertEqual(links.read_bytes(), f"{default}other.desktop;\r\n"
                         f"[Added Associations]\r\n{kept}".encode())

    def started(self):
        return (self.root / "started").read_text().split() if (self.root / "started").exists() else []

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_removing_the_app_takes_the_menu_entry_and_the_accounts_only_with_the_option(self):
        for arguments in ([], ["--remove-data"]):
            with self.subTest(arguments=arguments):
                entry = self.installed()
                result = self.script("uninstall", *arguments)
                self.assertEqual((result.returncode, result.stderr), (0, ""))
                self.assertFalse(self.output.exists() or entry.exists())
                self.assertEqual(self.started(), arguments)
                (self.root / "started").unlink(missing_ok=True)

    @unittest.skipUnless(sys.platform == "linux" and os.geteuid() != 0, "needs Linux permissions for a non-root user")
    def test_incomplete_uninstall_can_be_retried(self):
        entry = self.installed()
        locked = self.output / "en.lproj"
        locked.chmod(0o555)
        try:
            result = self.script("uninstall")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("run uninstall again", result.stderr)
            self.assertTrue((locked / "Localizable.strings").exists())
            for name in ("uninstall", "add-to-menu", package.FILES):
                self.assertTrue((self.output / name).is_file(), name)
            self.assertFalse(entry.exists())
        finally:
            locked.chmod(0o755)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists() or entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "needs a Linux uninstall script")
    def test_uninstall_keeps_its_retry_files_when_helper_cleanup_fails(self):
        self.installed()
        helper = self.output / "add-to-menu"
        original = helper.read_bytes()
        helper.write_text("#!/bin/sh\nrm -f -- \"$0\"\nmkdir -- \"$0\"\n")
        helper.chmod(0o755)

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.output / "uninstall").is_file())
        self.assertTrue((self.output / package.FILES).is_file())

        helper.rmdir()
        helper.write_bytes(original)
        helper.chmod(0o755)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "needs a Linux uninstall script")
    def test_uninstall_rejects_a_partial_helper_before_removing_files(self):
        entry = self.installed()
        helper = self.output / "add-to-menu"
        original = helper.read_bytes()
        helper.unlink()
        helper.mkdir()

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(entry.exists())
        self.assertTrue((self.output / "en.lproj/Localizable.strings").exists())
        self.assertTrue((self.output / package.FILES).is_file())

        helper.rmdir()
        helper.write_bytes(original)
        helper.chmod(0o755)
        result = self.script("uninstall")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_checks_parent_directories_missing_from_the_manifest(self):
        entry = self.installed()
        outside = self.put("outside/nested/item")
        self.link("Telegram for Linux/lib/extra", "outside")
        for path in ("lib/extra/nested/item", "lib/extra/nested/"):
            with self.subTest(path=path):
                (self.output / package.FILES).write_text(f"Telegram\n{path}\n")
                result = self.script("uninstall")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("symbolic-link directory", result.stderr)
                self.assertTrue(entry.exists() and (self.output / "Telegram").exists())
                self.assertEqual(outside.read_bytes(), b"x")

    @unittest.skipUnless(sys.platform == "linux", "a package manifest for Linux")
    def test_uninstall_manifest_refuses_a_file_ending_in_a_carriage_return(self):
        self.put("output/name\r")
        with self.assertRaisesRegex(SystemExit, "package file name contains a line break"):
            package.list_files(self.output)
        self.assertFalse((self.output / package.FILES).exists())

    @unittest.skipUnless(sys.platform == "linux", "a package manifest for Linux")
    def test_uninstall_removes_files_from_a_crlf_manifest(self):
        self.installed()
        manifest = self.output / package.FILES
        manifest.write_bytes(manifest.read_bytes().replace(b"\n", b"\r\n"))

        result = self.script("uninstall")

        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_rejects_file_paths_outside_the_package(self):
        entry = self.installed()
        outside = self.root / "outside"
        outside.write_bytes(b"protected")
        (self.output / package.FILES).write_text("../outside\n")

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not a relative package path", result.stderr)
        self.assertTrue(outside.exists() and entry.exists() and self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_rejects_directory_paths_outside_the_package(self):
        entry = self.installed()
        outside = self.root / "outside-dir"
        outside.mkdir()
        (self.output / package.FILES).write_text("../outside-dir/\n")

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not a relative package path", result.stderr)
        self.assertTrue(outside.exists() and entry.exists() and self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_accepts_normal_relative_manifest_paths(self):
        entry = self.installed()

        result = self.script("uninstall")

        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertFalse(entry.exists() or self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_does_not_partly_remove_files_when_a_file_is_a_dangling_symlink(self):
        entry = self.installed()
        dangling = self.output / "lib/sound/lib with space.so"
        dangling.unlink()
        dangling.symlink_to(self.root / "missing-target")
        package.list_files(self.output)

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("is a symbolic link", result.stderr)
        self.assertTrue(dangling.is_symlink())
        self.assertTrue(entry.exists() and self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_uninstall_does_not_partly_remove_files_when_a_directory_is_a_symlink(self):
        self.installed()
        target = self.root / "outside"
        target.mkdir()
        link = self.output / "extra"
        link.symlink_to(target, target_is_directory=True)
        self.put("Telegram for Linux/extra2")
        package.list_files(self.output)

        result = self.script("uninstall")

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(link.is_symlink() and (self.output / "extra2").exists())
        self.assertTrue(self.output.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_nothing_is_removed_after_a_mistake_or_when_the_accounts_stay(self):
        entry = self.installed()
        for arguments in (["--all"], ["--remove-data", "more"]):
            self.assertEqual(self.script("uninstall", *arguments).returncode, 2)
        self.put("refuses")
        self.assertEqual(self.script("uninstall", "--remove-data").returncode, 1)
        (self.output / package.FILES).rename(self.root / "list")
        self.assertIn("package-files is missing", self.script("uninstall").stderr)
        self.assertTrue(entry.exists() and (self.output / "en.lproj/Localizable.strings").exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_files_of_others_and_the_entry_of_another_copy_stay(self):
        entry = self.installed()
        entry.write_text(entry.read_text().replace(str(self.output), "/opt/Telegram"))
        for name in ("notes.txt", "lib/mine.so"):
            self.put(f"Telegram for Linux/{name}")
        self.assertIn("holds other files and stays", self.script("uninstall").stdout)
        self.assertEqual({path.relative_to(self.output).as_posix() for path in self.output.rglob("*")}, {"notes.txt", "lib", "lib/mine.so"})
        self.assertTrue(entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "reads /proc")
    def test_a_running_app_is_not_removed(self):
        self.installed()
        sleeper = shutil.copy2(shutil.which("sleep"), self.output / "sleep")
        running = subprocess.Popen([sleeper, "60"])
        try:
            self.assertIn("Telegram is running", self.script("uninstall").stderr)
            self.assertTrue((self.output / "Telegram").exists())
        finally:
            running.kill()
            running.wait()

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_the_menu_entry_follows_a_moved_folder_but_not_a_second_copy(self):
        for label, ending in (("LF", b"\n"), ("CRLF", b"\r\n")):
            with self.subTest(line_endings=label):
                entry = self.installed(f"First copy {label}")
                lines = entry.read_bytes().splitlines() + ["Name[ru]=Телеграм".encode(), b""]
                written = ending.join(lines)
                entry.write_bytes(written)
                first, second = self.output, self.root / f"Second copy {label}"
                shutil.copytree(first, second)
                self.output = second
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                self.assertEqual(entry.read_bytes(), written)
                first.rename(self.root / f"Moved original {label}")
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                self.assertEqual(entry.read_bytes(), written.replace(os.fsencode(first), os.fsencode(second)))
                entry.unlink()
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                self.assertFalse(entry.exists())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_a_moved_menu_entry_reads_spaces_around_equals_in_its_own_section(self):
        entry = self.installed("First copy")
        original = entry.read_bytes().replace(b"\n", b"\r\n")
        extra = b"[Desktop Action Open]\r\nExec = other\r\nIcon = other\r\n"
        spaced = original.replace(b"Exec=", b"Exec = ").replace(b"Icon=", b"Icon\t=\t")
        first = self.output
        self.output = first.rename(self.root / "Moved copy")
        for duplicate in (b"TryExec=/other\r\n", b""):
            with self.subTest(duplicate=duplicate):
                written = spaced + duplicate + extra
                entry.write_bytes(written)
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                moved = original.replace(os.fsencode(first), os.fsencode(self.output))
                self.assertEqual(entry.read_bytes(), written if duplicate else moved + extra)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_the_menu_follows_a_move_when_the_old_path_is_no_longer_a_program(self):
        for kind in ("directory", "file"):
            with self.subTest(kind=kind):
                entry = self.installed(kind)
                written, first = entry.read_text(), self.output
                self.output = first.rename(self.root / f"Moved {kind}")
                first.mkdir()
                old = first / "Telegram"
                if kind == "directory":
                    old.mkdir()
                else:
                    old.touch()
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                self.assertEqual(entry.read_text(), written.replace(str(first), str(self.output)))

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_the_menu_follows_the_binary_when_only_its_old_launcher_remains(self):
        for kind in ("missing binary", "working copy", "other launcher", "incomplete new copy"):
            with self.subTest(kind=kind):
                entry = self.installed(kind)
                written, first = entry.read_text(), self.output
                launcher = package.LAUNCHER.replace("@PROGRAM@", "Telegram.bin")
                self.put(f"{kind}/Telegram", launcher if kind != "other launcher" else "#!/bin/sh\nexit 0\n").chmod(0o755)
                if kind == "working copy":
                    self.put(f"{kind}/Telegram.bin").chmod(0o755)
                self.output = self.root / f"Moved {kind}"
                shutil.copytree(first, self.output)
                self.put(f"Moved {kind}/Telegram", launcher).chmod(0o755)
                if kind != "incomplete new copy":
                    self.put(f"Moved {kind}/Telegram.bin").chmod(0o755)
                self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
                expected = written.replace(str(first), str(self.output)) if kind == "missing binary" else written
                self.assertEqual(entry.read_text(), expected)

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_autostart_follows_a_moved_package_without_a_menu_entry(self):
        desktop = json.loads((HOST / "package.json").read_text(encoding="utf-8"))["desktop"]
        package.add_menu_entry(HOST, desktop, self.output)
        for program in ("Telegram", "Telegram.bin"):
            self.put(f"output/{program}").chmod(0o755)
        old = self.output
        self.output = self.root / "Moved Telegram"
        shutil.copytree(old, self.output)
        menu = self.root / "data/applications/telegram.desktop"
        original = (f"[Desktop Entry]\nType=Application\nName=Telegram\nTryExec={old}/Telegram\n"
                    f'Exec="{old}/Telegram"\nTerminal=false\n')
        entry = self.put(f"config/autostart/{package.AUTOSTART_ENTRY}.desktop", original)

        def check(expected):
            result = self.script("add-to-menu", "--moved")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(entry.read_text(), expected)

        check(original)
        other = old.rename(self.root / "Another copy")
        old.symlink_to(self.root / "missing", target_is_directory=True)
        check(original)
        old.unlink()
        self.link("data/applications/telegram.desktop", "missing")
        check(original)
        self.assertTrue(menu.is_symlink())
        menu.unlink()
        foreign = f"[Desktop Entry]\nTryExec={other}/Telegram\n"
        menu.write_text(foreign)
        check(original)
        self.assertEqual(menu.read_text(), foreign)
        menu.unlink()
        for changed in (original + "Hidden=true\n", original + "X-GNOME-Autostart-enabled=false\n",
                        original.replace("Name=Telegram", "Name=Other"), original.replace("Type=Application", "Type=Link"),
                        original.replace('Exec="', 'Exec=custom "'), original + f"TryExec={old}/Telegram\n"):
            with self.subTest(entry=changed):
                entry.write_text(changed)
                check(changed)
        entry.write_text(original)
        linked = entry.rename(self.root / "linked.desktop")
        entry.symlink_to(linked)
        check(original)
        self.assertTrue(entry.is_symlink())
        linked.replace(entry)
        destination = self.output
        self.output = destination.rename(self.root / "a=b 50%")
        check(original)
        self.output = self.output.rename(destination)
        moved = original.replace(str(old), str(self.output))
        check(moved)
        check(moved)
        self.assertFalse(menu.exists())

    @unittest.skipUnless(sys.platform == "linux", "a Linux desktop launcher")
    def test_a_failed_menu_write_does_not_move_autostart(self):
        entry = self.installed("First copy")
        self.put("First copy/Telegram.bin").chmod(0o755)
        written = entry.read_bytes()
        first = self.output
        moved = self.root / "Moved copy"
        shutil.copytree(first, moved)
        autostart = self.put(f"config/autostart/{package.AUTOSTART_ENTRY}.desktop",
                             f"[Desktop Entry]\nTryExec={first}/Telegram\nExec=\"{first}/Telegram\"\n")
        first.rename(self.root / "Moved original")
        self.output = moved
        entry.chmod(0o444)
        try:
            failed = self.script("add-to-menu", "--moved")
            self.assertNotEqual(failed.returncode, 0)
            self.assertEqual(entry.read_bytes(), written)
            self.assertIn(f"TryExec={first}/Telegram", autostart.read_text())
        finally:
            entry.chmod(0o644)
        self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
        self.assertIn(f"TryExec={moved}/Telegram", entry.read_text())
        self.assertIn(f"TryExec={moved}/Telegram", autostart.read_text())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_autostart_follows_a_moved_release(self):
        release = os.environ.get("TELEGRAM_TEST_RELEASE")
        generator = Path("/usr/lib/systemd/user-generators/systemd-xdg-autostart-generator")
        if not release or not generator.is_file():
            self.skipTest("requires systemd-xdg-autostart-generator and TELEGRAM_TEST_RELEASE")
        release = Path(release)
        binary = self.root / "release-binary"
        shutil.copy2(release / "Telegram.bin", binary)
        description = json.loads((HOST / "package.json").read_text(encoding="utf-8"))

        def services(case, phase, env):
            output = case / phase
            for name in ("normal", "early", "late"):
                (output / name).mkdir(parents=True)
            subprocess.run([generator, *(output / name for name in ("normal", "early", "late"))],
                           env=env, capture_output=True, text=True, check=True)
            return [file.read_text(encoding="utf-8") for file in output.rglob("*Autostart*.service")
                    if not file.is_symlink()]

        for scenario in ("owned", "spaced", "foreign", "hidden", "hidden-spaced", "disabled",
                         "disabled-spaced", "duplicate", "duplicate-group", "absent"):
            with self.subTest(scenario=scenario):
                case = self.root / scenario
                old = case / "Release old"
                old.mkdir(parents=True)
                shutil.copy2(release / "Telegram", old / "Telegram")
                (old / "Telegram.bin").hardlink_to(binary)
                package.add_menu_entry(HOST, description["desktop"], old)
                runtime = case / "runtime"
                runtime.mkdir(mode=0o700)
                env = os.environ | {"HOME": str(case), "XDG_DATA_HOME": str(case / "data"),
                                    "XDG_CONFIG_HOME": str(case / "config"), "XDG_CONFIG_DIRS": str(case / "system"),
                                    "XDG_RUNTIME_DIR": str(runtime)}
                subprocess.run([old / "add-to-menu"], env=env, capture_output=True, check=True)
                entry = case / "config/autostart" / f"{package.AUTOSTART_ENTRY}.desktop"
                if scenario != "absent":
                    entry.parent.mkdir(parents=True)
                    command = "/usr/bin/true" if scenario == "foreign" else f'"{old}/Telegram"'
                    separator = " = " if scenario in ("spaced", "foreign", "duplicate") else "="
                    flags = {"hidden": "Hidden=true\n", "hidden-spaced": "Hidden = true\n",
                             "disabled": "X-GNOME-Autostart-enabled=false\n",
                             "disabled-spaced": "X-GNOME-Autostart-enabled = false\n",
                             "duplicate": f"TryExec = {old}/Telegram\n",
                             "duplicate-group": f"[Desktop Entry]\nTryExec = {old}/Telegram\n"}
                    entry.write_text(f"[Desktop Entry]\nType=Application\nName=Telegram\n"
                                     f"TryExec{separator}{old}/Telegram\nExec{separator}{command}\nTerminal=false\n"
                                     + flags.get(scenario, ""), encoding="utf-8")
                previous = entry.read_bytes() if entry.exists() else None
                if scenario in ("owned", "spaced"):
                    self.assertTrue(services(case, "original", env))
                moved = old.rename(case / "Release moved")
                self.assertEqual(services(case, "stale", env), [])
                subprocess.run([moved / "add-to-menu", "--moved"], env=env, capture_output=True, check=True)
                menu = case / "data/applications/telegram.desktop"
                self.assertIn(f"TryExec={moved}/Telegram", menu.read_text(encoding="utf-8"))
                generated = services(case, "updated", env)
                if scenario in ("owned", "spaced"):
                    expected = previous.replace(os.fsencode(old), os.fsencode(moved))
                    self.assertEqual(entry.read_bytes(), expected.replace(b"Exec = ", b"Exec="))
                    self.assertEqual(len(generated), 1)
                    self.assertIn(f"{moved}/Telegram", generated[0])
                else:
                    self.assertEqual(entry.read_bytes() if entry.exists() else None, previous)
                    self.assertEqual(generated, [])

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_autostart_follows_a_moved_release_when_path_has_equals(self):
        self.installed("Release=old")
        self.put("Release=old/Telegram.bin", b"binary").chmod(0o755)
        autostart = self.put(f"config/autostart/{package.AUTOSTART_ENTRY}.desktop",
                             f"[Desktop Entry]\nTryExec={self.output}/Telegram\nExec=\"{self.output}/Telegram\"\n")
        moved = self.output.rename(self.root / "Release moved")
        self.output = moved
        result = self.script("add-to-menu", "--moved")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(autostart.read_text(),
                         f"[Desktop Entry]\nTryExec={moved}/Telegram\nExec=\"{moved}/Telegram\"\n")
        self.assertIn(f"TryExec={moved}/Telegram",
                      (self.root / "data/applications/telegram.desktop").read_text())

    @unittest.skipUnless(sys.platform == "linux", "a script for Linux")
    def test_the_menu_entry_survives_a_missing_template_and_follows_the_next_start(self):
        entry = self.installed()
        written, first = entry.read_text(), self.output
        self.output = first.rename(self.root / "Moved")
        template = self.output / "telegram.desktop"
        saved = template.rename(self.root / "saved")
        for args in ([], ["--moved"]):
            self.assertNotEqual(self.script("add-to-menu", *args).returncode, 0)
            self.assertEqual(entry.read_text(), written)
        saved.rename(template)
        self.assertEqual(self.script("add-to-menu", "--moved").returncode, 0)
        self.assertEqual(entry.read_text(), written.replace(str(first), str(self.output)))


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

    def test_unusable_update_feeds_are_rejected_before_the_build(self):
        for url in (
            "http://example.org/versions.xml", "https:///versions.xml", "file:versions.xml",
            "https://example.invalid:65536/versions.xml", "https://example.invalid:abc/versions.xml",
            "https://[::1]:65536/versions.xml",
        ):
            with self.subTest(url=url):
                result = subprocess.run([sys.executable, "-B", str(Path(package.__file__)), "output",
                                         "--jobs", "0", "--feed", url], capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn("argument --feed: use an HTTPS URL with a host or an absolute file URL", result.stderr)
        for url in (
            "https://example.org/versions.xml", "https://example.org:8443/versions.xml",
            "https://[::1]:8443/versions.xml", "file:///tmp/with a space/versions.xml",
        ):
            with self.subTest(url=url):
                self.assertEqual(package.update_feed(url), url)
                result = subprocess.run([sys.executable, "-B", str(Path(package.__file__)), "output",
                                         "--jobs", "0", "--feed", url], capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn("--jobs must be a positive integer", result.stderr)

    def test_the_app_looks_for_updates_only_with_a_feed(self):
        app = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
        self.assertNotIn("SUFeedURL", package.app_information(app))
        information = package.app_information(app, feed="https://example.org/feed.xml")
        self.assertEqual(information["SUFeedURL"], "https://example.org/feed.xml")
        self.assertRegex(information["SUPublicEDKey"], r"^[A-Za-z0-9+/]{43}=$")
        with self.assertRaisesRegex(SystemExit, "SUPublicEDKey, and it gives no value"):
            package.app_information(self.tree(), feed="https://example.org/feed.xml")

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
            with patch.object(sys, "argv", ["package.py", "--tree", str(HOST), "never made"]), \
                    patch("shutil.which", side_effect=lambda name: None if name == missing else name), \
                    patch.object(package, "load") as load, self.assertRaises(SystemExit) as stopped:
                package.main()
            self.assertIn(f"{missing} is not on PATH", str(stopped.exception))
            load.assert_not_called()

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

    def test_linux_smoke_isolates_desktop_files_but_keeps_the_session(self):
        with tempfile.TemporaryDirectory() as scratch, patch.object(package, "SYSTEM", "Linux"), patch.object(package, "without_network", return_value=[]), patch("subprocess.run") as run:
            root = Path(scratch)
            inherited = {"HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"), "DISPLAY": ":9", "WAYLAND_DISPLAY": "wayland-9",
                         "XAUTHORITY": str(root / "xauth"), "DBUS_SESSION_BUS_ADDRESS": f"unix:path={root / 'bus'}"}
            paths = {"XDG_DATA_HOME": str(root / "data"), "XDG_CONFIG_HOME": str(root / "config")}
            (root / "Telegram-test").mkdir()
            run.return_value.returncode = 1
            with patch.dict(os.environ, inherited | paths | {"LD_PRELOAD": "smoke-marker", "LD_LIBRARY_PATH": str(root / "libraries")}), self.assertRaises(SystemExit):
                package.smoke(root / "Telegram-test", "Telegram", [])
            environment = run.call_args.kwargs["env"]
            self.assertIsNone(environment.get("LD_LIBRARY_PATH"))
            self.assertIsNone(environment.get("LD_PRELOAD"))
            for key, value in inherited.items():
                self.assertEqual(environment[key], value)
            self.assertNotEqual(environment["XDG_DATA_HOME"], environment["XDG_CONFIG_HOME"])
            for key, value in paths.items():
                isolated = Path(environment[key])
                self.assertNotEqual(environment[key], value)
                self.assertTrue(isolated.is_absolute() and isolated.is_relative_to(run.call_args.kwargs["cwd"]))
                self.assertFalse(isolated.exists())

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

    def test_archive_name_cannot_occupy_the_profile_or_screenshot(self):
        rows = b"".join(b"\0" + bytes(range(row * 32, row * 32 + 32)) for row in range(8))
        (self.folder / "ready.png").write_bytes(png(8, 8, 6, rows))
        program = self.folder / "App"
        program.write_text('#!/bin/sh\n[ ! -e "$2" ] && [ ! -e "$4" ] && cp "$(dirname "$0")/ready.png" "$4"\n')
        program.chmod(0o755)
        for name in ("data", "shot.png"):
            with self.subTest(name=name):
                self.folder = self.folder.rename(self.folder.with_name(name))
                archive = package.archive_package(self.folder, "gztar")
                with contextlib.redirect_stdout(io.StringIO()) as output:
                    package.smoke(archive, "App", [])
                self.assertIn("64 colours in 8x8", output.getvalue())

    @unittest.skipUnless(sys.platform == "linux", "starts the Linux package wrapper")
    def test_smoke_of_an_archive_does_not_move_the_installed_menu_entry(self):
        root = self.folder.parent
        assets = root / "assets"
        assets.mkdir()
        (assets / "telegram.desktop").write_text("[Desktop Entry]\nType=Application\nName=Telegram\nExec=Telegram %u\nIcon=telegram\n")
        (assets / "logo.png").touch()
        package.add_menu_entry(assets, {"entry": "telegram.desktop", "icon": "logo.png"}, self.folder)
        launcher = self.folder / "Telegram"
        launcher.write_text(package.LAUNCHER.replace("@PROGRAM@", "Telegram.bin"))
        launcher.chmod(0o755)
        program = self.folder / "Telegram.bin"
        program.write_text('#!/bin/sh\n[ "$3" = --sample ] || exit 3\nmkdir -p "$XDG_CONFIG_HOME"\n: > "$XDG_CONFIG_HOME/telegram-smoke-marker"\ncp "$(dirname "$0")/ready.png" "$7"\n')
        program.chmod(0o755)
        rows = b"".join(b"\0" + bytes(range(row * 32, row * 32 + 32)) for row in range(8))
        (self.folder / "ready.png").write_bytes(png(8, 8, 6, rows))
        archive = Path(shutil.make_archive(str(root / "package"), "gztar", root, self.folder.name))
        old, moved = root / "installed", root / "moved"
        shutil.copytree(self.folder, old)
        home, data, config = root / "home", root / "data", root / "config"
        for path in (home, data, config):
            path.mkdir()
        with patch.dict(os.environ, {"HOME": str(home), "XDG_DATA_HOME": str(data), "XDG_CONFIG_HOME": str(config)}):
            subprocess.run([str(old / "add-to-menu")], check=True, capture_output=True)
            entry = data / "applications/telegram.desktop"
            before = entry.read_bytes()
            self.assertIn(f"TryExec={old}/Telegram".encode(), before)
            package.smoke(archive, "Telegram", ["--sample", "--wait", "10"])
            self.assertEqual(entry.read_bytes(), before)
            old.rename(moved)
            package.smoke(archive, "Telegram", ["--sample", "--wait", "10"])
            self.assertEqual(entry.read_bytes(), before)
            self.assertTrue((moved / "Telegram").is_file())
            self.assertFalse((config / "telegram-smoke-marker").exists())

    def test_blank_and_failed_starts_are_reported(self):
        for script, rows, message in (('cp "$(dirname "$0")/ready.png" "$7"', (b"\0" + bytes(32)) * 8, "is blank"), ('echo no font >&2; cp "$(dirname "$0")/ready.png" "$7"', (b"\0" + bytes(32)) * 8, "is blank\nno font"), ("echo no display >&2; exit 3", None, "no display"), ("exit 0", None, "no screenshot")):
            with self.subTest(message), self.assertRaises(SystemExit) as stopped:
                self.smoke(script, rows)
            self.assertIn(message, str(stopped.exception))

    def test_a_missing_program_is_reported_without_a_traceback(self):
        with patch.object(package, "without_network", return_value=[]), self.assertRaisesRegex(SystemExit, "could not start"):
            package.smoke(self.folder, "App", [])


if __name__ == "__main__":
    unittest.main()
