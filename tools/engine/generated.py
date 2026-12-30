import hashlib
import http.client
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import suppress
from pathlib import Path

from files import check_mirror_target, extended, git, listed, mirror, read, rename, unix_newlines, write

LEAN = "4.36.0"
RUNTIME_EXPORTS = "third-party/lean-runtime/runtime_lean_exports.txt"
LEAN_ROOTS = "Init,Std.Data.HashMap,Std.Data.HashSet"
FLATC = "24.12.23"
LEAN_FILES = f"https://github.com/leanprover/lean4/releases/download/v{LEAN}/lean-{LEAN}-"
FLATC_FILES = f"https://github.com/google/flatbuffers/releases/download/v{FLATC}/"
DOWNLOADS = {
    "lean": {
        "Windows": (LEAN_FILES + "windows.zip", "5af5f955df6cfe37082d71c56c7d47fe620faa9f59e14b917b43976c08dc676b"),
        "Linux-x86_64": (LEAN_FILES + "linux.zip", "92a996be487b48e1c2f2985be6b150490475c94d02f5a5e26665a9dab780902a"),
        "Linux-aarch64": (LEAN_FILES + "linux_aarch64.zip", "3f738f79418929e215b69661c7cc34dba193ee1db648cb9b5020efbd9118bab6"),
    },
    "flatc": {
        "Windows": (FLATC_FILES + "Windows.flatc.binary.zip", "150d71aa2faaf8eb225193c578789fb60499106b83ad5a30e920fa3e003af6b6"),
        "Linux-x86_64": (FLATC_FILES + "Linux.flatc.binary.g%2B%2B-13.zip", "9e3b46402076388e61ceeb07344e95a71b2c67fa54b861eaaef905bbe9311b86"),
        "Linux-aarch64": (f"https://github.com/google/flatbuffers/archive/refs/tags/v{FLATC}.zip", "c5cd6a605ff20350c7faa19d8eeb599df6117ea4aabd16ac58a7eb5ba82df4e7"),
    },
}
VERSIONS = {"lean": LEAN, "flatc": FLATC}
EXE = ".exe" if sys.platform == "win32" else ""
LONGEST_PAUSE = 60


def version_number(text):
    return next(iter(re.findall(r"version ([^\s,)]+)", text)), None)


def version(program):
    try:
        found = subprocess.run([program, "--version"], capture_output=True, encoding="utf-8", errors="replace")
    except OSError:
        return None
    return version_number(found.stdout) if found.returncode == 0 else None


def compiled_flatc(folder, *, jobs=None):
    compiler = shutil.which("clang++") or shutil.which("c++")
    if compiler is None:
        sys.exit(f"flatc {FLATC} is compiled from its sources on this machine and needs clang++ or c++: put one on PATH")
    root = next(folder.glob("flatbuffers-*"))
    sources = [path for path in root.glob("src/*.cpp") if path.name != "flathash.cpp"] + [*root.glob("grpc/src/compiler/*.cc"), root / "include/codegen/python.cc"]
    options = ["-std=c++17", "-O1", *(f"-I{root / name}" for name in ("include", "grpc", "."))]
    with ThreadPoolExecutor(jobs if jobs is not None else os.cpu_count()) as pool:
        codes = list(pool.map(lambda path: subprocess.run([compiler, *options, "-c", str(path), "-o", f"{path}.o"]).returncode, sources))
    program = folder / "program/flatc"
    program.parent.mkdir()
    if any(codes) or subprocess.run([compiler, *(f"{path}.o" for path in sources), "-o", str(program)]).returncode:
        sys.exit(f"flatc {FLATC} did not compile")
    return program.parent


