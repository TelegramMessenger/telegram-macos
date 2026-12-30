import argparse
import errno
import functools
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

import files
from files import extended, read, write
from generated import generated_sources, prepared_flat_inputs, prepared_lean, source_stamp
from swift_environment import swift_environment

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
IOS = REPO / "submodules/telegram-ios"
SUB = IOS / "submodules"
SERVICES = REPO / "packages/PlatformServices"
WALLET_ENGINE = REPO / "packages/WalletEngine" / ("wallet_engineFFI.xcframework" if sys.platform == "darwin" else "Sources/wallet_engineFFI")
PATCH = HERE / "Patches/engine.patch"
GENERATOR_CHANGE = "52a7bbfe556a16a4d1f94b7f1f655c329ba38bf1"
GENERATOR_REVISION = GENERATOR_CHANGE[:10] + "^"
GENERATOR_FETCH = f"git -C submodules/telegram-ios fetch --depth=2 --filter=blob:none origin {GENERATOR_CHANGE}"
GENERATOR_COMPANION = "submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"
TOOLS = {"git": "install Git", "swift": "install Swift 6.2 or newer from swift.org"}

SWIFT_SOURCES = {
    "SwiftSignalKit": SUB / "SSignalKit/SwiftSignalKit2/Source",
    "ManagedFile": SUB / "ManagedFile/Sources",
    "RangeSet": SUB / "Utils/RangeSet/Sources",
    "Emoji": SUB / "Emoji/Sources",
    "MediaPreuploadRegistry": SUB / "MediaPreuploadRegistry/Sources",
    "SimBindRules": SUB / "SimBindRules/Sources",
    "RichTextEditorCore": SUB / "TelegramUI/Components/RichTextEditor/Sources/RichTextEditorCore",
    "FlatBuffers": SUB / "TelegramCore/FlatBuffers/Sources",
    "PasscodeCore": SUB / "PasscodeCore/Sources",
    "PasscodeCoreTests": SUB / "PasscodeCore/Tests/PasscodeCoreTests",
    "Postbox": SUB / "Postbox/Sources",
    "TelegramCore": SUB / "TelegramCore/Sources",
    "MTProtoRustEngine": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngine",
    "MTProtoRustEngineMapping": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngineMapping",
    "WalletContext": SUB / "WalletContext/Sources",
    "WalletContextTests": SUB / "WalletContext/Tests",
}

TREES = {
    "Sources/sqlcipher": SUB / "sqlcipher",
    "Sources/LeanMimalloc": IOS / "third-party/lean-runtime/mimalloc",
    "Sources/LeanRuntime": IOS / "third-party/lean-runtime/lean",
    "engine": IOS / "third-party/mtproto-engine",
}

FILES = {
    "Sources/MTProtoEngineFFI/include/mtproto_engine.h": IOS / "third-party/mtproto-engine/crates/mtproto-ffi/include/mtproto_engine.h",
    "Sources/PasscodeAccountManager/AccountManagerIntegration.swift": SUB / "PasscodeCore/Sources/AccountManagerIntegration.swift",
    "Sources/WebProxyTransport/WebProxyConfiguration.swift": SUB / "WebProxyTransport/Sources/WebProxyConfiguration.swift",
}

PARTS = (".cargo", "Sources", "Tests", "engine", "native")
EDITED = ("Sources", "engine")
SERVICES_PACKAGE = 'let servicesPackage = "'
HAS_WALLET_ENGINE = "let hasWalletEngine = "

EXCLUDED = {
    "mtproto-engine": ["bench", "docs", "fuzz", "security", "scripts"],
}

DROPPED = [
    "Sources/PasscodeCore/AccountManagerIntegration.swift",
    "Sources/PasscodeCore/PasscodeKeychainScope.swift",
    "Sources/PasscodeCoreTests/PasscodeKeychainScopeDecisionTests.swift",
    "Sources/PasscodeCoreTests/PasscodeKeychainScopeTests.swift",
    "Sources/Postbox/MappedFile.swift",
    "Sources/MTProtoRustEngine/RustCarrierStreams.swift",
    "Sources/MTProtoRustEngine/RustStreamHost.swift",
    "Sources/MTProtoRustEngine/RustNetworkIdentity.swift",
]

