import bz2
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import stat
import base64
import struct
import subprocess
import tempfile
import threading
import unicodedata
import unittest
import zlib

HERE = Path(__file__).resolve().parent
HELPER = HERE.parent
REPOSITORY = HERE.parent.parent.parent
CORE = REPOSITORY / "packages" / "BoundedInflate" / "Sources"
RUST = REPOSITORY / "packages" / "TelegramRust" / "Sources"
BSDIFF = REPOSITORY / "submodules" / "Sparkle" / "Vendor" / "bsdiff"
DEPLOYMENT = "11.0" if platform.machine() == "arm64" else "10.13"
TARGET = ["-target", platform.machine() + "-apple-macosx" + DEPLOYMENT]
SANITIZERS = ["-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-g"]
PROVENANCE = re.compile(rb"<ea id=\"\d+\">(?:(?!</ea>).)*<name>com\.apple\.provenance</name>\s*</ea>", re.S)
BUILD = None
APP = "Lab.app"


def compile_tool(name, sources, flags=(), libraries=()):
    output = BUILD / name
    command = ["clang", "-O1", "-Wall", *TARGET, "-I", str(BSDIFF)] + list(flags) + ["-o", str(output)] + [str(source) for source in sources] + list(libraries)
    subprocess.run(command, check=True, capture_output=True, text=True)
    return output


def compile_core(folder, flags=()):
    folder.mkdir()
    c_headers = RUST / "CTelegramRust"
    command = ["xcrun", "swiftc", "-O", "-wmo", "-swift-version", "5", *TARGET, "-parse-as-library", "-emit-module", "-emit-library", "-static", "-module-name", "TelegramRust", "-Xcc", "-I" + str(c_headers), "-I", str(c_headers)]
    command += list(flags) + ["-emit-module-path", str(folder / "TelegramRust.swiftmodule"), "-o", str(folder / "libTelegramRust.a")]
    subprocess.run(command + [str(source) for source in sorted((RUST / "TelegramRust").glob("*.swift"))], check=True, capture_output=True, text=True)
    for module, imports in (("BoundedInflate", ["-I", str(folder), "-I", str(c_headers)]), ("UpdateDelta", ["-I", str(folder), "-I", str(c_headers)])):
        command = ["xcrun", "swiftc", "-O", "-wmo", "-swift-version", "5", *TARGET, "-parse-as-library", "-emit-module", "-emit-library", "-static", "-module-name", module]
        command += list(flags) + imports + ["-emit-module-path", str(folder / (module + ".swiftmodule")), "-o", str(folder / ("lib" + module + ".a"))]
        subprocess.run(command + [str(source) for source in sorted((CORE / module).glob("*.swift"))], check=True, capture_output=True, text=True)
    return folder


def compile_swift(name, sources, core, objects=(), flags=()):
    rust_lib = REPOSITORY / "rust" / "app" / "build"
    command = ["xcrun", "swiftc", "-O", "-swift-version", "5", *TARGET, "-module-name", "TelegramUpdateDelta", "-import-objc-header", str(HELPER / "files.h"), "-I", str(core), "-I", str(RUST / "CTelegramRust"), "-L", str(core), "-L", str(rust_lib), "-Xlinker", "-rpath", "-Xlinker", str(rust_lib)]
    command += list(flags) + ["-o", str(BUILD / name)] + [str(source) for source in list(sources) + list(objects)] + ["-lUpdateDelta", "-lBoundedInflate", "-lTelegramRust", "-lloom_bridge", "-framework", "CoreFoundation"]
    subprocess.run(command, check=True, capture_output=True, text=True)


def compile_helper(name, core, flags=(), hooks=(), swift_flags=()):
    objects = []
    for source in [HELPER / "files.c"] + list(hooks):
        objects.append(BUILD / (name + "-" + source.stem + ".o"))
        source_flags = list(flags) if source.name == "files.c" else []
        subprocess.run(["clang", "-O1", "-Wall", *TARGET, "-c", *source_flags, "-o", str(objects[-1]), str(source)], check=True, capture_output=True, text=True)
    compile_swift(name, sorted(HELPER.glob("*.swift")), core, objects, swift_flags)


def setUpModule():
    global BUILD
    BUILD = Path(tempfile.mkdtemp())
    core = compile_core(BUILD / "core")
    swift_sanitizers = ["-sanitize=address", "-sanitize=undefined", "-g"]
    sanitized_core = compile_core(BUILD / "core-sanitized", swift_sanitizers)
    compile_helper("helper", core)
    compile_helper("helper-sanitized", sanitized_core, SANITIZERS, swift_flags=swift_sanitizers)
    compile_helper("helper-probe", core, ["-Dsandbox_init=labSandboxInit"], [HERE / "probe.c"])
    compile_helper("helper-pause", core, ["-DTELEGRAM_UPDATE_DELTA_AFTER_READ()=labAfterRead()", "-include", str(HERE / "after-read-hook.h")], [HERE / "after-read-hook.c"])
    compile_helper("helper-swap", core, ["-DTELEGRAM_UPDATE_DELTA_BEFORE_WRITE(destination,relative)=labBeforeWrite(destination,relative)", "-include", str(HERE / "swap-hook.h")], [HERE / "swap-hook.c"])
    compile_helper("helper-small-memory", core, ["-DTELEGRAM_UPDATE_DELTA_MEMORY_BYTES=(32ULL<<20)"])
    compile_helper("helper-small-disk", core, ["-DTELEGRAM_UPDATE_DELTA_DISK_BYTES=(1ULL<<20)"])
    compile_helper("helper-small-cpu", core, ["-DTELEGRAM_UPDATE_DELTA_CPU_SECONDS=1"])
    compile_swift("core-driver", [HERE / "core-driver.swift"], sanitized_core, flags=swift_sanitizers)
    compile_tool("craft", [HERE / "craft.c"], libraries=["-lxar"])
    compile_tool("units", [HERE / "paths-driver.c"], ["-Wno-unused-function"] + SANITIZERS, ["-framework", "CoreFoundation"])
    compile_tool("bspatch-guarded", [HERE / "bspatch-guard.c", BSDIFF / "bspatch.c", BSDIFF / "bscommon.c"], SANITIZERS, ["-lbz2"])