def download_archive(address, target, digest):
    total = None
    for _ in range(16):
        start = target.tell()
        request = urllib.request.Request(address)
        if start:
            request.add_header("Range", f"bytes={start}-")
        with urllib.request.urlopen(request, timeout=LONGEST_PAUSE) as source:
            if start:
                if source.status != 206 or source.headers.get("Content-Range") != f"bytes {start}-{total - 1}/{total}":
                    raise OSError(f"the server did not resume at byte {start}")
            else:
                total = getattr(source, "length", None)
            try:
                while block := source.read(1 << 20):
                    digest.update(block)
                    target.write(block)
            except (TimeoutError, ConnectionError, http.client.IncompleteRead):
                if total is None or target.tell() <= start or source.headers.get("Accept-Ranges") != "bytes":
                    raise
                continue
            # HTTPResponse.read(size) can reach EOF before Content-Length.
            if total is None or target.tell() == total:
                return
            if target.tell() <= start or target.tell() > total or source.headers.get("Accept-Ranges") != "bytes":
                break
    raise OSError(f"the response ended with {total - target.tell()} bytes still expected")


def download(name, folder, *, jobs=None):
    system = platform.system()
    host = system if system == "Windows" else f"{system}-{platform.machine()}"
    if host not in DOWNLOADS[name]:
        sys.exit(f"{name} {VERSIONS[name]} is needed to generate the sync core and has no download for {host}: put it on PATH")
    address, checksum = DOWNLOADS[name][host]
    print(f"downloading {address}", file=sys.stderr)
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder, ignore_cleanup_errors=True) as scratch:
        archive = Path(scratch) / "archive.zip"
        digest = hashlib.sha256()
        try:
            with archive.open("wb") as target:
                download_archive(address, target, digest)
        except (OSError, http.client.HTTPException) as error:
            sys.exit(f"{address} could not be downloaded: {error}\nRun the command again, or put {name} {VERSIONS[name]} on PATH")
        if digest.hexdigest() != checksum:
            sys.exit(f"{address} has the checksum {digest.hexdigest()} instead of {checksum}")
        with zipfile.ZipFile(archive) as contents:
            contents.extractall(Path(scratch) / "files", [entry for entry in contents.namelist() if not entry.endswith(".a")])
        unpacked = Path(scratch) / "files"
        rename(compiled_flatc(unpacked, jobs=jobs) if any(unpacked.glob("flatbuffers-*")) else unpacked, folder / f"{name}-{VERSIONS[name]}")


def tool(name, cache, *, jobs=None):
    candidates = [shutil.which(name)]
    if name == "flatc" and platform.system() == "Darwin" and platform.machine() == "arm64":
        candidates.append(Path(__file__).resolve().parents[2] / "scripts/flatc")
    if name == "lean":
        candidates = [Path(folder) / "bin" / f"lean{EXE}" for folder in (os.environ.get("LEAN_TOOLCHAIN"), Path.home() / f".elan/toolchains/leanprover--lean4---v{LEAN}") if folder] + candidates
        if platform.system() == "Darwin":
            release = "darwin_aarch64" if platform.machine() == "arm64" else "darwin"
            candidates.append(Path.home() / f"Library/Caches/TelegramBuild/Lean/lean-{LEAN}-{release}/bin/lean")
    for program in candidates:
        if program and version(program) == VERSIONS[name]:
            return Path(program)
    folder = cache / f"{name}-{VERSIONS[name]}"
    if not folder.exists():
        download(name, cache, jobs=jobs)
    program = next((path for path in folder.rglob(name + EXE) if path.is_file()), None)
    if program is None:
        sys.exit(f"{folder} has no {name}{EXE}: move this folder aside and run stage.py again")
    program.chmod(0o755)
    if version(program) != VERSIONS[name]:
        sys.exit(f"{program} does not start or is not version {VERSIONS[name]}")
    return program


def flat_serialization(models, cache, output, *, jobs=None):
    schemas = sorted(models.glob("*.fbs"))
    run = subprocess.run([str(tool("flatc", cache, jobs=jobs)), "--require-explicit-ids", "--swift", "-o", str(output), *map(str, schemas)])
    made = {path.name: path.stat().st_size for path in output.glob("*.swift")}
    if run.returncode or not made or not all(made.values()) or made.keys() != {f"{model.stem}_generated.swift" for model in schemas}:
        sys.exit("flatc did not generate the FlatSerialization sources")