POSIX_CALLS = "open close read write pread pwrite lseek ftruncate fsync fcntl flock lstat fstat unlink rename mkdir rmdir opendir readdir closedir link utime chmod usleep gettimeofday localtime_r gmtime_r timegm getpid getuid".split()
POSIX_TYPES = "dirent DIR utimbuf timeval".split()
POSIX_ALIASES = "mode_t dev_t ino_t off_t useconds_t".split()
POSIX_VALUES = "O_RDONLY O_WRONLY O_RDWR O_APPEND O_CREAT O_TRUNC O_EXCL S_IFMT S_IFDIR S_IFREG S_IFLNK S_IRWXU S_IRUSR S_IWUSR S_IXUSR LOCK_SH LOCK_EX LOCK_NB LOCK_UN F_GETFD F_GETPATH F_FULLFSYNC DT_UNKNOWN DT_DIR DT_REG DT_LNK".split()
POSIX_MODULES = {"Postbox", "ManagedFile", "TelegramCore", "SwiftSignalKit", "PasscodeCore"}

RENAMES = [
    (tuple(name + "(" for name in POSIX_CALLS), re.compile(r"(?<![\w.])(?<!func )(?<!case )(" + "|".join(POSIX_CALLS) + r")(?!(?<!getpid)(?<!getuid)\(\))(?!\(transaction\))(?=\((?!\w+:))"), r"posix_\1"),
    (("Darwin.",), re.compile(r"(?<![\w.])Darwin\.(" + "|".join(POSIX_CALLS) + r")(?=\((?!\w+:))"), r"posix_\1"),
    (("stat()", "statfs()", "tm()"), re.compile(r"(?<![\w.])(?<!func )(stat|statfs|tm)\(\)"), r"posix_\1()"),
    (("stat(", "statfs("), re.compile(r"(?<![\w.])(?<!func )(stat|statfs)(?=\([^)])"), r"posix_\1Path"),
    ((": stat", ": tm"), re.compile(r"(?<=: )(stat|statfs|tm)\b(?=\s*(?:[,){=]|$))", re.M), r"posix_\1"),
    (POSIX_TYPES, re.compile(r"(?<![\w.])(" + "|".join(POSIX_TYPES) + r")\b(?=[()>?]|$)", re.M), r"posix_\1"),
    (POSIX_ALIASES, re.compile(r"(?<![\w.])(" + "|".join(POSIX_ALIASES) + r")\b"), r"posix_\1"),
    (("__darwin_ino64_t",), re.compile(r"\b__darwin_ino64_t\b"), "posix_ino_t"),
    (("truncate(",), re.compile(r"(?<![\w.])truncate(?=\(self\.partialPath)"), "posix_truncate"),
    (POSIX_VALUES, re.compile(r"(?<![\w.])(" + "|".join(POSIX_VALUES) + r")\b"), r"POSIX_\1"),
]

COMMON_RENAMES = [
    (("import CryptoKit",), re.compile(r"^import CryptoKit$", re.M), "import PortableCrypto"),
    (("import LocalAuthentication",), re.compile(r"^import LocalAuthentication\n", re.M), ""),
    (("import Darwin", "import Security"), re.compile(r"^import (Darwin|Security)$", re.M), r"#if canImport(\1)\nimport \1\n#endif"),
    (("import CoreGraphics",), re.compile(r"^import CoreGraphics$", re.M), "#if canImport(CoreGraphics)\nimport CoreGraphics\n#else\nimport Foundation\n#endif"),
    (("pthread_self(",), re.compile(r"\blet thread = pthread_self\(\)"), "let thread: pthread_t! = pthread_self()"),
    (("clock_gettime_nsec_np(",), re.compile(r"\bclock_gettime_nsec_np\((CLOCK_\w+)\)"), r"posix_clock_nanoseconds(POSIX_\1)"),
    (("NSMutableString(",), re.compile(r"\bNSMutableString\(\)"), "NSMutableString(capacity: 0)"),
    ((".mappedRead",), re.compile(r"(?<=options: )\.mappedRead\b"), ".mappedIfSafe"),
    (("desktopSound",), re.compile(r"#elseif os\(macOS\)(?=\n\s+sound = desktopSound)"), "#else"),
    (("printOpenFiles(",), re.compile(r"(?<=^public func printOpenFiles\(\) \{\n).*?(?=^\})", re.M | re.S), ""),
    (("atomicStatePath",), re.compile(r"\bdata\.write\((to: URL\(fileURLWithPath: self\.atomicStatePath\)), options: \[\.atomic\]\)"), r"(PlatformFiles.save([UInt8](data), \1) ? () : { throw CocoaError(.fileWriteUnknown) }())"),
]


