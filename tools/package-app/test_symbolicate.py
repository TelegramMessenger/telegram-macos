import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import DEFAULT, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import package
import symbolicate
import test_package

CRASH = r"""#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <ucontext.h>
#include <unistd.h>

static void *back;

static unsigned long offset(void *address) {
    Dl_info image;
    dladdr(address, &image);
    return (unsigned long)address - (unsigned long)image.dli_fbase;
}

static void caught(int signal, siginfo_t *information, void *context) {
    ucontext_t *state = context;
#if defined(__aarch64__)
    void *counter = (void *)state->uc_mcontext.pc;
#else
    void *counter = (void *)state->uc_mcontext.gregs[REG_RIP];
#endif
    printf("%lu %lu\n", offset(counter), offset(back));
    fflush(stdout);
    _exit(0);
}

__attribute__((noinline)) void fall(volatile int *nothing) {
    back = __builtin_return_address(0);
    *nothing = 1;
}

__attribute__((noinline)) void caller(volatile int *nothing) {
    fall(nothing);
    __asm__ volatile("nop");
}

int main(void) {
    struct sigaction action = {0};
    action.sa_sigaction = caught;
    action.sa_flags = SA_SIGINFO;
    sigaction(SIGSEGV, &action, 0);
    caller(0);
    return 1;
}
"""
PORTABLE = r"""volatile int *nothing;

__declspec(noinline) void fall(void) {
    *nothing = 1;
}

int main(void) {
    fall();
    return 0;
}
"""
SPANNING = r"""volatile int *nothing;

__declspec(noinline) void fall(void) {
    __asm__ volatile(".rept 7000\nnop\n.endr");
    *nothing = 1;
}

int main(void) {
    fall();
    return 0;
}
"""
SYMBOLIZER = symbolicate.find_symbolizer()
READOBJ = shutil.which("llvm-readobj") or shutil.which("llvm-readobj-18")


def report(folder, images, *threads):
    path = folder / "crash.ips"
    body = {"usedImages": images, "faultingThread": 0, "threads": [
        {"triggered": not number, "frames": [{"imageIndex": index, "imageOffset": offset} for index, offset in frames]} for number, frames in enumerate(threads)]}
    path.write_text('{"name":"Telegram"}\n' + json.dumps(body))
    return path


class Folder(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="Telegram symbols ")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()


@unittest.skipUnless(sys.platform == "linux" and SYMBOLIZER and all(map(shutil.which, ("cc", "objcopy", "strip"))), "needs Linux, a C compiler and llvm-symbolizer")
class LinuxCrashTests(Folder):
    def test_a_crash_of_a_stripped_program_is_read_with_the_kept_symbols(self):
        self.check_linux_stack()

    def test_interactive_symbolizer_format_does_not_hide_frames(self):
        with patch.dict(os.environ, {"LLVM_SYMBOLIZER_OPTS": "--pretty-print"}):
            self.check_linux_stack()

    def test_a_fixed_address_executable_uses_the_same_report_offsets(self):
        self.check_linux_stack("-no-pie")

    def check_linux_stack(self, *flags):
        source, built, shipped, symbols = self.root / "crash.c", self.root / "Program", self.root / "Program.bin", self.root / "symbols"
        source.write_text(CRASH)
        subprocess.run(["cc", *flags, "-g", "-O1", "-fno-optimize-sibling-calls", "-Wl,--build-id=sha1", str(source), "-o", str(built), "-ldl"], check=True)
        shutil.copy2(built, shipped)
        with patch.object(package, "SYSTEM", "Linux"):
            package.keep_symbols(built, shipped, symbols)
        subprocess.run(["strip", str(shipped)], check=True)
        crashed, returned = map(int, subprocess.run([str(shipped)], check=True, capture_output=True, text=True).stdout.split())
        build = symbolicate.identity(shipped)
        self.assertRegex(build, "^[0-9a-f]{40}$")
        path = report(self.root, [{"name": "Program.bin", "buildID": build}], [(0, crashed), (0, returned)])
        read = symbolicate.symbolicate(path, [symbols])
        self.assertRegex(read, r"0 Program.bin \+0x[0-9a-f]+ fall at .*crash\.c:30:")
        self.assertRegex(read, r"1 Program.bin \+0x[0-9a-f]+ caller at .*crash\.c:34:")
        self.assertIn("(no symbols)", symbolicate.symbolicate(path, [shipped.parent / "nothing"]))

    def test_the_command_line_prints_the_stack_and_names_a_bad_report(self):
        path = report(self.root, [{"name": "lost", "buildID": "ab" * 20}], [(0, 16)])
        command = [sys.executable, "-B", str(Path(symbolicate.__file__)), str(path), str(self.root)]
        self.assertEqual(subprocess.run(command, check=True, capture_output=True, text=True).stdout, "Thread 0 (crashed):\n    0 lost +0x10 (no symbols)\n")
        path.write_text("nonsense")
        done = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stderr), (1, "this is no crash report: JSONDecodeError\n"))