def modules(build, target):
    match = re.search(rf'name = "{target}",.*?srcs = \[(.*?)\]', build, re.S)
    if match is None:
        sys.exit(f"{target} is missing from the sync core's BUILD file")
    return re.findall(r'"([^"]+)\.lean"', match.group(1))


class SyncCore:
    def __init__(self, sources, cache, work, *, jobs=None):
        self.jobs = jobs
        self.cache = cache
        self.package = sources / "submodules/TelegramCore/SyncCore"
        self.exports = sources / RUNTIME_EXPORTS
        self.driver = sources / "build-system/lean/lean_build.py"
        self.lean = tool("lean", cache)
        self.work = work
        self.sysroot = Path(self.run(self.lean, "--print-prefix").strip())
        for folder in ("olean", "c", "gen", "stdlib"):
            (work / folder).mkdir()

    def run(self, *command, lean_path=None, **options):
        environment = os.environ | {"LEAN_PATH": str(lean_path or self.work / "olean"), "PYTHONUTF8": "1", "PYTHONDONTWRITEBYTECODE": "1"}
        result = subprocess.run([str(part) for part in command], env=environment, capture_output=True, encoding="utf-8", errors="replace", **options)
        if result.returncode:
            sys.exit(f"{result.stdout}{result.stderr}\nthe Lean sync core could not be generated: {' '.join(map(str, command))}")
        return result.stdout

    def drive(self, command, *arguments, **options):
        return self.run(sys.executable, self.driver, command, *arguments, **options)

    def compile(self, root, path, emits=False):
        olean = self.work / "olean" / path
        output = self.work / "c" / f"{path.replace('/', '.')}.c"
        checks = ["--c", output, "--allowed-imports", f"{LEAN_ROOTS},SyncCore", "--stdlib-modules", self.work / "stdlib.txt"] if emits else []
        self.drive("compile-module", "--lean", self.lean, "--root", root, "--src", root / f"{path}.lean", "--olean", f"{olean}.olean", "--ilean", f"{olean}.ilean", "--lean-path", self.work / "olean", *checks)
        if emits:
            output.write_bytes(unix_newlines(output.read_bytes()))

    def bind(self, name, *spec):
        made = self.work / "gen"
        outputs = [part for kind, suffix in (("lean", "Export.lean"), ("h", "Bindings.h"), ("c", "Bindings.c"), ("swift", "Bindings.swift")) for part in (f"--out-{kind}", made / (name + suffix))]
        self.run(self.lean, "--run", self.package / "Bindings/Main.lean", "--sysroot", self.sysroot, *spec, *outputs)
        self.compile(made, f"{name}Export", emits=True)

    def standard(self, module):
        output = self.work / "stdlib" / f"{module}.c"
        self.drive("stdlib-module", "--lean", self.lean, "--sysroot", self.sysroot, "--module", module, "--c", output, lean_path=output.parent)
        output.write_bytes(unix_newlines(output.read_bytes()))

    def standard_inputs(self, library):
        root = extended(self.sysroot)
        modules = [Path(*name.split(".")) for name in library]
        files = [self.lean, root / "bin" / f"lean{EXE}"]
        files.extend((root / "src/lean" / module).with_suffix(".lean") for module in modules)
        for module in modules:
            base = root / "lib/lean" / module
            files.append(base.with_suffix(".olean"))
            for suffix in (".olean.server", ".olean.private", ".ir"):
                path = base.with_suffix(suffix)
                if path.is_file():
                    files.append(path)
        for folder in (root / "bin", root / "lib/lean"):
            files.extend(path for path in folder.iterdir() if path.suffix in (".so", ".dll", ".dylib"))
        digest = hashlib.sha256(Path(__file__).read_bytes())
        digest.update(source_stamp(LEAN, self.driver.parent).encode())
        digest.update(os.fsencode(self.sysroot) + b"\0" + " ".join(library).encode())
        for path in sorted(files):
            content = hashlib.sha256()
            with path.open("rb") as source:
                while block := source.read(1024 * 1024):
                    content.update(block)
            digest.update(os.fsencode(path) + b"\0" + content.digest())
        return digest.hexdigest()

    def restore_standard(self, library, inputs):
        stamp = self.cache / "stdlib.stamp"
        previous = extended(self.cache) / "generated/SyncCore/src"
        folder = self.work / "stdlib"
        if not stamp.is_file() or any(path.is_symlink() for path in (previous.parent, previous, stamp)):
            return False
        for module in library:
            source = previous / f"{module}.c"
            if source.is_symlink() or not source.is_file():
                return False
            shutil.copyfile(source, folder / source.name)
        return stamp.read_bytes() == source_stamp(inputs, folder).encode()

    def build_standard(self, library):
        inputs = None
        with suppress(OSError):
            inputs = self.standard_inputs(library)
            if self.restore_standard(library, inputs):
                return
        (self.cache / "stdlib.stamp").unlink(missing_ok=True)
        with ThreadPoolExecutor(self.jobs if self.jobs is not None else os.cpu_count()) as pool:
            list(pool.map(self.standard, library))
        if inputs:
            write(self.work / "stdlib.stamp", source_stamp(inputs, self.work / "stdlib"))

    def generate(self, output):
        build = read(self.package / "BUILD")
        library = self.drive("closure", "--sysroot", self.sysroot, "--roots", LEAN_ROOTS).split()
        write(self.work / "stdlib.txt", "".join(f"{module}\n" for module in library))
        core = modules(build, "SyncCoreLean")
        for path in core:
            self.compile(self.package, path, emits=True)
        for path in modules(build, "BindingsLean"):
            self.compile(self.package, path)
        self.bind("SyncCore")
        self.compile(self.package / "Bindings", "IndexSpec")
        self.bind("SyncIndex", "--spec-module", "IndexSpec", "--spec", "Bindings.indexSpec")
        self.build_standard(library)
        made = self.work / "gen"
        self.run(self.lean, "--run", self.package / "Tools/Shaker.lean", "--sysroot", self.sysroot, "--modules", ",".join([*(path.replace("/", ".") for path in core), "SyncCoreExport", "SyncIndexExport"]),
                 "--runtime-exports", self.exports, "--stdlib-c", self.work / "stdlib", "--out-c", made / "lean_sync_core_stdlib_init.c", "--out-list", made / "globals.txt")
        host = self.package / "Host"
        for folder, files in {
            "SyncCore/src": [*(self.work / "c").glob("*.c"), *(self.work / "stdlib").glob("*.c"), *made.glob("*.c"), host / "lean_sync_core_host.c"],
            "SyncCore/include": [*made.glob("*.h"), host / "lean_sync_core_host.h"],
            "TelegramCore": [made / "SyncCoreBindings.swift"],
            "Postbox": [made / "SyncIndexBindings.swift"],
        }.items():
            (output / folder).mkdir(parents=True)
            for file in files:
                (output / folder / file.name).write_bytes(unix_newlines(file.read_bytes()))