def renamed(text, rules):
    for literals, pattern, replacement in rules:
        if any(literal in text for literal in literals):
            text = pattern.sub(replacement, text)
    if "posix_" in text:
        for name in re.findall(r"\b(read|write):\s*(?:@escaping\s+)?\([^)]*\)\s*->", text):
            text = re.sub(rf"\bposix_{name}(?=\(\w+\))", name, text)
    return text


def run(*command, cwd=None, env=None, **options):
    with swift_environment(command[0], env, linux=sys.platform == "linux") as environment:
        return subprocess.run([str(part) for part in command], cwd=cwd, env=environment, check=True, **options)


@functools.cache
def linked_paths():
    return files.links(REPO, REPO) | files.links(IOS, IOS) if sys.platform == "win32" else frozenset()


def copy(source, target):
    files.copy(source, target, EXCLUDED.get(source.name, ()), linked_paths())


def reduced_lean_io(source):
    text = read(source)

    def between(start, end):
        first = text.index(start)
        return text[first:text.index(end, first)]

    parts = [
        '#include <chrono>\n#include <cstdlib>\n#include <iostream>\n#include <string>\n',
        '#include "runtime/alloc.h"\n#include "runtime/io.h"\n#include "runtime/object.h"\n#include "runtime/option_ref.h"\n#include "runtime/thread.h"\n\nextern "C" lean_object *lean_io_error_to_string(lean_object *error);\n\nnamespace lean {\n\n',
        between('extern "C" LEAN_EXPORT void lean_io_result_show_error', "static obj_res mk_file_not_found_error"),
        between("/* monoMsNow : BaseIO Nat */", "/* getRandomBytes"),
        between("/* getNumHeartbeats : BaseIO Nat */", 'extern "C" LEAN_EXPORT obj_res lean_io_getenv'),
        between('extern "C" LEAN_EXPORT obj_res lean_st_mk_ref', "void initialize_io()"),
        "void initialize_io() {\n}\n\nvoid finalize_io() {\n}\n}\n",
    ]
    write(source.with_name("io_reduced.cpp"), "".join(parts))
    source.unlink()


def generator_stamp(data):
    return GENERATOR_REVISION.encode() + b"\n" + hashlib.sha256(data).hexdigest().encode()


def generator_current(revision, companion):
    saved = revision.read_bytes() if revision.is_file() else b""
    if saved.partition(b"\n")[0] != GENERATOR_REVISION.encode():
        return False
    current = companion.read_bytes() if companion.is_file() and not companion.is_symlink() else None
    if current is not None and saved == generator_stamp(current):
        return True
    try:
        pinned = files.git(IOS, "cat-file", "blob", f"{GENERATOR_REVISION}:{GENERATOR_COMPANION}")
    except subprocess.CalledProcessError:
        sys.exit(f"cannot restore {GENERATOR_COMPANION} from {GENERATOR_REVISION}: the telegram-ios history is missing. From the repository root run:\n{GENERATOR_FETCH}")
    with tempfile.TemporaryDirectory(dir=revision.parent) as scratch:
        for path, old, data in ((companion, current, pinned), (revision, saved, generator_stamp(pinned))):
            if old == data:
                continue
            pending = Path(scratch) / path.name
            pending.write_bytes(data)
            path.parent.mkdir(parents=True, exist_ok=True)
            pending.replace(path)
    return True