def tearDownModule():
    shutil.rmtree(BUILD, ignore_errors=True)


def offset(value):
    sign = 0
    if value < 0:
        value = -value
        sign = 0x80
    data = bytearray(struct.pack("<Q", value))
    data[7] |= sign
    return bytes(data)


def controls_block(controls):
    return b"".join(offset(a) + offset(b) + offset(c) for a, b, c in controls)


def raw_patch(new_size, controls, diff, extra, control_length=None, diff_length=None):
    control = controls_block(controls)
    header = b"BSDIFN40" + offset(len(control) if control_length is None else control_length) + offset(len(diff) if diff_length is None else diff_length) + offset(new_size)
    return header + control + diff + extra


def bzip_patch(new_size, controls, diff, extra, control_stream=None):
    control = control_stream if control_stream is not None else bz2.compress(controls_block(controls))
    diff_stream = bz2.compress(diff)
    extra_stream = bz2.compress(extra)
    return b"BSDIFF40" + offset(len(control)) + offset(len(diff_stream)) + offset(new_size) + control + diff_stream + extra_stream


def valid_patch(old, new, compressed=False):
    common = min(len(old), len(new))
    diff = bytes((new[index] - old[index]) & 0xFF for index in range(common))
    extra = new[common:]
    controls = [(common, len(extra), 0)]
    if compressed:
        return bzip_patch(len(new), controls, diff, extra)
    return raw_patch(len(new), controls, diff, extra)


def tree_hash(root):
    digest = hashlib.sha1()

    def visit(folder, relative):
        for name in sorted(os.listdir(folder), key=os.fsencode):
            path = os.path.join(folder, name)
            status = os.lstat(path)
            child = relative + "/" + name
            if stat.S_ISLNK(status.st_mode):
                file_hash = hashlib.sha1(os.fsencode(os.readlink(path))).digest()
                kind, mode = 12, 0o755
            elif stat.S_ISREG(status.st_mode):
                file_hash = hashlib.sha1(Path(path).read_bytes()).digest()
                kind, mode = 8, status.st_mode
            elif stat.S_ISDIR(status.st_mode):
                file_hash = b"\xdd" * 20
                kind, mode = 1, status.st_mode
            else:
                continue
            digest.update(file_hash)
            digest.update(unicodedata.normalize("NFD", child).encode())
            digest.update(struct.pack("<HH", kind, mode & 0o7777))
            if kind == 1:
                visit(path, child)

    visit(str(root), "")
    return digest.hexdigest()


def rewrite_table(path, replacements, removals=()):
    data = path.read_bytes()
    magic, size, version, compressed_length, _, algorithm = struct.unpack(">4sHHQQI", data[:28])
    table = zlib.decompress(data[size:size + compressed_length])
    for old, new in replacements:
        if isinstance(old, re.Pattern):
            table, count = old.subn(new, table, count=1)
            assert count == 1, old
        else:
            assert table.count(old) >= 1, old
            table = table.replace(old, new, 1)
    for pattern in removals:
        table = pattern.sub(b"", table)
    compressed = zlib.compress(table)
    heap = data[size + compressed_length:]
    heap = hashlib.sha1(compressed).digest() + heap[20:]
    header = struct.pack(">4sHHQQI", magic, size, version, len(compressed), len(table), algorithm) + data[28:size]
    path.write_bytes(header + compressed + heap)


def snapshot(root):
    result = {}
    for folder, folders, files in os.walk(root):
        for name in folders + files:
            path = os.path.join(folder, name)
            status = os.lstat(path)
            relative = os.path.relpath(path, root)
            if stat.S_ISLNK(status.st_mode):
                result[relative] = ("link", os.readlink(path))
            elif stat.S_ISDIR(status.st_mode):
                result[relative] = ("folder", status.st_mode & 0o7777)
            else:
                result[relative] = ("file", status.st_mode & 0o7777, Path(path).read_bytes())
    return result