def fingerprint(*folders):
    digest = hashlib.sha256(f"{LEAN} {FLATC}\n".encode() + Path(__file__).read_bytes())
    for folder in folders:
        for name in sorted(listed(folder)):
            if folder.name == "SyncCore" and name.startswith((".swiftpm-work/", "SwiftPMGenerated/")):
                continue
            digest.update(name.encode() + b"\0" + hashlib.sha256(unix_newlines((extended(folder) / name).read_bytes())).digest())
    return digest.hexdigest()


def prepared_lean(repo, directories):
    ios = repo / "submodules/telegram-ios"
    package = ios / "submodules/TelegramCore/SyncCore"
    driver = ios / "build-system/lean"

    def digest(path):
        path = extended(path)
        if path.is_symlink():
            raise ValueError(f"unexpected link in Lean sources: {path}")
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def tree(folder, base):
        base = extended(base)
        return {path.relative_to(base).as_posix(): digest(path) for path in extended(folder).rglob("*")
                if (path.is_symlink() or path.is_file()) and "__pycache__" not in path.relative_to(base).parts}

    try:
        state = json.loads(extended(repo / ".build/lean-sync-core-generation/state.json").read_bytes())
        inputs = state["inputs"]
        if version_number(inputs["lean"]) != VERSIONS["lean"]:
            return False
        if not isinstance(inputs["toolchain"], str) or not inputs["toolchain"]:
            return False
        listing = git(package, "ls-files", "-z", "--cached", "--others", "--exclude-standard")
        names = [os.fsdecode(name) for name in listing.split(b"\0") if name]
        if (inputs["package"] != {name: digest(package / name) for name in names}
                or inputs["driver"] != tree(driver, driver)
                or inputs["runtimeExports"] != digest(ios / RUNTIME_EXPORTS)
                or inputs["preparation"] != digest(repo / "scripts/prepare-lean-sync-core.py")):
            return False
        outputs = {}
        for folder in directories:
            group = tree(folder, ios / "submodules")
            if not group:
                return False
            outputs.update(group)
        return outputs == state["outputs"]
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError):
        return False