def generated_api(cache, *, jobs=None):
    tree = cache / "generator"
    package = tree / "build-system/SwiftTL"
    revision = extended(tree / "revision.stamp")
    companion = tree / GENERATOR_COMPANION
    changed = not generator_current(revision, extended(companion))
    scheme = read(SUB / "TelegramApi/swift_scheme.tl")
    inputs = GENERATOR_REVISION + "\0" + scheme
    output = cache / "api"
    stamp = cache / "api.stamp"
    saved = stamp.read_text() if stamp.is_file() else None
    current = source_stamp(inputs, output) if not changed and saved is not None else None
    if not changed and saved is not None and saved == current:
        return output, companion
    changed = changed or not extended(package / "Package.swift").is_file()
    if changed:
        if os.path.lexists(extended(tree)):
            files.remove(extended(tree))
        try:
            files.unpack(IOS, GENERATOR_REVISION, tree, "build-system/SwiftTL", GENERATOR_COMPANION)
        except subprocess.CalledProcessError:
            sys.exit(f"the pure-Swift generator is missing from the telegram-ios history. From the repository root run:\n{GENERATOR_FETCH}")
    build = ["swift", "build", "-c", "release", "--package-path", package, *(["--jobs", jobs] if jobs is not None else [])]
    program = Path(run(*build, "--show-bin-path", stdout=subprocess.PIPE, encoding="utf-8").stdout.strip()) / ("SwiftTL.exe" if sys.platform == "win32" else "SwiftTL")

    def runnable():
        return (not program.is_symlink() and program.is_file() and program.stat().st_size > 0
                and (sys.platform == "win32" or os.access(program, os.X_OK)))

    program_stamp = extended(tree / "program.stamp")
    try:
        ready = runnable() and matches_stamp(program_stamp, generator_stamp(program.read_bytes()))
    except OSError:
        ready = False
    if changed or not ready:
        if not ready and os.path.lexists(program):
            if not program.is_symlink() and not program.is_file():
                sys.exit(f"cannot replace {program}: not a file")
            program.unlink()
        revision.unlink(missing_ok=True)
        run(*build, stdout=subprocess.DEVNULL)
        if not runnable():
            sys.exit("SwiftTL did not build its program")
        publish_stamp(program_stamp, generator_stamp(program.read_bytes()))
        revision.write_bytes(generator_stamp(extended(companion).read_bytes()))
    if saved is None or saved != (source_stamp(inputs, output) if changed else current):
        with tempfile.TemporaryDirectory(dir=extended(cache), ignore_cleanup_errors=True) as scratch:
            source = Path(scratch) / "swift_scheme.tl"
            made = Path(scratch) / "api"
            made.mkdir()
            write(source, scheme)
            run(program, source, made, stdout=subprocess.DEVNULL)
            if not any(path.stat().st_size for path in made.glob("*.swift")):
                sys.exit("SwiftTL did not generate the TelegramApi sources")
            pending = Path(scratch) / stamp.name
            write(pending, source_stamp(inputs, made))
            stamp.unlink(missing_ok=True)
            files.mirror(made, output)
            files.rename(pending, stamp)
    return output, companion