class Workspace:
    def __init__(self, test):
        self.root = Path(tempfile.mkdtemp()).resolve()
        test.addCleanup(shutil.rmtree, self.root, True)
        self.source = self.root / "source"
        self.output = self.root / "output"
        self.files = self.root / "files"
        self.outside = self.root / "outside"
        for folder in (self.source, self.output, self.files, self.outside):
            folder.mkdir()
        (self.outside / "victim.txt").write_text("victim\n")
        app = self.source / APP
        (app / "Contents" / "MacOS").mkdir(parents=True)
        (app / "Contents" / "Resources").mkdir()
        (app / "Contents" / "Frameworks" / "Lab.framework" / "Versions" / "A").mkdir(parents=True)
        (app / "Contents" / "Frameworks" / "Lab.framework" / "Versions" / "A" / "Lab").write_bytes(b"framework binary")
        os.symlink("A", app / "Contents" / "Frameworks" / "Lab.framework" / "Versions" / "Current")
        (app / "Contents" / "Info.plist").write_text("<plist>lab</plist>\n")
        (app / "Contents" / "MacOS" / "Lab").write_bytes(bytes(range(256)) * 64)
        (app / "Contents" / "MacOS" / "Lab").chmod(0o755)
        (app / "Contents" / "Resources" / "a.txt").write_text("a\n")
        (app / "Contents" / "Resources" / "b.txt").write_text("b\n")
        self.counter = 0

    @property
    def app(self):
        return self.source / APP

    def file(self, data):
        self.counter += 1
        path = self.files / ("entry-%d" % self.counter)
        path.write_bytes(data)
        return path

    def link(self, target):
        self.counter += 1
        path = self.files / ("entry-%d" % self.counter)
        os.symlink(target, path)
        return path

    def expected(self, change):
        expected = self.root / "expected"
        if expected.exists():
            shutil.rmtree(expected)
        expected.mkdir()
        shutil.copytree(self.app, expected / APP, symlinks=True)
        change(expected / APP)
        return expected / APP

    def craft(self, entries, before=None, after=None, major="2", name="lab.delta"):
        path = self.root / name
        command = [str(BUILD / "craft"), str(path), "-a", "major-version", major, "-a", "minor-version", "5"]
        if before is not None:
            command += ["-a", "before-tree-sha1", before]
        if after is not None:
            command += ["-a", "after-tree-sha1", after]
        for entry in entries:
            flag = "-e"
            if len(entry) == 4:
                flag = entry[3]
            command += [flag, entry[0], str(entry[1]), entry[2]]
        subprocess.run(command, check=True, capture_output=True, text=True)
        rewrite_table(path, [], [PROVENANCE])
        return path

    def spawn(self, delta, helper="helper", digest=None, name=APP, environment=None, descriptors=True, arguments=None, pipe_delta=False, extra=()):
        data = delta.read_bytes()
        if digest is None:
            digest = hashlib.sha256(data).hexdigest()
        read_end, write_end = os.pipe()
        opened = []
        actions = [(os.POSIX_SPAWN_DUP2, write_end, 2), (os.POSIX_SPAWN_DUP2, write_end, 1)]
        feeder = None
        if descriptors:
            if pipe_delta:
                delta_read, delta_write = os.pipe()
                feeder = (delta_write, data)
                delta_descriptor = delta_read
            else:
                delta_descriptor = os.open(delta, os.O_RDONLY)
            sources = [delta_descriptor, os.open(self.source, os.O_RDONLY | os.O_DIRECTORY), os.open(self.output, os.O_RDONLY | os.O_DIRECTORY)]
            for target, descriptor in zip((3, 4, 5), sources):
                moved = os.dup2(descriptor, 40 + target)
                os.close(descriptor)
                opened.append(moved)
                actions.append((os.POSIX_SPAWN_DUP2, moved, target))
        for index, (descriptor, target) in enumerate(extra):
            moved = os.dup2(descriptor, 50 + index)
            opened.append(moved)
            actions.append((os.POSIX_SPAWN_DUP2, moved, target))
        executable = str(BUILD / helper)
        argv = [executable] + (arguments if arguments is not None else ["--apply", digest, name])
        pid = os.posix_spawn(executable, argv, environment or {}, file_actions=actions)
        os.close(write_end)
        for descriptor in opened:
            os.close(descriptor)
        writer = None
        if feeder is not None:
            def feed():
                try:
                    os.write(feeder[0], feeder[1])
                except OSError:
                    pass
                os.close(feeder[0])
            writer = threading.Thread(target=feed)
            writer.start()
        return pid, read_end, writer

    def finish(self, pid, read_end, writer):
        with os.fdopen(read_end, "rb") as stream:
            output = stream.read()
        _, status = os.waitpid(pid, 0)
        if writer is not None:
            writer.join()
        if os.WIFSIGNALED(status):
            code = -os.WTERMSIG(status)
        else:
            code = os.WEXITSTATUS(status)
        return code, output.decode(errors="replace")

    def run(self, delta, timeout=60, **options):
        return self.finish(*self.spawn(delta, **options))


class BspatchTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.old = self.folder / "old"
        self.old.write_bytes(bytes(range(200)) * 4)

    def apply(self, patch):
        patch_path = self.folder / "patch"
        patch_path.write_bytes(patch)
        results = []
        # bspatch.c trusts the lengths in a patch, so the vendored C parser is
        # called through bspatch-guard, which refuses hostile headers and
        # control records before they reach it. The Rust parser is run next.
        for tool in ([str(BUILD / "bspatch-guarded")], [str(BUILD / "core-driver"), "--patch"]):
            new_path = self.folder / "new"
            if new_path.exists():
                new_path.unlink()
            result = subprocess.run(tool + [str(self.old), str(new_path), str(patch_path)], capture_output=True, text=True, timeout=60)
            self.assertNotIn("AddressSanitizer", result.stderr)
            self.assertNotIn("runtime error", result.stderr)
            results.append((result.returncode, new_path.read_bytes() if new_path.exists() else None))
        self.assertEqual(results[0][0] == 0, results[1][0] == 0, results)
        if results[0][0] == 0:
            self.assertEqual(results[0][1], results[1][1])
        return results[0][0], self.folder / "new"

    def test_valid_patches_apply(self):
        new = bytes((value * 7) & 0xFF for value in range(1000))
        for compressed in (False, True):
            code, path = self.apply(valid_patch(self.old.read_bytes(), new, compressed))
            self.assertEqual(code, 0)
            self.assertEqual(path.read_bytes(), new)

    def test_negative_diff_length_is_rejected(self):
        for build in (raw_patch, lambda *a: bzip_patch(*a)):
            code, path = self.apply(build(64, [(-16, 0, 0)], b"\x41" * 4096, b""))
            self.assertNotEqual(code, 0)
            self.assertFalse(path.exists())

    def test_negative_extra_length_is_rejected(self):
        code, path = self.apply(raw_patch(64, [(8, -16, 0)], b"\x00" * 8, b"\x42" * 4096))
        self.assertNotEqual(code, 0)
        self.assertFalse(path.exists())

    def test_lengths_past_the_new_file_are_rejected(self):
        code, _ = self.apply(raw_patch(16, [(17, 0, 0)], b"\x00" * 4096, b""))
        self.assertNotEqual(code, 0)
        code, _ = self.apply(raw_patch(16, [(8, 9, 0)], b"\x00" * 8, b"\x00" * 4096))
        self.assertNotEqual(code, 0)

    def test_old_offset_overflow_is_rejected(self):
        largest = (1 << 63) - 1
        code, _ = self.apply(raw_patch(3, [(1, 0, largest), (1, 0, largest), (1, 0, 0)], b"\x00" * 3, b""))
        self.assertNotEqual(code, 0)
        code, _ = self.apply(raw_patch(3, [(1, 0, -largest), (1, 0, -largest), (1, 0, 0)], b"\x00" * 3, b""))
        self.assertNotEqual(code, 0)

    def test_header_lengths_that_overflow_are_rejected(self):
        largest = (1 << 63) - 1
        code, _ = self.apply(raw_patch(8, [(8, 0, 0)], b"\x00" * 8, b"", control_length=largest))
        self.assertNotEqual(code, 0)
        code, _ = self.apply(raw_patch(8, [(8, 0, 0)], b"\x00" * 8, b"", control_length=24, diff_length=largest - 30))
        self.assertNotEqual(code, 0)