@unittest.skipUnless(SYMBOLIZER and READOBJ and shutil.which("clang") and shutil.which("lld-link"), "needs clang, lld-link and LLVM's tools")
class WindowsCrashTests(Folder):
    def test_a_windows_program_is_read_with_its_kept_pdb(self):
        source, code, built, listing, symbols = (self.root / name for name in ("crash.c", "crash.obj", "Program.exe", "Program.map", "symbols"))
        source.write_text(PORTABLE)
        subprocess.run(["clang", "--target=x86_64-pc-windows-msvc", "-g", "-gcodeview", "-O1", "-c", str(source), "-o", str(code)], check=True)
        subprocess.run(["lld-link", "/debug", "/entry:main", "/subsystem:console", "/nodefaultlib", f"/map:{listing}", f"/out:{built}", str(code)], check=True)
        with patch.object(package, "SYSTEM", "Windows"):
            package.keep_symbols(built, built, symbols)
        self.assertEqual({path.name for path in symbols.iterdir()}, {"Program.exe", "Program.pdb"})
        built.rename(self.root / "moved.exe")
        (self.root / "Program.pdb").unlink()
        identifier, age = symbolicate.identity(symbols / "Program.exe").split()
        printed = subprocess.run([READOBJ, "--coff-debug-directory", str(symbols / "Program.exe")], check=True, capture_output=True, text=True).stdout
        printed = printed.lower()
        self.assertTrue(identifier in printed or uuid.UUID(identifier).bytes_le.hex(" ") in printed, printed)
        start = int(re.search(r"\sfall\s+([0-9a-f]{16})", listing.read_text()).group(1), 16) - 0x140000000
        path = report(self.root, [{"name": "Program.exe", "uuid": identifier, "age": int(age)}], [(0, start)])
        self.assertRegex(symbolicate.symbolicate(path, [symbols]), r"0 Program.exe \+0x[0-9a-f]+ fall at .*crash\.c:")

    @unittest.skipUnless(shutil.which("llvm-strip"), "needs llvm-strip")
    def test_dwarf_windows_image_without_pdb_uses_its_pe_identity(self):
        source, code, built, listing = (self.root / name for name in ("probe.c", "probe.obj", "Program.exe", "Program.map"))
        source.write_text("__declspec(noinline) int probe(int value) { return value + 1; }\n"
                          "int main(void) { return probe(2) != 3; }\n")
        subprocess.run(["clang", "--target=x86_64-pc-windows-msvc", "-g", "-gdwarf", "-O0", "-c", str(source), "-o", str(code)], check=True)
        subprocess.run(["lld-link", "/debug:dwarf", "/entry:main", "/subsystem:console", "/nodefaultlib",
                        f"/map:{listing}", f"/out:{built}", str(code)], check=True)
        data = built.read_bytes()
        header, = struct.unpack_from("<I", data, 0x3c)
        timestamp, = struct.unpack_from("<I", data, header + 8)
        size, = struct.unpack_from("<I", data, header + 24 + 56)
        offset = int(re.search(r"\sprobe\s+([0-9a-f]{16})", listing.read_text()).group(1), 16) - 0x140000000
        symbols = self.root / "symbols"
        with patch.object(package, "SYSTEM", "Windows"):
            package.keep_symbols(built, built, symbols)
        subprocess.run(["llvm-strip", "--strip-debug", str(built)], check=True)
        packed_size, = struct.unpack_from("<I", built.read_bytes(), header + 24 + 56)
        self.assertLess(packed_size, size)
        image = {"name": "PROGRAM.EXE", "uuid": str(uuid.UUID(int=0)), "age": 0, "timestamp": timestamp, "size": packed_size}
        for image_size in (size, packed_size):
            path = report(self.root, [image | {"size": image_size}], [(0, offset)])
            self.assertRegex(symbolicate.symbolicate(path, [symbols, self.root]), r"0 PROGRAM.EXE \+0x[0-9a-f]+ probe at .*probe\.c:")
        for change in ({"timestamp": timestamp + 1}, {"size": size + 1}, {"name": "Other.exe"},
                       {"uuid": str(uuid.uuid4()), "age": 1}, {"age": 1}, {"timestamp": True}):
            with self.subTest(change=change):
                self.assertIn("(no symbols)", symbolicate.symbolicate(report(self.root, [image | change], [(0, offset)]), [symbols]))
        other = self.root / "other"
        other.mkdir()
        duplicate = other / "Program.exe"
        duplicate.write_bytes((symbols / "Program.exe").read_bytes() + b"other image")
        self.assertIn("(no symbols)", symbolicate.symbolicate(report(self.root, [image], [(0, offset)]), [symbols, other]))

    def test_six_thousand_frames_across_six_threads_are_symbolized_in_order(self):
        source, code, built, listing, symbols = (self.root / name for name in ("crash.c", "crash.obj", "Program.exe", "Program.map", "symbols"))
        source.write_text(SPANNING)
        subprocess.run(["clang", "--target=x86_64-pc-windows-msvc", "-g", "-gcodeview", "-O1", "-c", str(source), "-o", str(code)], check=True)
        subprocess.run(["lld-link", "/debug", "/entry:main", "/subsystem:console", "/nodefaultlib", f"/map:{listing}", f"/out:{built}", str(code)], check=True)
        with patch.object(package, "SYSTEM", "Windows"):
            package.keep_symbols(built, built, symbols)
        identifier, age = symbolicate.identity(symbols / "Program.exe").split()
        mapped = {name: int(place, 16) - 0x140000000 for name, place in re.findall(r"\s(fall|main)\s+([0-9a-f]{16})", listing.read_text())}
        tool = symbolicate.symbolizer()
        program = symbols / "Program.exe"
        forward = symbolicate.places(tool, program, [mapped["fall"] + 4000, mapped["main"]], True)
        backward = symbolicate.places(tool, program, [mapped["main"], mapped["fall"] + 4000], True)
        self.assertEqual([block[0][0] for block in forward], ["fall", "main"])
        self.assertEqual(forward, backward[::-1])
        image = [{"name": "Program.exe", "uuid": identifier, "age": int(age)}]
        control = report(self.root, image, [(0, mapped["fall"] + 4000), (0, mapped["fall"] + 5000)])
        self.assertEqual(sum(" fall at " in line for line in symbolicate.symbolicate(control, [symbols]).splitlines()), 2)
        threads = [[(0, mapped["fall"] + 1000 * thread + place) for place in range(1000)] for thread in range(6)]
        self.assertGreater(sum(len(hex(frame[1])) + 1 for thread in threads for frame in thread), 32767)
        lines = symbolicate.symbolicate(report(self.root, image, *threads), [symbols]).splitlines()
        self.assertEqual(len(lines), 6006)
        self.assertEqual([line for line in lines if line.startswith("Thread")], ["Thread 0 (crashed):"] + [f"Thread {number}:" for number in range(1, 6)])
        self.assertEqual([line for line in lines if " fall at " in line and "crash.c:" in line], [line for line in lines if not line.startswith("Thread")])