def copy_generated(base, cache, *, jobs=None):
    prepared = {
        "Sources/LeanSyncCoreC": (SUB / "TelegramCore/SyncCore/SwiftPMGenerated", "SyncCore"),
        "Sources/TelegramCore/State/Core/SwiftPMGenerated": (SUB / "TelegramCore/Sources/State/Core/SwiftPMGenerated", "TelegramCore"),
        "Sources/Postbox/SwiftPMGenerated": (SUB / "Postbox/Sources/SwiftPMGenerated", "Postbox"),
    }
    if prepared_lean(REPO, [source for source, _ in prepared.values()]):
        chosen = {target: source for target, (source, _) in prepared.items()}
        flat = SUB / "TelegramCore/FlatSerialization"
        stamp = REPO / ".build/flat-serialization.stamp"
        flatc = REPO / "scripts/flatc"
        sources = flat / "Sources"
        if not (stamp.is_file() and flatc.is_file() and
                stamp.read_bytes() == source_stamp(prepared_flat_inputs(flat / "Models", flatc), sources).encode()):
            sources = generated_sources(IOS, cache, jobs=jobs, flat_only=True) / "FlatSerialization"
    else:
        generated = generated_sources(IOS, cache, jobs=jobs)
        chosen = {target: generated / name for target, (_, name) in prepared.items()}
        sources = generated / "FlatSerialization"
    chosen["Sources/FlatSerialization"] = sources
    for target, source in chosen.items():
        shutil.rmtree(base / target, ignore_errors=True)
        copy(source, base / target)


def check_sources():
    if not (IOS / "submodules/TelegramCore/Sources").is_dir():
        sys.exit("submodules/telegram-ios is not checked out: git submodule update --init -- submodules/telegram-ios, or see tools/engine/README.md for a public checkout")
    if not (IOS / "third-party/mtproto-engine/Cargo.toml").is_file():
        sys.exit("the MTProto engine is not checked out: git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine")


def build_engine(base, cache, *, jobs=None):
    check_sources()
    for name in (".cargo", "Tests", "native"):
        copy(HERE / name, base / name)
    for name, source in SWIFT_SOURCES.items():
        copy(source, base / "Sources" / name)
    for name, source in TREES.items():
        copy(source, base / name)
    for name, source in FILES.items():
        copy(source, base / name)
    copy_generated(base, cache, jobs=jobs)
    api = base / "Sources/TelegramApi"
    api.mkdir(parents=True, exist_ok=True)
    generated, functions = generated_api(cache, jobs=jobs)
    for source in generated.glob("*.swift"):
        write(api / source.name, re.sub(r"\bguard(?=!\.)|(?<=\()guard(?=\))", "`guard`", read(source)))
    copy(functions, api / functions.name)
    current = SUB / "TelegramApi/Sources"
    for source in [current / "Buffer.swift", current / "TelegramApiLogger.swift", *current.glob("SecretApiLayer*.swift")]:
        copy(source, api / source.name)
    reduced_lean_io(base / "Sources/LeanRuntime/runtime/io.cpp")
    for name in DROPPED:
        (base / name).unlink()
    for shim in sorted((HERE / "Shims").iterdir()):
        if shim.is_dir():
            copy(shim, base / "Sources" / shim.name)
    for module in [*SWIFT_SOURCES, "FlatSerialization", "TelegramApi"]:
        rules = COMMON_RENAMES + RENAMES if module in POSIX_MODULES else COMMON_RENAMES
        for path in (base / "Sources" / module).rglob("*.swift"):
            text = read(path)
            changed = renamed(text, rules)
            for name in set(re.findall(r"^ {4,}func (\w+)\(", text, re.M)) & set(POSIX_CALLS):
                if f" {name}(" in text and not re.search(rf"\b{name}\((?:fd|self\.fd|descriptor)\b", text):
                    changed = changed.replace(f"posix_{name}(", f"{name}(")
            if changed != text:
                write(path, changed)


def check_paths(*paths):
    for path in paths:
        if sys.platform == "win32" and not str(path).isascii():
            sys.exit(f"Swift for Windows can't use {path}: choose a path without accents and non-Latin letters")


def from_shims(name):
    return (HERE / "Shims" / Path(*Path(name).parts[1:])).exists()


def patch_stamp(data):
    return hashlib.sha256(data).hexdigest().encode()


def matches_stamp(path, expected):
    try:
        return not path.is_symlink() and path.is_file() and path.stat().st_size == len(expected) and path.read_bytes() == expected
    except OSError:
        return False