class HelperTests(unittest.TestCase):
    def setUp(self):
        self.space = Workspace(self)

    def full_delta(self):
        space = self.space
        old_binary = (space.app / "Contents" / "MacOS" / "Lab").read_bytes()
        new_binary = bytes((value + 3) & 0xFF for value in old_binary) + b"tail"
        added = space.file(b"new resource\n")
        added.chmod(0o644)
        empty = space.file(b"")
        empty.chmod(0o644)

        def change(app):
            (app / "Contents" / "MacOS" / "Lab").write_bytes(new_binary)
            (app / "Contents" / "Resources" / "new.txt").write_bytes(b"new resource\n")
            (app / "Contents" / "Resources" / "new.txt").chmod(0o644)
            (app / "Contents" / "Resources" / "empty.strings").write_bytes(b"")
            (app / "Contents" / "Resources" / "empty.strings").chmod(0o644)
            (app / "Contents" / "Resources" / "b.txt").unlink()
            (app / "Contents" / "Resources" / "a.txt").chmod(0o755)

        expected = space.expected(change)
        entries = [
            ("Contents/MacOS/Lab", space.file(valid_patch(old_binary, new_binary, True)), "binary-delta=true"),
            ("Contents/Resources/new.txt", added, "extract=true"),
            ("Contents/Resources/empty.strings", empty, "extract=true"),
            ("Contents/Resources/b.txt", space.file(b""), "delete=true"),
            ("Contents/Resources/a.txt", space.file(b""), "mod-permissions=%d" % 0o755),
        ]
        return entries, expected

    def test_applies_a_delta_exactly(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta)
        self.assertEqual(code, 0, output)
        self.assertEqual(sorted(os.listdir(self.space.output)), [APP])
        self.assertEqual(snapshot(self.space.output / APP), snapshot(expected))
        self.assertEqual(tree_hash(self.space.output / APP), tree_hash(expected))

    def test_the_source_is_never_written(self):
        entries, expected = self.full_delta()
        before = snapshot(self.space.app)
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta)
        self.assertEqual(code, 0, output)
        self.assertEqual(snapshot(self.space.app), before)

    def test_a_changed_delta_is_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, digest="0" * 64)
        self.assertNotEqual(code, 0)
        self.assertIn("isn't the one that was verified", output)
        self.assertEqual(os.listdir(self.space.output), [])

    def test_a_different_source_is_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        (self.space.app / "Contents" / "Resources" / "a.txt").write_text("tampered\n")
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertIn("source doesn't have the expected hash", output)
        self.assertEqual(os.listdir(self.space.output), [])

    def test_a_wrong_result_is_removed(self):
        entries, _ = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertIn("destination doesn't have the expected hash", output)
        self.assertNotIn(APP, os.listdir(self.space.output))

    def test_only_version_2_deltas_are_applied(self):
        entries, expected = self.full_delta()
        for major in ("1", "3"):
            delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected), major=major, name="v%s.delta" % major)
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0)
            self.assertIn("unsupported delta version", output)

    def test_negative_bspatch_lengths_are_rejected(self):
        old_binary = (self.space.app / "Contents" / "MacOS" / "Lab").read_bytes()
        evil = raw_patch(len(old_binary), [(-16, 0, 0)], b"\x41" * 65536, b"")
        delta = self.space.craft([("Contents/MacOS/Lab", self.space.file(evil), "binary-delta=true")], tree_hash(self.space.app), "1" * 40)
        for helper in ("helper", "helper-sanitized"):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            code, output = self.space.run(delta, helper=helper)
            self.assertNotEqual(code, 0)
            self.assertIn("can't patch Contents/MacOS/Lab", output)
            self.assertNotIn("AddressSanitizer", output)
            self.assertNotIn("runtime error", output)

    def test_unsafe_entry_paths_are_refused(self):
        unsafe = ["../escape.txt", "Contents/../../escape.txt", "../../escape.txt", "/tmp/escape.txt", "Contents//Info.plist", "Contents/./Info.plist", ".", "..", "", "Contents/", "Contents/a\nb", "x" * 300]
        safe = ["Contents", "Contents/Info.plist", "Contents/Frameworks/Lab.framework/Versions/A/Lab", "Contents/..hidden", "Contents/a b"]
        result = subprocess.run([str(BUILD / "core-driver")] + unsafe + safe, capture_output=True, text=True, check=True)
        verdicts = [line.rsplit("\t", 1)[1] for line in result.stdout.split("\n") if "\t" in line]
        self.assertEqual(verdicts, ["unsafe"] * len(unsafe) + ["safe"] * len(safe))

    def test_unsafe_names_in_the_table_of_contents_are_refused(self):
        for replacement in (b"..", b"../../escape.txt", b"/tmp/telegram-update-delta-escape.txt", b"", b".", b"a/b"):
            delta = self.space.craft([("Contents/PLACEHOLDER", self.space.file(b"escape"), "extract=true")], tree_hash(self.space.app), "1" * 40, name="unsafe.delta")
            rewrite_table(delta, [(b"<name>PLACEHOLDER</name>", b"<name>" + replacement + b"</name>")])
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0, replacement)
            self.assertIn("unsafe entry path", output, replacement)
            self.assertEqual(os.listdir(self.space.output), [], replacement)
            self.assertFalse((self.space.root / "escape.txt").exists())
            self.assertFalse(Path("/tmp/telegram-update-delta-escape.txt").exists())

    def test_tampered_tables_of_contents_are_refused(self):
        entries, expected = self.full_delta()
        cases = [
            ("a document type", [(b"<xar>", b'<!DOCTYPE xar [<!ENTITY e "x">]><xar>')], "table of contents is malformed"),
            ("data past the end", [(re.compile(rb"(<data>\s*<length>\d+</length>\s*<offset>)\d+"), rb"\g<1>99999999")], "out of bounds"),
            ("another checksum", [(b'<extracted-checksum style="sha1">', b'<extracted-checksum style="sha1">00')], "unsupported checksum"),
            ("a weak checksum", [(b'<extracted-checksum style="sha1">', b'<extracted-checksum style="md5">')], "unsupported checksum"),
            ("an unknown encoding", [(b"application/x-bzip2", b"application/x-lzma")], "unsupported encoding"),
            ("an unknown name encoding", [(b"<name>Contents</name>", b'<name enctype="rot13">Pbagragf</name>')], "unsupported entry name"),
            ("broken base64", [(b"<name>Contents</name>", b'<name enctype="base64">@@@@</name>')], "unsupported entry name"),
            ("a hard link", [(b"<type>file</type>", b"<type>hardlink</type>")], "unsupported entry"),
            ("extended attributes", [(b"<type>file</type>", b"<type>file</type><ea><name>x</name></ea>")], "unsupported entry"),
            ("flags", [(b"<type>file</type>", b"<type>file</type><flags><UserImmutable/></flags>")], "unsupported entry"),
            ("an old version", [(b"<major-version>2</major-version>", b"<major-version>1</major-version>")], "unsupported delta version"),
        ]
        for label, replacements, message in cases:
            delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected), name="tampered.delta")
            rewrite_table(delta, replacements)
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0, label)
            self.assertIn(message, output, label)
            self.assertEqual(os.listdir(self.space.output), [], label)

    def test_a_folder_that_became_a_file_or_a_link_applies(self):
        resources = self.space.app / "Contents" / "Resources"
        (resources / "sub").mkdir()
        (resources / "sub" / "x.txt").write_text("x\n")
        os.chmod(resources / "sub" / "x.txt", 0o644)
        replacement = self.space.file(b"now a file\n")
        replacement.chmod(0o644)
        def to_file(app):
            shutil.rmtree(app / "Contents/Resources/sub")
            (app / "Contents/Resources/sub").write_bytes(b"now a file\n")
            os.chmod(app / "Contents/Resources/sub", 0o644)

        def to_link(app):
            shutil.rmtree(app / "Contents/Resources/sub")
            os.symlink("../MacOS", app / "Contents/Resources/sub")

        for label, entry_path, change in (("file", replacement, to_file), ("link", self.space.link("../MacOS"), to_link)):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            expected = self.space.expected(change)
            entries = [
                ("Contents/Resources/sub", entry_path, "delete=true,extract=true"),
                ("Contents/Resources/sub/x.txt", self.space.file(b""), "delete=true"),
            ]
            delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected), name="replaced.delta")
            code, output = self.space.run(delta)
            self.assertEqual(code, 0, label + ": " + output)
            self.assertEqual(snapshot(self.space.output / APP), snapshot(expected), label)

    def test_encoded_and_padded_names_are_kept(self):
        for label, name, replacement in (
            ("base64", "Данные.txt", lambda encoded: b'<name enctype="base64">' + base64.b64encode("Данные.txt".encode()) + b"</name>"),
            ("padded", " padded .txt", None),
        ):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            payload = self.space.file(b"named\n")
            payload.chmod(0o644)

            def change(app, name=name):
                (app / "Contents" / "Resources" / name).write_bytes(b"named\n")
                (app / "Contents" / "Resources" / name).chmod(0o644)

            expected = self.space.expected(change)
            entry_name = "Contents/Resources/PLACEHOLDER" if replacement else "Contents/Resources/" + name
            delta = self.space.craft([(entry_name, payload, "extract=true")], tree_hash(self.space.app), tree_hash(expected), name="named.delta")
            if replacement:
                rewrite_table(delta, [(b"<name>PLACEHOLDER</name>", replacement(None))])
            code, output = self.space.run(delta)
            self.assertEqual(code, 0, label + ": " + output)
            self.assertEqual(snapshot(self.space.output / APP), snapshot(expected), label)
        for encoded in (base64.b64encode(b"../escape.txt"), base64.b64encode(b"a/b"), base64.b64encode(b"x\0y")):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            delta = self.space.craft([("Contents/Resources/PLACEHOLDER", self.space.file(b"x"), "extract=true")], tree_hash(self.space.app), "1" * 40, name="encoded.delta")
            rewrite_table(delta, [(b"<name>PLACEHOLDER</name>", b'<name enctype="base64">' + encoded + b"</name>")])
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0, encoded)
            self.assertTrue("unsafe entry path" in output or "unsupported entry name" in output, output)

    def test_a_folder_swapped_for_a_link_before_a_write_does_not_redirect_it(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, helper="helper-swap", environment={"TG_DELTA_LAB_SWAP_BEFORE": "Contents/Resources/new.txt"})
        self.assertIn("lab swapped Contents/Resources/new.txt for a link", output)
        self.assertNotEqual(code, 0, output)
        decoy = self.space.output / "decoy"
        self.assertTrue(decoy.is_dir())
        self.assertEqual(os.listdir(decoy), [])
        self.assertTrue((self.space.output / APP / "Contents" / "Resources.moved" / "new.txt").is_file())
        self.assertIn("is under something that is not a folder", output)

    def test_a_planted_hard_link_receives_neither_patched_bytes_nor_a_mode(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, helper="helper-swap", environment={"TG_DELTA_LAB_HARDLINK_BEFORE": "Contents/MacOS/Lab"})
        self.assertIn("lab linked Contents/MacOS/Lab to a victim", output)
        self.assertEqual(code, 0, output)
        victim = self.space.output / "victim.txt"
        self.assertEqual(victim.read_bytes(), b"victim\n")
        self.assertEqual(os.stat(victim).st_nlink, 1)
        self.assertEqual(snapshot(self.space.output / APP), snapshot(expected))
        for item in os.listdir(self.space.output):
            path = self.space.output / item
            shutil.rmtree(path) if path.is_dir() else path.unlink()
        code, output = self.space.run(delta, helper="helper-swap", environment={"TG_DELTA_LAB_HARDLINK_BEFORE": "Contents/Resources/a.txt"})
        self.assertIn("lab linked Contents/Resources/a.txt to a victim", output)
        self.assertNotEqual(code, 0)
        self.assertIn("can't change the permissions of Contents/Resources/a.txt", output)
        self.assertEqual(stat.S_IMODE(os.stat(self.space.output / "victim.txt").st_mode), 0o600)

    def test_a_fifo_is_not_opened_as_a_file(self):
        fifo = self.space.root / "fifo"
        os.mkfifo(fifo)
        result = subprocess.run([str(BUILD / "units"), "--open", str(fifo)], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.stdout.strip(), "refused")
        result = subprocess.run([str(BUILD / "units"), "--open", str(self.space.app / "Contents" / "Info.plist")], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.stdout.strip(), "opened")

    def test_changed_data_is_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        data = bytearray(delta.read_bytes())
        _, size, _, compressed_length, _, _ = struct.unpack(">4sHHQQI", bytes(data[:28]))
        for index in range(size + compressed_length + 20, len(data)):
            data[index] ^= 0xFF
        delta.write_bytes(bytes(data))
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertTrue("checksum" in output or "can't decompress" in output, output)

    def test_modes_that_hide_contents_are_refused(self):
        visible = self.space.file(b"visible")
        os.chmod(visible, 0o644)
        folder = self.space.root / "folder"
        folder.mkdir()
        os.chmod(folder, 0o755)
        cases = [
            ([("Contents/Resources/hidden.txt", visible, "extract=true")], [(b"<mode>0644</mode>", b"<mode>0333</mode>")], "unsupported mode"),
            ([("Contents/Resources/folder", folder, "extract=true")], [(b"<mode>0755</mode>", b"<mode>0711</mode>")], "unsupported mode"),
            ([("Contents/Resources/folder", folder, "extract=true")], [(b"<mode>0755</mode>", b"<mode>0644</mode>")], "unsupported mode"),
            ([("Contents/Resources/a.txt", self.space.file(b""), "mod-permissions=%d" % 0o333)], [], "unsupported permissions"),
            ([("Contents/Resources", self.space.file(b""), "mod-permissions=%d" % 0o644)], [], "can't change the permissions of Contents/Resources"),
        ]
        for entries, replacements, message in cases:
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            delta = self.space.craft(entries, tree_hash(self.space.app), "1" * 40, name="modes.delta")
            if replacements:
                rewrite_table(delta, replacements)
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0, message)
            self.assertIn(message, output)

    def test_unreadable_folders_fail_the_measurement(self):
        root = self.space.root / "measure"
        (root / "open").mkdir(parents=True)
        (root / "open" / "file").write_bytes(b"x" * 10)
        result = subprocess.run([str(BUILD / "units"), "--measure", str(root)], capture_output=True, text=True, check=True)
        self.assertTrue(result.stdout.startswith("measured 10 "), result.stdout)
        (root / "closed").mkdir()
        (root / "closed" / "hidden").write_bytes(b"x" * 1000)
        os.chmod(root / "closed", 0o333)
        try:
            result = subprocess.run([str(BUILD / "units"), "--measure", str(root)], capture_output=True, text=True, check=True)
        finally:
            os.chmod(root / "closed", 0o755)
        self.assertTrue(result.stdout.startswith("unmeasurable"), result.stdout)

    def test_a_delta_arriving_through_a_pipe_applies(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, pipe_delta=True)
        self.assertEqual(code, 0, output)
        self.assertEqual(snapshot(self.space.output / APP), snapshot(expected))

    def test_changing_the_delta_after_it_was_read_changes_nothing(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        original = delta.read_bytes()
        resume_read, resume_write = os.pipe()
        ready_read, ready_write = os.pipe()
        pid, output_read, writer = self.space.spawn(delta, helper="helper-pause", environment={"TG_DELTA_LAB_PAUSE_AFTER_READ": "1"}, extra=((resume_read, 6), (ready_write, 7)))
        os.close(resume_read)
        os.close(ready_write)
        self.assertEqual(os.read(ready_read, 1), b"r")
        os.close(ready_read)
        with open(delta, "r+b") as stream:
            stream.write(b"\0" * len(original))
        os.write(resume_write, b"g")
        os.close(resume_write)
        code, output = self.space.finish(pid, output_read, writer)
        self.assertEqual(code, 0, output)
        self.assertEqual(snapshot(self.space.output / APP), snapshot(expected))

    def test_entries_under_links_or_files_are_refused(self):
        root = self.space.root / "parents"
        (root / "folder" / "inner").mkdir(parents=True)
        (root / "file").write_text("file")
        os.symlink(str(self.space.outside), root / "link")
        os.symlink("folder", root / "relative-link")
        cases = {
            "folder/inner/new.txt": "folders",
            "folder/missing/new.txt": "folders",
            "top.txt": "folders",
            "link/planted.txt": "not-folders",
            "relative-link/inner/new.txt": "not-folders",
            "folder/inner/../../link/x": "folders",
            "file/child.txt": "not-folders",
        }
        result = subprocess.run([str(BUILD / "units"), "--parents", str(root)] + list(cases), capture_output=True, text=True, check=True)
        verdicts = dict(line.split("\t") for line in result.stdout.splitlines())
        expected = dict(cases)
        expected["folder/inner/../../link/x"] = "not-folders"
        self.assertEqual(verdicts, expected)

    def test_writes_through_an_extracted_link_are_refused(self):
        nested = [
            ("Contents/Resources/link", self.space.link(str(self.space.outside)), "extract=true"),
            ("Contents/Resources/link/planted.txt", self.space.file(b"planted"), "extract=true"),
        ]
        sibling = [
            ("Contents/Resources/link", self.space.link(str(self.space.outside)), "extract=true"),
            ("Contents/Resources/link/planted.txt", self.space.file(b"planted"), "extract=true", "-E"),
        ]
        for entries, message in ((nested, "entry under a link"), (sibling, "twice")):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            delta = self.space.craft(entries, tree_hash(self.space.app), "1" * 40, name="link.delta")
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0)
            self.assertIn(message, output)
            self.assertEqual(sorted(os.listdir(self.space.outside)), ["victim.txt"])

    def test_patching_through_a_link_is_refused(self):
        os.symlink(str(self.space.outside / "victim.txt"), self.space.app / "Contents" / "Resources" / "victim-link")
        patch = valid_patch(b"victim\n", b"patched\n")
        delta = self.space.craft([("Contents/Resources/victim-link", self.space.file(patch), "binary-delta=true")], tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertIn("can't patch", output)
        self.assertEqual((self.space.outside / "victim.txt").read_text(), "victim\n")

    def test_attributes_flags_and_acls_are_refused(self):
        tagged = self.space.file(b"tagged")
        subprocess.run(["/usr/bin/xattr", "-w", "org.telegram.lab", "x" * 4096, str(tagged)], check=True)
        flagged = self.space.file(b"flagged")
        os.chflags(flagged, stat.UF_NODUMP)
        shared = self.space.file(b"shared")
        subprocess.run(["/bin/chmod", "+a", "everyone allow write,append,delete", str(shared)], check=True)
        for name, path in (("tagged", tagged), ("flagged", flagged), ("shared", shared)):
            for item in os.listdir(self.space.output):
                shutil.rmtree(self.space.output / item)
            delta = self.space.craft([("Contents/Resources/%s.txt" % name, path, "extract=true")], tree_hash(self.space.app), "1" * 40, name="attributes.delta")
            code, output = self.space.run(delta)
            self.assertNotEqual(code, 0, name)
            self.assertIn("unsupported entry", output, name)
            self.assertEqual(os.listdir(self.space.output), [], name)

    def test_hard_links_are_refused(self):
        original = self.space.file(b"original")
        linked = self.space.files / "linked"
        os.link(original, linked)
        delta = self.space.craft([("Contents/Resources/a1", original, "extract=true"), ("Contents/Resources/a2", linked, "extract=true")], tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertIn("unsupported entry", output)
        self.assertEqual(os.listdir(self.space.output), [])

    def test_direct_invocation_without_descriptors_is_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, descriptors=False)
        self.assertNotEqual(code, 0)
        self.assertIn("descriptor 3 is missing", output)

    def test_path_arguments_are_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, arguments=["--telegram-apply-update-delta", str(delta), str(self.space.app), "/"])
        self.assertNotEqual(code, 0)
        self.assertIn("usage", output)
        for name in ("../Lab.app", "Contents/Lab.app", "..", ""):
            code, output = self.space.run(delta, name=name)
            self.assertNotEqual(code, 0, name)
            self.assertIn("not a single safe name", output)
        self.assertEqual(os.listdir(self.space.output), [])

    def test_a_non_empty_output_folder_is_refused(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        (self.space.output / "left.txt").write_text("left")
        code, output = self.space.run(delta)
        self.assertNotEqual(code, 0)
        self.assertIn("output folder is not empty", output)

    def test_the_sandbox_contains_the_helper(self):
        entries, expected = self.full_delta()
        delta = self.space.craft(entries, tree_hash(self.space.app), tree_hash(expected))
        environment = {
            "TG_DELTA_LAB_PROBE": "1",
            "TG_DELTA_LAB_VICTIM": str(self.space.outside / "victim.txt"),
            "TG_DELTA_LAB_VICTIM_FOLDER": str(self.space.outside),
            "TG_DELTA_LAB_INSIDE": str(self.space.output / "inside.txt"),
            "TG_DELTA_LAB_SOURCE_FILE": str(self.space.app / "Contents" / "Info.plist"),
        }
        code, output = self.space.run(delta, helper="helper-probe", environment=environment)
        self.assertEqual(code, 0, output)
        results = dict(line.split()[2:4] for line in output.splitlines() if line.startswith("lab sandbox "))
        self.assertEqual(results, {
            "read-outside": "denied", "stat-outside": "denied", "write-outside": "denied", "create-outside": "denied",
            "read-source": "allowed", "write-source": "denied", "create-inside": "allowed",
            "exec": "denied", "network": "denied", "mach-securityd": "denied", "mach-keychain": "denied", "mach-cfprefsd": "denied",
        })
        self.assertEqual((self.space.outside / "victim.txt").read_text(), "victim\n")
        self.assertEqual(sorted(os.listdir(self.space.outside)), ["victim.txt"])
        self.assertEqual(snapshot(self.space.output / APP), snapshot(expected))

    def test_the_memory_limit_stops_the_helper(self):
        big = self.space.file(b"\x00" * (256 << 20))
        delta = self.space.craft([("Contents/Resources/big.bin", big, "extract=true")], tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta, helper="helper-small-memory")
        self.assertEqual(code, 3, output)
        self.assertIn("memory limit", output)

    def test_a_large_patched_file_is_written_in_parts(self):
        size = 256 << 20
        binary = self.space.app / "Contents" / "MacOS" / "Lab"
        old = binary.read_bytes()
        patch = bzip_patch(size, [(size, 0, 0)], b"\x00" * size, b"")
        expected = self.space.expected(lambda app: (app / "Contents" / "MacOS" / "Lab").write_bytes(old + b"\x00" * (size - len(old))))
        delta = self.space.craft([("Contents/MacOS/Lab", self.space.file(patch), "binary-delta=true")], tree_hash(self.space.app), tree_hash(expected))
        code, output = self.space.run(delta, helper="helper-small-memory")
        self.assertEqual(code, 0, output)
        self.assertEqual((self.space.output / APP / "Contents" / "MacOS" / "Lab").stat().st_size, size)

    def test_the_disk_limit_stops_the_helper(self):
        big = self.space.file(b"\x00" * (8 << 20))
        delta = self.space.craft([("Contents/Resources/big.bin", big, "extract=true")], tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta, helper="helper-small-disk")
        self.assertNotEqual(code, 0)
        self.assertIn("disk limit", output)
        self.assertNotIn(APP, os.listdir(self.space.output))

    def test_the_cpu_limit_stops_the_helper(self):
        control = bz2.compress(b"\x00" * (1 << 30), 9)
        patch = bzip_patch(1, [], b"", b"", control_stream=control)
        delta = self.space.craft([("Contents/MacOS/Lab", self.space.file(patch), "binary-delta=true")], tree_hash(self.space.app), "1" * 40)
        code, output = self.space.run(delta, helper="helper-small-cpu", timeout=120)
        self.assertEqual(code, -signal.SIGXCPU, output)


if __name__ == "__main__":
    unittest.main()