class StrangersReportTests(Folder):
    def read(self, content):
        path = self.root / "crash.ips"
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
        return symbolicate.symbolicate(path, [self.root])

    def test_what_is_no_report_is_refused(self):
        image = '{"usedImages":[{}],"threads":[{"frames":[%s]}]}'
        for content, message in ((b"\xff", "UnicodeError|UnicodeDecodeError"), ("[" * 100000, "no crash report"), ("{}", "KeyError"), ("[]", "TypeError"),
                                 ('{"usedImages":{},"threads":[]}', "usedImages is not a list"), ('{"usedImages":[],"threads":[1]}', "threads is not a list"),
                                 (image % '{"imageIndex":1,"imageOffset":0}', "below 1"), (image % '{"imageIndex":0,"imageOffset":-1}', "number below"),
                                 (image % '{"imageIndex":0,"imageOffset":"--help"}', "--help"), (image % '{"imageIndex":0,"imageOffset":true}', "number below")):
            with self.subTest(content=content[:60]), self.assertRaisesRegex(ValueError, message):
                self.read(content)

    def test_a_report_that_is_too_large_is_refused(self):
        with patch.object(symbolicate, "REPORT_LIMIT", 10), self.assertRaisesRegex(ValueError, "larger than 10 bytes"):
            self.read("x" * 11)

    def test_only_well_formed_ids_name_an_image(self):
        identifier = "0123abcd-0000-1111-2222-0123456789ab"
        self.assertEqual(symbolicate.image_key({"buildID": "0a" * 20}), "0a" * 20)
        self.assertEqual(symbolicate.image_key({"uuid": identifier, "age": 2}), f"{identifier} 2")
        for image in ({"buildID": "../../etc/passwd"}, {"buildID": "ab"}, {"buildID": "AB" * 20}, {"uuid": "../x", "age": 1}, {"uuid": identifier, "age": "1"}, {}):
            self.assertIsNone(symbolicate.image_key(image), image)

    def test_pe_fallback_is_bounded_and_indexes_both_image_sizes(self):
        data = bytearray(test_package.windows_program(test_package.X64))
        header, optional = 0x80, 0x80 + 24
        section = optional + struct.unpack_from("<H", data, header + 20)[0] + 40
        raw, debug = len(data), test_package.START + 4096
        strings = b".debug_info\0"
        struct.pack_into("<HIII", data, header + 6, 2, 1234, raw + 16, 0)
        struct.pack_into("<I", data, optional + 32, 4096)
        struct.pack_into("<I", data, optional + 56, debug + 4096)
        struct.pack_into("<8sIIII16x", data, section, b"/4", 16, debug, 16, raw)
        data.extend(bytes(16) + struct.pack("<I", len(strings) + 4) + strings)
        path = self.root / "Test.exe"
        path.write_bytes(data)
        keys = {("test.exe", 1234, size): path for size in (debug, debug + 4096)}
        self.assertEqual(symbolicate.index_symbols([self.root]), keys)
        image = {"name": "TEST.EXE", "uuid": str(uuid.UUID(int=0)), "age": 0, "timestamp": 1234, "size": debug}
        self.assertIn(symbolicate.image_key(image), keys)
        for change in ({"name": "../Test.exe"}, {"size": 0}, {"timestamp": True}, {"age": 1}):
            self.assertIsNone(symbolicate.image_key(image | change))
        path.write_bytes(data[:-1])
        self.assertIsNone(symbolicate.identity(path))

    def test_names_from_the_report_cannot_steer_the_terminal(self):
        read = self.read('{"usedImages":[{"name":"\\u001b[2Jx\\n"}],"threads":[{"frames":[{"imageIndex":0,"imageOffset":1}]}]}')
        self.assertEqual(read, "Thread 0:\n    0 ?[2Jx? +0x1 (no symbols)\n")

    def linux_image(self, build):
        note = struct.pack("<III4s", 4, len(build), symbolicate.NT_GNU_BUILD_ID, b"GNU\0") + build
        elf = bytearray(test_package.linux_program(""))
        struct.pack_into("<I4xQ16xQ", elf, 64, symbolicate.PT_NOTE, len(elf), len(note))
        linux = self.root / "Telegram.debug"
        linux.write_bytes(elf + note)
        return linux

    def test_index_continues_when_a_file_empties_before_mapping(self):
        (self.root / "First").write_bytes(b"MZ")
        build = bytes(range(20))
        linux = self.linux_image(build)
        with patch.object(symbolicate.mmap, "mmap", wraps=symbolicate.mmap.mmap, side_effect=[ValueError("empty file"), DEFAULT]):
            self.assertEqual(symbolicate.index_symbols([self.root]), {build.hex(): linux})

    def test_index_reads_image_ids_without_copying_the_whole_file(self):
        build = bytes(range(20))
        linux = self.linux_image(build)

        identifier = uuid.UUID("0123abcd-0000-1111-2222-0123456789ab")
        pe = bytearray(test_package.windows_program(test_package.X64))
        struct.pack_into("<II", pe, 0x80 + 24 + 112 + 6 * 8, test_package.START, 28)
        struct.pack_into("<12xI8xI", pe, test_package.SECTION, symbolicate.CODEVIEW, len(pe))
        windows = self.root / "Telegram.exe"
        windows.write_bytes(pe + b"RSDS" + identifier.bytes_le + struct.pack("<I", 2))

        with patch.object(Path, "read_bytes", side_effect=AssertionError("whole file read")):
            self.assertEqual(symbolicate.index_symbols([self.root]), {build.hex(): linux, f"{identifier} 2": windows})

    def test_files_that_are_no_programs_are_passed_over(self):
        for name, content in (("text", b"hello"), ("short", b"\x7fELF"), ("broken", b"MZ" + bytes(70)), ("elf32", b"\x7fELF\x01" + bytes(80))):
            (self.root / name).write_bytes(content)
            self.assertIsNone(symbolicate.identity(self.root / name), name)
        self.assertIsNone(symbolicate.identity(self.root / "missing"))

    def test_the_mac_package_leaves_no_empty_folder(self):
        with patch.object(package, "SYSTEM", "Darwin"):
            package.keep_symbols(self.root / "Telegram", self.root / "Telegram", self.root / "symbols")
        self.assertFalse((self.root / "symbols").exists())

    def test_swift_names_are_demangled_when_the_tool_is_there(self):
        with patch("shutil.which", return_value="swift-demangle"), patch("subprocess.run") as run:
            run.return_value.stdout, run.return_value.returncode = "Telegram.fall()\n", 0
            self.assertEqual(symbolicate.demangled(["$s4fall"]), {"$s4fall": "Telegram.fall()"})
            run.return_value.returncode = 1
            self.assertEqual(symbolicate.demangled(["$s4fall"]), {})
        with patch("shutil.which", return_value=None):
            self.assertEqual(symbolicate.demangled(["$s4fall"]), {})

    def test_versioned_symbolizer_and_default_precedence(self):
        for version in ("18", "19"):
            tools = {f"llvm-symbolizer-{version}": f"/usr/bin/llvm-symbolizer-{version}"}
            with patch("shutil.which", side_effect=tools.get):
                self.assertEqual(symbolicate.symbolizer(), f"/usr/bin/llvm-symbolizer-{version}")
                tools["llvm-symbolizer"] = "/opt/swift/usr/bin/llvm-symbolizer"
                self.assertEqual(symbolicate.symbolizer(), tools["llvm-symbolizer"])

    def test_a_missing_symbolizer_is_named(self):
        with patch("shutil.which", return_value=None), self.assertRaisesRegex(SystemExit, "llvm-symbolizer is not on PATH"):
            symbolicate.symbolizer()

    @unittest.skipUnless(sys.platform == "linux", "needs Linux PATH lookup")
    def test_linux_finds_later_versioned_symbolizers_without_the_unversioned_name(self):
        older = self.root / "llvm-symbolizer-9"
        selected = self.root / "llvm-symbolizer-23"
        blocked = self.root / "llvm-symbolizer-24"
        extra = self.root / "llvm-symbolizer-99-wrapper"
        for path in (older, selected, extra):
            path.symlink_to(sys.executable)
        blocked.write_text("")
        blocked.chmod(0o644)

        with patch.dict(os.environ, {"PATH": os.pathsep.join(map(str, (self.root / "missing", self.root)))}):
            self.assertEqual(symbolicate.find_symbolizer(), str(selected))


if __name__ == "__main__":
    unittest.main()