def publish_stamp(path, digest):
    if not matches_stamp(path, digest):
        with tempfile.TemporaryDirectory(dir=path.parent) as scratch:
            pending = Path(scratch) / path.name
            pending.write_bytes(digest)
            pending.replace(path)


def patch_sections(recorded: Path, data: bytes) -> dict[str, bytes]:
    try:
        return files.sections(data)
    except ValueError as error:
        sys.exit(f"cannot read {recorded.name}: {error}")


def save(pristine, tree, *, stamp=None):
    def listing_failed(error):
        sys.exit(f"cannot save {PATCH.name}: {error}")

    target = PATCH.resolve(strict=True)
    with target.open("r+b") as previous:
        original = previous.read()
    if stamp is not None and not matches_stamp(stamp, patch_stamp(original)):
        sys.exit(f"cannot save {PATCH.name}: {tree} has no matching patch.stamp. Back up your edits, run stage.py without --save, then reapply your edits")
    recorded = patch_sections(target, original)
    kept = []
    names = {f"{part}/{name}" for part in EDITED for root in (pristine, tree)
             for name in files.listed(root / part, onerror=listing_failed)}
    for name in sorted(names):
        old, new = (path.read_bytes() if path.exists() else None for path in (extended(pristine / name), extended(tree / name)))
        new = new and files.unix_newlines(new)
        if old == new or from_shims(name):
            continue
        try:
            if name not in recorded or not files.fits(old, recorded[name], new):
                recorded[name] = files.difference(pristine.parent, name, old, new)
        except ValueError as error:
            sys.exit(f"cannot record {name}: {error}")
        kept.append(recorded[name])
    if target.stat().st_nlink > 1:
        sys.exit(f"{PATCH} has other hard links: cannot replace it as one file")
    updated = b"".join(kept)
    if updated != original:
        with tempfile.TemporaryDirectory(dir=target.parent) as scratch:
            replacement = Path(scratch) / target.name
            replacement.write_bytes(updated)
            shutil.copymode(target, replacement)
            replacement.replace(target)
        if stamp is not None:
            publish_stamp(stamp, patch_stamp(updated))
    print(f"{len(kept)} files in {PATCH.relative_to(REPO)}")


def patch(base, pristine=None, recorded=None):
    changes = {}
    recorded = recorded or PATCH
    original = recorded.read_bytes()
    for name, section in patch_sections(recorded, original).items():
        path = extended(base / name)
        try:
            changes[path] = files.applied(path.read_bytes() if path.exists() else None, section)
        except ValueError as error:
            sys.exit(f"{recorded.name} does not apply to {name}: {error}")
    if pristine is not None:
        pristine.with_name("unfinished").touch()
        files.mirror(base, pristine)
    for path, changed in changes.items():
        if changed is not None:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(changed)
        else:
            path.unlink(missing_ok=True)
    return patch_stamp(original)


def manifest():
    path = SERVICES.resolve().as_posix().replace("\\", "\\\\").replace('"', '\\"')
    path = re.sub(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]", lambda match: f"\\u{{{ord(match[0]):x}}}", path)
    text = read(HERE / "Package.swift").replace(SERVICES_PACKAGE, SERVICES_PACKAGE + path, 1)
    return text.replace(HAS_WALLET_ENGINE + "false", HAS_WALLET_ENGINE + str(WALLET_ENGINE.is_dir()).lower(), 1)


def check_folder(output):
    package = extended(output / "Package.swift")
    taken = [name for name in ("Package.swift", *PARTS) if os.path.lexists(extended(output / name))]
    if not taken:
        return
    if package.is_file():
        try:
            content = read(package)
        except (OSError, UnicodeDecodeError) as error:
            sys.exit(f"cannot read staged engine manifest {package}: {error}")
        if re.search(re.escape(SERVICES_PACKAGE) + '[^"]', content):
            return
    sys.exit(f"{output} holds {taken[0]}, which is not from an earlier run: choose another folder")


def check_tools():
    for tool, hint in TOOLS.items():
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH: {hint} and open a new terminal")