def prepared_flat_inputs(models, flatc):
    prepare = Path(__file__).resolve().parents[2] / "scripts/prepare-flat-serialization.py"
    return fingerprint(models) + "".join(hashlib.sha256(path.read_bytes()).hexdigest() for path in (flatc, prepare))


def source_stamp(inputs, output, *, exclude=()):
    digest = hashlib.sha256(inputs.encode())
    root = extended(output)
    for name in sorted(listed(root)):
        if name.startswith(exclude):
            continue
        digest.update(name.encode() + b"\0" + hashlib.sha256((root / name).read_bytes()).digest())
    return digest.hexdigest()


def generated_sources(sources, cache, *, jobs=None, flat_only=False):
    core = sources / "submodules/TelegramCore"
    models = core / "FlatSerialization/Models"
    output, stamp = cache / "generated", cache / "generated.stamp"
    flat = output / "FlatSerialization"
    check_mirror_target(output)
    flat_inputs = fingerprint(models)
    saved = stamp.read_bytes().split(b"\n") if stamp.is_file() else []
    flat_stamp, lean_stamp = saved if len(saved) == 2 and not extended(flat).is_symlink() else (b"", b"")
    flat_current = bool(flat_stamp) and flat_stamp == source_stamp(flat_inputs, flat).encode()
    lean_current = flat_only
    if not flat_only:
        lean_inputs = fingerprint(core / "SyncCore", sources / "build-system/lean")
        with suppress(FileNotFoundError):
            lean_inputs += hashlib.sha256(unix_newlines(extended(sources / RUNTIME_EXPORTS).read_bytes())).hexdigest()
        lean_current = bool(lean_stamp) and lean_stamp == source_stamp(lean_inputs, output, exclude="FlatSerialization/").encode()
    if flat_current and lean_current:
        return output
    if not lean_current and platform.system() == "Windows" and shutil.which("link.exe") is None:
        sys.exit("link.exe is not on PATH: generating the Lean sync core needs the MSVC linker. Install the Visual Studio C++ build tools and run from Developer PowerShell for VS")
    if not flat_only:
        stamp.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(dir=cache, ignore_cleanup_errors=True) as scratch:
        made, work = Path(scratch) / "made", Path(scratch) / "work"
        models_output = made / "FlatSerialization"
        models_output.mkdir(parents=True)
        if flat_current:
            for name in listed(flat):
                target = extended(models_output) / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(extended(flat) / name, target)
        else:
            flat_serialization(models, cache, models_output, jobs=jobs)
            flat_stamp = source_stamp(flat_inputs, models_output).encode()
        if lean_current:
            mirror(models_output, flat)
        else:
            work.mkdir()
            SyncCore(sources, cache, work, jobs=jobs).generate(made)
            lean_stamp = source_stamp(lean_inputs, made, exclude="FlatSerialization/").encode()
            mirror(made, output)
            if (work / "stdlib.stamp").is_file():
                (work / "stdlib.stamp").replace(cache / "stdlib.stamp")
    stamp.write_bytes(flat_stamp + b"\n" + lean_stamp)
    return output