def stage(output, cache, *, jobs=None):
    with tempfile.TemporaryDirectory(dir=extended(cache), ignore_cleanup_errors=True) as scratch:
        base = Path(scratch) / "a"
        base.mkdir()
        build_engine(base, cache, jobs=jobs)
        digest = patch(base, cache / "base")
        package = extended(output / "Package.swift")
        content = manifest()
        if not package.is_file() or package.read_bytes() != content.encode("utf-8"):
            with tempfile.TemporaryDirectory(prefix=".stage-manifest-", dir=extended(output), ignore_cleanup_errors=True) as pending:
                replacement = Path(pending) / package.name
                write(replacement, content)
                if package.is_file():
                    shutil.copymode(package, replacement)
                extended(replacement).replace(package)
        for name in PARTS:
            files.mirror(base / name, output / name, kept=files.BUILT)
        publish_stamp(extended(cache / "patch.stamp"), digest)
        (cache / "unfinished").unlink()


@contextmanager
def stage_lock(cache):
    lock = extended(cache / "stage.lock")
    if lock.is_symlink():
        sys.exit(f"{lock} is a symbolic link: choose another folder")
    try:
        handle = lock.open("a+b")
    except OSError as error:
        sys.exit(f"cannot open {lock}: {error.strerror}")
    with handle:
        handle.seek(0)
        try:
            if sys.platform == "win32":
                import msvcrt
                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as error:
            if error.errno not in (errno.EACCES, errno.EAGAIN, errno.EDEADLK):
                raise
            sys.exit(f"another stage.py process is using {cache.parent}: try again when it finishes")
        try:
            yield
        finally:
            if sys.platform == "win32":
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(handle, fcntl.LOCK_UN)


def main():
    parser = argparse.ArgumentParser(description="Stage Postbox, TelegramCore and the modules they need as a Swift package for Linux and Windows, for TELEGRAM_ENGINE")
    parser.add_argument("output", type=Path)
    parser.add_argument("--save", action="store_true", help="record edits made in the staged folder as Patches/engine.patch")
    parser.add_argument("--jobs", type=int, metavar="N", help="parallel source-generation jobs (a positive integer, defaults to each tool’s own limit)")
    options = parser.parse_args()
    if options.jobs is not None and options.jobs < 1:
        parser.error("--jobs must be a positive integer")
    output = options.output.resolve()
    for folder in (output, *output.parents):
        if folder.exists() and not folder.is_dir():
            sys.exit(f"{folder} is not a directory: choose another folder")
    cache = output / "cache"
    if options.save:
        if not cache.is_dir():
            sys.exit(f"{output} has no staged engine: run stage.py without --save first")
    else:
        check_tools()
        check_paths(REPO, output, tempfile.gettempdir())
        check_folder(output)
    try:
        for target in (cache, cache / "base", *(output / name for name in PARTS)):
            files.check_mirror_target(target)
    except ValueError as error:
        sys.exit(f"{error}: choose another folder")
    if cache.exists() and not cache.is_dir():
        sys.exit(f"{cache} is not a directory: choose another folder")
    cache.mkdir(parents=True, exist_ok=True)
    with stage_lock(cache):
        for name in ("unfinished", "patch.stamp"):
            marker = extended(cache / name)
            if marker.is_dir():
                sys.exit(f"{marker} is a directory: choose another folder")
        if options.save:
            if not (cache / "base").is_dir() or not (output / "Sources").is_dir():
                sys.exit(f"{output} has no staged engine: run stage.py without --save first")
            if (cache / "unfinished").exists():
                sys.exit(f"the last run of stage.py in {output} stopped before its end: run it again without --save first")
            shared = PATCH.resolve(strict=True).parent / ".build"
            if shared.is_symlink():
                sys.exit(f"cannot lock {PATCH.name} through a symbolic link: {shared}")
            shared.mkdir(exist_ok=True)
            with stage_lock(shared):
                save(cache / "base", output, stamp=extended(cache / "patch.stamp"))
            return
        check_folder(output)
        stage(output, cache, jobs=options.jobs)
    print(output)


if __name__ == "__main__":
    main()
